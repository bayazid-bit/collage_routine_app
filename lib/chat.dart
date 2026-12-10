import 'dart:async';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'analytics.dart';
import 'stories.dart';
import 'constants.dart';
import 'notifications.dart';
import 'profiles.dart';

/// Limits chosen to stay inside the free Firebase quota (see the guide).
const kMaxGroupMembers = 30;
const kMaxMessageLength = 500;
const kReactions = ['❤️', '😂', '😮', '😢', '😡', '👍'];
const _pageSize = 40;

void _say(BuildContext c, String t) {
  if (c.mounted) ScaffoldMessenger.of(c).showSnackBar(SnackBar(content: Text(t)));
}

class ChatService {
  static String? get me => FirebaseAuth.instance.currentUser?.uid;
  static CollectionReference<Map<String, dynamic>> get chats =>
      FirebaseFirestore.instance.collection('chats');

  static int ms(dynamic t) => t is Timestamp ? t.millisecondsSinceEpoch : DateTime.now().millisecondsSinceEpoch;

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

  static Future<void> openDm(BuildContext context, Profile other) async {
    final u = me;
    if (u == null) return;
    final ids = [u, other.uid]..sort();
    final id = 'dm_${ids[0]}_${ids[1]}';
    final ref = chats.doc(id);
    try {
      final s = await ref.get().timeout(const Duration(seconds: 10));
      if (!s.exists) {
        final myName = (await ProfileService.mine()).name;
        await ref.set({
          'type': 'dm',
          'members': ids,
          'names': {u: myName, other.uid: other.name},
          'createdBy': u,
          'createdAt': FieldValue.serverTimestamp(),
          'lastMessage': '',
          'lastSender': '',
          'lastTime': FieldValue.serverTimestamp(),
        }).timeout(const Duration(seconds: 10));
      }
    } catch (_) {
      _say(context, 'চ্যাট খোলা যায়নি। ইন্টারনেট দেখুন।');
      return;
    }
    Analytics.track('open_chat', {'type': 'dm'});
    if (context.mounted) {
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => ChatPage(chatId: id)));
    }
  }

  static Future<void> createGroup(BuildContext context, String name, List<Profile> picked) async {
    final u = me;
    if (u == null) return;
    final myName = (await ProfileService.mine()).name;
    final members = [u, ...picked.map((p) => p.uid)].take(kMaxGroupMembers).toList();
    final ref = chats.doc();
    try {
      await ref.set({
        'type': 'group',
        'name': name,
        'members': members,
        'names': {u: myName, for (final p in picked) p.uid: p.name},
        'createdBy': u,
        'createdAt': FieldValue.serverTimestamp(),
        'lastMessage': '',
        'lastSender': '',
        'lastTime': FieldValue.serverTimestamp(),
      }).timeout(const Duration(seconds: 12));
    } catch (_) {
      _say(context, 'গ্রুপ তৈরি করা যায়নি।');
      return;
    }
    Analytics.track('create_group', {'members': members.length});
    if (context.mounted) {
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => ChatPage(chatId: ref.id)));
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

class ChatsPage extends StatefulWidget {
  const ChatsPage({super.key});
  @override
  State<ChatsPage> createState() => _ChatsPageState();
}

class _ChatsPageState extends State<ChatsPage> {
  List<Map<String, dynamic>> _chats = [];
  SharedPreferences? _prefs;
  bool _loading = true, _failed = false;

  @override
  void initState() {
    super.initState();
    Analytics.track('open_chats');
    _load();
  }

