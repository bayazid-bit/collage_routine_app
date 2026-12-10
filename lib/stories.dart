import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:image/image.dart' as img;
import 'package:image_picker/image_picker.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'analytics.dart';
import 'profiles.dart';

/// Stories (like Facebook / Messenger): a picture that disappears after 24 hours.
/// Cheap by design: the bar reads at most 40 small thumbnails (cached for 3 minutes);
/// the full picture is read only when someone opens that story.

img.Image _fitSide(img.Image s, int side) {
  if (s.width <= side && s.height <= side) return s;
  return s.width >= s.height ? img.copyResize(s, width: side) : img.copyResize(s, height: side);
}

/// Runs in a background isolate. Returns a compressed full picture (fits a Firestore document) and a tiny thumbnail.
Map<String, Uint8List> _prepStory(Uint8List bytes) {
  final decoded = img.decodeImage(bytes);
  if (decoded == null) throw const FormatException('bad image');
  final src = img.bakeOrientation(decoded);
  var side = 1080, q = 72;
  var full = Uint8List(0);
  for (var i = 0; i < 8; i++) {
    full = Uint8List.fromList(img.encodeJpg(_fitSide(src, side), quality: q));
    if ((full.length * 4 / 3).ceil() <= 880000) break;
    q = math.max(40, q - 8);
    side = (side * .85).round();
  }
  final thumb = Uint8List.fromList(img.encodeJpg(_fitSide(src, 200), quality: 60));
  return {'full': full, 'thumb': thumb};
}

Uint8List? _bytesOf(dynamic v) {
  try {
    final s = '$v';
    final i = s.indexOf(',');
    return base64Decode(i >= 0 ? s.substring(i + 1) : s);
  } catch (_) {
    return null;
  }
}

class StoriesBar extends StatefulWidget {
  const StoriesBar({super.key});
  @override
  State<StoriesBar> createState() => _StoriesBarState();
}

class _StoriesBarState extends State<StoriesBar> {
  static List<Map<String, dynamic>>? _cache;
  static int _cacheAt = 0;

