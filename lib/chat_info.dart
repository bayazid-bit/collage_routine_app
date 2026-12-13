import 'dart:async';
import 'dart:convert';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'chat.dart';
import 'constants.dart';
import 'profiles.dart';

/// Group info (or the other person's profile for a one-to-one chat).
/// Admins can rename the group, change its picture and description, add or remove people, make other admins,
/// and decide whether everybody or only admins can edit the group or send messages.
class ChatInfoPage extends StatefulWidget {
  final String chatId;
  final Map<String, dynamic> chat;
  const ChatInfoPage({super.key, required this.chatId, required this.chat});
  @override
  State<ChatInfoPage> createState() => _ChatInfoPageState();
}

class _ChatInfoPageState extends State<ChatInfoPage> {
  late Map<String, dynamic> _chat = widget.chat;
  StreamSubscription? _sub;
  bool _busy = false;

  String get _me => ChatService.me ?? '';
  bool get _isGroup => _chat['type'] == 'group';
  bool get _creator => _chat['createdBy'] == _me;
  List<String> get _members => ((_chat['members'] as List?) ?? const []).map((e) => '$e').toList();
  List<String> get _admins => ((_chat['admins'] as List?) ?? const []).map((e) => '$e').toList();
  bool get _admin => _creator || _admins.contains(_me);
  bool get _canEdit => _isGroup && (_admin || _chat['onlyAdminsEdit'] != true);
  DocumentReference<Map<String, dynamic>> get _ref => ChatService.chats.doc(widget.chatId);