  Future<void> _load() async {
    try {
      _prefs = await SharedPreferences.getInstance();
      final c = await ChatService.myChats();
      if (mounted) setState(() { _chats = c; _failed = false; });
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _new() async {
    final choice = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(
              leading: const Icon(Icons.person_add_alt),
              title: const Text('নতুন মেসেজ'),
              onTap: () => Navigator.pop(ctx, 'dm')),
          ListTile(
              leading: const Icon(Icons.group_add_outlined),
              title: const Text('নতুন গ্রুপ'),
              onTap: () => Navigator.pop(ctx, 'group')),
        ]),
      ),
    );
    if (choice == null || !mounted) return;
    final picked = await pickUsers(context, multi: choice == 'group');
    if (picked == null || picked.isEmpty || !mounted) return;
    if (choice == 'dm') {
      await ChatService.openDm(context, picked.first);
    } else {
      final name = await _askName();
      if (name == null || !mounted) return;
      await ChatService.createGroup(context, name, picked);
    }
    _load();
  }

  Future<String?> _askName() {
    final c = TextEditingController();
    return showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('গ্রুপের নাম'),
        content: TextField(
            controller: c,
            autofocus: true,
            maxLength: 40,
            decoration: const InputDecoration(border: OutlineInputBorder())),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('বাতিল')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, c.text.trim().length < 2 ? null : c.text.trim()),
              child: const Text('তৈরি করুন')),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final me = ChatService.me;
    return Scaffold(
      appBar: AppBar(title: const Text('চ্যাট')),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _new,
        icon: const Icon(Icons.edit_outlined),
        label: const Text('নতুন চ্যাট'),
      ),
      body: Column(children: [
        const StoriesBar(),
        Expanded(
          child: _loading
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: _load,
              child: _chats.isEmpty
                  ? ListView(children: [
                      const SizedBox(height: 120),
                      Icon(Icons.forum_outlined, size: 56, color: cs.outline),
                      const SizedBox(height: 10),
                      Center(
                          child: Text(_failed ? 'লোড করা যায়নি। নিচে টেনে আবার চেষ্টা করুন।' : 'এখনো কোনো চ্যাট নেই',
                              style: TextStyle(color: cs.outline))),
                    ])
                  : ListView.separated(
                      padding: const EdgeInsets.only(bottom: 90),
                      itemCount: _chats.length,
                      separatorBuilder: (_, __) => const Divider(height: 1),
                      itemBuilder: (_, i) {
                        final c = _chats[i];
                        final isGroup = c['type'] == 'group';
                        final others = (c['members'] as List).map((e) => '$e').where((e) => e != me).toList();
                        final unread = _prefs != null && ChatService.isUnread(c, _prefs!);
                        final last = '${c['lastMessage'] ?? ''}';
                        return ListTile(
                          leading: isGroup
                              ? CircleAvatar(
                                  radius: 22,
                                  backgroundColor: cs.primaryContainer,
                                  foregroundColor: cs.primary,
                                  child: const Icon(Icons.groups_rounded))
                              : UserAvatar(uid: others.isEmpty ? '' : others.first, size: 44),
                          title: isGroup
                              ? Text('${c['name'] ?? 'গ্রুপ'}',
                                  style: TextStyle(fontWeight: unread ? FontWeight.bold : FontWeight.w600))
                              : _DmTitle(uid: others.isEmpty ? '' : others.first, bold: unread),
                          subtitle: Text(last.isEmpty ? 'কোনো মেসেজ নেই' : last,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontWeight: unread ? FontWeight.bold : FontWeight.normal)),
                          trailing: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: [
                              Text(timeAgoBn(c['lastTime']), style: TextStyle(fontSize: 11, color: cs.outline)),
                              if (unread) Icon(Icons.circle, size: 12, color: cs.primary),
                            ],
                          ),
                          onTap: () async {
                            await Navigator.of(context)
                                .push(MaterialPageRoute(builder: (_) => ChatPage(chatId: '${c['_id']}')));
                            _load();
                          },
                        );
                      },
                    ),
            ),
        ),
      ]),
    );
  }
}

class _DmTitle extends StatelessWidget {
  final String uid;
  final bool bold;
  const _DmTitle({required this.uid, required this.bold});
  @override
  Widget build(BuildContext context) => FutureBuilder<Profile>(
        future: ProfileService.get(uid),
        builder: (_, s) => Text(s.data?.name ?? '...',
            style: TextStyle(fontWeight: bold ? FontWeight.bold : FontWeight.w600)),
      );
}

