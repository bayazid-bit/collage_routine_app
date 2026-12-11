import 'dart:math' as math;
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'analytics.dart';
import 'constants.dart';
import 'services.dart';

/// Set to true to make notifications compulsory: the "Not now" button disappears and the
/// friendly sheet comes back on every launch until notifications are on.
const kNotificationsMandatory = false;

/// Replaces the old LocationGate + InstallPermissionGate + ShareGate. NOTHING blocks the app.
/// After the home screen has drawn, at most ONE friendly sheet is shown per launch:
///   1. notifications are off  -> ask to turn them on (every launch until they are on)
///   2. location permission missing -> a soft, optional ask (max 3 times, days apart, never after a hard "no")
///   3. share with friends -> at a random time (every few days or weeks), also for people who shared before
/// "Install unknown apps" is asked only when the user taps Update (see updater.dart).
class AppGate extends StatefulWidget {
  final Widget child;
  const AppGate({super.key, required this.child});
  @override
  State<AppGate> createState() => _AppGateState();
}

class _AppGateState extends State<AppGate> with WidgetsBindingObserver {
  bool _started = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    recordAppOpen(); // not awaited; location is read passively if allowed, otherwise skipped
    WidgetsBinding.instance.addPostFrameCallback((_) => _prompts());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    if (s == AppLifecycleState.resumed) syncPermissionState(); // back from phone settings
  }

  Future<void> _prompts() async {
    if (_started) return;
    _started = true;
    await Future.delayed(const Duration(seconds: 2)); // let the home screen appear first
    if (!mounted) return;
    final p = await SharedPreferences.getInstance();
    final opens = (p.getInt('local_opens') ?? 0) + 1;
    await p.setInt('local_opens', opens);
    final notifOn = await notificationsEnabled();
    syncPermissionState(notifOn: notifOn);
    if (!mounted) return;
    // First launch: the system's own notification question is on screen. Do not stack ours on top.
    if (!notifOn && opens >= 2) {
      await _askNotifications();
      return;
    }
    if (await _askLocationIfDue(p, opens)) return;
    await _askShareIfDue(p);
  }

  Future<bool?> _sheet({
    required IconData icon,
    required String title,
    required String body,
    required String yes,
    String? no,
    bool dismissible = true,
  }) {
    return showModalBottomSheet<bool>(
      context: context,
      isDismissible: dismissible,
      enableDrag: dismissible,
      showDragHandle: dismissible,
      builder: (ctx) {
        final cs = Theme.of(ctx).colorScheme;
        return SafeArea(
          child: Padding(
            padding: EdgeInsets.fromLTRB(24, dismissible ? 4 : 24, 24, 16),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              CircleAvatar(
                radius: 32,
                backgroundColor: cs.primaryContainer,
                child: Icon(icon, size: 32, color: cs.primary),
              ),
              const SizedBox(height: 14),
              Text(title, textAlign: TextAlign.center, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
              const SizedBox(height: 8),
              Text(body, textAlign: TextAlign.center, style: TextStyle(color: cs.onSurfaceVariant, height: 1.4)),
              const SizedBox(height: 18),
              SizedBox(
                width: double.infinity,
                child: FilledButton(
                  style: FilledButton.styleFrom(padding: const EdgeInsets.symmetric(vertical: 14)),
                  onPressed: () => Navigator.pop(ctx, true),
                  child: Text(yes),
                ),
              ),
              if (no != null) TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(no)),
            ]),
          ),
        );
      },
    );
  }

  Future<void> _askNotifications() async {
    Analytics.track('notif_prompt_shown');
    final yes = await _sheet(
      icon: Icons.notifications_active_outlined,
      title: 'নোটিফিকেশন চালু করুন',
      body: 'কলেজের জরুরি নোটিশ, হঠাৎ ছুটি, পরীক্ষার খবর, আর আপনার নোটে লাইক-কমেন্ট ও চ্যাট মেসেজ সরাসরি ফোনে '
          'পাঠাই। নোটিফিকেশন বন্ধ থাকলে এগুলো মিস হয়ে যাবে।',
      yes: 'নোটিফিকেশন চালু করুন',
      no: kNotificationsMandatory ? null : 'এখন না',
      dismissible: !kNotificationsMandatory,
    );
    if (yes != true) {
      Analytics.track('notif_prompt_later');
      return;
    }
    Analytics.track('notif_prompt_enable');
    try {
      final s = await FirebaseMessaging.instance.requestPermission();
      final ok = s.authorizationStatus == AuthorizationStatus.authorized ||
          s.authorizationStatus == AuthorizationStatus.provisional;
      if (!ok) await Geolocator.openAppSettings(); // Android no longer shows its own question: go to settings
    } catch (_) {}
    syncPermissionState();
  }

  Future<bool> _askLocationIfDue(SharedPreferences p, int opens) async {
    final perm = await Geolocator.checkPermission();
    if (perm == LocationPermission.whileInUse || perm == LocationPermission.always) return false;
    if (perm == LocationPermission.deniedForever) return false; // respect a hard no
    final asked = p.getInt('loc_asked') ?? 0;
    final lastAt = p.getInt('loc_asked_at') ?? 0;
    final now = DateTime.now().millisecondsSinceEpoch;
    if (asked >= 3 || opens < 3 || now - lastAt < 3 * 86400000) return false;
    await p.setInt('loc_asked', asked + 1);
    await p.setInt('loc_asked_at', now);
    Analytics.track('loc_prompt_shown');
    final yes = await _sheet(
      icon: Icons.near_me_outlined,
      title: 'আনুমানিক লোকেশন (ঐচ্ছিক)',
      body: 'অ্যাপ আপনার ফোনে আগে থেকে সেভ করা আনুমানিক লোকেশনটুকু চুপচাপ পড়ে। GPS চালায় না, ব্যাটারি খরচ হয় না, '
          'আর না দিলেও অ্যাপ ঠিকমতো চলবে। কোথায় অ্যাপ বেশি ব্যবহার হয় তা বুঝতে এটি সাহায্য করে।',
      yes: 'ঠিক আছে',
      no: 'এখন না',
    );
    if (yes == true) {
      Analytics.track('loc_prompt_allow');
      try {
        await Geolocator.requestPermission();
      } catch (_) {}
      syncPermissionState();
    }
    return true;
  }

  int _randomMs(int minDays, int maxDays) =>
      (minDays + math.Random().nextInt(maxDays - minDays + 1)) * 86400000 + math.Random().nextInt(86400000);

  Future<void> _askShareIfDue(SharedPreferences p) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final next = p.getInt('share_next_at');
    if (next == null) {
      await p.setInt('share_next_at', now + _randomMs(2, 5)); // first ask: a random 2-5 days from now
      return;
    }
    if (now < next) return;
    Analytics.track('share_prompt_shown');
    final yes = await _sheet(
      icon: Icons.group_add_outlined,
      title: 'বন্ধুদেরও জানিয়ে দিন',
      body: 'অ্যাপটা কাজে লাগলে ক্লাসমেটদের সাথে শেয়ার করুন, যেন সবাই রুটিন আর নোটিশ ঠিক সময়ে পায়। এক ট্যাপেই হয়ে যাবে।',
      yes: 'শেয়ার করুন',
      no: 'পরে',
    );
    var ok = false;
    if (yes == true && mounted) ok = await softShare();
    // asked again after a random time, even if they just shared
    await p.setInt('share_next_at', now + (ok ? _randomMs(10, 25) : _randomMs(4, 9)));
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// Is the phone allowing this app to show notifications?  (If we cannot tell, assume yes: never nag by mistake.)
Future<bool> notificationsEnabled() async {
  try {
    final s = await FirebaseMessaging.instance.getNotificationSettings().timeout(const Duration(seconds: 8));
    return s.authorizationStatus == AuthorizationStatus.authorized ||
        s.authorizationStatus == AuthorizationStatus.provisional;
  } catch (_) {
    return true;
  }
}

