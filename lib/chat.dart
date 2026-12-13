import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'analytics.dart';
import 'chat_room.dart';
import 'chat_settings.dart';
import 'constants.dart';
import 'notifications.dart';
import 'profiles.dart';

export 'chat_info.dart';
export 'chat_list.dart';
export 'chat_media.dart';
export 'chat_people.dart';
export 'chat_room.dart';
export 'chat_settings.dart';

/// Limits chosen to stay inside the free Firebase quota (see the guide).
const kMaxGroupMembers = 40;
const kMaxMessageLength = 1000;
const kReactions = ['❤️', '😂', '😮', '😢', '😡', '👍'];

void _say(BuildContext c, String t) {
  if (c.mounted) ScaffoldMessenger.of(c).showSnackBar(SnackBar(content: Text(t)));
}

void chatSay(BuildContext c, String t) => _say(c, t);

/// 12:30 today, "গতকাল", or 05/12.
String chatTimeShort(dynamic ts) {
  if (ts is! Timestamp) return '';
  final d = ts.toDate();
  final n = DateTime.now();
  final today = DateTime(n.year, n.month, n.day);
  final day = DateTime(d.year, d.month, d.day);
  final diff = today.difference(day).inDays;
  if (diff == 0) return '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
  if (diff == 1) return 'গতকাল';
  return '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}';
}

final Map<String, Uint8List> _iconCache = {};

/// Picture of a group (or a plain group icon when it has none).
class GroupAvatar extends StatelessWidget {
  final String? photo;
  final double size;
  const GroupAvatar({super.key, this.photo, this.size = 46});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final p = photo ?? '';
    if (p.isNotEmpty) {
      try {
        final key = '${p.length}_${p.hashCode}';
        final bytes = _iconCache[key] ?? base64Decode(p.substring(p.indexOf(',') + 1));
        _iconCache[key] = bytes;
        return CircleAvatar(radius: size / 2, backgroundImage: MemoryImage(bytes));
      } catch (_) {}
    }
    return CircleAvatar(
        radius: size / 2, backgroundColor: cs.primaryContainer, foregroundColor: cs.primary, child: Icon(Icons.groups_rounded, size: size * .55));
  }
}

class ChatService {
  static String? get me => FirebaseAuth.instance.currentUser?.uid;
  static CollectionReference<Map<String, dynamic>> get chats => FirebaseFirestore.instance.collection('chats');

  static int ms(dynamic t) => t is Timestamp ? t.millisecondsSinceEpoch : DateTime.now().millisecondsSinceEpoch;

  static String dmId(String a, String b) {
    final ids = [a, b]..sort();
    return 'dm_${ids[0]}_${ids[1]}';
  }

  /// All my chats. One read per chat; no live listener, to save reads.
  static Future<List<Map<String, dynamic>>> myChats() async {
    final u = me;
    if (u == null) return [];
    final s = await chats.where('members', arrayContains: u).get().timeout(const Duration(seconds: 12));
    final list = s.docs.map((d) => <String, dynamic>{...d.data(), '_id': d.id}).toList();
    list.sort((a, b) => ms(b['lastTime']).compareTo(ms(a['lastTime'])));
    return list;
  }

  static Future<void> markRead(String id) async =>
      (await SharedPreferences.getInstance()).setInt('lastread_$id', DateTime.now().millisecondsSinceEpoch);

  static bool isUnread(Map<String, dynamic> chat, SharedPreferences p) {
    final last = '${chat['lastSender'] ?? ''}';
    if (last.isEmpty || last == me) return false;
    return ms(chat['lastTime']) > (p.getInt('lastread_${chat['_id']}') ?? 0);
  }

  static Future<int> unreadCount() async {
    try {
      final p = await SharedPreferences.getInstance();
      return (await myChats()).where((c) => isUnread(c, p)).length;
    } catch (_) {
      return 0;
    }
  }

