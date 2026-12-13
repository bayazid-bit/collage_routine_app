import 'dart:async';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'analytics.dart';
import 'chat.dart';
import 'features.dart';
import 'links.dart';
import 'notes_page.dart';
import 'suggestions_page.dart';
import 'profiles.dart';

void _fire(Future f) => f.then((_) {}, onError: (_) {});

String timeAgoBn(dynamic t) {
  if (t is! Timestamp) return 'এইমাত্র';
  final d = DateTime.now().difference(t.toDate());
  if (d.inMinutes < 1) return 'এইমাত্র';
  if (d.inMinutes < 60) return '${d.inMinutes} মিনিট আগে';
  if (d.inHours < 24) return '${d.inHours} ঘণ্টা আগে';
  return '${d.inDays} দিন আগে';
}

/// Notifies [toUid] (a like or a mention). Costs 2 writes (3 when push alerts are on).
/// The notification is saved under the person's own account; they see it in the bell list.
Future<void> notifyUser({
  required String toUid,
  required String id,
  required String type,
  required String text,
  Map<String, dynamic> extra = const {},
}) async {
  final me = FirebaseAuth.instance.currentUser;
  if (me == null || toUid.isEmpty || toUid == me.uid) return;
  final db = FirebaseFirestore.instance;
  final name = (await ProfileService.mine()).name;
  _fire(db.collection('users').doc(toUid).collection('notifications').doc(id).set({
    'type': type,
    'fromUid': me.uid,
    'fromName': name,
    'text': text,
    'time': FieldValue.serverTimestamp(),
    ...extra,
  }));
  _fire(db.collection('users').doc(toUid).set({'unread': FieldValue.increment(1)}, SetOptions(merge: true)));
  if (Features.push) {
    // Picked up by the optional push worker (see push_worker/README.txt)
    _fire(db.collection('push_queue').add({
      'toUid': toUid,
      'fromUid': me.uid,
      'title': _pushTitle(type),
      'body': text,
      'type': type,
      'time': FieldValue.serverTimestamp(),
      for (final e in extra.entries) e.key: '${e.value}',
    }));
  }
}

String _pushTitle(String type) {
  switch (type) {
    case 'mention':
      return 'নতুন মেনশন';
    case 'comment':
      return 'নতুন কমেন্ট';
    case 'reaction':
      return 'নতুন রিঅ্যাকশন';
    case 'message':
      return 'নতুন মেসেজ';
    default:
      return 'নতুন লাইক';
  }
}

IconData _kindIcon(String kind) {
  switch (kind) {
    case 'like':
      return Icons.favorite;
    case 'comment':
      return Icons.mode_comment;
    case 'reaction':
      return Icons.emoji_emotions;
    case 'message':
      return Icons.chat_bubble;
    default:
      return Icons.alternate_email;
  }
}

/// One push-queue entry for several people at once (used for chat messages).
/// Costs a single write, and only when push alerts are switched on in the admin panel.
void queuePush({
  required List<String> toUids,
  required String title,
  required String body,
  required String type,
  Map<String, dynamic> extra = const {},
}) {
  final me = FirebaseAuth.instance.currentUser;
  if (!Features.push || me == null || toUids.isEmpty) return;
  _fire(FirebaseFirestore.instance.collection('push_queue').add({
    'toUids': toUids.take(50).toList(),
    'fromUid': me.uid,
    'title': title,
    'body': body,
    'type': type,
    'time': FieldValue.serverTimestamp(),
    for (final e in extra.entries) e.key: '${e.value}',
  }));
}

void openNotifications() => navigatorKey.currentState
    ?.push(MaterialPageRoute(builder: (_) => const NotificationsPage()));

/// Opens the right screen after the user taps a push notification.
class PendingOpen {
  static Map<String, dynamic>? data;
  static bool homeReady = false;

  static void set(Map<String, dynamic> d) {
    data = d;
    if (homeReady) run();
  }