/// Saves "notifications on/off" and "location permission" on the user's record (admin: Insights).
/// Writes only when something changed.
Future<void> syncPermissionState({bool? notifOn}) async {
  final u = FirebaseAuth.instance.currentUser;
  if (u == null) return;
  try {
    final on = notifOn ?? await notificationsEnabled();
    final perm = await Geolocator.checkPermission();
    final loc = perm == LocationPermission.whileInUse || perm == LocationPermission.always
        ? 'granted'
        : (perm == LocationPermission.deniedForever ? 'blocked' : 'denied');
    final p = await SharedPreferences.getInstance();
    final state = '$on|$loc';
    if (p.getString('perm_state_${u.uid}') == state) return;
    await p.setString('perm_state_${u.uid}', state);
    FirebaseFirestore.instance
        .collection('users')
        .doc(u.uid)
        .set({'notifOn': on, 'locPerm': loc}, SetOptions(merge: true)).then((_) {}, onError: (_) {});
  } catch (_) {}
}

/// One-tap voluntary share (no "who did you share with" question). Logged as a share with source "prompt".
Future<bool> softShare() async {
  final u = FirebaseAuth.instance.currentUser;
  if (u == null) return false;
  final code = u.uid.length >= 8 ? u.uid.substring(0, 8) : u.uid;
  ShareResult res;
  try {
    res = await SharePlus.instance.share(ShareParams(
      subject: 'RGC Routine',
      text: '📅 RGC Routine: ক্লাস রুটিন, নোটিশ, নোটস ও চ্যাট এক অ্যাপে! '
          '(শিক্ষার্থীদের তৈরি অনানুষ্ঠানিক অ্যাপ)\nডাউনলোড: $kSiteUrl/?ref=$code',
    ));
  } catch (_) {
    return false;
  }
  if (res.status == ShareResultStatus.dismissed) return false;
  final db = FirebaseFirestore.instance;
  db.collection('shares').add({
    'userId': u.uid,
    'name': u.displayName,
    'email': u.email,
    'friend': '',
    'via': res.raw,
    'status': res.status.name,
    'source': 'prompt',
    'time': FieldValue.serverTimestamp(),
  }).then((_) {}, onError: (_) {});
  db.collection('users').doc(u.uid).set({'shareCount': FieldValue.increment(1)}, SetOptions(merge: true)).then((_) {}, onError: (_) {});
  Analytics.track('share_prompt_done');
  return true;
}
