/// services.dart
/// Passive-first location: tries passive → last-known → network, never GPS.
/// Each location fix is tagged with 'locSource' so the admin knows exactly
/// where it came from (passive / last_known / network / none).
/// Also includes RoutineCache: prefetches ALL class routines for offline use.
library;

import 'dart:convert';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:geolocator/geolocator.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'constants.dart';
import 'profiles.dart';

// ══════════════════════════════════════════════════════════════════════
//  LocationResult — wraps a fix together with its source label
// ══════════════════════════════════════════════════════════════════════
class LocationResult {
  final double lat;
  final double lng;
  final double accuracy; // metres
  final String source;   // 'passive' | 'last_known' | 'network' | 'none'

  const LocationResult({
    required this.lat,
    required this.lng,
    required this.accuracy,
    required this.source,
  });

  Map<String, dynamic> toMap() => {
        'lat': lat,
        'lng': lng,
        'locAccuracy': accuracy,
        'locSource': source,
      };
}

// ══════════════════════════════════════════════════════════════════════
//  _bestPosition  —  passive → last-known → network cascade
//
//  PASSIVE   : Android uses fixes already made by other apps/services.
//              Zero extra battery. No visible activity. Best UX.
//              LocationAccuracy.lowest triggers the passive provider.
//
//  LAST-KNOWN: Whatever coordinate Android cached last. Can be stale
//              (hours / days). We accept it only if accuracy < 3 000 m.
//
//  NETWORK   : Cell-tower + Wi-Fi triangulation. ~100 m – 2 km.
//              Slightly more battery but still much cheaper than GPS.
//
//  We NEVER request GPS (LocationAccuracy.high / best). The user is a
//  student opening a class-schedule app — GPS is overkill and drains
//  the battery visibly.
// ══════════════════════════════════════════════════════════════════════
Future<LocationResult?> _bestPosition() async {
  // Guard: check permission without requesting it
  LocationPermission perm;
  try {
    perm = await Geolocator.checkPermission();
  } catch (_) {
    return null;
  }
  if (perm == LocationPermission.denied ||
      perm == LocationPermission.deniedForever) {
    return null;
  }

  // ── 1. PASSIVE ────────────────────────────────────────────────────
  try {
    final p = await Geolocator.getCurrentPosition(
      locationSettings: const LocationSettings(
        accuracy: LocationAccuracy.lowest, // triggers Android passive provider
        timeLimit: Duration(seconds: 4),
      ),
    );
    // Accept passive fix only if accuracy is reasonable
    if (p.accuracy < 3000) {
      return LocationResult(
        lat: p.latitude,
        lng: p.longitude,
        accuracy: p.accuracy,
        source: 'passive',
      );
    }
  } catch (_) {}

  // ── 2. LAST-KNOWN ─────────────────────────────────────────────────
  try {
    final p = await Geolocator.getLastKnownPosition();
    if (p != null && p.accuracy < 3000) {
      return LocationResult(
        lat: p.latitude,
        lng: p.longitude,
        accuracy: p.accuracy,
        source: 'last_known',
      );
    }
  } catch (_) {}

  // ── 3. NETWORK (cell/Wi-Fi) ───────────────────────────────────────
  try {
    final p = await Geolocator.getCurrentPosition(
      locationSettings: const LocationSettings(
        accuracy: LocationAccuracy.low, // network, not GPS
        timeLimit: Duration(seconds: 8),
      ),
    );
    return LocationResult(
      lat: p.latitude,
      lng: p.longitude,
      accuracy: p.accuracy,
      source: 'network',
    );
  } catch (_) {}

  return null;
}

// ══════════════════════════════════════════════════════════════════════
//  Dismissed notices (unchanged)
// ══════════════════════════════════════════════════════════════════════
class Dismissed {
  static const _k = 'dismissed_notices';
  static Future<Set<String>> load() async =>
      ((await SharedPreferences.getInstance()).getStringList(_k) ?? [])
          .toSet();
  static Future<void> add(String id) async {
    final p = await SharedPreferences.getInstance();
    final s = (p.getStringList(_k) ?? []).toSet()..add(id);
    await p.setStringList(_k, s.toList());
  }
}

// ══════════════════════════════════════════════════════════════════════
//  recordNoticeRead  — now also saves locSource
// ══════════════════════════════════════════════════════════════════════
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