  List<Map<String, dynamic>> _items = [];
  Set<String> _seen = {};
  bool _busy = false;
  String get _me => FirebaseAuth.instance.currentUser?.uid ?? '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load({bool force = false}) async {
    try {
      final p = await SharedPreferences.getInstance();
      _seen = (p.getStringList('seen_stories') ?? []).toSet();
      final now = DateTime.now().millisecondsSinceEpoch;
      if (!force && _cache != null && now - _cacheAt < 3 * 60 * 1000) {
        _items = _cache!;
      } else {
        final s = await FirebaseFirestore.instance
            .collection('stories')
            .where('expiresAt', isGreaterThan: Timestamp.now())
            .orderBy('expiresAt', descending: true)
            .limit(40)
            .get()
            .timeout(const Duration(seconds: 10));
        _items = s.docs.map((d) => <String, dynamic>{...d.data(), '_id': d.id}).toList();
        _cache = _items;
        _cacheAt = now;
      }
    } catch (_) {}
    if (mounted) setState(() {});
  }

  void _say(String t) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(t)));
  }

  Future<String?> _askCaption() {
    final c = TextEditingController();
    return showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('ক্যাপশন (ঐচ্ছিক)'),
        content: TextField(controller: c, maxLength: 100, decoration: const InputDecoration(border: OutlineInputBorder())),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('বাতিল')),
          FilledButton(onPressed: () => Navigator.pop(ctx, c.text.trim()), child: const Text('পোস্ট করুন')),
        ],
      ),
    );
  }

  Future<void> _add() async {
    if (_busy) return;
    final src = await showModalBottomSheet<ImageSource>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(
              leading: const Icon(Icons.photo_library_outlined),
              title: const Text('গ্যালারি'),
              onTap: () => Navigator.pop(ctx, ImageSource.gallery)),
          ListTile(
              leading: const Icon(Icons.photo_camera_outlined),
              title: const Text('ক্যামেরা'),
              onTap: () => Navigator.pop(ctx, ImageSource.camera)),
        ]),
      ),
    );
    if (src == null) return;
    try {
      final f = await ImagePicker().pickImage(source: src, maxWidth: 1600, maxHeight: 1600, imageQuality: 85);
      if (f == null || !mounted) return;
      final caption = await _askCaption();
      if (caption == null) return;
      setState(() => _busy = true);
      final bytes = await f.readAsBytes();
      final p = await compute(_prepStory, bytes);
      final u = FirebaseAuth.instance.currentUser;
      if (u == null) return;
      final name = (await ProfileService.mine()).name;
      final db = FirebaseFirestore.instance;
      final ref = db.collection('stories').doc();
      final exp = Timestamp.fromDate(DateTime.now().add(const Duration(hours: 24)));
      final b = db.batch();
      b.set(ref, {
        'uid': u.uid,
        'name': name,
        'thumb': 'data:image/jpeg;base64,${base64Encode(p['thumb']!)}',
        'caption': caption,
        'createdAt': FieldValue.serverTimestamp(),
        'expiresAt': exp,
      });
      b.set(db.collection('story_images').doc(ref.id), {
        'data': 'data:image/jpeg;base64,${base64Encode(p['full']!)}',
        'uid': u.uid,
        'expiresAt': exp,
      });
      await b.commit().timeout(const Duration(seconds: 30));
      Analytics.track('post_story');
      _say('স্টোরি পোস্ট হয়েছে। ২৪ ঘণ্টা থাকবে।');
      await _load(force: true);
    } catch (_) {
      _say('স্টোরি পোস্ট করা যায়নি। ইন্টারনেট দেখুন।');
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _open(List<Map<String, dynamic>> stories) async {
    await Navigator.of(context).push(MaterialPageRoute(
        fullscreenDialog: true, builder: (_) => _StoryViewer(stories: stories, me: _me)));
    await _load(force: true);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    // one circle per person, newest story first
    final byUser = <String, List<Map<String, dynamic>>>{};
    for (final s in _items) {
      byUser.putIfAbsent('${s['uid']}', () => []).add(s);
    }
    final users = byUser.keys.toList();
    return SizedBox(
      height: 104,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.fromLTRB(10, 10, 10, 6),
        children: [
          GestureDetector(
            onTap: _add,
            child: SizedBox(
              width: 72,
              child: Column(children: [
                Container(
                  width: 58,
                  height: 58,
                  decoration: BoxDecoration(shape: BoxShape.circle, color: cs.primaryContainer),
                  child: _busy
                      ? const Padding(padding: EdgeInsets.all(16), child: CircularProgressIndicator(strokeWidth: 2))
                      : Icon(Icons.add, color: cs.primary, size: 28),
                ),
                const SizedBox(height: 4),
                Text('স্টোরি দিন', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 11)),
              ]),
            ),
          ),
          for (final uid in users)
            Builder(builder: (_) {
              // oldest first inside one person's stories, so they play in order
              final list = byUser[uid]!.reversed.toList();
              final latest = byUser[uid]!.first;
              final allSeen = list.every((s) => _seen.contains(s['_id']));
              final bytes = _bytesOf(latest['thumb']);
              return GestureDetector(
                onTap: () => _open(list),
                child: SizedBox(
                  width: 72,
                  child: Column(children: [
                    Container(
                      width: 58,
                      height: 58,
                      padding: const EdgeInsets.all(2.5),
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        border: Border.all(color: allSeen ? cs.outlineVariant : cs.primary, width: 2.5),
                      ),
                      child: ClipOval(
                        child: bytes == null
                            ? Container(color: cs.surfaceContainerHigh)
                            : Image.memory(bytes, fit: BoxFit.cover, width: 53, height: 53, gaplessPlayback: true),
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(uid == _me ? 'আপনার স্টোরি' : '${latest['name'] ?? ''}',
                        maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 11)),
                  ]),
                ),
              );
            }),
        ],
      ),
    );
  }
}

class _StoryViewer extends StatefulWidget {
  final List<Map<String, dynamic>> stories;
  final String me;
  const _StoryViewer({required this.stories, required this.me});
  @override
  State<_StoryViewer> createState() => _StoryViewerState();
}

class _StoryViewerState extends State<_StoryViewer> {
  int _i = 0;
  Timer? _timer;
  Future<Uint8List?>? _img;

  Map<String, dynamic> get _s => widget.stories[_i];
  bool get _mine => '${_s['uid']}' == widget.me;