  @override
  void initState() {
    super.initState();
    _sub = _ref.snapshots().listen((s) {
      final d = s.data();
      if (d != null && mounted) setState(() => _chat = d);
    }, onError: (_) {});
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  void _say(String t) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(t)));
  }

  Future<void> _update(Map<String, dynamic> data) async {
    try {
      await _ref.update(data).timeout(const Duration(seconds: 12));
    } catch (_) {
      _say('করা যায়নি। ইন্টারনেট দেখুন বা অনুমতি নেই।');
    }
  }

  Future<String?> _ask(String title, String initial, {int max = 40, int lines = 1}) {
    final c = TextEditingController(text: initial);
    return showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: TextField(controller: c, autofocus: true, maxLength: max, maxLines: lines, minLines: 1, decoration: const InputDecoration(border: OutlineInputBorder())),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('বাতিল')),
          FilledButton(onPressed: () => Navigator.pop(ctx, c.text.trim()), child: const Text('সেভ')),
        ],
      ),
    );
  }

  Future<void> _rename() async {
    final n = await _ask('গ্রুপের নাম', '${_chat['name'] ?? ''}');
    if (n != null && n.length >= 2) _update({'name': n});
  }

  Future<void> _describe() async {
    final n = await _ask('গ্রুপের বিবরণ', '${_chat['description'] ?? ''}', max: 200, lines: 4);
    if (n != null) _update({'description': n});
  }

  Future<void> _changePhoto() async {
    try {
      final f = await ImagePicker().pickImage(source: ImageSource.gallery, maxWidth: 1200, imageQuality: 90);
      if (f == null) return;
      setState(() => _busy = true);
      final icon = await compute(squareIcon, await f.readAsBytes());
      await _update({'photo': 'data:image/jpeg;base64,${base64Encode(icon)}'});
    } catch (_) {
      _say('ছবি পরিবর্তন করা যায়নি।');
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _removePhoto() => _update({'photo': FieldValue.delete()});

  Future<void> _add() async {
    final picked = await pickUsers(context, multi: true, exclude: _members.toSet());
    if (picked == null || picked.isEmpty || !mounted) return;
    final ok = await ChatService.filterAddable(context, picked);
    if (ok.isEmpty) return;
    if (_members.length + ok.length > kMaxGroupMembers) {
      _say('সর্বোচ্চ $kMaxGroupMembers জন।');
      return;
    }
    await _update({
      'members': FieldValue.arrayUnion(ok.map((p) => p.uid).toList()),
      for (final p in ok) 'names.${p.uid}': p.name,
    });
  }

  Future<void> _setAdmin(String uid, bool on) => _update({'admins': on ? FieldValue.arrayUnion([uid]) : FieldValue.arrayRemove([uid])});

  Future<void> _remove(String uid) => _update({'members': FieldValue.arrayRemove([uid]), 'admins': FieldValue.arrayRemove([uid])});

  Future<void> _leave() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('গ্রুপ ছাড়বেন?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('না')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('ছাড়ুন')),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await _ref.update({'members': FieldValue.arrayRemove([_me]), 'admins': FieldValue.arrayRemove([_me])}).timeout(const Duration(seconds: 10));
      if (mounted) Navigator.of(context).popUntil((r) => r.isFirst);
    } catch (_) {
      _say('গ্রুপ ছাড়া যায়নি।');
    }
  }

  Widget _h(String t) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 18, 16, 6),
        child: Text(t, style: TextStyle(fontWeight: FontWeight.bold, color: Theme.of(context).colorScheme.primary)),
      );

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final peer = _members.firstWhere((e) => e != _me, orElse: () => '');
    final desc = '${_chat['description'] ?? ''}';
    return Scaffold(
      appBar: AppBar(title: Text(_isGroup ? 'গ্রুপের তথ্য' : 'প্রোফাইল')),
      body: ListView(children: [
        const SizedBox(height: 22),
        Center(
          child: Stack(children: [
            _isGroup ? GroupAvatar(photo: _chat['photo'] as String?, size: 110) : UserAvatar(uid: peer, size: 110),
            if (_busy) const Positioned.fill(child: Center(child: CircularProgressIndicator())),
            if (_canEdit)
              Positioned(
                right: 0,
                bottom: 0,
                child: InkWell(
                  onTap: _busy ? null : _changePhoto,
                  child: CircleAvatar(radius: 18, backgroundColor: cs.primary, child: const Icon(Icons.camera_alt, size: 18, color: Colors.white)),
                ),
              ),
          ]),
        ),
        if (_canEdit && '${_chat['photo'] ?? ''}'.isNotEmpty) Center(child: TextButton(onPressed: _removePhoto, child: const Text('ছবি সরান'))),
        const SizedBox(height: 8),
        Center(
          child: _isGroup
              ? InkWell(
                  onTap: _canEdit ? _rename : null,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      Flexible(child: Text('${_chat['name'] ?? ''}', textAlign: TextAlign.center, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.bold))),
                      if (_canEdit) ...[const SizedBox(width: 6), Icon(Icons.edit_outlined, size: 18, color: cs.primary)],
                    ]),
                  ),
                )
              : FutureBuilder<Profile>(
                  future: ProfileService.get(peer),
                  builder: (_, s) => Column(children: [
                    Text(s.data?.name ?? '...', style: const TextStyle(fontSize: 22, fontWeight: FontWeight.bold)),
                    if (s.data?.group != null && kGroups[s.data!.group] != null) Text(kGroups[s.data!.group]!, style: TextStyle(color: cs.onSurfaceVariant)),
                  ]),
                ),
        ),
        if (_isGroup) ...[
          Center(child: Text('গ্রুপ · ${_members.length} জন সদস্য', style: TextStyle(color: cs.onSurfaceVariant))),
          const SizedBox(height: 6),
          ListTile(
            leading: const Icon(Icons.info_outline),
            title: Text(desc.isEmpty ? (_canEdit ? 'বিবরণ যোগ করুন' : 'কোনো বিবরণ নেই') : desc),
            trailing: _canEdit ? const Icon(Icons.edit_outlined, size: 18) : null,
            onTap: _canEdit ? _describe : null,
          ),
          if (_admin) ...[
            _h('গ্রুপের সেটিংস'),
            SwitchListTile(
              secondary: const Icon(Icons.edit_note_outlined),
              title: const Text('শুধু অ্যাডমিন গ্রুপের তথ্য বদলাতে পারবে'),
              subtitle: const Text('নাম, ছবি, বিবরণ ও সদস্য যোগ'),
              value: _chat['onlyAdminsEdit'] == true,
              onChanged: (v) => _update({'onlyAdminsEdit': v}),
            ),
            SwitchListTile(
              secondary: const Icon(Icons.campaign_outlined),
              title: const Text('শুধু অ্যাডমিন মেসেজ পাঠাতে পারবে'),
              subtitle: const Text('ঘোষণার গ্রুপের জন্য'),
              value: _chat['onlyAdminsSend'] == true,
              onChanged: (v) => _update({'onlyAdminsSend': v}),
            ),
          ],
          _h('সদস্য (${_members.length})'),
          if (_canEdit && _members.length < kMaxGroupMembers) ListTile(leading: CircleAvatar(backgroundColor: cs.primaryContainer, child: Icon(Icons.person_add_alt_1, color: cs.primary)), title: const Text('সদস্য যোগ করুন'), onTap: _add),
          for (final uid in _members)
            ListTile(
              leading: UserAvatar(uid: uid, size: 42),
              title: FutureBuilder<Profile>(future: ProfileService.get(uid), builder: (_, s) => Text('${s.data?.name ?? '...'}${uid == _me ? ' (আপনি)' : ''}')),
              subtitle: uid == _chat['createdBy'] ? const Text('গ্রুপ তৈরি করেছেন') : (_admins.contains(uid) ? const Text('অ্যাডমিন') : null),
              trailing: _admin && uid != _me && uid != _chat['createdBy']
                  ? PopupMenuButton<String>(
                      onSelected: (v) {
                        if (v == 'admin') _setAdmin(uid, true);
                        if (v == 'unadmin') _setAdmin(uid, false);
                        if (v == 'remove') _remove(uid);
                      },
                      itemBuilder: (_) => [
                        if (!_admins.contains(uid)) const PopupMenuItem(value: 'admin', child: Text('অ্যাডমিন বানান')),
                        if (_admins.contains(uid) && _creator) const PopupMenuItem(value: 'unadmin', child: Text('অ্যাডমিন থেকে সরান')),
                        if (_creator || !_admins.contains(uid)) const PopupMenuItem(value: 'remove', child: Text('গ্রুপ থেকে সরান')),
                      ],
                    )
                  : null,
            ),
          const Divider(),
          ListTile(leading: Icon(Icons.exit_to_app, color: cs.error), title: Text('গ্রুপ ছাড়ুন', style: TextStyle(color: cs.error)), onTap: _leave),
        ] else ...[
          const SizedBox(height: 10),
          ListTile(
            leading: const Icon(Icons.settings_outlined),
            title: const Text('চ্যাট সেটিংস ও প্রাইভেসি'),
            onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const ChatSettingsPage())),
          ),
        ],
        const SizedBox(height: 30),
      ]),
    );
  }
}