  static void run() {
    final d = data;
    data = null;
    if (d == null) return;
    final nav = navigatorKey.currentState;
    if (nav == null) return;
    final type = '${d['type'] ?? ''}';
    final chatId = '${d['chatId'] ?? ''}';
    if ((type == 'mention' || type == 'message' || type == 'reaction') && chatId.isNotEmpty) {
      nav.push(MaterialPageRoute(builder: (_) => ChatPage(chatId: chatId)));
    } else {
      nav.push(MaterialPageRoute(builder: (_) => const NotificationsPage()));
    }
  }
}

/// Bell icon with the unread count. While the app is open it also shows a banner for new notifications.
class NotificationBell extends StatefulWidget {
  const NotificationBell({super.key});
  @override
  State<NotificationBell> createState() => _NotificationBellState();
}

class _NotificationBellState extends State<NotificationBell> {
  StreamSubscription? _u, _n;
  int _unread = 0;
  final int _start = DateTime.now().millisecondsSinceEpoch;

  @override
  void initState() {
    super.initState();
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return;
    final ref = FirebaseFirestore.instance.collection('users').doc(uid);
    _u = ref.snapshots().listen((s) {
      final v = s.data()?['unread'];
      if (mounted) setState(() => _unread = v is num ? v.toInt() : 0);
    }, onError: (_) {});
    _n = ref
        .collection('notifications')
        .orderBy('time', descending: true)
        .limit(1)
        .snapshots()
        .listen((s) {
      for (final c in s.docChanges) {
        if (c.type != DocumentChangeType.added) continue;
        final d = c.doc.data();
        final t = d?['time'];
        if (d == null || t is! Timestamp || t.millisecondsSinceEpoch < _start - 3000) continue;
        messengerKey.currentState?.showSnackBar(SnackBar(
          content: Text('${d['text'] ?? ''}'),
          action: SnackBarAction(label: 'দেখুন', onPressed: openNotifications),
        ));
      }
    }, onError: (_) {});
  }

  @override
  void dispose() {
    _u?.cancel();
    _n?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return IconButton(
      tooltip: 'নোটিফিকেশন',
      onPressed: openNotifications,
      icon: Badge(
        isLabelVisible: _unread > 0,
        label: Text(_unread > 99 ? '99+' : '$_unread'),
        child: const Icon(Icons.notifications_none_rounded, color: Colors.white),
      ),
    );
  }
}

class NotificationsPage extends StatefulWidget {
  const NotificationsPage({super.key});
  @override
  State<NotificationsPage> createState() => _NotificationsPageState();
}

class _NotificationsPageState extends State<NotificationsPage> {
  List<Map<String, dynamic>> _items = [];
  bool _loading = true;
  int _seen = 0;

  @override
  void initState() {
    super.initState();
    Analytics.track('open_notifications');
    _load();
  }