  @override
  void initState() {
    super.initState();
    _show();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _show() {
    _timer?.cancel();
    final id = '${_s['_id']}';
    _img = FirebaseFirestore.instance
        .collection('story_images')
        .doc(id)
        .get()
        .timeout(const Duration(seconds: 15))
        .then((d) => _bytesOf(d.data()?['data']))
        .catchError((_) => null);
    _markSeen(id);
    _timer = Timer(const Duration(seconds: 7), _next);
    if (mounted) setState(() {});
  }

  Future<void> _markSeen(String id) async {
    try {
      final p = await SharedPreferences.getInstance();
      final seen = p.getStringList('seen_stories') ?? <String>[];
      if (!seen.contains(id)) {
        seen.add(id);
        await p.setStringList('seen_stories', seen.length > 300 ? seen.sublist(seen.length - 300) : seen);
        if (!_mine && widget.me.isNotEmpty) {
          final name = (await ProfileService.mine()).name;
          FirebaseFirestore.instance
              .collection('stories')
              .doc(id)
              .collection('views')
              .doc(widget.me)
              .set({'name': name, 'time': FieldValue.serverTimestamp()}).then((_) {}, onError: (_) {});
        }
      }
    } catch (_) {}
  }

  void _next() {
    if (_i < widget.stories.length - 1) {
      _i++;
      _show();
    } else if (mounted) {
      Navigator.pop(context);
    }
  }

  void _prev() {
    if (_i > 0) {
      _i--;
      _show();
    }
  }

  Future<void> _viewers() async {
    _timer?.cancel();
    try {
      final s = await FirebaseFirestore.instance
          .collection('stories')
          .doc('${_s['_id']}')
          .collection('views')
          .orderBy('time', descending: true)
          .limit(100)
          .get()
          .timeout(const Duration(seconds: 10));
      if (!mounted) return;
      await showModalBottomSheet(
        context: context,
        showDragHandle: true,
        builder: (_) => SafeArea(
          child: ListView(shrinkWrap: true, children: [
            Padding(padding: const EdgeInsets.all(12), child: Text('${s.docs.length} জন দেখেছেন', style: const TextStyle(fontWeight: FontWeight.bold))),
            for (final d in s.docs) ListTile(leading: UserAvatar(uid: d.id, size: 36), title: Text('${d.data()['name'] ?? ''}')),
          ]),
        ),
      );
    } catch (_) {}
    _timer = Timer(const Duration(seconds: 7), _next);
  }

  Future<void> _delete() async {
    _timer?.cancel();
    final id = '${_s['_id']}';
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('স্টোরিটি মুছবেন?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('না')),
          TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('হ্যাঁ')),
        ],
      ),
    );
    if (ok == true) {
      final db = FirebaseFirestore.instance;
      final b = db.batch();
      b.delete(db.collection('stories').doc(id));
      b.delete(db.collection('story_images').doc(id));
      try {
        await b.commit().timeout(const Duration(seconds: 12));
      } catch (_) {}
      if (mounted) Navigator.pop(context);
    } else {
      _timer = Timer(const Duration(seconds: 7), _next);
    }
  }

  @override
  Widget build(BuildContext context) {
    final caption = '${_s['caption'] ?? ''}';
    return Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(
        child: Stack(children: [
          Positioned.fill(
            child: FutureBuilder<Uint8List?>(
              future: _img,
              builder: (_, snap) {
                if (snap.connectionState != ConnectionState.done) {
                  return const Center(child: CircularProgressIndicator());
                }
                final b = snap.data;
                if (b == null) {
                  return const Center(child: Text('ছবি লোড করা যায়নি।', style: TextStyle(color: Colors.white)));
                }
                return Image.memory(b, fit: BoxFit.contain, gaplessPlayback: true);
              },
            ),
          ),
          Positioned.fill(
            child: Row(children: [
              Expanded(flex: 1, child: GestureDetector(behavior: HitTestBehavior.translucent, onTap: _prev)),
              Expanded(flex: 2, child: GestureDetector(behavior: HitTestBehavior.translucent, onTap: _next)),
            ]),
          ),
          Positioned(
            top: 6,
            left: 10,
            right: 4,
            child: Column(children: [
              Row(children: [
                for (var k = 0; k < widget.stories.length; k++)
                  Expanded(
                    child: Container(
                      height: 3,
                      margin: const EdgeInsets.symmetric(horizontal: 2),
                      decoration: BoxDecoration(
                          color: k <= _i ? Colors.white : Colors.white30, borderRadius: BorderRadius.circular(2)),
                    ),
                  ),
              ]),
              const SizedBox(height: 8),
              Row(children: [
                UserAvatar(uid: '${_s['uid']}', size: 34),
                const SizedBox(width: 8),
                Expanded(
                  child: Text('${_s['name'] ?? ''}',
                      style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
                ),
                if (_mine) IconButton(icon: const Icon(Icons.delete_outline, color: Colors.white), onPressed: _delete),
                IconButton(icon: const Icon(Icons.close, color: Colors.white), onPressed: () => Navigator.pop(context)),
              ]),
            ]),
          ),
          if (caption.isNotEmpty)
            Positioned(
              left: 16,
              right: 16,
              bottom: _mine ? 70 : 28,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(12)),
                child: Text(caption, textAlign: TextAlign.center, style: const TextStyle(color: Colors.white, fontSize: 15)),
              ),
            ),
          if (_mine)
            Positioned(
              left: 0,
              right: 0,
              bottom: 12,
              child: Center(
                child: TextButton.icon(
                  onPressed: _viewers,
                  icon: const Icon(Icons.visibility_outlined, color: Colors.white),
                  label: const Text('কে কে দেখেছে', style: TextStyle(color: Colors.white)),
                ),
              ),
            ),
        ]),
      ),
    );
  }
}
