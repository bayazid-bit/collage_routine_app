import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:video_compress/video_compress.dart';
import 'package:video_player/video_player.dart';
import 'analytics.dart';
import 'file_host.dart';
import 'music.dart';
import 'profiles.dart';
import 'story_kit.dart';

/// Create a story, Instagram style: a picture, a video (up to 1 minute) or a coloured text page.
/// Tools (right side): text, stickers, draw, filters, sound, music, timeline.
///  * Tap an item to select it: resize with the slider or the corner handle, rotate, copy, delete.
///  * Timeline: trim the video with the frame strip, and choose when each text / sticker / song shows.
///  * Pinch and drag the picture or video itself to zoom and move it.
class StoryEditorPage extends StatefulWidget {
  final Uint8List? imageBytes;
  final File? videoFile;
  final bool textOnly;
  const StoryEditorPage({super.key, this.imageBytes, this.videoFile, this.textOnly = false});
  @override
  State<StoryEditorPage> createState() => _StoryEditorPageState();
}

class _StoryEditorPageState extends State<StoryEditorPage> {
  final List<StoryOverlay> _ov = [];
  int _sel = -1;
  final List<StoryStroke> _strokes = [];
  StoryStroke? _cur;
  bool _drawing = false;
  int _penColor = 0xFFFFFFFF;
  double _penWidth = 6;
  bool _dragging = false, _overBin = false;
  String _filter = 'none';
  bool _showFilters = false;
  MusicTrack? _music;
  int _bg = 0;
  double _gScale = 1, _gRot = 0;

  // the picture / video itself
  double _mScale = 1, _mX = 0, _mY = 0, _mStartScale = 1;
  bool _contain = false;

  // video
  VideoPlayerController? _vc;
  double _videoSec = 0, _start = 0, _len = 8;
  bool _seeking = false;
  final List<Uint8List> _frames = [];

  // sound and length
  double _vol = 1, _mvol = 1;
  int _imgDur = 7;
  bool _timeline = false;

  bool _posting = false;
  String _status = '';
  double? _progress;

  bool get _isVideo => widget.videoFile != null;
  double get _clip => _isVideo ? _len : _imgDur.toDouble();

  @override
  void initState() {
    super.initState();
    if (_isVideo) _initVideo();
    if (widget.textOnly) {
      _ov.add(StoryOverlay(text: 'এখানে লিখুন', y: .45, scale: 1.2));
      _sel = 0;
    }
  }

  @override
  void dispose() {
    _vc?.removeListener(_loop);
    _vc?.dispose();
    StoryAudio.stop();
    super.dispose();
  }

