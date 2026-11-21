import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:geolocator/geolocator.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'profiles.dart';

/// Best-effort coarse location. Returns null when location is off or unavailable;
/// callers must work without it.
Future<Position?> _bestPosition() async {
  try {
    return await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
            accuracy: LocationAccuracy.low, timeLimit: Duration(seconds: 8)));
  } catch (_) {}
  try {
    return await Geolocator.getLastKnownPosition();
  } catch (_) {
    return null;
  }
}

class Dismissed {
  static const _k = 'dismissed_notices';
  static Future<Set<String>> load() async =>
      ((await SharedPreferences.getInstance()).getStringList(_k) ?? []).toSet();
  static Future<void> add(String id) async {
    final p = await SharedPreferences.getInstance();
    final s = (p.getStringList(_k) ?? []).toSet()..add(id);
    await p.setStringList(_k, s.toList());
  }
}

/// Tells the admin this user saw the notice. Location is optional (coarse).
/// Offline writes are queued by Firestore and sent when online.
Future<void> recordNoticeRead(String noticeId) async {
  final u = FirebaseAuth.instance.currentUser;
  if (u == null) return;
  double? lat, lng;
  try {
    var p = await Geolocator.checkPermission();
    if (p == LocationPermission.denied) {
      p = await Geolocator.requestPermission();
    }
    if (p == LocationPermission.always || p == LocationPermission.whileInUse) {
      final pos = await _bestPosition();
      lat = pos?.latitude;
      lng = pos?.longitude;
    }
  } catch (_) {}
  FirebaseFirestore.instance
      .collection('notice_reads')
      .doc('${noticeId}_${u.uid}')
      .set({
    'noticeId': noticeId,
    'userId': u.uid,
    'email': u.email,
    'time': FieldValue.serverTimestamp(),
    'lat': lat,
    'lng': lng,
  });
}

/// Called once each time the app is opened (after login + location are OK).
///  - users/{uid}: full name, email, photo, last seen, last location, openCount
///  - app_opens/{auto id}: one log entry per open (time + location)
///  - stats/app: totalOpens counter for the whole app
/// Writes are not awaited, so they also work offline and sync later.
Future<void> recordAppOpen() async {
  final u = FirebaseAuth.instance.currentUser;
  if (u == null) return;
  final db = FirebaseFirestore.instance;

  final pos = await _bestPosition();
  final lat = pos?.latitude, lng = pos?.longitude;
  // the name the student chose in their profile, and the address used for push alerts
  final customName = await ProfileService.customName(u.uid);
  String? token;
  try {
    token = await FirebaseMessaging.instance.getToken().timeout(const Duration(seconds: 6));
  } catch (_) {}

  // Which version of the app is this phone running, and did it just change?
  int build = 0;
  String version = '';
  var changed = false;
  String via = 'manual';
  int last = 0;
  try {
    final info = await PackageInfo.fromPlatform();
    build = int.tryParse(info.buildNumber) ?? 0;
    version = info.version;
    final p = await SharedPreferences.getInstance();
    final key = 'last_build_${u.uid}';
    final prev = p.getInt(key);
    if (prev == null || prev != build) {
      changed = true;
      last = prev ?? 0;
      final pending = p.getInt('pending_update_to') ?? 0;
      via = pending == build ? 'in-app' : (prev == null ? 'first_seen' : 'manual');
      await p.setInt(key, build);
      if (pending == build) await p.remove('pending_update_to');
    }
  } catch (_) {}

  if (changed && build > 0) {
    db.collection('app_updates').add({
      'userId': u.uid,
      'name': u.displayName,
      'email': u.email,
      'fromBuild': last,
      'toBuild': build,
      'version': version,
      'via': via,
      'time': FieldValue.serverTimestamp(),
    });
  }

  db.collection('users').doc(u.uid).set({
    if (build > 0) 'appBuild': build,
    if (version.isNotEmpty) 'appVersion': version,
    if (changed && build > 0) 'appUpdatedAt': FieldValue.serverTimestamp(),
    'name': customName ?? u.displayName,
    'email': u.email,
    'photo': u.photoURL,
    if (token != null) 'fcmToken': token,
    'lastSeen': FieldValue.serverTimestamp(),
    'openCount': FieldValue.increment(1),
    if (lat != null) 'lat': lat,
    if (lng != null) 'lng': lng,
  }, SetOptions(merge: true));

  db.collection('app_opens').add({
    'userId': u.uid,
    'email': u.email,
    'name': u.displayName,
    'time': FieldValue.serverTimestamp(),
    'lat': lat,
    'lng': lng,
  });

  db.collection('stats').doc('app').set(
      {'totalOpens': FieldValue.increment(1)}, SetOptions(merge: true));
}