// ---------------------------------------------------------------- one chat

class ChatPage extends StatefulWidget {
  final String chatId;
  const ChatPage({super.key, required this.chatId});
  @override
  State<ChatPage> createState() => _ChatPageState();
}

class _ChatPageState extends State<ChatPage> {
  Map<String, dynamic>? _chat;
  final Map<String, Profile> _members = {};
  final _ctl = TextEditingController();
  final Map<String, String> _picked = {}; // mention name -> uid
  List<Profile> _suggest = [];
  StreamSubscription? _sub;
  List<QueryDocumentSnapshot<Map<String, dynamic>>> _docs = [];
  int _limit = _pageSize;
  int _lastSend = 0;
  Map<String, dynamic>? _replyTo;
  String? _replyId;

  String get _me => ChatService.me ?? '';
  DocumentReference<Map<String, dynamic>> get _ref => ChatService.chats.doc(widget.chatId);

  @override
  void initState() {
    super.initState();
    _loadChat();
    _listen();
  }

  @override
  void dispose() {
    _sub?.cancel();
    _ctl.dispose();
    ChatService.markRead(widget.chatId);
    super.dispose();
  }

  Future<void> _loadChat() async {
    try {
      final s = await _ref.get().timeout(const Duration(seconds: 10));
      final d = s.data();
      if (d == null) return;
      if (mounted) setState(() => _chat = d);
      for (final uid in (d['members'] as List).map((e) => '$e')) {
        ProfileService.get(uid).then((p) {
          if (mounted) setState(() => _members[uid] = p);
        });
      }
    } catch (_) {}
  }

  void _listen() {
    _sub?.cancel();
    _sub = _ref
        .collection('messages')
        .orderBy('time', descending: true)
        .limit(_limit)
        .snapshots()
        .listen((s) {
      if (mounted) setState(() => _docs = s.docs);
      ChatService.markRead(widget.chatId);
    }, onError: (_) {});
  }

  bool get _isGroup => _chat?['type'] == 'group';

  String get _title {
    final c = _chat;
    if (c == null) return 'চ্যাট';
    if (_isGroup) return '${c['name'] ?? 'গ্রুপ'}';
    final other = (c['members'] as List).map((e) => '$e').firstWhere((e) => e != _me, orElse: () => '');
    return _members[other]?.name ?? '${(c['names'] as Map?)?[other] ?? 'চ্যাট'}';
  }

  // ---- @mention suggestions
  void _onChanged(String _) {
    final sel = _ctl.selection;
    final text = _ctl.text;
    final cursor = sel.isValid ? sel.baseOffset.clamp(0, text.length) : text.length;
    final m = RegExp(r'@([^\s@]*)$').firstMatch(text.substring(0, cursor));
    if (m == null) {
      if (_suggest.isNotEmpty) setState(() => _suggest = []);
      return;
    }
    final q = m.group(1)!.toLowerCase();
    setState(() => _suggest = _members.values
        .where((p) => p.uid != _me && p.name.toLowerCase().contains(q))
        .take(5)
        .toList());
  }

  void _pickMention(Profile p) {
    final text = _ctl.text;
    final sel = _ctl.selection;
    final cursor = sel.isValid ? sel.baseOffset.clamp(0, text.length) : text.length;
    final m = RegExp(r'@([^\s@]*)$').firstMatch(text.substring(0, cursor));
    if (m == null) return;
    final replacement = '@${p.name} ';
    final out = text.substring(0, m.start) + replacement + text.substring(cursor);
    _picked[p.name] = p.uid;
    _ctl.value = TextEditingValue(
        text: out, selection: TextSelection.collapsed(offset: m.start + replacement.length));
    setState(() => _suggest = []);
  }