  void _say(String t) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(t)));
  }

  // ───────────────────────────────────────────── video

  Future<void> _initVideo() async {
    try {
      final c = VideoPlayerController.file(widget.videoFile!);
      await c.initialize();
      await c.setLooping(false);
      await c.setVolume(_vol);
      final d = c.value.duration.inMilliseconds / 1000.0;
      if (!mounted) {
        c.dispose();
        return;
      }
      setState(() {
        _vc = c;
        _videoSec = d;
        _len = math.min(kStoryMaxSeconds.toDouble(), d);
        _start = 0;
      });
      c.addListener(_loop);
      await c.play();
      _makeFrames();
    } catch (_) {
      _say('ভিডিও খোলা যায়নি।');
    }
  }

  /// A strip of small pictures for the timeline.
  Future<void> _makeFrames() async {
    const n = 8;
    for (var i = 0; i < n; i++) {
      if (!mounted) return;
      try {
        final Uint8List? b = await VideoCompress.getByteThumbnail(widget.videoFile!.path, quality: 25, position: (_videoSec * 1000 * i / n).round());
        if (b != null && b.isNotEmpty && mounted) setState(() => _frames.add(b));
      } catch (_) {}
    }
  }

  void _loop() {
    final c = _vc;
    if (c == null || !c.value.isInitialized || _seeking) return;
    final pos = c.value.position.inMilliseconds / 1000.0;
    if (pos >= _start + _len - 0.05 || pos < _start - 0.3) {
      _seeking = true;
      c.seekTo(Duration(milliseconds: (_start * 1000).round())).then((_) {
        _seeking = false;
        c.play();
      });
    }
  }

  // ───────────────────────────────────────────── adding things

  Future<void> _addText([int? index]) async {
    final r = await showModalBottomSheet<StoryOverlay>(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xEE111111),
      builder: (_) => _TextSheet(initial: index == null ? null : _ov[index]),
    );
    if (r == null || r.text.trim().isEmpty) return;
    setState(() {
      if (index == null) {
        _ov.add(r);
        _sel = _ov.length - 1;
      } else {
        r.a = _ov[index].a;
        r.b = _ov[index].b;
        _ov[index] = r;
      }
    });
  }

  Future<void> _addEmoji() async {
    final e = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: const Color(0xEE111111),
      builder: (_) => SafeArea(
        child: GridView.count(
          crossAxisCount: 8,
          shrinkWrap: true,
          padding: const EdgeInsets.all(12),
          children: [for (final e in kStoryEmojis) InkWell(onTap: () => Navigator.pop(context, e), child: Center(child: Text(e, style: const TextStyle(fontSize: 28))))],
        ),
      ),
    );
    if (e != null) {
      setState(() {
        _ov.add(StoryOverlay(kind: 'emoji', text: e, y: .45));
        _sel = _ov.length - 1;
      });
    }
  }

  Future<int?> _pickStart(MusicTrack t) async {
    var s = 0.0;
    final maxStart = math.max(1.0, t.dur - 15.0);
    StoryAudio.play(t.url, start: 0);
    final r = await showModalBottomSheet<int>(
      context: context,
      backgroundColor: const Color(0xEE111111),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              const Text('গান কোথা থেকে শুরু হবে?', style: TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.bold)),
              Slider(value: s, min: 0, max: maxStart, onChanged: (v) => setS(() => s = v), onChangeEnd: (v) => StoryAudio.play(t.url, start: v.round())),
              Text('${s.round() ~/ 60}:${(s.round() % 60).toString().padLeft(2, '0')} থেকে', style: const TextStyle(color: Colors.white70)),
              const SizedBox(height: 8),
              SizedBox(width: double.infinity, child: FilledButton(onPressed: () => Navigator.pop(ctx, s.round()), child: const Text('ঠিক আছে'))),
            ]),
          ),
        ),
      ),
    );
    StoryAudio.stop();
    return r;
  }

  Future<void> _pickMusic() async {
    var t = await pickMusic(context);
    if (t == null) return;
    if (t.full) {
      final s = await _pickStart(t);
      t = t.withStart(s ?? 0);
    }
    final m = t;
    setState(() {
      _music = m;
      _ov.removeWhere((o) => o.kind == 'music');
      _ov.add(StoryOverlay(kind: 'music', text: m.title, font: m.artist, style: m.art, x: .5, y: .18));
      _sel = _ov.length - 1;
    });
  }

  Future<void> _soundSheet() async {
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: const Color(0xEE111111),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              const Text('সাউন্ড', style: TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.bold)),
              if (_isVideo) ...[
                const SizedBox(height: 8),
                Row(children: [
                  Icon(_vol == 0 ? Icons.volume_off : Icons.volume_up, color: Colors.white70),
                  Expanded(
                    child: Slider(
                      value: _vol,
                      onChanged: (v) {
                        setS(() => _vol = v);
                        setState(() {});
                        _vc?.setVolume(v);
                      },
                    ),
                  ),
                  SizedBox(width: 38, child: Text('${(_vol * 100).round()}%', style: const TextStyle(color: Colors.white70, fontSize: 12))),
                ]),
                const Text('ভিডিওর আসল সাউন্ড', style: TextStyle(color: Colors.white54, fontSize: 12)),
              ],
              if (_music != null) ...[
                const SizedBox(height: 8),
                Row(children: [
                  const Icon(Icons.music_note, color: Colors.white70),
                  Expanded(child: Slider(value: _mvol, onChanged: (v) => setS(() => _mvol = v))),
                  SizedBox(width: 38, child: Text('${(_mvol * 100).round()}%', style: const TextStyle(color: Colors.white70, fontSize: 12))),
                ]),
                const Text('গানের ভলিউম', style: TextStyle(color: Colors.white54, fontSize: 12)),
              ],
              const SizedBox(height: 8),
              const Text('দর্শক স্টোরি দেখার সময় নিজে মিউট/আনমিউট করতে পারবে।', textAlign: TextAlign.center, style: TextStyle(color: Colors.white38, fontSize: 11)),
            ]),
          ),
        ),
      ),
    );
  }

  // ───────────────────────────────────────────── drawing

  void _drawStart(Offset p, double w, double h) {
    final s = StoryStroke(_penColor, _penWidth);
    s.pts.addAll([p.dx / w, p.dy / h]);
    setState(() => _cur = s);
  }

  void _drawMove(Offset p, double w, double h) {
    final s = _cur;
    if (s == null) return;
    final x = (p.dx / w).clamp(0.0, 1.0).toDouble(), y = (p.dy / h).clamp(0.0, 1.0).toDouble();
    final n = s.pts.length;
    if (n >= 2 && (s.pts[n - 2] - x).abs() < 0.004 && (s.pts[n - 1] - y).abs() < 0.004) return;
    setState(() => s.pts.addAll([x, y]));
  }

  void _drawEnd() {
    final s = _cur;
    if (s == null) return;
    setState(() {
      _strokes.add(s);
      _cur = null;
    });
  }

  // ───────────────────────────────────────────── posting

  void _prog(double p) {
    if (mounted) setState(() => _progress = p.clamp(0.0, 1.0).toDouble());
  }

  Future<void> _post() async {
    if (_posting) return;
    final u = FirebaseAuth.instance.currentUser;
    if (u == null) return;
    if (widget.textOnly && _ov.where((o) => o.kind == 'text' && o.text.trim().isNotEmpty).isEmpty) {
      _say('কিছু লিখুন।');
      return;
    }
    setState(() {
      _posting = true;
      _status = 'প্রস্তুত করা হচ্ছে...';
      _drawing = false;
      _progress = null;
      _sel = -1;
    });
    try {
      final db = FirebaseFirestore.instance;
      final name = (await ProfileService.mine()).name;
      final ref = db.collection('stories').doc();
      final exp = Timestamp.fromDate(DateTime.now().add(const Duration(hours: 24)));
      var thumb = '';
      var kind = 'text';
      String? url;
      final media = <String, String>{}; // only used when the file host cannot be reached (pictures)

      if (widget.imageBytes != null) {
        kind = 'image';
        final p = await compute(prepStoryImageHosted, widget.imageBytes!);
        thumb = 'data:image/jpeg;base64,${base64Encode(p['thumb']!)}';
        if (mounted) setState(() => _status = 'আপলোড হচ্ছে...');
        url = await FileHost.uploadBytes(p['hd']!, 'story.jpg', onProgress: _prog);
        if (url == null) media[ref.id] = 'data:image/jpeg;base64,${base64Encode(p['small']!)}';
      } else if (_isVideo) {
        kind = 'video';
        await _vc?.pause();
        final f = widget.videoFile!;
        final size = await f.length();
        final needsTrim = _start > 0.3 || (_videoSec - _len) > 0.5;
        var up = f;
        if (needsTrim || size > 40 * 1024 * 1024) {
          if (mounted) setState(() => _status = 'ভিডিও প্রস্তুত হচ্ছে... (এক মিনিটের ভিডিওতে একটু সময় লাগে)');
          final info = await VideoCompress.compressVideo(
            f.path,
            quality: VideoQuality.MediumQuality,
            deleteOrigin: false,
            startTime: needsTrim ? _start.floor() : null,
            duration: needsTrim ? _len.ceil() : null,
            includeAudio: true,
            frameRate: 30,
          );
          final c = info?.file;
          if (c == null) throw Exception('compress');
          up = c;
        }
        if (mounted) setState(() => _status = 'ভিডিও আপলোড হচ্ছে...');
        url = await FileHost.uploadFile(up, name: 'story.mp4', onProgress: _prog);
        if (url == null) {
          _say('ভিডিও আপলোড হয়নি। ইন্টারনেট দেখে আবার চেষ্টা করুন।');
          if (mounted) setState(() => _posting = false);
          return;
        }
        try {
          final Uint8List? tb = await VideoCompress.getByteThumbnail(f.path, quality: 50);
          if (tb != null && tb.isNotEmpty) {
            final t = await compute(prepStoryThumb, tb);
            if (t.isNotEmpty) thumb = 'data:image/jpeg;base64,${base64Encode(t)}';
          }
        } catch (_) {}
      }

      var strokes = _strokes.map((s) => s.toMap()).toList();
      final total = _strokes.fold<int>(0, (a, s) => a + s.pts.length);
      if (total > 6000) {
        strokes = _strokes.map((s) => StoryStroke(s.color, s.width, [for (var i = 0; i + 1 < s.pts.length; i += 4) ...[s.pts[i], s.pts[i + 1]]]).toMap()).toList();
      }

      if (mounted) setState(() {
        _status = 'প্রকাশ হচ্ছে...';
        _progress = null;
      });
      final b = db.batch();
      b.set(ref, {
        'uid': u.uid,
        'name': name,
        'kind': kind,
        'thumb': thumb,
        if (url != null) 'url': url,
        'caption': '',
        'filter': _filter,
        'overlays': _ov.where((o) => o.text.trim().isNotEmpty).map((o) => o.toMap()).toList(),
        if (strokes.isNotEmpty) 'draw': strokes,
        if (_music != null) 'music': _music!.toMap(),
        if (widget.textOnly) 'bg': kStoryGradients[_bg % kStoryGradients.length],
        'dur': _clip.ceil(),
        'vol': double.parse(_vol.toStringAsFixed(2)),
        'mvol': double.parse(_mvol.toStringAsFixed(2)),
        if (!widget.textOnly && (_mScale != 1 || _mX != 0 || _mY != 0)) ...{'bgS': double.parse(_mScale.toStringAsFixed(3)), 'bgX': double.parse(_mX.toStringAsFixed(3)), 'bgY': double.parse(_mY.toStringAsFixed(3))},
        if (_contain) 'fit': 'contain',
        'chunks': 1,
        'createdAt': FieldValue.serverTimestamp(),
        'expiresAt': exp, // leaves the story bar after 24 hours; the story itself stays in the owner's archive
      });
      media.forEach((id, data) => b.set(db.collection('story_images').doc(id), {'data': data, 'uid': u.uid, 'expiresAt': exp}));
      await b.commit().timeout(const Duration(seconds: 30));
      Analytics.track('post_story', {'kind': kind, 'music': _music != null ? 1 : 0, 'items': _ov.length, 'draw': _strokes.isNotEmpty ? 1 : 0, 'secs': _clip.ceil()});
      if (mounted) Navigator.pop(context, true);
    } catch (_) {
      _say('স্টোরি পোস্ট করা যায়নি। ইন্টারনেট দেখে আবার চেষ্টা করুন।');
      if (mounted) setState(() => _posting = false);
    }
  }

  // ───────────────────────────────────────────── canvas

  Widget _handle(int i, double w, double h) {
    final o = _ov[i];
    final sel = i == _sel;
    Widget content = storyOverlayContent(o, w);
    if (sel) {
      content = Stack(clipBehavior: Clip.none, children: [
        Container(padding: const EdgeInsets.all(5), decoration: BoxDecoration(border: Border.all(color: Colors.white70, width: 1.2), borderRadius: BorderRadius.circular(6)), child: content),
        Positioned(
          right: -13,
          bottom: -13,
          child: GestureDetector(
            onPanUpdate: (d) => setState(() => o.scale = (o.scale + (d.delta.dx + d.delta.dy) / 110).clamp(0.4, 4.0).toDouble()),
            child: const CircleAvatar(radius: 12, backgroundColor: Colors.white, child: Icon(Icons.open_in_full, size: 14, color: Colors.black)),
          ),
        ),
      ]);
    }
    return GestureDetector(
      onTap: () => setState(() => _sel = i),
      onDoubleTap: () {
        if (o.kind == 'text') _addText(i);
        if (o.kind == 'music') _pickMusic();
      },
      onScaleStart: (d) {
        _gScale = o.scale;
        _gRot = o.rot;
        setState(() {
          _sel = i;
          _dragging = true;
        });
      },
      onScaleUpdate: (d) {
        setState(() {
          o.x = (o.x + d.focalPointDelta.dx / w).clamp(0.02, 0.98).toDouble();
          o.y = (o.y + d.focalPointDelta.dy / h).clamp(0.02, 0.98).toDouble();
          if (d.pointerCount >= 2) {
            o.scale = (_gScale * d.scale).clamp(0.4, 4.0).toDouble();
            o.rot = _gRot + d.rotation;
          }
          _overBin = o.y > 0.9;
        });
      },
      onScaleEnd: (d) {
        final del = _overBin;
        setState(() {
          _dragging = false;
          _overBin = false;
          if (del) _removeAt(i);
        });
      },
      child: content,
    );
  }

  void _removeAt(int i) {
    final removed = _ov.removeAt(i);
    if (removed.kind == 'music') {
      _music = null;
      StoryAudio.stop();
    }
    _sel = -1;
  }

  Widget _media(double w, double h) {
    Widget m;
    if (widget.imageBytes != null) {
      m = Image.memory(widget.imageBytes!, fit: _contain ? BoxFit.contain : BoxFit.cover, width: w, height: h);
    } else if (_vc != null && _vc!.value.isInitialized) {
      m = FittedBox(
        fit: _contain ? BoxFit.contain : BoxFit.cover,
        clipBehavior: Clip.hardEdge,
        child: SizedBox(width: _vc!.value.size.width, height: _vc!.value.size.height, child: VideoPlayer(_vc!)),
      );
    } else {
      return const Center(child: CircularProgressIndicator());
    }
    m = storyFiltered(_filter, m);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => setState(() => _sel = -1),
      onScaleStart: (d) => _mStartScale = _mScale,
      onScaleUpdate: (d) => setState(() {
        _mScale = (_mStartScale * d.scale).clamp(1.0, 4.0).toDouble();
        _mX = (_mX + d.focalPointDelta.dx / w).clamp(-1.0, 1.0).toDouble();
        _mY = (_mY + d.focalPointDelta.dy / h).clamp(-1.0, 1.0).toDouble();
      }),
      child: Container(
        color: Colors.black,
        child: Transform(alignment: Alignment.center, transform: Matrix4.identity()..translate(_mX * w, _mY * h)..scale(_mScale), child: m),
      ),
    );
  }

  Widget _canvas(double w, double h) {
    Widget bg;
    if (widget.textOnly) {
      final g = kStoryGradients[_bg % kStoryGradients.length];
      bg = GestureDetector(
        onTap: () => setState(() => _sel = -1),
        child: Container(decoration: BoxDecoration(gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [Color(g[0]), Color(g[1])]))),
      );
    } else {
      bg = _media(w, h);
    }
    final strokes = [..._strokes, if (_cur != null) _cur!];
    return ClipRRect(
      borderRadius: BorderRadius.circular(16),
      child: Stack(children: [
        Positioned.fill(child: bg),
        Positioned.fill(child: IgnorePointer(child: CustomPaint(painter: StoryDrawPainter(strokes)))),
        IgnorePointer(
          ignoring: _drawing,
          child: Stack(children: [for (var i = 0; i < _ov.length; i++) storyPlace(_ov[i], w, h, _handle(i, w, h))]),
        ),
        if (_drawing)
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onPanStart: (d) => _drawStart(d.localPosition, w, h),
              onPanUpdate: (d) => _drawMove(d.localPosition, w, h),
              onPanEnd: (_) => _drawEnd(),
              onTapUp: (d) {
                _drawStart(d.localPosition, w, h);
                _drawEnd();
              },
            ),
          ),
        if (_dragging)
          Positioned(
            bottom: 14,
            left: 0,
            right: 0,
            child: Center(child: CircleAvatar(radius: _overBin ? 30 : 24, backgroundColor: _overBin ? Colors.red : Colors.black54, child: const Icon(Icons.delete, color: Colors.white))),
          ),
      ]),
    );
  }

  Widget _tool(IconData icon, String tip, VoidCallback onTap, {bool on = false}) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Tooltip(
          message: tip,
          child: InkWell(
            onTap: _posting ? null : onTap,
            customBorder: const CircleBorder(),
            child: Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(color: on ? Colors.white : Colors.black54, shape: BoxShape.circle),
              child: Icon(icon, color: on ? Colors.black : Colors.white, size: 21),
            ),
          ),
        ),
      );

  // ───────────────────────────────────────────── panels

  Widget _selectionBar() {
    final o = _ov[_sel];
    return Container(
      color: const Color(0xEE111111),
      padding: const EdgeInsets.fromLTRB(10, 4, 10, 4),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Row(children: [
          const Icon(Icons.photo_size_select_large, color: Colors.white70, size: 20),
          Expanded(child: Slider(value: o.scale.clamp(0.4, 4.0).toDouble(), min: 0.4, max: 4, onChanged: (v) => setState(() => o.scale = v))),
          const Icon(Icons.rotate_right, color: Colors.white70, size: 20),
          Expanded(child: Slider(value: o.rot.clamp(-math.pi, math.pi).toDouble(), min: -math.pi, max: math.pi, onChanged: (v) => setState(() => o.rot = v))),
        ]),
        Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
          if (o.kind == 'text') TextButton.icon(onPressed: () => _addText(_sel), icon: const Icon(Icons.edit, size: 18), label: const Text('এডিট')),
          TextButton.icon(
            onPressed: () => setState(() {
              final c = o.copy()..x = (o.x + .06).clamp(0.05, 0.95).toDouble()..y = (o.y + .06).clamp(0.05, 0.95).toDouble();
              if (o.kind == 'music') return;
              _ov.add(c);
              _sel = _ov.length - 1;
            }),
            icon: const Icon(Icons.copy_rounded, size: 18),
            label: const Text('কপি'),
          ),
          TextButton.icon(onPressed: () => setState(() => _removeAt(_sel)), icon: const Icon(Icons.delete_outline, size: 18, color: Colors.redAccent), label: const Text('মুছুন', style: TextStyle(color: Colors.redAccent))),
        ]),
      ]),
    );
  }

  Widget _mediaZoomBar() => Container(
        color: const Color(0xAA000000),
        padding: const EdgeInsets.symmetric(horizontal: 10),
        child: Row(children: [
          const Icon(Icons.zoom_in, color: Colors.white70),
          Expanded(child: Slider(value: _mScale, min: 1, max: 4, onChanged: (v) => setState(() => _mScale = v))),
          IconButton(
            tooltip: _contain ? 'পুরো পর্দা ভরুন' : 'পুরোটা দেখান',
            onPressed: () => setState(() => _contain = !_contain),
            icon: Icon(_contain ? Icons.fit_screen : Icons.crop_free, color: _contain ? Colors.amber : Colors.white70),
          ),
          IconButton(tooltip: 'রিসেট', onPressed: () => setState(() {
                _mScale = 1;
                _mX = 0;
                _mY = 0;
                _contain = false;
              }), icon: const Icon(Icons.restart_alt, color: Colors.white70)),
        ]),
      );

  String _label(StoryOverlay o) => o.kind == 'text' ? 'Aa ${o.text}' : (o.kind == 'emoji' ? o.text : '♪ ${o.text}');

  Widget _timelinePanel() {
    final clip = math.max(1.0, _clip);
    return Container(
      color: const Color(0xF0111111),
      constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.36),
      padding: const EdgeInsets.fromLTRB(12, 6, 12, 6),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          const Icon(Icons.timeline, color: Colors.white70, size: 18),
          const SizedBox(width: 6),
          const Text('টাইমলাইন', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
          const Spacer(),
          Text('${clip.toStringAsFixed(1)} সেকেন্ড', style: const TextStyle(color: Colors.white70, fontSize: 12)),
          IconButton(visualDensity: VisualDensity.compact, onPressed: () => setState(() => _timeline = false), icon: const Icon(Icons.keyboard_arrow_down, color: Colors.white70)),
        ]),
        if (_isVideo && _videoSec > 0) ...[
          SizedBox(
            height: 44,
            child: LayoutBuilder(builder: (_, box) {
              final w = box.maxWidth;
              final l = (_start / _videoSec).clamp(0.0, 1.0).toDouble(), r = ((_start + _len) / _videoSec).clamp(0.0, 1.0).toDouble();
              return ClipRRect(
                borderRadius: BorderRadius.circular(6),
                child: Stack(children: [
                  Row(children: [for (final f in _frames) Expanded(child: Image.memory(f, fit: BoxFit.cover, height: 44, gaplessPlayback: true)), if (_frames.isEmpty) Expanded(child: Container(color: Colors.white12))]),
                  Positioned(left: 0, top: 0, bottom: 0, width: w * l, child: Container(color: Colors.black.withValues(alpha: .65))),
                  Positioned(left: w * r, top: 0, bottom: 0, right: 0, child: Container(color: Colors.black.withValues(alpha: .65))),
                  Positioned(left: w * l, top: 0, bottom: 0, width: w * (r - l), child: Container(decoration: BoxDecoration(border: Border.all(color: Colors.amber, width: 2)))),
                  if (_vc != null)
                    ValueListenableBuilder<VideoPlayerValue>(
                      valueListenable: _vc!,
                      builder: (_, v, __) {
                        final f = (v.position.inMilliseconds / 1000.0 / _videoSec).clamp(0.0, 1.0).toDouble();
                        return Positioned(left: w * f, top: 0, bottom: 0, child: Container(width: 2, color: Colors.white));
                      },
                    ),
                ]),
              );
            }),
          ),
          RangeSlider(
            values: RangeValues(_start.clamp(0.0, _videoSec).toDouble(), (_start + _len).clamp(0.0, _videoSec).toDouble()),
            min: 0,
            max: _videoSec,
            onChanged: (v) {
              var s = v.start, e = v.end;
              if (e - s > kStoryMaxSeconds) {
                if ((s - _start).abs() > (e - (_start + _len)).abs()) {
                  e = s + kStoryMaxSeconds;
                } else {
                  s = e - kStoryMaxSeconds;
                }
              }
              if (e - s < 1) return;
              setState(() {
                _start = s;
                _len = e - s;
              });
            },
            onChangeEnd: (v) => _vc?.seekTo(Duration(milliseconds: (_start * 1000).round())),
          ),
          Text('ক্লিপ: ${_start.toStringAsFixed(1)}s → ${(_start + _len).toStringAsFixed(1)}s   (সর্বোচ্চ $kStoryMaxSeconds সেকেন্ড)', style: const TextStyle(color: Colors.white54, fontSize: 11)),
        ] else ...[
          Row(children: [
            const Text('স্টোরি কতক্ষণ থাকবে', style: TextStyle(color: Colors.white70, fontSize: 12)),
            const SizedBox(width: 8),
            for (final s in const [5, 7, 10, 15, 30])
              Padding(
                padding: const EdgeInsets.only(right: 6),
                child: ChoiceChip(label: Text('${s}s'), selected: _imgDur == s, onSelected: (_) => setState(() => _imgDur = s), visualDensity: VisualDensity.compact),
              ),
          ]),
        ],
        const SizedBox(height: 4),
        const Text('কোন লেখা/স্টিকার/গান কখন দেখাবে', style: TextStyle(color: Colors.white54, fontSize: 11)),
        Flexible(
          child: _ov.isEmpty
              ? const Padding(padding: EdgeInsets.all(8), child: Text('লেখা বা স্টিকার যোগ করলে এখানে সময় ঠিক করতে পারবেন।', style: TextStyle(color: Colors.white38, fontSize: 12)))
              : ListView(shrinkWrap: true, children: [
                  for (var i = 0; i < _ov.length; i++)
                    Row(children: [
                      GestureDetector(
                        onTap: () => setState(() => _sel = i),
                        child: Container(
                          width: 84,
                          padding: const EdgeInsets.symmetric(vertical: 6),
                          child: Text(_label(_ov[i]), maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: i == _sel ? Colors.amber : Colors.white, fontSize: 12)),
                        ),
                      ),
                      Expanded(
                        child: RangeSlider(
                          values: RangeValues(_ov[i].a.clamp(0.0, clip).toDouble(), (_ov[i].b < 0 ? clip : _ov[i].b).clamp(0.0, clip).toDouble()),
                          min: 0,
                          max: clip,
                          onChanged: (v) => setState(() {
                            _ov[i].a = v.start;
                            _ov[i].b = v.end >= clip - 0.05 ? -1 : v.end;
                          }),
                        ),
                      ),
                    ]),
                ]),
        ),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final showSel = _sel >= 0 && _sel < _ov.length && !_drawing && !_timeline;
    return Scaffold(
      backgroundColor: Colors.black,
      resizeToAvoidBottomInset: false,
      body: SafeArea(
        child: Column(children: [
          Expanded(
            child: Stack(children: [
              Center(child: AspectRatio(aspectRatio: 9 / 16, child: AbsorbPointer(absorbing: _posting, child: LayoutBuilder(builder: (_, box) => _canvas(box.maxWidth, box.maxHeight))))),
              Positioned(left: 6, top: 6, child: IconButton(style: IconButton.styleFrom(backgroundColor: Colors.black54), icon: const Icon(Icons.close, color: Colors.white), onPressed: _posting ? null : () => Navigator.pop(context, false))),
              if (!_drawing)
                Positioned(
                  right: 8,
                  top: 6,
                  bottom: 6,
                  child: SingleChildScrollView(
                    child: Column(children: [
                      _tool(Icons.text_fields_rounded, 'লেখা', () => _addText()),
                      _tool(Icons.emoji_emotions_outlined, 'স্টিকার', _addEmoji),
                      _tool(Icons.gesture_rounded, 'আঁকুন', () => setState(() => _drawing = true)),
                      if (!widget.textOnly) _tool(Icons.auto_awesome, 'ফিল্টার', () => setState(() => _showFilters = !_showFilters), on: _showFilters || _filter != 'none'),
                      if (widget.textOnly) _tool(Icons.palette_outlined, 'রং', () => setState(() => _bg++)),
                      _tool(Icons.music_note_rounded, 'গান', _pickMusic, on: _music != null),
                      if (_isVideo || _music != null) _tool(Icons.volume_up_rounded, 'সাউন্ড', _soundSheet, on: _vol < 1 || _mvol < 1),
                      _tool(Icons.timeline, 'টাইমলাইন', () => setState(() => _timeline = !_timeline), on: _timeline),
                    ]),
                  ),
                ),
              if (_drawing)
                Positioned(
                  right: 8,
                  top: 6,
                  child: Column(children: [
                    TextButton(style: TextButton.styleFrom(backgroundColor: Colors.white, foregroundColor: Colors.black, shape: const StadiumBorder()), onPressed: () => setState(() => _drawing = false), child: const Text('শেষ')),
                    _tool(Icons.undo_rounded, 'আনডু', () => setState(() {
                          if (_strokes.isNotEmpty) _strokes.removeLast();
                        })),
                  ]),
                ),
            ]),
          ),
          if (_drawing)
            Column(mainAxisSize: MainAxisSize.min, children: [
              SizedBox(
                height: 44,
                child: ListView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.symmetric(horizontal: 12), children: [
                  for (final c in kStoryColors)
                    GestureDetector(
                      onTap: () => setState(() => _penColor = c),
                      child: Container(
                        width: 30,
                        height: 30,
                        margin: const EdgeInsets.only(right: 10, top: 7, bottom: 7),
                        decoration: BoxDecoration(color: Color(c), shape: BoxShape.circle, border: Border.all(color: _penColor == c ? Colors.amber : Colors.white54, width: _penColor == c ? 3 : 1)),
                      ),
                    ),
                ]),
              ),
              Slider(value: _penWidth, min: 2, max: 24, onChanged: (v) => setState(() => _penWidth = v)),
            ]),
          if (_showFilters && !widget.textOnly && !_drawing && !_timeline)
            SizedBox(
              height: 46,
              child: ListView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.symmetric(horizontal: 8), children: [
                for (final e in kStoryFilters.entries)
                  Padding(padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6), child: ChoiceChip(label: Text(e.value), selected: _filter == e.key, onSelected: (_) => setState(() => _filter = e.key))),
              ]),
            ),
          if (showSel) _selectionBar() else if (!widget.textOnly && !_drawing && !_timeline) _mediaZoomBar(),
          if (_timeline && !_drawing) _timelinePanel(),
          if (!_drawing)
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 6, 14, 12),
              child: _posting
                  ? Column(children: [LinearProgressIndicator(value: _progress), const SizedBox(height: 8), Text('$_status${_progress != null ? '  ${(_progress! * 100).round()}%' : ''}', style: const TextStyle(color: Colors.white70))])
                  : Row(children: [
                      Expanded(
                        child: InkWell(
                          onTap: _post,
                          borderRadius: BorderRadius.circular(30),
                          child: Container(
                            height: 48,
                            decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(30)),
                            child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                              UserAvatar(uid: FirebaseAuth.instance.currentUser?.uid ?? '', size: 30),
                              const SizedBox(width: 10),
                              const Text('আপনার স্টোরি', style: TextStyle(color: Colors.black, fontWeight: FontWeight.bold, fontSize: 15)),
                            ]),
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      InkWell(onTap: _post, customBorder: const CircleBorder(), child: const CircleAvatar(radius: 24, backgroundColor: Color(0xFF3B82F6), child: Icon(Icons.arrow_forward_rounded, color: Colors.white))),
                    ]),
            ),
        ]),
      ),
    );
  }
}

