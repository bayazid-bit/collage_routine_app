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
import 'music.dart';
import 'profiles.dart';
import 'story_kit.dart';

/// Create a story, Instagram style: a picture, a short video (up to 8 seconds) or a coloured text page.
/// Right-hand tools: text (fonts, colours, styles), stickers (emoji), draw, filters, music.
/// Drag with one finger, pinch to resize and turn, drag onto the bin to delete. Returns true when posted.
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

  VideoPlayerController? _vc;
  double _videoSec = 0, _start = 0, _len = 8;
  bool _seeking = false;

  bool _posting = false;
  String _status = '';

  @override
  void initState() {
    super.initState();
    if (widget.videoFile != null) _initVideo();
    if (widget.textOnly) _ov.add(StoryOverlay(text: 'এখানে লিখুন', y: .45, scale: 1.2, style: 'plain'));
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

  Future<void> _initVideo() async {
    try {
      final c = VideoPlayerController.file(widget.videoFile!);
      await c.initialize();
      await c.setLooping(false);
      await c.setVolume(0);
      final d = c.value.duration.inMilliseconds / 1000.0;
      if (!mounted) {
        c.dispose();
        return;
      }
      setState(() {
        _vc = c;
        _videoSec = d;
        _len = math.min(8.0, d);
        _start = 0;
      });
      c.addListener(_loop);
      await c.play();
    } catch (_) {
      _say('ভিডিও খোলা যায়নি।');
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
      } else {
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
          children: [
            for (final e in kStoryEmojis) InkWell(onTap: () => Navigator.pop(context, e), child: Center(child: Text(e, style: const TextStyle(fontSize: 28)))),
          ],
        ),
      ),
    );
    if (e != null) setState(() => _ov.add(StoryOverlay(kind: 'emoji', text: e, y: .45)));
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
              Slider(
                value: s,
                min: 0,
                max: maxStart,
                onChanged: (v) => setS(() => s = v),
                onChangeEnd: (v) => StoryAudio.play(t.url, start: v.round()),
              ),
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
      _ov.add(StoryOverlay(kind: 'music', text: m.title, font: m.artist, style: m.art, x: .5, y: .18, scale: 1));
    });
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
    });
    try {
      final db = FirebaseFirestore.instance;
      final name = (await ProfileService.mine()).name;
      final ref = db.collection('stories').doc();
      final exp = Timestamp.fromDate(DateTime.now().add(const Duration(hours: 24)));
      var thumb = '';
      var kind = 'text';
      var chunks = 1;
      var durSec = 0;
      final media = <String, String>{};

      if (widget.imageBytes != null) {
        kind = 'image';
        final p = await compute(prepStoryImage, widget.imageBytes!);
        thumb = 'data:image/jpeg;base64,${base64Encode(p['thumb']!)}';
        media[ref.id] = 'data:image/jpeg;base64,${base64Encode(p['full']!)}';
      } else if (widget.videoFile != null) {
        kind = 'video';
        await _vc?.pause();
        if (mounted) setState(() => _status = 'ভিডিও ছোট করা হচ্ছে...');
        final info = await VideoCompress.compressVideo(
          widget.videoFile!.path,
          quality: VideoQuality.LowQuality,
          deleteOrigin: false,
          startTime: _start.floor(),
          duration: _len.ceil(),
          includeAudio: true,
          frameRate: 24,
        );
        final f = info?.file;
        if (f == null) throw Exception('compress');
        final bytes = await f.readAsBytes();
        const chunk = 600 * 1024;
        if (bytes.length > chunk * 3) {
          _say('ভিডিওটি এখনো বড়। ছোট বা কম নড়াচড়ার অংশ বেছে নিন।');
          if (mounted) setState(() => _posting = false);
          return;
        }
        chunks = (bytes.length / chunk).ceil();
        for (var k = 0; k < chunks; k++) {
          final part = bytes.sublist(k * chunk, math.min(bytes.length, (k + 1) * chunk));
          media[k == 0 ? ref.id : '${ref.id}_$k'] = 'data:video/mp4;base64,${base64Encode(part)}';
        }
        durSec = _len.ceil();
        try {
          final Uint8List? tb = await VideoCompress.getByteThumbnail(widget.videoFile!.path, quality: 50);
          if (tb != null && tb.isNotEmpty) {
            final t = await compute(prepStoryThumb, tb);
            if (t.isNotEmpty) thumb = 'data:image/jpeg;base64,${base64Encode(t)}';
          }
        } catch (_) {}
      }

      // keep the drawing small enough for one document
      var strokes = _strokes.map((s) => s.toMap()).toList();
      var total = _strokes.fold<int>(0, (a, s) => a + s.pts.length);
      if (total > 6000) {
        strokes = _strokes.map((s) => StoryStroke(s.color, s.width, [for (var i = 0; i + 1 < s.pts.length; i += 4) ...[s.pts[i], s.pts[i + 1]]]).toMap()).toList();
      }

      if (mounted) setState(() => _status = 'আপলোড হচ্ছে...');
      final b = db.batch();
      b.set(ref, {
        'uid': u.uid,
        'name': name,
        'kind': kind,
        'thumb': thumb,
        'caption': '',
        'filter': _filter,
        'overlays': _ov.where((o) => o.text.trim().isNotEmpty).map((o) => o.toMap()).toList(),
        if (strokes.isNotEmpty) 'draw': strokes,
        if (_music != null) 'music': _music!.toMap(),
        if (widget.textOnly) 'bg': kStoryGradients[_bg % kStoryGradients.length],
        if (kind == 'video') 'dur': durSec,
        'chunks': chunks,
        'createdAt': FieldValue.serverTimestamp(),
        'expiresAt': exp,
      });
      media.forEach((id, data) => b.set(db.collection('story_images').doc(id), {'data': data, 'uid': u.uid, 'expiresAt': exp}));
      await b.commit().timeout(const Duration(seconds: 75));
      Analytics.track('post_story', {'kind': kind, 'music': _music != null ? 1 : 0, 'items': _ov.length, 'draw': _strokes.isNotEmpty ? 1 : 0});
      if (mounted) Navigator.pop(context, true);
    } catch (_) {
      _say('স্টোরি পোস্ট করা যায়নি। ইন্টারনেট দেখে আবার চেষ্টা করুন।');
      if (mounted) setState(() => _posting = false);
    }
  }

  // ───────────────────────────────────────────── drawing the screen

  Widget _handle(int i, double w, double h) {
    final o = _ov[i];
    return GestureDetector(
      onTap: () {
        if (o.kind == 'text') _addText(i);
        if (o.kind == 'music') _pickMusic();
      },
      onScaleStart: (d) {
        _gScale = o.scale;
        _gRot = o.rot;
        setState(() => _dragging = true);
      },
      onScaleUpdate: (d) {
        setState(() {
          o.x = (o.x + d.focalPointDelta.dx / w).clamp(0.02, 0.98).toDouble();
          o.y = (o.y + d.focalPointDelta.dy / h).clamp(0.02, 0.98).toDouble();
          if (d.pointerCount >= 2) {
            o.scale = (_gScale * d.scale).clamp(0.4, 4.0).toDouble();
            o.rot = _gRot + d.rotation;
          }
          _overBin = o.y > 0.88;
        });
      },
      onScaleEnd: (d) {
        final del = _overBin;
        setState(() {
          _dragging = false;
          _overBin = false;
          if (del) {
            final removed = _ov.removeAt(i);
            if (removed.kind == 'music') {
              _music = null;
              StoryAudio.stop();
            }
          }
        });
      },
      child: storyOverlayContent(o, w),
    );
  }

  Widget _canvas(double w, double h) {
    Widget bg;
    if (widget.textOnly) {
      final g = kStoryGradients[_bg % kStoryGradients.length];
      bg = GestureDetector(
        onTap: () => setState(() => _bg++),
        child: Container(decoration: BoxDecoration(gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [Color(g[0]), Color(g[1])]))),
      );
    } else if (widget.imageBytes != null) {
      bg = storyFiltered(_filter, Image.memory(widget.imageBytes!, fit: BoxFit.cover, width: w, height: h));
    } else if (_vc != null && _vc!.value.isInitialized) {
      bg = storyFiltered(
        _filter,
        FittedBox(fit: BoxFit.cover, clipBehavior: Clip.hardEdge, child: SizedBox(width: _vc!.value.size.width, height: _vc!.value.size.height, child: VideoPlayer(_vc!))),
      );
    } else {
      bg = const Center(child: CircularProgressIndicator());
    }
    final strokes = [..._strokes, if (_cur != null) _cur!];
    return ClipRRect(
      borderRadius: BorderRadius.circular(16),
      child: Stack(children: [
        Positioned.fill(child: bg),
        Positioned.fill(child: CustomPaint(painter: StoryDrawPainter(strokes))),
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
            child: Center(
              child: CircleAvatar(radius: _overBin ? 30 : 24, backgroundColor: _overBin ? Colors.red : Colors.black54, child: const Icon(Icons.delete, color: Colors.white)),
            ),
          ),
      ]),
    );
  }

  Widget _tool(IconData icon, String tip, VoidCallback onTap, {bool on = false}) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 5),
        child: Tooltip(
          message: tip,
          child: InkWell(
            onTap: _posting ? null : onTap,
            customBorder: const CircleBorder(),
            child: Container(
              width: 42,
              height: 42,
              decoration: BoxDecoration(color: on ? Colors.white : Colors.black54, shape: BoxShape.circle),
              child: Icon(icon, color: on ? Colors.black : Colors.white, size: 22),
            ),
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final video = widget.videoFile != null;
    return Scaffold(
      backgroundColor: Colors.black,
      resizeToAvoidBottomInset: false,
      body: SafeArea(
        child: Column(children: [
          Expanded(
            child: Stack(children: [
              Center(
                child: AspectRatio(
                  aspectRatio: 9 / 16,
                  child: AbsorbPointer(absorbing: _posting, child: LayoutBuilder(builder: (_, box) => _canvas(box.maxWidth, box.maxHeight))),
                ),
              ),
              Positioned(
                left: 6,
                top: 6,
                child: IconButton(
                  style: IconButton.styleFrom(backgroundColor: Colors.black54),
                  icon: const Icon(Icons.close, color: Colors.white),
                  onPressed: _posting ? null : () => Navigator.pop(context, false),
                ),
              ),
              if (!_drawing)
                Positioned(
                  right: 8,
                  top: 6,
                  child: Column(children: [
                    _tool(Icons.text_fields_rounded, 'লেখা', () => _addText()),
                    _tool(Icons.emoji_emotions_outlined, 'স্টিকার', _addEmoji),
                    _tool(Icons.gesture_rounded, 'আঁকুন', () => setState(() => _drawing = true)),
                    if (!widget.textOnly) _tool(Icons.auto_awesome, 'ফিল্টার', () => setState(() => _showFilters = !_showFilters), on: _showFilters || _filter != 'none'),
                    if (widget.textOnly) _tool(Icons.palette_outlined, 'রং', () => setState(() => _bg++)),
                    _tool(Icons.music_note_rounded, 'গান', _pickMusic, on: _music != null),
                  ]),
                ),
              if (_drawing)
                Positioned(
                  right: 8,
                  top: 6,
                  child: Column(children: [
                    TextButton(
                      style: TextButton.styleFrom(backgroundColor: Colors.white, foregroundColor: Colors.black, shape: const StadiumBorder()),
                      onPressed: () => setState(() => _drawing = false),
                      child: const Text('শেষ'),
                    ),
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
          if (_showFilters && !widget.textOnly && !_drawing)
            SizedBox(
              height: 46,
              child: ListView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.symmetric(horizontal: 8), children: [
                for (final e in kStoryFilters.entries)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
                    child: ChoiceChip(label: Text(e.value), selected: _filter == e.key, onSelected: (_) => setState(() => _filter = e.key)),
                  ),
              ]),
            ),
          if (video && _videoSec > 8.2 && !_drawing)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Row(children: [
                const Icon(Icons.content_cut, color: Colors.white70, size: 18),
                Expanded(
                  child: Slider(
                    value: _start.clamp(0.0, _videoSec - _len).toDouble(),
                    min: 0,
                    max: math.max(0.1, _videoSec - _len),
                    onChanged: (v) => setState(() => _start = v),
                    onChangeEnd: (v) => _vc?.seekTo(Duration(milliseconds: (v * 1000).round())),
                  ),
                ),
                Text('${_start.toStringAsFixed(1)}s → ${(_start + _len).toStringAsFixed(1)}s', style: const TextStyle(color: Colors.white70, fontSize: 12)),
              ]),
            ),
          if (!_drawing)
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 6, 14, 12),
              child: _posting
                  ? Column(children: [const LinearProgressIndicator(), const SizedBox(height: 8), Text(_status, style: const TextStyle(color: Colors.white70))])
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
                      InkWell(
                        onTap: _post,
                        customBorder: const CircleBorder(),
                        child: const CircleAvatar(radius: 24, backgroundColor: Color(0xFF3B82F6), child: Icon(Icons.arrow_forward_rounded, color: Colors.white)),
                      ),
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
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: ChoiceChip(label: Text(e.key, style: TextStyle(fontFamily: e.value)), selected: _font == e.value, onSelected: (_) => setState(() => _font = e.value)),
                  ),
              ]),
            ),
            SizedBox(
              height: 42,
              child: ListView(scrollDirection: Axis.horizontal, children: [
                for (final e in kStoryStyles.entries)
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: ChoiceChip(label: Text(e.value), selected: _style == e.key, onSelected: (_) => setState(() => _style = e.key)),
                  ),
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
                onPressed: () => Navigator.pop(
                  context,
                  StoryOverlay(kind: 'text', text: _c.text.trim(), x: o?.x ?? .5, y: o?.y ?? .5, scale: o?.scale ?? 1, rot: o?.rot ?? 0, font: _font, style: _style, color: _color),
                ),
                child: const Text('ঠিক আছে'),
              ),
            ),
          ]),
        ),
      ),
    );
  }
}