  Future<void> _send() async {
    final text = _ctl.text.trim();
    final now = DateTime.now().millisecondsSinceEpoch;
    if (text.isEmpty || now - _lastSend < 700) return;
    if (text.length > kMaxMessageLength) {
      _say(context, 'মেসেজ সর্বোচ্চ $kMaxMessageLength অক্ষর।');
      return;
    }
    _lastSend = now;
    final mentions = _picked.entries
        .where((e) => text.contains('@${e.key}'))
        .map((e) => e.value)
        .toSet()
        .where((u) => u != _me)
        .toList();
    final myName = (await ProfileService.mine()).name;
    final rText = '${_replyTo?['text'] ?? ''}';
    final rShort = rText.length > 90 ? rText.substring(0, 90) : rText;
    final db = FirebaseFirestore.instance;
    final msg = _ref.collection('messages').doc();
    final b = db.batch();
    b.set(msg, {
      'from': _me,
      'fromName': myName,
      'text': text,
      'time': FieldValue.serverTimestamp(),
      if (mentions.isNotEmpty) 'mentions': mentions,
      if (_replyId != null) ...{
        'replyId': _replyId,
        'replyFrom': '${_replyTo?['fromName'] ?? ''}',
        'replyText': rShort,
      },
    });
    b.update(_ref, {
      'lastMessage': text.length > 80 ? text.substring(0, 80) : text,
      'lastSender': _me,
      'lastTime': FieldValue.serverTimestamp(),
    });
    // Not awaited: it appears at once, also offline, and syncs later.
    b.commit().then((_) {}, onError: (_) {});
    _ctl.clear();
    _picked.clear();
    setState(() {
      _suggest = [];
      _replyTo = null;
      _replyId = null;
    });
    Analytics.track('send_message', {'type': _isGroup ? 'group' : 'dm'});
    final preview = text.length > 80 ? '${text.substring(0, 80)}…' : text;
    queuePush(
      toUids: ((_chat?['members'] as List?) ?? const [])
          .map((e) => '$e')
          .where((u) => u != _me && !mentions.contains(u))
          .toList(),
      title: _isGroup ? _title : myName,
      body: _isGroup ? '$myName: $preview' : preview,
      type: 'message',
      extra: {'chatId': widget.chatId},
    );
    for (final uid in mentions) {
      notifyUser(
        toUid: uid,
        id: 'mention_${widget.chatId}_${msg.id}',
        type: 'mention',
        text: '$myName ${_isGroup ? '"$_title" গ্রুপে' : 'চ্যাটে'} আপনাকে মেনশন করেছেন: ${text.length > 60 ? text.substring(0, 60) : text}',
        extra: {'chatId': widget.chatId},
      );
    }
  }

  List<InlineSpan> _spans(String text, TextStyle base, Color mentionColor) {
    final names = <String>{..._members.values.map((p) => p.name)}.where((n) => n.isNotEmpty).toList()
      ..sort((a, b) => b.length.compareTo(a.length));
    if (names.isEmpty) return [TextSpan(text: text, style: base)];
    final re = RegExp('@(${names.map(RegExp.escape).join('|')})');
    final out = <InlineSpan>[];
    var i = 0;
    for (final m in re.allMatches(text)) {
      if (m.start > i) out.add(TextSpan(text: text.substring(i, m.start), style: base));
      out.add(TextSpan(
          text: m.group(0), style: base.copyWith(color: mentionColor, fontWeight: FontWeight.w800)));
      i = m.end;
    }
    if (i < text.length) out.add(TextSpan(text: text.substring(i), style: base));
    return out;
  }

  Map<String, int> _reactionCounts(Map<String, dynamic> m) {
    final out = <String, int>{};
    final r = m['reactions'];
    if (r is Map) {
      for (final v in r.values) {
        out['$v'] = (out['$v'] ?? 0) + 1;
      }
    }
    return out;
  }

