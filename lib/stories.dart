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
import 'chat.dart';
import 'file_host.dart';
import 'music.dart';
import 'profiles.dart';
import 'story_editor.dart';
import 'story_kit.dart';

/// Stories, Instagram style: picture, video (up to 8 s) or text page, with fonts, colours, emoji, drawing,
/// filters and music. The bar reads at most 40 small thumbnails (cached for 3 minutes); the full picture or
/// video is read only when someone opens that story.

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
          ListTile(leading: const Icon(Icons.history), title: const Text('আমার স্টোরি আর্কাইভ'), onTap: () => Navigator.pop(ctx, 'archive')),
        ]),
      ),
    );
    if (c == null || !mounted) return;
    if (c == 'archive') {
      await Navigator.of(context).push(MaterialPageRoute(builder: (_) => const StoryArchivePage()));
      return;
    }
    Widget? page;
    try {
      final picker = ImagePicker();
      if (c == 'text') {
        page = const StoryEditorPage(textOnly: true);
      } else if (c == 'cam' || c == 'gal') {
        final f = await picker.pickImage(source: c == 'cam' ? ImageSource.camera : ImageSource.gallery, maxWidth: 1600, maxHeight: 1600, imageQuality: 88);
        if (f == null) return;
        page = StoryEditorPage(imageBytes: await f.readAsBytes());
      } else {
        final f = await picker.pickVideo(source: c == 'vcam' ? ImageSource.camera : ImageSource.gallery, maxDuration: const Duration(seconds: 30));
        if (f == null) return;
        page = StoryEditorPage(videoFile: File(f.path));
      }
    } catch (_) {
      _say('খোলা যায়নি। অনুমতি বা ফাইল দেখুন।');
      return;
    }
    final w = page;
    if (!mounted) return;
    final ok = await Navigator.of(context).push<bool>(MaterialPageRoute(fullscreenDialog: true, builder: (_) => w));
    if (ok == true) {
      _say('স্টোরি পোস্ট হয়েছে। ২৪ ঘণ্টা থাকবে।');
      await _load(force: true);
    }
  }

  Widget _thumb(Map<String, dynamic> s) {
    final bytes = _bytesOf(s['thumb']);
    if (bytes != null && bytes.isNotEmpty) {
      return Stack(fit: StackFit.expand, children: [
        Image.memory(bytes, fit: BoxFit.cover, gaplessPlayback: true),
        if ('${s['kind']}' == 'video') const Align(alignment: Alignment.bottomRight, child: Padding(padding: EdgeInsets.all(3), child: Icon(Icons.play_circle_fill, size: 16, color: Colors.white))),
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
    // my story first, then people with new stories, then the ones you have already seen
    bool seenAll(String u) => byUser[u]!.every((s) => _seen.contains(s['_id']));
    final users = byUser.keys.toList()
      ..sort((a, b) {
        if (a == _me) return -1;
        if (b == _me) return 1;
        final sa = seenAll(a) ? 1 : 0, sb = seenAll(b) ? 1 : 0;
        return sa.compareTo(sb);
      });
    final groups = [for (final u in users) byUser[u]!.reversed.toList()]; // oldest first inside a person
    return SizedBox(
      height: 108,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.fromLTRB(10, 10, 10, 6),
        children: [
          GestureDetector(
            onTap: _add,
            onLongPress: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const StoryArchivePage())),
            child: SizedBox(
              width: 74,
              child: Column(children: [
                Stack(clipBehavior: Clip.none, children: [
                  Container(
                    width: 60,
                    height: 60,
                    decoration: BoxDecoration(shape: BoxShape.circle, color: cs.primaryContainer),
                    child: _busy ? const Padding(padding: EdgeInsets.all(16), child: CircularProgressIndicator(strokeWidth: 2)) : UserAvatar(uid: _me, size: 60),
                  ),
                  Positioned(
                    right: -2,
                    bottom: -2,
                    child: Container(
                      width: 22,
                      height: 22,
                      decoration: BoxDecoration(color: const Color(0xFF3B82F6), shape: BoxShape.circle, border: Border.all(color: cs.surface, width: 2)),
                      child: const Icon(Icons.add, size: 15, color: Colors.white),
                    ),
                  ),
                ]),
                const SizedBox(height: 5),
                const Text('স্টোরি দিন', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11)),
              ]),
            ),
          ),
          for (var gi = 0; gi < users.length; gi++)
            Builder(builder: (_) {
              final uid = users[gi];
              final latest = byUser[uid]!.first;
              final all = seenAll(uid);
              return GestureDetector(
                onTap: () async {
                  await Navigator.of(context).push(MaterialPageRoute(fullscreenDialog: true, builder: (_) => _StoryViewer(groups: groups, start: gi, me: _me)));
                  await _load(force: true);
                },
                child: SizedBox(
                  width: 74,
                  child: Column(children: [
                    Container(
                      width: 62,
                      height: 62,
                      padding: const EdgeInsets.all(2.5),
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        gradient: all ? null : const LinearGradient(colors: [Color(0xFFF59E0B), Color(0xFFEF4444), Color(0xFFD946EF)], begin: Alignment.topRight, end: Alignment.bottomLeft),
                        border: all ? Border.all(color: cs.outlineVariant, width: 2) : null,
                      ),
                      child: Container(
                        padding: const EdgeInsets.all(2),
                        decoration: BoxDecoration(color: cs.surface, shape: BoxShape.circle),
                        child: ClipOval(child: SizedBox(width: 52, height: 52, child: _thumb(latest))),
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(uid == _me ? 'আপনার স্টোরি' : '${latest['name'] ?? ''}', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11, fontWeight: all ? FontWeight.normal : FontWeight.w600)),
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
  final List<List<Map<String, dynamic>>> groups;
  final int start;
  final String me;
  const _StoryViewer({required this.groups, required this.start, required this.me});
  @override
  State<_StoryViewer> createState() => _StoryViewerState();
}

class _StoryViewerState extends State<_StoryViewer> with SingleTickerProviderStateMixin {
  static final Map<String, Uint8List> _imgCache = {};

  late final AnimationController _pc = AnimationController(vsync: this);
  final _replyCtl = TextEditingController();
  final _replyFocus = FocusNode();
  late int _g = widget.start;
  int _i = 0;
  int _gen = 0;
  Uint8List? _img;
  String? _netUrl;
  double _curDur = 7;
  bool _muted = false;
  VideoPlayerController? _vc;
  bool _loading = true, _failed = false, _sending = false;
  String _burst = '';

  List<Map<String, dynamic>> get _group => widget.groups[_g];
  Map<String, dynamic> get _s => _group[_i];
  bool get _mine => '${_s['uid']}' == widget.me;

  @override
  void initState() {
    super.initState();
    _pc.addStatusListener((st) {
      if (st == AnimationStatus.completed) _next();
    });
    _replyFocus.addListener(() => _hold(_replyFocus.hasFocus));
    SharedPreferences.getInstance().then((p) {
      _muted = p.getBool('story_muted') ?? false; // sound is ON unless the viewer chose to mute
      if (mounted) _show();
    });
  }

  @override
  void dispose() {
    _pc.dispose();
    _vc?.dispose();
    _replyCtl.dispose();
    _replyFocus.dispose();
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
        _netUrl = null;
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
      final url = '${s['url'] ?? ''}';
      final hosted = isHostedUrl(url);
      final vol = ((s['vol'] as num?) ?? (music != null ? 0 : 1)).toDouble();
      final mvol = ((s['mvol'] as num?) ?? 1).toDouble();
      var dur = Duration(seconds: ((s['dur'] as num?) ?? 7).toInt().clamp(3, 60).toInt());
      if (kind == 'image') {
        if (hosted) {
          _netUrl = url;
          if (mounted) await precacheImage(NetworkImage(url), context);
          if (gen != _gen) return;
        } else {
          final b = await _fetchImage(id);
          if (gen != _gen) return;
          if (b == null) throw Exception('no image');
          _img = b;
        }
      } else if (kind == 'video') {
        VideoPlayerController c;
        if (hosted) {
          c = VideoPlayerController.networkUrl(Uri.parse(url));
        } else {
          final f = await _fetchVideo(s);
          if (gen != _gen) return;
          if (f == null) throw Exception('no video');
          c = VideoPlayerController.file(f);
        }
        await c.initialize();
        if (gen != _gen) {
          c.dispose();
          return;
        }
        await c.setLooping(false);
        await c.setVolume(_muted ? 0.0 : vol);
        _vc = c;
        final ms = c.value.duration.inMilliseconds;
        dur = Duration(milliseconds: ms.clamp(2000, 61000).toInt());
        await c.play();
      } else {
        dur = Duration(seconds: ((s['dur'] as num?) ?? 6).toInt().clamp(3, 60).toInt());
      }
      if (gen != _gen || !mounted) return;
      setState(() => _loading = false);
      _pc.duration = dur;
      _pc.forward(from: 0);
      _curDur = dur.inMilliseconds / 1000.0;
      if (music != null) StoryAudio.play(music.url, start: music.start, volume: _muted ? 0.0 : mvol);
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
        FirebaseFirestore.instance.collection('stories').doc(id).collection('views').doc(widget.me).set({'name': name, 'time': FieldValue.serverTimestamp()}).then((_) {}, onError: (_) {});
      }
    } catch (_) {}
  }

  void _next() {
    if (_i < _group.length - 1) {
      _i++;
    } else if (_g < widget.groups.length - 1) {
      _g++;
      _i = 0;
    } else {
      if (mounted) Navigator.pop(context);
      return;
    }
    _show();
  }

  void _prev() {
    if (_i > 0) {
      _i--;
    } else if (_g > 0) {
      _g--;
      _i = 0;
    }
    _show();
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

  Future<void> _reply(String text, {bool quick = false}) async {
    final t = text.trim();
    if (t.isEmpty || _sending || _mine) return;
    setState(() => _sending = true);
    final owner = '${_s['uid']}';
    final thumb = '${_s['thumb'] ?? ''}';
    try {
      final p = await ProfileService.get(owner);
      final ok = await ChatService.sendDirect(p, t, storyThumb: thumb.isEmpty ? null : thumb);
      if (mounted) {
        if (ok) {
          _replyCtl.clear();
          _replyFocus.unfocus();
          if (quick) {
            setState(() => _burst = t);
            Future.delayed(const Duration(milliseconds: 1100), () {
              if (mounted) setState(() => _burst = '');
            });
          } else {
            ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('রিপ্লাই পাঠানো হয়েছে'), duration: Duration(seconds: 2)));
          }
          Analytics.track('story_reply', {'quick': quick ? 1 : 0});
        } else {
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('পাঠানো যায়নি। ইন্টারনেট দেখুন।')));
        }
      }
    } catch (_) {}
    if (mounted) setState(() => _sending = false);
  }

  Future<void> _toggleMute() async {
    setState(() => _muted = !_muted);
    final s = _s;
    final music = MusicTrack.fromMap(s['music']);
    final vol = ((s['vol'] as num?) ?? (music != null ? 0 : 1)).toDouble();
    final mvol = ((s['mvol'] as num?) ?? 1).toDouble();
    _vc?.setVolume(_muted ? 0.0 : vol);
    StoryAudio.setVolume(_muted ? 0.0 : mvol);
    final p = await SharedPreferences.getInstance();
    await p.setBool('story_muted', _muted);
  }

  Future<void> _viewers() async {
    _hold(true);
    try {
      final s = await FirebaseFirestore.instance.collection('stories').doc('${_s['_id']}').collection('views').orderBy('time', descending: true).limit(100).get().timeout(const Duration(seconds: 10));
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
      final hostedUrl = '${_s['url'] ?? ''}';
      if (hostedUrl.isNotEmpty) FileHost.delete(hostedUrl); // only works when a Catbox userhash is set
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

  Widget _background(String kind, Map<String, dynamic> s, double w, double h) {
    if (_loading) return const Center(child: CircularProgressIndicator(color: Colors.white));
    if (_failed) return const Center(child: Text('লোড করা যায়নি।', style: TextStyle(color: Colors.white70)));
    final filter = '${s['filter'] ?? 'none'}';
    if (kind == 'text') {
      final g = (s['bg'] as List?)?.map((e) => (e as num).toInt()).toList() ?? kStoryGradients[0];
      return Container(decoration: BoxDecoration(gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [Color(g[0]), Color(g.length > 1 ? g[1] : g[0])])));
    }
    final fit = '${s['fit']}' == 'contain' ? BoxFit.contain : BoxFit.cover;
    final bgS = ((s['bgS'] as num?) ?? 1).toDouble(), bgX = ((s['bgX'] as num?) ?? 0).toDouble(), bgY = ((s['bgY'] as num?) ?? 0).toDouble();
    Widget m;
    if (kind == 'video') {
      final c = _vc;
      if (c == null || !c.value.isInitialized) return const SizedBox();
      m = FittedBox(fit: fit, clipBehavior: Clip.hardEdge, child: SizedBox(width: c.value.size.width, height: c.value.size.height, child: VideoPlayer(c)));
    } else if (_netUrl != null) {
      m = Image.network(_netUrl!, fit: fit, width: w, height: h, gaplessPlayback: true, errorBuilder: (_, __, ___) => const Center(child: Icon(Icons.broken_image, color: Colors.white54, size: 50)));
    } else {
      final b = _img;
      if (b == null) return const SizedBox();
      m = Image.memory(b, fit: fit, width: w, height: h, gaplessPlayback: true);
    }
    return Container(
      color: Colors.black,
      child: Transform(alignment: Alignment.center, transform: Matrix4.identity()..translate(bgX * w, bgY * h)..scale(bgS), child: storyFiltered(filter, m)),
    );
  }

  Widget _replyBar() {
    const quick = ['❤️', '🔥', '😂', '😮', '👏', '😢'];
    return Container(
      color: Colors.black,
      padding: const EdgeInsets.fromLTRB(10, 6, 10, 10),
      child: SafeArea(
        top: false,
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
            for (final e in quick) GestureDetector(onTap: () => _reply(e, quick: true), child: Padding(padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2), child: Text(e, style: const TextStyle(fontSize: 26)))),
          ]),
          const SizedBox(height: 6),
          Row(children: [
            Expanded(
              child: TextField(
                controller: _replyCtl,
                focusNode: _replyFocus,
                style: const TextStyle(color: Colors.white),
                textInputAction: TextInputAction.send,
                onSubmitted: (v) => _reply(v),
                decoration: InputDecoration(
                  isDense: true,
                  hintText: '${_s['name'] ?? ''} কে রিপ্লাই দিন...',
                  hintStyle: const TextStyle(color: Colors.white54),
                  contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                  enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(30), borderSide: const BorderSide(color: Colors.white54)),
                  focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(30), borderSide: const BorderSide(color: Colors.white)),
                ),
              ),
            ),
            const SizedBox(width: 6),
            IconButton(
              onPressed: _sending ? null : () => _reply(_replyCtl.text),
              icon: _sending ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white)) : const Icon(Icons.send_rounded, color: Colors.white),
            ),
          ]),
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = _s;
    final kind = '${s['kind'] ?? 'image'}';
    final overlays = overlaysFrom(s['overlays']);
    final strokes = strokesFrom(s['draw']);
    final music = MusicTrack.fromMap(s['music']);
    final hasMusicSticker = overlays.any((o) => o.kind == 'music');
    final caption = '${s['caption'] ?? ''}';
    final width = MediaQuery.of(context).size.width;
    return Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(
        child: Column(children: [
          Expanded(
            child: GestureDetector(
              onVerticalDragEnd: (d) {
                if ((d.primaryVelocity ?? 0) > 350) Navigator.pop(context);
              },
              child: Stack(children: [
                Center(
                  child: AspectRatio(
                    aspectRatio: 9 / 16,
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(12),
                      child: LayoutBuilder(builder: (_, box) {
                        final w = box.maxWidth, h = box.maxHeight;
                        return Stack(children: [
                          Positioned.fill(child: _background(kind, s, w, h)),
                          if (!_loading && !_failed) ...[
                            if (strokes.isNotEmpty) Positioned.fill(child: CustomPaint(painter: StoryDrawPainter(strokes))),
                            Positioned.fill(
                              child: AnimatedBuilder(
                                animation: _pc,
                                builder: (_, __) {
                                  final t = _pc.value * _curDur; // items show only inside their timeline window
                                  return Stack(children: [for (final o in overlays) if (o.visibleAt(t)) storyPlace(o, w, h, storyOverlayContent(o, w))]);
                                },
                              ),
                            ),
                          ],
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
                      for (var k = 0; k < _group.length; k++)
                        Expanded(
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 2),
                            child: k == _i
                                ? AnimatedBuilder(
                                    animation: _pc,
                                    builder: (_, __) => ClipRRect(borderRadius: BorderRadius.circular(2), child: LinearProgressIndicator(value: _pc.value, minHeight: 3, backgroundColor: Colors.white30, valueColor: const AlwaysStoppedAnimation(Colors.white))),
                                  )
                                : ClipRRect(borderRadius: BorderRadius.circular(2), child: LinearProgressIndicator(value: k < _i ? 1 : 0, minHeight: 3, backgroundColor: Colors.white30, valueColor: const AlwaysStoppedAnimation(Colors.white))),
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
                      if (kind == 'video' || music != null) IconButton(tooltip: _muted ? 'সাউন্ড চালু করুন' : 'মিউট করুন', icon: Icon(_muted ? Icons.volume_off_rounded : Icons.volume_up_rounded, color: Colors.white), onPressed: _toggleMute),
                      if (_mine) IconButton(icon: const Icon(Icons.delete_outline, color: Colors.white), onPressed: _delete),
                      IconButton(icon: const Icon(Icons.close, color: Colors.white), onPressed: () => Navigator.pop(context)),
                    ]),
                  ]),
                ),
                if (caption.isNotEmpty)
                  Positioned(
                    left: 16,
                    right: 16,
                    bottom: 20,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                      decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(12)),
                      child: Text(caption, textAlign: TextAlign.center, style: const TextStyle(color: Colors.white, fontSize: 15)),
                    ),
                  ),
                if (music != null && !hasMusicSticker)
                  Positioned(
                    left: 14,
                    bottom: 14,
                    child: Container(
                      padding: const EdgeInsets.fromLTRB(10, 6, 12, 6),
                      decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(24)),
                      child: Row(mainAxisSize: MainAxisSize.min, children: [
                        const Icon(Icons.music_note, color: Colors.white, size: 18),
                        const SizedBox(width: 6),
                        ConstrainedBox(constraints: const BoxConstraints(maxWidth: 220), child: Text('${music.title} · ${music.artist}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontSize: 12))),
                      ]),
                    ),
                  ),
                if (_mine)
                  Positioned(
                    right: 10,
                    bottom: 10,
                    child: TextButton.icon(onPressed: _viewers, icon: const Icon(Icons.visibility_outlined, color: Colors.white), label: const Text('কে দেখেছে', style: TextStyle(color: Colors.white))),
                  ),
                if (_burst.isNotEmpty)
                  Center(
                    child: TweenAnimationBuilder<double>(
                      key: ValueKey(_burst),
                      tween: Tween(begin: 0.0, end: 1.0),
                      duration: const Duration(milliseconds: 900),
                      builder: (_, v, child) => Opacity(opacity: (1 - v).clamp(0.0, 1.0).toDouble(), child: Transform.translate(offset: Offset(0, -120 * v), child: Transform.scale(scale: 1 + v, child: child))),
                      child: Text(_burst, style: const TextStyle(fontSize: 70)),
                    ),
                  ),
              ]),
            ),
          ),
          if (!_mine) _replyBar(),
        ]),
      ),
    );
  }
}