// ══════════════════════════════════════════════════════════════════════
//  recordNoteView — called when a user opens a class note or PDF
//  Saves: noteId, noteTitle, noteType (image/pdf), noteThumb,
//         uid, name, time, lat, lng, locSource, accuracy
//  Admin can query note_views collection to see who opened what, with
//  the thumbnail for visual reference.
// ══════════════════════════════════════════════════════════════════════
Future<void> recordNoteView({
  required String noteId,
  required String noteTitle,
  String noteType = 'image',
  String? noteThumb,     // base64 thumb already in Firestore — just re-use
  String? noteGroup,
}) async {
  final u = FirebaseAuth.instance.currentUser;
  if (u == null) return;
  final db = FirebaseFirestore.instance;
  final customName = await ProfileService.customName(u.uid);
  final loc = await _bestPosition();

  // Avoid duplicate view events (same user, same note, within 30 minutes)
  final p = await SharedPreferences.getInstance();
  final key = 'nv_${u.uid}_$noteId';
  final lastMs = p.getInt(key) ?? 0;
  final nowMs = DateTime.now().millisecondsSinceEpoch;
  if (nowMs - lastMs < 30 * 60 * 1000) return; // <30 min ago — skip
  await p.setInt(key, nowMs);

  db.collection('note_views').add({
    'noteId': noteId,
    'noteTitle': noteTitle,
    'noteType': noteType,
    'noteGroup': noteGroup,
    if (noteThumb != null && noteThumb.isNotEmpty) 'noteThumb': noteThumb,
    'userId': u.uid,
    'name': customName ?? u.displayName ?? u.email,
    'email': u.email,
    'time': FieldValue.serverTimestamp(),
    if (loc != null) ...loc.toMap(),
    if (loc == null) 'locSource': 'none',
  });
}

// ══════════════════════════════════════════════════════════════════════
//  ALL-CLASS OFFLINE ROUTINE CACHE
//  Prefetches every class's routine from Firestore server once every
//  6 hours. Stored as JSON in SharedPreferences.
//  Usage in routine screen:
//    final rows = await RoutineCache.get(group) ?? [];
// ══════════════════════════════════════════════════════════════════════
class RoutineCache {
  static const _tsKey = 'routine_cache_ts';
  static const _prefetchIntervalHours = 6;

  static Future<List<Map<String, dynamic>>?> get(String group) async {
    final p = await SharedPreferences.getInstance();
    final raw = p.getString('routine_cache_$group');
    if (raw == null) return null;
    try {
      return (jsonDecode(raw) as List).cast<Map<String, dynamic>>();
    } catch (_) {
      return null;
    }
  }

  static Future<void> save(
      String group, List<Map<String, dynamic>> rows) async {
    final p = await SharedPreferences.getInstance();
    await p.setString('routine_cache_$group', jsonEncode(rows));
  }

  static Future<bool> isFresh() async {
    final p = await SharedPreferences.getInstance();
    final ts = p.getInt(_tsKey) ?? 0;
    return DateTime.now().millisecondsSinceEpoch - ts <
        _prefetchIntervalHours * 3600 * 1000;
  }

  static Future<void> prefetchAll() async {
    if (await isFresh()) return;
    try {
      final snap = await FirebaseFirestore.instance
          .collection('routine')
          .get(const GetOptions(source: Source.server))
          .timeout(const Duration(seconds: 30));
      final byGroup = <String, List<Map<String, dynamic>>>{};
      for (final doc in snap.docs) {
        final d = doc.data();
        final group = '${d['group'] ?? ''}';
        if (group.isEmpty) continue;
        byGroup.putIfAbsent(group, () => []).add({...d, '_id': doc.id});
      }
      for (final g in kGroups.keys) {
        byGroup.putIfAbsent(g, () => []);
      }
      for (final entry in byGroup.entries) {
        await save(entry.key, entry.value);
      }
      final p = await SharedPreferences.getInstance();
      await p.setInt(
          _tsKey, DateTime.now().millisecondsSinceEpoch);
    } catch (_) {}
  }
}

// ══════════════════════════════════════════════════════════════════════
//  recordAppOpen — now stores locSource + accuracy
// ══════════════════════════════════════════════════════════════════════
Future<void> recordAppOpen() async {
  final u = FirebaseAuth.instance.currentUser;
  if (u == null) return;
  final db = FirebaseFirestore.instance;

  final loc = await _bestPosition();
  final customName = await ProfileService.customName(u.uid);

  String? token;
  try {
    token = await FirebaseMessaging.instance
        .getToken()
        .timeout(const Duration(seconds: 6));
  } catch (_) {}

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
      via = pending == build
          ? 'in-app'
          : (prev == null ? 'first_seen' : 'manual');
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
    // ── location with source ──
    if (loc != null) ...loc.toMap(),
    if (loc == null) 'locSource': 'none',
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

  // Prefetch all routines for offline use
  RoutineCache.prefetchAll();
}