  /// Tap the same emoji again to take your reaction back.
  Future<void> _react(QueryDocumentSnapshot<Map<String, dynamic>> d, String emoji) async {
    final r = d.data()['reactions'];
    final mineNow = r is Map ? r[_me] : null;
    final remove = mineNow == emoji;
    d.reference
        .update({'reactions.$_me': remove ? FieldValue.delete() : emoji}).then((_) {}, onError: (_) {});
    Analytics.track('react_message');
    final author = '${d.data()['from'] ?? ''}';
    if (!remove && author.isNotEmpty && author != _me) {
      final myName = (await ProfileService.mine()).name;
      notifyUser(
        toUid: author,
        id: 'react_${widget.chatId}_${d.id}_$_me',
        type: 'reaction',
        text: '$myName আপনার মেসেজে $emoji রিঅ্যাক্ট করেছেন',
        extra: {'chatId': widget.chatId},
      );
    }
  }

  Future<void> _messageMenu(QueryDocumentSnapshot<Map<String, dynamic>> d) async {
    final mine = d.data()['from'] == _me;
    final act = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
            child: Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
              for (final e in kReactions)
                GestureDetector(
                  onTap: () => Navigator.pop(ctx, 'r:$e'),
                  child: Padding(padding: const EdgeInsets.all(6), child: Text(e, style: const TextStyle(fontSize: 28))),
                ),
            ]),
          ),
          const Divider(height: 1),
          ListTile(leading: const Icon(Icons.reply), title: const Text('রিপ্লাই'), onTap: () => Navigator.pop(ctx, 'reply')),
          ListTile(leading: const Icon(Icons.copy), title: const Text('কপি'), onTap: () => Navigator.pop(ctx, 'copy')),
          if (mine)
            ListTile(
                leading: const Icon(Icons.delete_outline),
                title: const Text('মুছুন'),
                onTap: () => Navigator.pop(ctx, 'delete')),
        ]),
      ),
    );
    if (act == null) return;
    if (act.startsWith('r:')) {
      _react(d, act.substring(2));
    } else if (act == 'reply') {
      setState(() {
        _replyTo = d.data();
        _replyId = d.id;
      });
    } else if (act == 'copy') {
      await Clipboard.setData(ClipboardData(text: '${d.data()['text'] ?? ''}'));
      if (mounted) _say(context, 'কপি হয়েছে');
    } else if (act == 'delete') {
      d.reference.delete().then((_) {}, onError: (_) {});
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final others = (_chat?['members'] as List?)?.map((e) => '$e').where((e) => e != _me).toList() ?? [];
    return Scaffold(
      appBar: AppBar(
        titleSpacing: 0,
        title: GestureDetector(
          onTap: _chat == null
              ? null
              : () async {
                  await Navigator.of(context).push(MaterialPageRoute(
                      builder: (_) => ChatInfoPage(chatId: widget.chatId, chat: _chat!)));
                  _loadChat();
                },
          child: Row(children: [
            if (_isGroup)
              CircleAvatar(
                  radius: 18,
                  backgroundColor: cs.primaryContainer,
                  foregroundColor: cs.primary,
                  child: const Icon(Icons.groups_rounded, size: 20))
            else if (others.isNotEmpty)
              UserAvatar(uid: others.first, size: 36),
            const SizedBox(width: 10),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(_title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 17)),
                if (_isGroup)
                  Text('${(_chat?['members'] as List?)?.length ?? 0} জন সদস্য',
                      style: const TextStyle(fontSize: 11, fontWeight: FontWeight.normal)),
              ]),
            ),
          ]),
        ),
      ),
      body: Column(children: [
        Expanded(
          child: _docs.isEmpty
              ? Center(child: Text('মেসেজ লিখে শুরু করুন', style: TextStyle(color: cs.outline)))
              : ListView.builder(
                  reverse: true,
                  padding: const EdgeInsets.all(10),
                  itemCount: _docs.length + (_docs.length >= _limit ? 1 : 0),
                  itemBuilder: (_, i) {
                    if (i == _docs.length) {
                      return TextButton(
                        onPressed: () {
                          setState(() => _limit += _pageSize);
                          _listen();
                        },
                        child: const Text('পুরনো মেসেজ দেখুন'),
                      );
                    }
                    final d = _docs[i];
                    final m = d.data();
                    final mine = m['from'] == _me;
                    final t = m['time'] is Timestamp ? (m['time'] as Timestamp).toDate() : DateTime.now();
                    final hh = t.hour.toString().padLeft(2, '0'), mm = t.minute.toString().padLeft(2, '0');
                    final iAmMentioned = (m['mentions'] as List?)?.contains(_me) ?? false;
                    final textColor = mine ? cs.onPrimaryContainer : cs.onSurface;
                    return Align(
                      alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
                      child: GestureDetector(
                        onLongPress: () => _messageMenu(d),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            if (!mine && _isGroup)
                              Padding(
                                padding: const EdgeInsets.only(right: 6, bottom: 2),
                                child: UserAvatar(uid: '${m['from']}', size: 28),
                              ),
                            Container(
                              constraints: BoxConstraints(maxWidth: MediaQuery.of(context).size.width * .72),
                              margin: const EdgeInsets.symmetric(vertical: 3),
                              padding: const EdgeInsets.fromLTRB(12, 8, 12, 6),
                              decoration: BoxDecoration(
                                color: mine ? cs.primaryContainer : cs.surfaceContainerHigh,
                                borderRadius: BorderRadius.circular(16),
                                border: iAmMentioned ? Border.all(color: cs.primary, width: 1.5) : null,
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  if (!mine && _isGroup)
                                    Text('${m['fromName'] ?? ''}',
                                        style: TextStyle(
                                            fontSize: 12, fontWeight: FontWeight.bold, color: cs.primary)),
                                  if ('${m['replyId'] ?? ''}'.isNotEmpty)
                                    Container(
                                      margin: const EdgeInsets.only(bottom: 4),
                                      padding: const EdgeInsets.fromLTRB(8, 4, 8, 4),
                                      decoration: BoxDecoration(
                                        color: textColor.withValues(alpha: .08),
                                        borderRadius: BorderRadius.circular(8),
                                        border: Border(left: BorderSide(color: cs.primary, width: 3)),
                                      ),
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Text('${m['replyFrom'] ?? ''}',
                                              style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: cs.primary)),
                                          Text('${m['replyText'] ?? ''}',
                                              maxLines: 2,
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(fontSize: 12, color: textColor.withValues(alpha: .75))),
                                        ],
                                      ),
                                    ),
                                  RichText(
                                    text: TextSpan(
                                        children: _spans('${m['text'] ?? ''}',
                                            TextStyle(color: textColor, fontSize: 15), cs.primary)),
                                  ),
                                  if (_reactionCounts(m).isNotEmpty)
                                    Padding(
                                      padding: const EdgeInsets.only(top: 4),
                                      child: Wrap(spacing: 4, runSpacing: 2, children: [
                                        for (final e in _reactionCounts(m).entries)
                                          GestureDetector(
                                            onTap: () => _react(d, e.key),
                                            child: Container(
                                              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                                              decoration: BoxDecoration(
                                                color: cs.surface,
                                                borderRadius: BorderRadius.circular(10),
                                                border: Border.all(
                                                    color: ((m['reactions'] as Map?)?[_me] == e.key)
                                                        ? cs.primary
                                                        : cs.outlineVariant),
                                              ),
                                              child: Text(e.value > 1 ? '${e.key} ${e.value}' : e.key,
                                                  style: const TextStyle(fontSize: 12)),
                                            ),
                                          ),
                                      ]),
                                    ),
                                  Align(
                                    alignment: Alignment.centerRight,
                                    child: Text('$hh:$mm',
                                        style: TextStyle(fontSize: 10, color: textColor.withValues(alpha: .6))),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
        ),
        if (_replyId != null)
          Container(
            color: cs.surfaceContainerHigh,
            padding: const EdgeInsets.fromLTRB(14, 6, 6, 6),
            child: Row(children: [
              Container(width: 3, height: 34, color: cs.primary),
              const SizedBox(width: 10),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('${_replyTo?['fromName'] ?? ''} কে রিপ্লাই',
                      style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: cs.primary)),
                  Text('${_replyTo?['text'] ?? ''}',
                      maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
                ]),
              ),
              IconButton(
                icon: const Icon(Icons.close, size: 18),
                onPressed: () => setState(() {
                  _replyTo = null;
                  _replyId = null;
                }),
              ),
            ]),
          ),
        if (_suggest.isNotEmpty)
          Container(
            color: cs.surfaceContainerHigh,
            child: Column(children: [
              for (final p in _suggest)
                ListTile(
                  dense: true,
                  leading: AvatarView(p, size: 30),
                  title: Text(p.name),
                  onTap: () => _pickMention(p),
                ),
            ]),
          ),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(10, 6, 6, 8),
            child: Row(children: [
              Expanded(
                child: TextField(
                  controller: _ctl,
                  onChanged: _onChanged,
                  minLines: 1,
                  maxLines: 4,
                  maxLength: kMaxMessageLength,
                  decoration: InputDecoration(
                    counterText: '',
                    hintText: _isGroup ? 'মেসেজ লিখুন... (@ দিয়ে মেনশন)' : 'মেসেজ লিখুন...',
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(24)),
                    contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                  ),
                ),
              ),
              const SizedBox(width: 6),
              IconButton.filled(onPressed: _send, icon: const Icon(Icons.send_rounded)),
            ]),
          ),
        ),
      ]),
    );
  }
}

