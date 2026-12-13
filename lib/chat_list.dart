import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'chat.dart';
import 'profiles.dart';
import 'stories.dart';

/// Chats and People in two tabs. Stories sit on top of the chat list.
class ChatsPage extends StatefulWidget {
  const ChatsPage({super.key});
  @override
  State<ChatsPage> createState() => _ChatsPageState();
}

class _ChatsPageState extends State<ChatsPage> with SingleTickerProviderStateMixin {
  late final TabController _tab = TabController(length: 2, vsync: this);
  List<Map<String, dynamic>> _chats = [];
  SharedPreferences? _prefs;
  bool _loading = true, _failed = false, _showArchived = false;
  Set<String> _pinned = {}, _archived = {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _tab.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _failed = false;
    });
    try {
      final r = await Future.wait([ChatService.myChats(), SharedPreferences.getInstance()]);
      _chats = r[0] as List<Map<String, dynamic>>;
      _prefs = r[1] as SharedPreferences;
      _pinned = (_prefs!.getStringList('chat_pinned') ?? []).toSet();
      _archived = (_prefs!.getStringList('chat_archived') ?? []).toSet();
    } catch (_) {
      _failed = true;
    }
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _saveSets() async {
    await _prefs?.setStringList('chat_pinned', _pinned.toList());
    await _prefs?.setStringList('chat_archived', _archived.toList());
  }

  Future<void> _newGroup() async {
    final picked = await pickUsers(context, multi: true);
    if (picked == null || picked.isEmpty || !mounted) return;
    final c = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('গ্রুপের নাম'),
        content: TextField(controller: c, autofocus: true, maxLength: 40, decoration: const InputDecoration(border: OutlineInputBorder())),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('বাতিল')),
          FilledButton(onPressed: () => Navigator.pop(ctx, c.text.trim().length < 2 ? null : c.text.trim()), child: const Text('তৈরি করুন')),
        ],
      ),
    );
    if (name == null || !mounted) return;
    await ChatService.createGroup(context, name, picked);
    _load();
  }

  Future<void> _menu(Map<String, dynamic> c) async {
    final id = '${c['_id']}';
    final act = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(
              leading: Icon(_pinned.contains(id) ? Icons.push_pin : Icons.push_pin_outlined),
              title: Text(_pinned.contains(id) ? 'পিন সরান' : 'পিন করুন'),
              onTap: () => Navigator.pop(ctx, 'pin')),
          ListTile(
              leading: Icon(_archived.contains(id) ? Icons.unarchive_outlined : Icons.archive_outlined),
              title: Text(_archived.contains(id) ? 'আর্কাইভ থেকে বের করুন' : 'আর্কাইভ করুন'),
              onTap: () => Navigator.pop(ctx, 'arch')),
        ]),
      ),
    );
    if (act == 'pin') {
      setState(() => _pinned.contains(id) ? _pinned.remove(id) : _pinned.add(id));
    } else if (act == 'arch') {
      setState(() => _archived.contains(id) ? _archived.remove(id) : _archived.add(id));
    }
    await _saveSets();
  }

  Widget _tile(Map<String, dynamic> c) {
    final cs = Theme.of(context).colorScheme;
    final me = ChatService.me;
    final id = '${c['_id']}';
    final isGroup = c['type'] == 'group';
    final others = ((c['members'] as List?) ?? const []).map((e) => '$e').where((e) => e != me).toList();
    final unread = _prefs != null && ChatService.isUnread(c, _prefs!);
    final last = '${c['lastMessage'] ?? ''}';
    final mineLast = '${c['lastSender']}' == me;
    return ListTile(
      leading: isGroup ? GroupAvatar(photo: c['photo'] as String?, size: 50) : UserAvatar(uid: others.isEmpty ? '' : others.first, size: 50),
      title: Row(children: [
        Expanded(
          child: isGroup
              ? Text('${c['name'] ?? 'গ্রুপ'}', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontWeight: unread ? FontWeight.bold : FontWeight.w600))
              : _DmTitle(uid: others.isEmpty ? '' : others.first, bold: unread),
        ),
        if (_pinned.contains(id)) Padding(padding: const EdgeInsets.only(left: 4), child: Icon(Icons.push_pin, size: 14, color: cs.outline)),
      ]),
      subtitle: Text(
        last.isEmpty ? 'নতুন চ্যাট, কিছু লিখুন' : '${mineLast ? 'আপনি: ' : ''}$last',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(fontWeight: unread ? FontWeight.bold : FontWeight.normal, color: unread ? cs.onSurface : cs.onSurfaceVariant),
      ),
      trailing: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.end, children: [
        Text(chatTimeShort(c['lastTime']), style: TextStyle(fontSize: 11, color: unread ? cs.primary : cs.outline, fontWeight: unread ? FontWeight.bold : FontWeight.normal)),
        const SizedBox(height: 4),
        if (unread) Container(width: 12, height: 12, decoration: BoxDecoration(color: cs.primary, shape: BoxShape.circle)) else const SizedBox(height: 12),
      ]),
      onTap: () async {
        await Navigator.of(context).push(MaterialPageRoute(builder: (_) => ChatPage(chatId: id)));
        _load();
      },
      onLongPress: () => _menu(c),
    );
  }

  Widget _chatsTab() {
    final cs = Theme.of(context).colorScheme;
    final visible = _chats.where((c) => !_archived.contains('${c['_id']}')).toList()
      ..sort((a, b) {
        final pa = _pinned.contains('${a['_id']}') ? 1 : 0, pb = _pinned.contains('${b['_id']}') ? 1 : 0;
        if (pa != pb) return pb.compareTo(pa);
        return ChatService.ms(b['lastTime']).compareTo(ChatService.ms(a['lastTime']));
      });
    final archived = _chats.where((c) => _archived.contains('${c['_id']}')).toList();
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(padding: const EdgeInsets.only(bottom: 96), children: [
        const StoriesBar(),
        const Divider(height: 1),
        if (_loading)
          const Padding(padding: EdgeInsets.all(40), child: Center(child: CircularProgressIndicator()))
        else if (visible.isEmpty && archived.isEmpty)
          Padding(
            padding: const EdgeInsets.all(40),
            child: Column(children: [
              Icon(Icons.forum_outlined, size: 60, color: cs.outline),
              const SizedBox(height: 12),
              Text(_failed ? 'লোড করা যায়নি। নিচে টেনে আবার চেষ্টা করুন।' : 'এখনো কোনো চ্যাট নেই', style: TextStyle(color: cs.outline)),
              const SizedBox(height: 12),
              if (!_failed) FilledButton.icon(onPressed: () => _tab.animateTo(1), icon: const Icon(Icons.people_alt_outlined), label: const Text('মানুষ খুঁজে চ্যাট শুরু করুন')),
            ]),
          )
        else ...[
          if (archived.isNotEmpty)
            ListTile(
              leading: Icon(Icons.archive_outlined, color: cs.primary),
              title: Text('আর্কাইভ (${archived.length})'),
              trailing: Icon(_showArchived ? Icons.expand_less : Icons.expand_more),
              onTap: () => setState(() => _showArchived = !_showArchived),
            ),
          if (_showArchived) for (final c in archived) _tile(c),
          for (final c in visible) _tile(c),
        ],
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('চ্যাট'),
        actions: [
          IconButton(
            tooltip: 'চ্যাট সেটিংস',
            icon: const Icon(Icons.settings_outlined),
            onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const ChatSettingsPage())),
          ),
        ],
        bottom: TabBar(controller: _tab, tabs: const [Tab(text: 'চ্যাট'), Tab(text: 'মানুষ')]),
      ),
      floatingActionButton: FloatingActionButton.extended(onPressed: _newGroup, icon: const Icon(Icons.group_add_outlined), label: const Text('নতুন গ্রুপ')),
      body: TabBarView(controller: _tab, children: [_chatsTab(), PeopleView(onOpened: _load)]),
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
        builder: (_, s) => Text(s.data?.name ?? '...', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontWeight: bold ? FontWeight.bold : FontWeight.w600)),
      );
}
