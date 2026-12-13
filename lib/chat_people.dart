import 'dart:async';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'chat.dart';
import 'constants.dart';
import 'profiles.dart';

/// "People" tab: everybody who uses the app, with your classmates first. No need to know a name to start a chat.
class PeopleView extends StatefulWidget {
  final VoidCallback? onOpened;
  const PeopleView({super.key, this.onOpened});
  @override
  State<PeopleView> createState() => _PeopleViewState();
}

class _PeopleViewState extends State<PeopleView> {
  final _q = TextEditingController();
  Timer? _deb;
  final List<Profile> _class = [];
  final List<Profile> _all = [];
  List<Profile>? _results;
  DocumentSnapshot<Map<String, dynamic>>? _last;
  bool _loading = true, _more = true, _loadingMore = false, _searching = false;
  String get _me => ChatService.me ?? '';

  @override
  void initState() {
    super.initState();
    _init();
  }

  @override
  void dispose() {
    _deb?.cancel();
    _q.dispose();
    super.dispose();
  }

  CollectionReference<Map<String, dynamic>> get _col => FirebaseFirestore.instance.collection('profiles');

  Future<void> _init() async {
    try {
      final g = (await ProfileService.mine()).group;
      if (g != null) {
        final s = await _col.where('group', isEqualTo: g).limit(60).get().timeout(const Duration(seconds: 12));
        _class
          ..clear()
          ..addAll(s.docs.where((d) => d.id != _me).map((d) => Profile.fromMap(d.id, d.data())));
      }
    } catch (_) {}
    await _loadMore(first: true);
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _loadMore({bool first = false}) async {
    if (_loadingMore || (!_more && !first)) return;
    setState(() => _loadingMore = true);
    try {
      var q = _col.orderBy('nameLower').limit(30);
      if (_last != null && !first) q = q.startAfterDocument(_last!);
      final s = await q.get().timeout(const Duration(seconds: 12));
      if (s.docs.isNotEmpty) _last = s.docs.last;
      _more = s.docs.length == 30;
      final classIds = _class.map((e) => e.uid).toSet();
      for (final d in s.docs) {
        if (d.id == _me || classIds.contains(d.id) || _all.any((p) => p.uid == d.id)) continue;
        _all.add(Profile.fromMap(d.id, d.data()));
      }
    } catch (_) {}
    if (mounted) setState(() => _loadingMore = false);
  }

  void _onSearch(String v) {
    _deb?.cancel();
    _deb = Timer(const Duration(milliseconds: 450), () async {
      final t = v.trim().toLowerCase();
      if (t.isEmpty) {
        setState(() => _results = null);
        return;
      }
      setState(() => _searching = true);
      try {
        final s = await _col
            .where('nameLower', isGreaterThanOrEqualTo: t)
            .where('nameLower', isLessThan: '$t\uf8ff')
            .limit(25)
            .get()
            .timeout(const Duration(seconds: 10));
        if (mounted) setState(() => _results = s.docs.where((d) => d.id != _me).map((d) => Profile.fromMap(d.id, d.data())).toList());
      } catch (_) {}
      if (mounted) setState(() => _searching = false);
    });
  }

  Future<void> _open(Profile p) async {
    await ChatService.openDm(context, p);
    widget.onOpened?.call();
  }

  Widget _tile(Profile p) => ListTile(
        leading: AvatarView(p, size: 46),
        title: Text(p.name, style: const TextStyle(fontWeight: FontWeight.w600)),
        subtitle: p.group != null && kGroups[p.group] != null ? Text(kGroups[p.group]!) : null,
        trailing: Icon(Icons.chat_bubble_outline, color: Theme.of(context).colorScheme.primary),
        onTap: () => _open(p),
      );

  Widget _h(String t, int n) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 4),
        child: Text('$t ($n)', style: TextStyle(fontWeight: FontWeight.bold, color: Theme.of(context).colorScheme.primary)),
      );

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return RefreshIndicator(
      onRefresh: () async {
        _last = null;
        _more = true;
        _all.clear();
        await _init();
      },
      child: ListView(padding: const EdgeInsets.only(bottom: 96), children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 4),
          child: TextField(
            controller: _q,
            onChanged: _onSearch,
            decoration: InputDecoration(
              hintText: 'নাম দিয়ে খুঁজুন',
              prefixIcon: const Icon(Icons.search),
              isDense: true,
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(28)),
            ),
          ),
        ),
        if (_loading)
          const Padding(padding: EdgeInsets.all(40), child: Center(child: CircularProgressIndicator()))
        else if (_results != null) ...[
          if (_searching) const LinearProgressIndicator(minHeight: 2),
          if (_results!.isEmpty && !_searching) Padding(padding: const EdgeInsets.all(32), child: Center(child: Text('কাউকে পাওয়া যায়নি', style: TextStyle(color: cs.outline)))),
          for (final p in _results!) _tile(p),
        ] else ...[
          if (_class.isNotEmpty) ...[_h('আপনার ক্লাসের সবাই', _class.length), for (final p in _class) _tile(p)],
          if (_all.isNotEmpty) ...[_h('অ্যাপের সবাই', _all.length), for (final p in _all) _tile(p)],
          if (_class.isEmpty && _all.isEmpty)
            Padding(padding: const EdgeInsets.all(40), child: Center(child: Text('এখনো কেউ নেই। নিচে টেনে রিফ্রেশ করুন।', style: TextStyle(color: cs.outline)))),
          if (_more && !_loading)
            Padding(
              padding: const EdgeInsets.all(12),
              child: OutlinedButton(
                onPressed: _loadingMore ? null : _loadMore,
                child: _loadingMore ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Text('আরও দেখুন'),
              ),
            ),
        ],
      ]),
    );
  }
}
