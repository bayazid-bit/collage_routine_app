import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'constants.dart';
import 'analytics.dart';

const kRequiredShares = 2;

String _countKey(String uid) => 'shares_$uid';
String _friendsKey(String uid) => 'share_friends_$uid';

/// Opens the share sheet, asks who it was shared with, and logs it.
/// Returns true if the share was counted.
Future<bool> shareWithFriend(BuildContext context) async {
  final u = FirebaseAuth.instance.currentUser;
  if (u == null) return false;
  Analytics.track('tap_share_app');
  final prefs = await SharedPreferences.getInstance();
  final friends = prefs.getStringList(_friendsKey(u.uid)) ?? [];
  final code = u.uid.length >= 8 ? u.uid.substring(0, 8) : u.uid;

  ShareResult res;
  try {
    res = await SharePlus.instance.share(ShareParams(
      subject: 'RGC Routine app',
      text: '📅 কলেজ রুটিন অ্যাপ — ক্লাস রুটিন ও নোটিশ এক জায়গায়!\n'
          'ডাউনলোড করো: $kSiteUrl/?ref=$code',
    ));
  } catch (_) {
    return false;
  }
  if (res.status == ShareResultStatus.dismissed) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('শেয়ার করা হয়নি। আবার চেষ্টা করুন।')));
    }
    return false;
  }
  if (!context.mounted) return false;
  final friend = await _askFriend(context, friends);
  if (friend == null) return false;

  final db = FirebaseFirestore.instance;
  // Not awaited: works offline and syncs later.
  db.collection('shares').add({
    'userId': u.uid,
    'name': u.displayName,
    'email': u.email,
    'friend': friend,
    'via': res.raw,
    'status': res.status.name,
    'time': FieldValue.serverTimestamp(),
  });
  db.collection('users').doc(u.uid).set(
      {'shareCount': FieldValue.increment(1)}, SetOptions(merge: true));
  await prefs.setInt(_countKey(u.uid), (prefs.getInt(_countKey(u.uid)) ?? 0) + 1);
  await prefs.setStringList(_friendsKey(u.uid), [...friends, friend]);
  return true;
}

Future<String?> _askFriend(BuildContext context, List<String> used) {
  final c = TextEditingController();
  String? err;
  return showDialog<String>(
    context: context,
    barrierDismissible: false,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setS) => AlertDialog(
        title: const Text('কাকে শেয়ার করলে?'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('বন্ধুর নাম লিখো (প্রতিবার আলাদা বন্ধু)।'),
            const SizedBox(height: 12),
            TextField(
              controller: c,
              autofocus: true,
              decoration: InputDecoration(
                labelText: 'বন্ধুর নাম',
                border: const OutlineInputBorder(),
                errorText: err,
              ),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('বাতিল')),
          FilledButton(
            onPressed: () {
              final v = c.text.trim();
              if (v.length < 2) {
                setS(() => err = 'নাম লিখো');
              } else if (used.any((x) => x.toLowerCase() == v.toLowerCase())) {
                setS(() => err = 'এই বন্ধুকে আগেই শেয়ার করেছ, অন্য বন্ধু দাও');
              } else {
                Navigator.pop(ctx, v);
              }
            },
            child: const Text('নিশ্চিত'),
          ),
        ],
      ),
    ),
  );
}

/// Blocks the app until the user has shared it [kRequiredShares] times.
class ShareGate extends StatefulWidget {
  final Widget child;
  const ShareGate({super.key, required this.child});
  @override
  State<ShareGate> createState() => _ShareGateState();
}

class _ShareGateState extends State<ShareGate> {
  int? _count;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return;
    final p = await SharedPreferences.getInstance();
    var n = p.getInt(_countKey(uid)) ?? 0;
    if (n < kRequiredShares) {
      try {
        final s = await FirebaseFirestore.instance
            .collection('users')
            .doc(uid)
            .get()
            .timeout(const Duration(seconds: 6));
        final r = s.data()?['shareCount'];
        if (r is int && r > n) {
          n = r;
          await p.setInt(_countKey(uid), n);
        }
      } catch (_) {}
    }
    if (mounted) setState(() => _count = n);
  }

  Future<void> _share() async {
    setState(() => _busy = true);
    await shareWithFriend(context);
    final uid = FirebaseAuth.instance.currentUser?.uid;
    final p = await SharedPreferences.getInstance();
    if (mounted) {
      setState(() {
        _count = uid == null ? _count : (p.getInt(_countKey(uid)) ?? 0);
        _busy = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_count == null) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    if (_count! >= kRequiredShares) return widget.child;

    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Column(
            children: [
              const Spacer(),
              Container(
                padding: const EdgeInsets.all(24),
                decoration: BoxDecoration(color: cs.primaryContainer, shape: BoxShape.circle),
                child: Icon(Icons.share_rounded, size: 56, color: cs.primary),
              ),
              const SizedBox(height: 24),
              const Text('বন্ধুদের সাথে শেয়ার করো',
                  style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold)),
              const SizedBox(height: 8),
              Text(
                'Share the app with $kRequiredShares friends to continue.\nঅ্যাপ ব্যবহার শুরু করতে $kRequiredShares জন বন্ধুকে শেয়ার করতে হবে।',
                textAlign: TextAlign.center,
                style: TextStyle(color: cs.onSurfaceVariant),
              ),
              const SizedBox(height: 22),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  for (var i = 0; i < kRequiredShares; i++)
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                      child: Icon(
                        i < _count! ? Icons.check_circle : Icons.radio_button_unchecked,
                        size: 36,
                        color: cs.primary,
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 8),
              Text('$_count / $kRequiredShares শেয়ার হয়েছে',
                  style: const TextStyle(fontWeight: FontWeight.w600)),
              const SizedBox(height: 22),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  style: FilledButton.styleFrom(padding: const EdgeInsets.symmetric(vertical: 16)),
                  onPressed: _busy ? null : _share,
                  icon: const Icon(Icons.share),
                  label: const Text('বন্ধুকে শেয়ার করো'),
                ),
              ),
              const Spacer(),
              TextButton(
                onPressed: () async {
                  Analytics.track('logout', {'from': 'share_gate'});
                  await Analytics.flush();
                  await GoogleSignIn().signOut();
                  await FirebaseAuth.instance.signOut();
                },
                child: const Text('Sign out'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
