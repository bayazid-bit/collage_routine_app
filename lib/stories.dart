import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:video_player/video_player.dart';
import 'analytics.dart';
import 'music.dart';
import 'profiles.dart';
import 'story_editor.dart';
import 'story_kit.dart';

/// Stories (like Facebook / Instagram): picture, video (up to 8 s) or text, with fonts, colours, emoji,
/// filters and a song. Cheap by design: the bar reads at most 40 small thumbnails (cached for 3 minutes);
/// the full picture or video is read only when someone opens that story.

Uint8List? _bytesOf(dynamic v) {
  try {
    final s = '$v';
    final i = s.indexOf(',');
    return base64Decode(i >= 0 ? s.substring(i + 1) : s);
  } catch (_) {
    return null;
  }
}

String _ago(dynamic t) {
  if (t is! Timestamp) return 'এইমাত্র';
  final d = DateTime.now().difference(t.toDate());
  if (d.inMinutes < 1) return 'এইমাত্র';
  if (d.inMinutes < 60) return '${d.inMinutes} মিনিট আগে';
  return '${d.inHours} ঘণ্টা আগে';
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

  Future<void> _add() async {
    if (_busy) return;
    final c = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(leading: const Icon(Icons.photo_camera_outlined), title: const Text('ছবি তুলুন'), onTap: () => Navigator.pop(ctx, 'cam')),
          ListTile(leading: const Icon(Icons.photo_library_outlined), title: const Text('গ্যালারি থেকে ছবি'), onTap: () => Navigator.pop(ctx, 'gal')),
          ListTile(leading: const Icon(Icons.videocam_outlined), title: const Text('ভিডিও রেকর্ড করুন'), onTap: () => Navigator.pop(ctx, 'vcam')),
          ListTile(leading: const Icon(Icons.video_library_outlined), title: const Text('গ্যালারি থেকে ভিডিও'), onTap: () => Navigator.pop(ctx, 'vgal')),
          ListTile(leading: const Icon(Icons.text_fields_rounded), title: const Text('শুধু লেখা (রঙিন ব্যাকগ্রাউন্ড)'), onTap: () => Navigator.pop(ctx, 'text')),
        ]),
      ),
    );
    if (c == null || !mounted) return;
    Widget? page;
    try {
      final picker = ImagePicker();
      if (c == 'text') {
        page = const StoryEditorPage(textOnly: true);
      } else if (c == 'cam' || c == 'gal') {
        final f = await picker.pickImage(
            source: c == 'cam' ? ImageSource.camera : ImageSource.gallery, maxWidth: 1600, maxHeight: 1600, imageQuality: 88);
        if (f == null) return;
        page = StoryEditorPage(imageBytes: await f.readAsBytes());
      } else {
        final f = await picker.pickVideo(
            source: c == 'vcam' ? ImageSource.camera : ImageSource.gallery, maxDuration: const Duration(seconds: 30));
        if (f == null) return;
        page = StoryEditorPage(videoFile: File(f.path));
      }
    } catch (_) {
      _say('খোলা যায়নি। অনুমতি বা ফাইল দেখুন।');
      return;
    }
    final w = page;
    if (w == null || !mounted) return;
    final ok = await Navigator.of(context).push<bool>(MaterialPageRoute(fullscreenDialog: true, builder: (_) => w));
    if (ok == true) {
      _say('স্টোরি পোস্ট হয়েছে। ২৪ ঘণ্টা থাকবে।');
      await _load(force: true);
    }
  }

  Future<void> _open(List<Map<String, dynamic>> stories) async {
    await Navigator.of(context).push(MaterialPageRoute(fullscreenDialog: true, builder: (_) => _StoryViewer(stories: stories, me: _me)));
    await _load(force: true);
  }

  Widget _thumb(Map<String, dynamic> s, ColorScheme cs) {
    final bytes = _bytesOf(s['thumb']);
    if (bytes != null && bytes.isNotEmpty) {
      return Stack(fit: StackFit.expand, children: [
        Image.memory(bytes, fit: BoxFit.cover, gaplessPlayback: true),
        if ('${s['kind']}' == 'video')
          const Align(alignment: Alignment.bottomRight, child: Padding(padding: EdgeInsets.all(3), child: Icon(Icons.play_circle_fill, size: 16, color: Colors.white))),
      ]);
    }
    final g = (s['bg'] as List?)?.map((e) => (e as num).toInt()).toList() ?? kStoryGradients[0];
    return Container(
      decoration: BoxDecoration(gradient: LinearGradient(colors: [Color(g[0]), Color(g.length > 1 ? g[1] : g[0])])),
      child: const Icon(Icons.text_fields_rounded, color: Colors.white, size: 22),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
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
                const Text('স্টোরি দিন', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11)),
              ]),
            ),
          ),
          for (final uid in users)
            Builder(builder: (_) {
              final list = byUser[uid]!.reversed.toList(); // oldest first, so they play in order
              final latest = byUser[uid]!.first;
              final allSeen = list.every((s) => _seen.contains(s['_id']));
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
                      child: ClipOval(child: SizedBox(width: 53, height: 53, child: _thumb(latest, cs))),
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

class _StoryViewerState extends State<_StoryViewer> with SingleTickerProviderStateMixin {
  static final Map<String, Uint8List> _imgCache = {};

  late final AnimationController _pc = AnimationController(vsync: this);
  int _i = 0;
  int _gen = 0;
  Uint8List? _img;
  VideoPlayerController? _vc;
  bool _loading = true, _failed = false;

  Map<String, dynamic> get _s => widget.stories[_i];
  bool get _mine => '${_s['uid']}' == widget.me;

  @override
  void initState() {
    super.initState();
    _pc.addStatusListener((st) {
      if (st == AnimationStatus.completed) _next();
    });
    _show();
  }

  @override
  void dispose() {
    _pc.dispose();
    _vc?.dispose();
    StoryAudio.stop();
    super.dispose();
  }

  Future<Uint8List?> _fetchImage(String id) async {
    final hit = _imgCache[id];
    if (hit != null) return hit;
    final d = await FirebaseFirestore.instance.collection('story_images').doc(id).get().timeout(const Duration(seconds: 15));
    final b = _bytesOf(d.data()?['data']);
    if (b != null) {
      if (_imgCache.length > 12) _imgCache.remove(_imgCache.keys.first);
      _imgCache[id] = b;
    }
    return b;
  }

  /// A video is stored in up to 3 pieces. Fetch them once, join them into a file and keep the file for next time.
  Future<File?> _fetchVideo(Map<String, dynamic> s) async {
    final id = '${s['_id']}';
    final f = File('${Directory.systemTemp.path}/story_$id.mp4');
    if (await f.exists() && await f.length() > 0) return f;
    final n = ((s['chunks'] as num?) ?? 1).toInt().clamp(1, 4).toInt();
    final db = FirebaseFirestore.instance;
    final docs = await Future.wait<DocumentSnapshot<Map<String, dynamic>>>([
      for (var k = 0; k < n; k++) db.collection('story_images').doc(k == 0 ? id : '${id}_$k').get(),
    ]).timeout(const Duration(seconds: 30));
    final out = BytesBuilder();
    for (final d in docs) {
      final b = _bytesOf(d.data()?['data']);
      if (b == null) return null;
      out.add(b);
    }
    await f.writeAsBytes(out.takeBytes(), flush: true);
    return f;
  }

  Future<void> _show() async {
    final gen = ++_gen;
    _pc.stop();
    _pc.value = 0;
    StoryAudio.stop();
    final old = _vc;
    _vc = null;
    if (mounted) {
      setState(() {
        _img = null;
        _loading = true;
        _failed = false;
      });
    }
    WidgetsBinding.instance.addPostFrameCallback((_) => old?.dispose());
    final s = _s;
    final kind = '${s['kind'] ?? 'image'}';
    final id = '${s['_id']}';
    final music = MusicTrack.fromMap(s['music']);
    try {
      var dur = const Duration(seconds: 7);
      if (kind == 'image') {
        final b = await _fetchImage(id);
        if (gen != _gen) return;
        if (b == null) throw Exception('no image');
        _img = b;
      } else if (kind == 'video') {
        final f = await _fetchVideo(s);
        if (gen != _gen) return;
        if (f == null) throw Exception('no video');
        final c = VideoPlayerController.file(f);
        await c.initialize();
        if (gen != _gen) {
          c.dispose();
          return;
        }
        await c.setLooping(false);
        await c.setVolume(music != null ? 0 : 1);
        _vc = c;
        final ms = c.value.duration.inMilliseconds;
        dur = Duration(milliseconds: ms.clamp(2000, 10000).toInt());
        await c.play();
      } else {
        dur = const Duration(seconds: 6);
      }
      if (gen != _gen || !mounted) return;
      setState(() => _loading = false);
      _pc.duration = dur;
      _pc.forward(from: 0);
      if (music != null) StoryAudio.play(music.url);
      Analytics.track('view_story', {'kind': kind, 'music': music != null ? 1 : 0});
      _markSeen(id);
    } catch (_) {
      if (gen != _gen || !mounted) return;
      setState(() {
        _loading = false;
        _failed = true;
      });
      _pc.duration = const Duration(seconds: 3);
      _pc.forward(from: 0);
    }
  }

  Future<void> _markSeen(String id) async {
    try {
      final p = await SharedPreferences.getInstance();
      final seen = p.getStringList('seen_stories') ?? <String>[];
      if (seen.contains(id)) return;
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
    } else {
      _show();
    }
  }

  void _hold(bool on) {
    if (on) {
      _pc.stop();
      _vc?.pause();
      StoryAudio.pause();
    } else {
      if (!_loading) _pc.forward();
      _vc?.play();
      StoryAudio.resume();
    }
  }

  Future<void> _viewers() async {
    _hold(true);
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
    _hold(false);
  }

  Future<void> _delete() async {
    _hold(true);
    final id = '${_s['_id']}';
    final chunks = ((_s['chunks'] as num?) ?? 1).toInt();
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
      for (var k = 1; k < chunks; k++) {
        b.delete(db.collection('story_images').doc('${id}_$k'));
      }
      try {
        await b.commit().timeout(const Duration(seconds: 12));
      } catch (_) {}
      if (mounted) Navigator.pop(context);
    } else {
      _hold(false);
    }
  }

  Widget _background(String kind, Map<String, dynamic> s) {
    if (_loading) return const Center(child: CircularProgressIndicator(color: Colors.white));
    if (_failed) return const Center(child: Text('লোড করা যায়নি।', style: TextStyle(color: Colors.white70)));
    final filter = '${s['filter'] ?? 'none'}';
    if (kind == 'text') {
      final g = (s['bg'] as List?)?.map((e) => (e as num).toInt()).toList() ?? kStoryGradients[0];
      return Container(
        decoration: BoxDecoration(
          gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [Color(g[0]), Color(g.length > 1 ? g[1] : g[0])]),
        ),
      );
    }
    if (kind == 'video') {
      final c = _vc;
      if (c == null || !c.value.isInitialized) return const SizedBox();
      return storyFiltered(
        filter,
        FittedBox(
          fit: BoxFit.cover,
          clipBehavior: Clip.hardEdge,
          child: SizedBox(width: c.value.size.width, height: c.value.size.height, child: VideoPlayer(c)),
        ),
      );
    }
    final b = _img;
    if (b == null) return const SizedBox();
    return storyFiltered(filter, Image.memory(b, fit: BoxFit.cover, gaplessPlayback: true));
  }

  @override
  Widget build(BuildContext context) {
    final s = _s;
    final kind = '${s['kind'] ?? 'image'}';
    final overlays = overlaysFrom(s['overlays']);
    final music = MusicTrack.fromMap(s['music']);
    final caption = '${s['caption'] ?? ''}';
    final width = MediaQuery.of(context).size.width;
    return Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(
        child: Stack(children: [
          Center(
            child: AspectRatio(
              aspectRatio: 9 / 16,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: LayoutBuilder(builder: (_, box) {
                  final w = box.maxWidth, h = box.maxHeight;
                  return Stack(children: [
                    Positioned.fill(child: _background(kind, s)),
                    if (!_loading && !_failed)
                      for (final o in overlays) storyPlace(o, w, h, storyOverlayContent(o, w)),
                  ]);
                }),
              ),
            ),
          ),
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.translucent,
              onTapUp: (d) => d.localPosition.dx < width * 0.33 ? _prev() : _next(),
              onLongPressStart: (_) => _hold(true),
              onLongPressEnd: (_) => _hold(false),
            ),
          ),
          Positioned(
            top: 6,
            left: 10,
            right: 4,
            child: Column(children: [
              Row(children: [
                for (var k = 0; k < widget.stories.length; k++)
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 2),
                      child: k == _i
                          ? AnimatedBuilder(
                              animation: _pc,
                              builder: (_, __) => ClipRRect(
                                borderRadius: BorderRadius.circular(2),
                                child: LinearProgressIndicator(
                                    value: _pc.value, minHeight: 3, backgroundColor: Colors.white30, valueColor: const AlwaysStoppedAnimation(Colors.white)),
                              ),
                            )
                          : ClipRRect(
                              borderRadius: BorderRadius.circular(2),
                              child: LinearProgressIndicator(
                                  value: k < _i ? 1 : 0, minHeight: 3, backgroundColor: Colors.white30, valueColor: const AlwaysStoppedAnimation(Colors.white)),
                            ),
                    ),
                  ),
              ]),
              const SizedBox(height: 8),
              Row(children: [
                UserAvatar(uid: '${s['uid']}', size: 34),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('${s['name'] ?? ''}', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
                    Text(_ago(s['createdAt']), style: const TextStyle(color: Colors.white70, fontSize: 11)),
                  ]),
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
              bottom: 74,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(12)),
                child: Text(caption, textAlign: TextAlign.center, style: const TextStyle(color: Colors.white, fontSize: 15)),
              ),
            ),
          if (music != null)
            Positioned(
              left: 14,
              right: 14,
              bottom: 16,
              child: Align(
                alignment: Alignment.centerLeft,
                child: Container(
                  padding: const EdgeInsets.fromLTRB(6, 5, 12, 5),
                  decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(24)),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(14),
                      child: music.art.isEmpty
                          ? const Icon(Icons.music_note, color: Colors.white, size: 24)
                          : Image.network(music.art, width: 28, height: 28, fit: BoxFit.cover, errorBuilder: (_, __, ___) => const Icon(Icons.music_note, color: Colors.white, size: 24)),
                    ),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text('${music.title} · ${music.artist}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontSize: 12)),
                    ),
                  ]),
                ),
              ),
            ),
          if (_mine)
            Positioned(
              right: 10,
              bottom: 10,
              child: TextButton.icon(
                onPressed: _viewers,
                icon: const Icon(Icons.visibility_outlined, color: Colors.white),
                label: const Text('কে দেখেছে', style: TextStyle(color: Colors.white)),
              ),
            ),
        ]),
      ),
    );
  }
}