/// Everything you ever posted. Stories leave the story bar after 24 hours but stay here, because the pictures and videos
/// are kept on the file host.
class StoryArchivePage extends StatefulWidget {
  const StoryArchivePage({super.key});
  @override
  State<StoryArchivePage> createState() => _StoryArchivePageState();
}

class _StoryArchivePageState extends State<StoryArchivePage> {
  List<Map<String, dynamic>> _items = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final me = FirebaseAuth.instance.currentUser?.uid ?? '';
    try {
      final s = await FirebaseFirestore.instance.collection('stories').where('uid', isEqualTo: me).limit(150).get().timeout(const Duration(seconds: 12));
      _items = s.docs.map((d) => <String, dynamic>{...d.data(), '_id': d.id}).toList()
        ..sort((a, b) {
          final ta = a['createdAt'] is Timestamp ? (a['createdAt'] as Timestamp).millisecondsSinceEpoch : 0;
          final tb = b['createdAt'] is Timestamp ? (b['createdAt'] as Timestamp).millisecondsSinceEpoch : 0;
          return tb.compareTo(ta);
        });
    } catch (_) {}
    if (mounted) setState(() => _loading = false);
  }

  String _date(dynamic t) {
    if (t is! Timestamp) return '';
    final d = t.toDate();
    return '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}';
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final me = FirebaseAuth.instance.currentUser?.uid ?? '';
    return Scaffold(
      appBar: AppBar(title: const Text('আমার স্টোরি আর্কাইভ')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _items.isEmpty
              ? Center(child: Text('এখনো কোনো স্টোরি নেই', style: TextStyle(color: cs.outline)))
              : GridView.builder(
                  padding: const EdgeInsets.all(8),
                  gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: 3, mainAxisSpacing: 6, crossAxisSpacing: 6, childAspectRatio: 0.62),
                  itemCount: _items.length,
                  itemBuilder: (_, i) {
                    final s = _items[i];
                    final bytes = _bytesOf(s['thumb']);
                    final g = (s['bg'] as List?)?.map((e) => (e as num).toInt()).toList() ?? kStoryGradients[0];
                    return InkWell(
                      onTap: () async {
                        await Navigator.of(context).push(MaterialPageRoute(fullscreenDialog: true, builder: (_) => _StoryViewer(groups: [for (final x in _items) [x]], start: i, me: me)));
                        _load();
                      },
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(10),
                        child: Stack(fit: StackFit.expand, children: [
                          if (bytes != null && bytes.isNotEmpty) Image.memory(bytes, fit: BoxFit.cover) else Container(decoration: BoxDecoration(gradient: LinearGradient(colors: [Color(g[0]), Color(g.length > 1 ? g[1] : g[0])])), child: const Icon(Icons.text_fields_rounded, color: Colors.white)),
                          Positioned(left: 0, right: 0, bottom: 0, child: Container(color: Colors.black54, padding: const EdgeInsets.symmetric(vertical: 3, horizontal: 6), child: Row(children: [
                            if ('${s['kind']}' == 'video') const Icon(Icons.videocam, color: Colors.white, size: 13),
                            if ('${s['kind']}' == 'video') const SizedBox(width: 3),
                            Expanded(child: Text(_date(s['createdAt']), style: const TextStyle(color: Colors.white, fontSize: 10))),
                          ]))),
                        ]),
                      ),
                    );
                  },
                ),
    );
  }
}