// ---------------------------------------------------------------- group / chat info

class ChatInfoPage extends StatefulWidget {
  final String chatId;
  final Map<String, dynamic> chat;
  const ChatInfoPage({super.key, required this.chatId, required this.chat});
  @override
  State<ChatInfoPage> createState() => _ChatInfoPageState();
}

class _ChatInfoPageState extends State<ChatInfoPage> {
  late Map<String, dynamic> _chat = widget.chat;

  String get _me => ChatService.me ?? '';
  bool get _isGroup => _chat['type'] == 'group';
  bool get _creator => _chat['createdBy'] == _me;
  List<String> get _admins => ((_chat['admins'] as List?) ?? const []).map((e) => '$e').toList();
  bool get _admin => _creator || _admins.contains(_me);
  List<String> get _members => (_chat['members'] as List).map((e) => '$e').toList();
  DocumentReference<Map<String, dynamic>> get _ref => ChatService.chats.doc(widget.chatId);

  Future<void> _update(Map<String, dynamic> data, Map<String, dynamic> local) async {
    try {
      await _ref.update(data).timeout(const Duration(seconds: 10));
      if (mounted) setState(() => _chat = {..._chat, ...local});
    } catch (_) {
      if (mounted) _say(context, 'করা যায়নি।');
    }
  }

