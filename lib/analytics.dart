import 'dart:async';
import 'dart:math' as math;
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'constants.dart';

/// Logs what users tap inside the app, in small batches so it uses very few Firestore writes.
///
///  - Events are kept in memory and sent together: every 10 minutes, after 40 events,
///    when the app goes to the background, and on sign out.
///  - Each send makes 2 writes:
///      analytics_daily/{yyyy-MM-dd}  -> counters used by the admin charts
///      event_logs/{uid}_{reverse time} -> the raw list of events (admin can delete old ones)
///  - Analytics never throws: if anything fails the app keeps working.
class Analytics {
  static final List<Map<String, dynamic>> _buf = [];
  static Timer? _timer;
  static bool _started = false;

  /// Call once at start-up.
  static void init() {
    if (_started) return;
    _started = true;
    WidgetsBinding.instance.addObserver(_Flusher());
  }

  static String _san(String s) => s.replaceAll(RegExp(r'[^A-Za-z0-9_]'), '_');

  /// Example: Analytics.track('change_day', {'day': 'Sunday'});
  static void track(String event, [Map<String, dynamic>? data]) {
    try {
      _buf.add({
        'e': _san(event),
        't': DateTime.now().millisecondsSinceEpoch,
        if (data != null && data.isNotEmpty) 'd': data,
      });
      if (_buf.length > 300) _buf.removeRange(0, 100); // never grow without limit
      _timer ??= Timer(const Duration(minutes: 10), flush);
      if (_buf.length >= 40) flush();
    } catch (_) {}
  }

  /// Sends everything collected so far. Events stay in memory until a user is signed in.
  static Future<void> flush() async {
    try {
      _timer?.cancel();
      _timer = null;
      final u = FirebaseAuth.instance.currentUser;
      if (u == null || _buf.isEmpty) return;
      final events = List<Map<String, dynamic>>.from(_buf);
      _buf.clear();

      // The database rules allow at most 60 events per document, so send in chunks of 50.
      for (var i = 0; i < events.length; i += 50) {
        _send(u, events.sublist(i, math.min(i + 50, events.length)), i);
      }
    } catch (_) {}
  }
}

void _send(User u, List<Map<String, dynamic>> events, int offset) {
  final counts = <String, int>{};
  void add(String k) => counts[k] = (counts[k] ?? 0) + 1;
  for (final e in events) {
    final ev = '${e['e']}';
    add('evt_$ev');
    final t = DateTime.fromMillisecondsSinceEpoch(e['t'] as int);
    add('hour_${t.hour.toString().padLeft(2, '0')}');
    final d = e['d'];
    if (d is Map) {
      if (ev == 'change_day' && d['day'] != null) add('day_${Analytics._san('${d['day']}')}');
      if (ev == 'change_group' && d['group'] != null) add('grp_${Analytics._san('${d['group']}')}');
      if (ev == 'change_theme' && d['theme'] != null) add('theme_${Analytics._san('${d['theme']}')}');
    }
  }
  final db = FirebaseFirestore.instance;
  final now = DateTime.now();
  // Not awaited: works offline and syncs later.
  db.collection('analytics_daily').doc(ymd(now)).set({
    'date': ymd(now),
    'counts': {for (final c in counts.entries) c.key: FieldValue.increment(c.value)},
  }, SetOptions(merge: true));
  final rev = (9999999999999 - now.millisecondsSinceEpoch - offset).toString().padLeft(13, '0');
  db.collection('event_logs').doc('${u.uid}_$rev').set({
    'userId': u.uid,
    'name': u.displayName,
    'email': u.email,
    'time': FieldValue.serverTimestamp(),
    'n': events.length,
    'events': events,
  });
}

class _Flusher with WidgetsBindingObserver {
  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    if (s == AppLifecycleState.paused || s == AppLifecycleState.detached) Analytics.flush();
  }
}