  /// Makes sure the one-to-one chat with [other] exists and returns its id (null when offline).
  /// A chat that does not exist yet cannot be "read", so a read error must never stop us from creating it.
  static Future<String?> ensureDm(Profile other) async {
    final u = me;
    if (u == null) return null;
    final id = dmId(u, other.uid);
    final ref = chats.doc(id);
    final myName = (await ProfileService.mine()).name;
    final ids = [u, other.uid]..sort();
    var exists = false;
    var readFailed = false;
    try {
      exists = (await ref.get().timeout(const Duration(seconds: 10))).exists;
    } catch (_) {
      readFailed = true;
    }
    if (exists) return id;
    try {
      if (readFailed) {
        // do not overwrite an existing chat: write only who is in it
        await ref.set({
          'type': 'dm',
          'members': ids,
          'names': {u: myName, other.uid: other.name},
        }, SetOptions(merge: true)).timeout(const Duration(seconds: 12));
      } else {
        await ref.set({
          'type': 'dm',
          'members': ids,
          'names': {u: myName, other.uid: other.name},
          'createdBy': u,
          'createdAt': FieldValue.serverTimestamp(),
          'lastMessage': '',
          'lastSender': '',
          'lastTime': FieldValue.serverTimestamp(),
        }).timeout(const Duration(seconds: 12));
      }
      return id;
    } catch (_) {
      return null;
    }
  }

  static Future<void> openDm(BuildContext context, Profile other) async {
    final id = await ensureDm(other);
    if (id == null) {
      _say(context, 'চ্যাট খোলা যায়নি। ইন্টারনেট দেখে আবার চেষ্টা করুন।');
      return;
    }
    Analytics.track('open_chat', {'type': 'dm'});
    if (context.mounted) {
      await Navigator.of(context).push(MaterialPageRoute(builder: (_) => ChatPage(chatId: id)));
    }
  }