  Future<void> _rename() async {
    final c = TextEditingController(text: '${_chat['name'] ?? ''}');
    final n = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('গ্রুপের নাম'),
        content: TextField(controller: c, maxLength: 40, decoration: const InputDecoration(border: OutlineInputBorder())),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('বাতিল')),
          FilledButton(onPressed: () => Navigator.pop(ctx, c.text.trim()), child: const Text('সেভ')),
        ],
      ),
    );
    if (n != null && n.length >= 2) _update({'name': n}, {'name': n});
  }

  Future<void> _add() async {
    final picked = await pickUsers(context, multi: true, exclude: _members.toSet());
    if (picked == null || picked.isEmpty) return;
    if (_members.length + picked.length > kMaxGroupMembers) {
      if (mounted) _say(context, 'সর্বোচ্চ $kMaxGroupMembers জন।');
      return;
    }
    await _update({
      'members': FieldValue.arrayUnion(picked.map((p) => p.uid).toList()),
      for (final p in picked) 'names.${p.uid}': p.name,
    }, {'members': [..._members, ...picked.map((p) => p.uid)]});
  }

  Future<void> _remove(String uid) => _update(
      {'members': FieldValue.arrayRemove([uid])}, {'members': _members.where((m) => m != uid).toList()});

  Future<void> _setAdmin(String uid, bool on) => _update({
        'admins': on ? FieldValue.arrayUnion([uid]) : FieldValue.arrayRemove([uid])
      }, {
        'admins': on ? [..._admins, uid] : _admins.where((a) => a != uid).toList()
      });

  Future<void> _leave() async {
    try {
      await _ref.update({'members': FieldValue.arrayRemove([_me])}).timeout(const Duration(seconds: 10));
      if (mounted) Navigator.of(context).popUntil((r) => r.isFirst);
    } catch (_) {
      if (mounted) _say(context, 'গ্রুপ ছাড়া যায়নি।');
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: Text(_isGroup ? 'গ্রুপের তথ্য' : 'চ্যাটের তথ্য')),
      body: ListView(children: [
        if (_isGroup)
          ListTile(
            leading: CircleAvatar(
                backgroundColor: cs.primaryContainer,
                foregroundColor: cs.primary,
                child: const Icon(Icons.groups_rounded)),
            title: Text('${_chat['name'] ?? ''}', style: const TextStyle(fontWeight: FontWeight.bold)),
            subtitle: Text('${_members.length} জন সদস্য'),
            trailing: _admin ? IconButton(icon: const Icon(Icons.edit_outlined), onPressed: _rename) : null,
          ),
        if (_isGroup && _admin && _members.length < kMaxGroupMembers)
          ListTile(
              leading: const Icon(Icons.person_add_alt_1),
              title: const Text('সদস্য যোগ করুন'),
              onTap: _add),
        const Padding(
          padding: EdgeInsets.fromLTRB(16, 12, 16, 4),
          child: Text('সদস্য', style: TextStyle(fontWeight: FontWeight.bold)),
        ),
        for (final uid in _members)
          ListTile(
            leading: UserAvatar(uid: uid, size: 40),
            title: FutureBuilder<Profile>(
                future: ProfileService.get(uid),
                builder: (_, s) => Text('${s.data?.name ?? '...'}${uid == _me ? ' (আপনি)' : ''}')),
            subtitle: _isGroup && (uid == _chat['createdBy'] || _admins.contains(uid))
                ? Text(uid == _chat['createdBy'] ? 'গ্রুপ তৈরি করেছেন' : 'অ্যাডমিন')
                : null,
            trailing: _isGroup && _admin && uid != _me && uid != _chat['createdBy']
                ? PopupMenuButton<String>(
                    onSelected: (v) {
                      if (v == 'admin') _setAdmin(uid, true);
                      if (v == 'unadmin') _setAdmin(uid, false);
                      if (v == 'remove') _remove(uid);
                    },
                    itemBuilder: (_) => [
                      if (_creator && !_admins.contains(uid))
                        const PopupMenuItem(value: 'admin', child: Text('অ্যাডমিন বানান')),
                      if (_creator && _admins.contains(uid))
                        const PopupMenuItem(value: 'unadmin', child: Text('অ্যাডমিন থেকে সরান')),
                      if (_creator || !_admins.contains(uid))
                        const PopupMenuItem(value: 'remove', child: Text('গ্রুপ থেকে সরান')),
                    ],
                  )
                : null,
          ),
        if (_isGroup)
          ListTile(
            leading: Icon(Icons.exit_to_app, color: cs.error),
            title: Text('গ্রুপ ছাড়ুন', style: TextStyle(color: cs.error)),
            onTap: _leave,
          ),
      ]),
    );
  }
}