  Future<void> _load() async {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return;
    final p = await SharedPreferences.getInstance();
    _seen = p.getInt('notif_seen') ?? 0;
    try {
      final ref = FirebaseFirestore.instance.collection('users').doc(uid);
      final s = await ref
          .collection('notifications')
          .orderBy('time', descending: true)
          .limit(30)
          .get()
          .timeout(const Duration(seconds: 12));
      _items = s.docs.map((d) => <String, dynamic>{...d.data(), '_id': d.id}).toList();
      await p.setInt('notif_seen', DateTime.now().millisecondsSinceEpoch);
      _fire(ref.set({'unread': 0}, SetOptions(merge: true)));
    } catch (_) {}
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _openSuggestion(String id) async {
    try {
      final s = await FirebaseFirestore.instance.collection('exam_suggestions').doc(id).get();
      if (!mounted) return;
      if (!s.exists) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('সাজেশনটি আর নেই।')));
        return;
      }
      final note = <String, dynamic>{...s.data()!, '_id': s.id};
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => SuggestionViewer(note: note)));
    } catch (_) {}
  }

  Future<void> _openNote(String id) async {
    try {
      final s = await FirebaseFirestore.instance.collection('class_notes').doc(id).get();
      if (!mounted) return;
      if (!s.exists) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('নোটটি আর নেই।')));
        return;
      }
      Navigator.of(context).push(MaterialPageRoute(
          builder: (_) => NoteViewer(note: <String, dynamic>{...s.data()!, '_id': s.id})));
    } catch (_) {}
  }

  int _ms(dynamic t) => t is Timestamp ? t.millisecondsSinceEpoch : DateTime.now().millisecondsSinceEpoch;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    // group likes on the same note: "A, B and 3 others liked your note"
    final rows = <Map<String, dynamic>>[];
    final byNote = <String, Map<String, dynamic>>{};
    for (final n in _items) {
      if (n['type'] == 'like' && '${n['noteId'] ?? ''}'.isNotEmpty) {
        final g = byNote['${n['noteId']}'];
        if (g == null) {
          final row = {'kind': 'like', 'first': n, 'names': <String>[], 'uids': <String>[]};
          byNote['${n['noteId']}'] = row;
          rows.add(row);
        }
        final row = byNote['${n['noteId']}']!;
        (row['names'] as List<String>).add('${n['fromName'] ?? ''}');
        (row['uids'] as List<String>).add('${n['fromUid'] ?? ''}');
      } else {
        rows.add({'kind': '${n['type'] ?? 'mention'}', 'first': n});
      }
    }
    return Scaffold(
      appBar: AppBar(title: const Text('নোটিফিকেশন')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: _load,
              child: rows.isEmpty
                  ? ListView(children: [
                      const SizedBox(height: 120),
                      Icon(Icons.notifications_none_rounded, size: 56, color: cs.outline),
                      const SizedBox(height: 10),
                      Center(child: Text('এখনো কোনো নোটিফিকেশন নেই', style: TextStyle(color: cs.outline))),
                    ])
                  : ListView.separated(
                      itemCount: rows.length,
                      separatorBuilder: (_, __) => const Divider(height: 1),
                      itemBuilder: (_, i) {
                        final r = rows[i];
                        final n = r['first'] as Map<String, dynamic>;
                        final isNew = _ms(n['time']) > _seen;
                        String title;
                        String? sub;
                        VoidCallback onTap;
                        if (r['kind'] == 'like') {
                          final names = (r['names'] as List<String>).toSet().toList();
                          title = names.length == 1
                              ? '${names[0]} আপনার নোটে লাইক দিয়েছেন'
                              : names.length == 2
                                  ? '${names[0]} ও ${names[1]} আপনার নোটে লাইক দিয়েছেন'
                                  : '${names[0]}, ${names[1]} এবং আরও ${names.length - 2} জন আপনার নোটে লাইক দিয়েছেন';
                          sub = '${n['noteTitle'] ?? ''}'.trim().isEmpty ? null : '${n['noteTitle']}';
                          onTap = () => _openNote('${n['noteId']}');
                        } else {
                          title = '${n['text'] ?? ''}';
                          sub = null;
                          onTap = () {
                            final sid = '${n['sugId'] ?? ''}';
                            if (sid.isNotEmpty) {
                              _openSuggestion(sid);
                              return;
                            }
                            final nid = '${n['noteId'] ?? ''}';
                            if (nid.isNotEmpty) {
                              _openNote(nid);
                              return;
                            }
                            final c = '${n['chatId'] ?? ''}';
                            if (c.isNotEmpty) {
                              Navigator.of(context).push(MaterialPageRoute(builder: (_) => ChatPage(chatId: c)));
                            }
                          };
                        }
                        return ListTile(
                          tileColor: isNew ? cs.primaryContainer.withValues(alpha: .35) : null,
                          leading: UserAvatar(uid: '${n['fromUid'] ?? ''}', size: 42),
                          title: Text(title, style: TextStyle(fontWeight: isNew ? FontWeight.bold : FontWeight.normal)),
                          subtitle: Text([if (sub != null) sub, timeAgoBn(n['time'])].join(' • ')),
                          trailing: Icon(_kindIcon('${r['kind']}'),
                              color: r['kind'] == 'like' ? Colors.redAccent : cs.primary, size: 20),
                          onTap: onTap,
                        );
                      },
                    ),
            ),
    );
  }
}