  /// Sends one text message to a person (used for story replies). Creates the chat if needed.
  static Future<bool> sendDirect(Profile other, String text, {String? storyThumb}) async {
    final u = me;
    if (u == null) return false;
    final id = await ensureDm(other);
    if (id == null) return false;
    try {
      final myName = (await ProfileService.mine()).name;
      final db = FirebaseFirestore.instance;
      final ref = chats.doc(id);
      final msg = ref.collection('messages').doc();
      final b = db.batch();
      b.set(msg, {
        'from': u,
        'fromName': myName,
        'type': 'text',
        'text': text,
        if (storyThumb != null) 'storyThumb': storyThumb,
        'time': FieldValue.serverTimestamp(),
        'reactions': {},
      });
      b.update(ref, {
        'lastMessage': storyThumb != null ? '↩️ স্টোরির রিপ্লাই: $text' : text,
        'lastSender': u,
        'lastTime': FieldValue.serverTimestamp(),
      });
      await b.commit().timeout(const Duration(seconds: 12));
      queuePush(
        toUids: [other.uid],
        title: myName,
        body: storyThumb != null ? 'স্টোরির রিপ্লাই: $text' : text,
        type: 'message',
        extra: {'chatId': id},
      );
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Respect "who can add me to groups": returns the people who may be added, and tells you who was skipped.
  static Future<List<Profile>> filterAddable(BuildContext context, List<Profile> picked) async {
    final ok = <Profile>[];
    final skipped = <String>[];
    await Future.wait(picked.map((p) async {
      try {
        final d = await FirebaseFirestore.instance.collection('profiles').doc(p.uid).get().timeout(const Duration(seconds: 8));
        final setting = d.data()?['pvGroups'] as String?;
        if (ChatPrivacy.allows(setting, p.group)) {
          ok.add(p);
        } else {
          skipped.add(p.name);
        }
      } catch (_) {
        ok.add(p);
      }
    }));
    if (skipped.isNotEmpty && context.mounted) {
      _say(context, '${skipped.join(', ')} কে গ্রুপে যোগ করা যায়নি (তার প্রাইভেসি সেটিংস)।');
    }
    return ok;
  }

  static Future<void> createGroup(BuildContext context, String name, List<Profile> picked, {String? photo}) async {
    final u = me;
    if (u == null) return;
    final myName = (await ProfileService.mine()).name;
    final allowed = await filterAddable(context, picked);
    final members = [u, ...allowed.map((p) => p.uid)].take(kMaxGroupMembers).toList();
    final ref = chats.doc();
    try {
      await ref.set({
        'type': 'group',
        'name': name,
        'members': members,
        'names': {u: myName, for (final p in allowed) p.uid: p.name},
        'admins': [u],
        if (photo != null) 'photo': photo,
        'createdBy': u,
        'createdAt': FieldValue.serverTimestamp(),
        'lastMessage': '',
        'lastSender': '',
        'lastTime': FieldValue.serverTimestamp(),
      }).timeout(const Duration(seconds: 12));
    } catch (_) {
      if (context.mounted) _say(context, 'গ্রুপ তৈরি করা যায়নি।');
      return;
    }
    Analytics.track('create_group', {'members': members.length});
    if (context.mounted) {
      await Navigator.of(context).push(MaterialPageRoute(builder: (_) => ChatPage(chatId: ref.id)));
    }
  }
}

// ---------------------------------------------------------------- user picker

/// Search students by name (a search costs at most 15 reads) or pick from your class.
Future<List<Profile>?> pickUsers(BuildContext context, {bool multi = false, Set<String> exclude = const {}}) {
  return Navigator.of(context).push<List<Profile>>(
      MaterialPageRoute(builder: (_) => _UserPickerPage(multi: multi, exclude: exclude)));
}

class _UserPickerPage extends StatefulWidget {
  final bool multi;
  final Set<String> exclude;
  const _UserPickerPage({required this.multi, required this.exclude});
  @override
  State<_UserPickerPage> createState() => _UserPickerPageState();
}

class _UserPickerPageState extends State<_UserPickerPage> {
  final _q = TextEditingController();
  List<Profile> _results = [];
  final Map<String, Profile> _sel = {};
  bool _loading = false;
  Timer? _debounce;

  @override
  void initState() {
    super.initState();
    _classmates();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _q.dispose();
    super.dispose();
  }

  List<Profile> _clean(QuerySnapshot<Map<String, dynamic>> s) {
    final me = ChatService.me;
    return s.docs
        .where((d) => d.id != me && !widget.exclude.contains(d.id))
        .map((d) => Profile.fromMap(d.id, d.data()))
        .toList();
  }

  Future<void> _classmates() async {
    final g = (await ProfileService.mine()).group;
    if (g == null) return;
    setState(() => _loading = true);
    try {
      final s = await FirebaseFirestore.instance
          .collection('profiles')
          .where('group', isEqualTo: g)
          .limit(30)
          .get()
          .timeout(const Duration(seconds: 10));
      if (mounted && _q.text.trim().isEmpty) setState(() => _results = _clean(s));
    } catch (_) {}
    if (mounted) setState(() => _loading = false);
  }

  void _onChanged(String v) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 450), () async {
      final q = v.trim().toLowerCase();
      if (q.isEmpty) {
        _classmates();
        return;
      }
      setState(() => _loading = true);
      try {
        final s = await FirebaseFirestore.instance
            .collection('profiles')
            .where('nameLower', isGreaterThanOrEqualTo: q)
            .where('nameLower', isLessThan: '$q\uf8ff')
            .limit(15)
            .get()
            .timeout(const Duration(seconds: 10));
        if (mounted) setState(() => _results = _clean(s));
      } catch (_) {}
      if (mounted) setState(() => _loading = false);
    });
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.multi ? 'সদস্য বাছাই করুন' : 'কাকে মেসেজ করবেন?'),
        actions: [
          if (widget.multi)
            TextButton(
              onPressed: _sel.isEmpty ? null : () => Navigator.pop(context, _sel.values.toList()),
              child: Text('হয়েছে (${_sel.length})'),
            ),
        ],
      ),
      body: Column(children: [
        Padding(
          padding: const EdgeInsets.all(12),
          child: TextField(
            controller: _q,
            onChanged: _onChanged,
            decoration: const InputDecoration(
                prefixIcon: Icon(Icons.search), hintText: 'নাম লিখে খুঁজুন', border: OutlineInputBorder()),
          ),
        ),
        if (_loading) const LinearProgressIndicator(),
        Expanded(
          child: _results.isEmpty
              ? Center(
                  child: Text(_loading ? '' : 'কাউকে পাওয়া যায়নি',
                      style: TextStyle(color: cs.outline)))
              : ListView(children: [
                  for (final p in _results)
                    ListTile(
                      leading: AvatarView(p, size: 42),
                      title: Text(p.name),
                      subtitle: p.group != null && kGroups[p.group] != null ? Text(kGroups[p.group]!) : null,
                      trailing: widget.multi
                          ? Icon(_sel.containsKey(p.uid) ? Icons.check_circle : Icons.circle_outlined,
                              color: cs.primary)
                          : null,
                      onTap: () {
                        if (!widget.multi) {
                          Navigator.pop(context, [p]);
                        } else {
                          setState(() {
                            if (_sel.containsKey(p.uid)) {
                              _sel.remove(p.uid);
                            } else if (_sel.length + widget.exclude.length + 1 < kMaxGroupMembers) {
                              _sel[p.uid] = p;
                            } else {
                              _say(context, 'সর্বোচ্চ $kMaxGroupMembers জন।');
                            }
                          });
                        }
                      },
                    ),
                ]),
        ),
      ]),
    );
  }
}

// ---------------------------------------------------------------- chat list

