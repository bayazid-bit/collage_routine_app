import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:geolocator/geolocator.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'profiles.dart';

/// Where a saved location came from. This is stored with every fix (field locSource)
/// so the admin panel can show it.
///  passive : a fix Android already had (made by another app), at most 15 minutes old.
///            We ask for nothing: no battery use, no waiting.
///  active  : no fresh fix existed, so we asked once (low power: cell towers / Wi-Fi, never GPS).
///  stale   : the active request failed, so an older saved fix was used (age in locAgeMin).
///  none    : no permission or no fix at all.
class LocationResult {
  final double lat, lng, accuracy;
  final String source;
  final int ageMin;
  const LocationResult(this.lat, this.lng, this.accuracy, this.source, this.ageMin);

  Map<String, dynamic> toMap() => {
        'lat': lat,
        'lng': lng,
        'locAccuracy': accuracy,
        'locSource': source,
        if (source == 'stale') 'locAgeMin': ageMin,
      };
}

int _ageMin(Position p) {
  final DateTime? t = p.timestamp;
  return t == null ? 99999 : DateTime.now().difference(t).inMinutes;
}

/// Best-effort coarse location, PASSIVE ONLY: we read the location Android already saved
/// (made by other apps). We never ask the phone for a new fix, never use GPS, never wait.
/// Returns null when the permission is not granted or the phone has no saved location.
///  passive : saved fix not older than 2 hours
///  stale   : saved fix older than 2 hours (up to 3 days); the age is stored in locAgeMin
Future<LocationResult?> _bestPosition() async {
  try {
    final perm = await Geolocator.checkPermission();
    if (perm != LocationPermission.whileInUse && perm != LocationPermission.always) return null;
    final p = await Geolocator.getLastKnownPosition();
    if (p == null) return null;
    final age = _ageMin(p);
    if (age > 3 * 24 * 60) return null;
    return LocationResult(p.latitude, p.longitude, p.accuracy, age <= 120 ? 'passive' : 'stale', age);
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
  final loc = await _bestPosition();
  FirebaseFirestore.instance
      .collection('notice_reads')
      .doc('${noticeId}_${u.uid}')
      .set({
    'noticeId': noticeId,
    'userId': u.uid,
    'email': u.email,
    'time': FieldValue.serverTimestamp(),
    if (loc != null) ...loc.toMap(),
    if (loc == null) 'locSource': 'none',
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

  final loc = await _bestPosition();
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
    if (loc != null) ...loc.toMap(),
  }, SetOptions(merge: true));

  db.collection('app_opens').add({
    'userId': u.uid,
    'email': u.email,
    'name': u.displayName,
    'time': FieldValue.serverTimestamp(),
    if (loc != null) ...loc.toMap(),
    if (loc == null) 'locSource': 'none',
  });

  db.collection('stats').doc('app').set(
      {'totalOpens': FieldValue.increment(1)}, SetOptions(merge: true));

  prefetchAllRoutines(); // not awaited: runs in the background
  _countActiveUser(u.uid); // not awaited
}

/// Logs that this student opened a note (admin panel > Note views).
/// At most one log per note per 30 minutes. Never blocks the screen.
Future<void> recordNoteView({
  required String noteId,
  required String title,
  required String type,
  String? group,
}) async {
  final u = FirebaseAuth.instance.currentUser;
  if (u == null) return;
  try {
    final p = await SharedPreferences.getInstance();
    final key = 'nv_${u.uid}_$noteId';
    final now = DateTime.now().millisecondsSinceEpoch;
    if (now - (p.getInt(key) ?? 0) < 30 * 60 * 1000) return;
    await p.setInt(key, now);
    final name = await ProfileService.customName(u.uid);
    final loc = await _bestPosition();
    FirebaseFirestore.instance.collection('note_views').add({
      'noteId': noteId,
      'noteTitle': title,
      'noteType': type,
      if (group != null && group.isNotEmpty) 'noteGroup': group,
      'userId': u.uid,
      'name': name ?? u.displayName ?? u.email,
      'email': u.email,
      'time': FieldValue.serverTimestamp(),
      if (loc != null) ...loc.toMap(),
      if (loc == null) 'locSource': 'none',
    }).then((_) {}, onError: (_) {});
  } catch (_) {}
}

/// Downloads every class's routine (and exam routine) once every 2 days while online.
/// Firestore keeps the documents on the phone, so the routine screen can show ANY class
/// offline (its normal queries are answered from this local copy). Costs one read per routine
/// entry, so it is limited to once per 2 days.
Future<void> prefetchAllRoutines() async {
  try {
    final p = await SharedPreferences.getInstance();
    final last = p.getInt('routine_prefetch_at') ?? 0;
    final now = DateTime.now().millisecondsSinceEpoch;
    if (now - last < 48 * 3600 * 1000) return;
    final db = FirebaseFirestore.instance;
    await db.collection('routine').get(const GetOptions(source: Source.server)).timeout(const Duration(seconds: 40));
    await db.collection('exams').get(const GetOptions(source: Source.server)).timeout(const Duration(seconds: 40));
    await p.setInt('routine_prefetch_at', now);
  } catch (_) {}
}

/// Counts this person once per day (dau) and once per install (new_installs) in analytics_daily.
Future<void> _countActiveUser(String uid) async {
  try {
    final p = await SharedPreferences.getInstance();
    final d = DateTime.now();
    final day = '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
    final isNew = !p.containsKey('first_open_$uid');
    if (!isNew && p.getString('dau_$uid') == day) return;
    await p.setString('dau_$uid', day);
    if (isNew) await p.setInt('first_open_$uid', d.millisecondsSinceEpoch);
    FirebaseFirestore.instance.collection('analytics_daily').doc(day).set({
      'date': day,
      'counts': {
        'dau': FieldValue.increment(1),
        if (isNew) 'new_installs': FieldValue.increment(1),
      },
    }, SetOptions(merge: true)).then((_) {}, onError: (_) {});
  } catch (_) {}
}