/// Bottom sheet to write or edit one text: font, colour and style.
class _TextSheet extends StatefulWidget {
  final StoryOverlay? initial;
  const _TextSheet({this.initial});
  @override
  State<_TextSheet> createState() => _TextSheetState();
}

class _TextSheetState extends State<_TextSheet> {
  late final TextEditingController _c = TextEditingController(text: widget.initial?.text ?? '');
  late String _font = widget.initial?.font ?? 'sans-serif';
  late String _style = widget.initial?.style ?? 'plain';
  late int _color = widget.initial?.color ?? 0xFFFFFFFF;

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final o = widget.initial;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(
              controller: _c,
              autofocus: true,
              maxLines: 4,
              minLines: 1,
              textAlign: TextAlign.center,
              onChanged: (_) => setState(() {}),
              style: TextStyle(fontFamily: _font, fontSize: 24, color: Color(_color), fontWeight: FontWeight.w600),
              decoration: const InputDecoration(border: InputBorder.none, hintText: 'এখানে লিখুন', hintStyle: TextStyle(color: Colors.white38)),
            ),
            const SizedBox(height: 6),
            SizedBox(
              height: 42,
              child: ListView(scrollDirection: Axis.horizontal, children: [
                for (final e in kStoryFonts.entries)
                  Padding(padding: const EdgeInsets.only(right: 6), child: ChoiceChip(label: Text(e.key, style: TextStyle(fontFamily: e.value)), selected: _font == e.value, onSelected: (_) => setState(() => _font = e.value))),
              ]),
            ),
            SizedBox(
              height: 42,
              child: ListView(scrollDirection: Axis.horizontal, children: [
                for (final e in kStoryStyles.entries) Padding(padding: const EdgeInsets.only(right: 6), child: ChoiceChip(label: Text(e.value), selected: _style == e.key, onSelected: (_) => setState(() => _style = e.key))),
              ]),
            ),
            const SizedBox(height: 6),
            SizedBox(
              height: 40,
              child: ListView(scrollDirection: Axis.horizontal, children: [
                for (final c in kStoryColors)
                  GestureDetector(
                    onTap: () => setState(() => _color = c),
                    child: Container(
                      width: 32,
                      height: 32,
                      margin: const EdgeInsets.only(right: 10, top: 4, bottom: 4),
                      decoration: BoxDecoration(color: Color(c), shape: BoxShape.circle, border: Border.all(color: _color == c ? Colors.amber : Colors.white54, width: _color == c ? 3 : 1)),
                    ),
                  ),
              ]),
            ),
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                onPressed: () => Navigator.pop(context, StoryOverlay(kind: 'text', text: _c.text.trim(), x: o?.x ?? .5, y: o?.y ?? .5, scale: o?.scale ?? 1, rot: o?.rot ?? 0, font: _font, style: _style, color: _color)),
                child: const Text('ঠিক আছে'),
              ),
            ),
          ]),
        ),
      ),
    );
  }
}
