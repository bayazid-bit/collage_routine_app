import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'package:audioplayers/audioplayers.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:gal/gal.dart';
import 'package:image/image.dart' as img;
import 'package:share_plus/share_plus.dart';
import 'package:video_player/video_player.dart';
import 'file_host.dart';

/// Everything is stored inside Firestore (the free plan has no file storage), so one attachment can be at most this big.
const kMaxFileBytes = 600 * 1024;
const kMaxVoiceSeconds = 120;

img.Image _fit(img.Image s, int side) {
  if (s.width <= side && s.height <= side) return s;
  return s.width >= s.height ? img.copyResize(s, width: side) : img.copyResize(s, height: side);
}

/// Background job: shrink a chat picture so it fits one document, plus a small preview picture.
Map<String, Uint8List> prepChatImage(Uint8List bytes) {
  final decoded = img.decodeImage(bytes);
  if (decoded == null) throw const FormatException('bad image');
  final src = img.bakeOrientation(decoded);
  var side = 1280, q = 74;
  var full = Uint8List(0);
  for (var i = 0; i < 8; i++) {
    full = Uint8List.fromList(img.encodeJpg(_fit(src, side), quality: q));
    if ((full.length * 4 / 3).ceil() <= 880000) break;
    q = math.max(40, q - 8);
    side = (side * .85).round();
  }
  final thumb = Uint8List.fromList(img.encodeJpg(_fit(src, 300), quality: 60));
  return {'full': full, 'thumb': thumb, 'w': Uint8List.fromList([src.width & 255, src.width >> 8]), 'h': Uint8List.fromList([src.height & 255, src.height >> 8])};
}

/// Background job for hosted pictures: a high-quality version (for the host), a small version that still fits
/// Firestore (used only if the host is unreachable), and a preview.
Map<String, Uint8List> prepChatImageHD(Uint8List bytes) {
  final decoded = img.decodeImage(bytes);
  if (decoded == null) throw const FormatException('bad image');
  final src = img.bakeOrientation(decoded);
  final hd = Uint8List.fromList(img.encodeJpg(_fit(src, 1920), quality: 82));
  final small = prepChatImage(bytes);
  return {
    'hd': hd,
    'small': small['full']!,
    'thumb': small['thumb']!,
    'w': Uint8List.fromList([src.width & 255, src.width >> 8]),
    'h': Uint8List.fromList([src.height & 255, src.height >> 8]),
  };
}

/// If the host cannot be reached, a file up to this size can still go through Firestore.
const kFirestoreFallbackBytes = 680 * 1024;

/// Background job: centre-crop to a square icon (group pictures).
Uint8List squareIcon(Uint8List bytes) {
  final d = img.decodeImage(bytes);
  if (d == null) throw const FormatException('bad image');
  final src = img.bakeOrientation(d);
  final side = math.min(src.width, src.height);
  final sq = img.copyCrop(src, x: (src.width - side) ~/ 2, y: (src.height - side) ~/ 2, width: side, height: side);
  return Uint8List.fromList(img.encodeJpg(img.copyResize(sq, width: 192, height: 192), quality: 72));
}

String fileSizeText(int bytes) => bytes >= 1024 * 1024 ? '${(bytes / 1048576).toStringAsFixed(1)} MB' : '${(bytes / 1024).round()} KB';

IconData fileIcon(String name) {
  final e = name.toLowerCase().split('.').last;
  if (e == 'pdf') return Icons.picture_as_pdf_rounded;
  if (['doc', 'docx', 'txt', 'rtf'].contains(e)) return Icons.description_rounded;
  if (['xls', 'xlsx', 'csv'].contains(e)) return Icons.table_chart_rounded;
  if (['ppt', 'pptx'].contains(e)) return Icons.slideshow_rounded;
  if (['zip', 'rar', '7z'].contains(e)) return Icons.folder_zip_rounded;
  if (['mp3', 'm4a', 'wav', 'aac', 'ogg'].contains(e)) return Icons.audiotrack_rounded;
  return Icons.insert_drive_file_rounded;
}

Color fileColor(String name) {
  final e = name.toLowerCase().split('.').last;
  if (e == 'pdf') return const Color(0xFFDC2626);
  if (['doc', 'docx', 'txt', 'rtf'].contains(e)) return const Color(0xFF2563EB);
  if (['xls', 'xlsx', 'csv'].contains(e)) return const Color(0xFF16A34A);
  if (['ppt', 'pptx'].contains(e)) return const Color(0xFFEA580C);
  return const Color(0xFF6B7280);
}

final Map<String, Uint8List> _fileCache = {};

/// Reads one attachment of a chat (kept in memory for the session).
Future<Uint8List?> fetchChatFile(String chatId, String fileId) async {
  final key = '$chatId/$fileId';
  final hit = _fileCache[key];
  if (hit != null) return hit;
  try {
    final d = await FirebaseFirestore.instance
        .collection('chats')
        .doc(chatId)
        .collection('files')
        .doc(fileId)
        .get()
        .timeout(const Duration(seconds: 25));
    final s = '${d.data()?['data'] ?? ''}';
    if (s.isEmpty) return null;
    final i = s.indexOf(',');
    final b = base64Decode(i >= 0 ? s.substring(i + 1) : s);
    if (_fileCache.length > 15) _fileCache.remove(_fileCache.keys.first);
    _fileCache[key] = b;
    return b;
  } catch (_) {
    return null;
  }
}

/// Opens a document through the phone's share sheet (pick a viewer app, or save it to Drive / Files).
Future<void> openChatFile(BuildContext context, String chatId, String fileId, String name, {String url = ''}) async {
  final m = ScaffoldMessenger.of(context);
  m.showSnackBar(const SnackBar(content: Text('ফাইল নামানো হচ্ছে...'), duration: Duration(seconds: 3)));
  try {
    File? f;
    if (isHostedUrl(url)) {
      f = await FileHost.download(url);
    } else {
      final b = await fetchChatFile(chatId, fileId);
      if (b != null) {
        final safe = name.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
        f = File('${Directory.systemTemp.path}/$safe');
        await f.writeAsBytes(b, flush: true);
      }
    }
    if (f == null) {
      m.showSnackBar(const SnackBar(content: Text('ফাইল লোড করা যায়নি।')));
      return;
    }
    await SharePlus.instance.share(ShareParams(files: [XFile(f.path, name: name)], subject: name));
  } catch (_) {
    m.showSnackBar(const SnackBar(content: Text('ফাইল খোলা যায়নি।')));
  }
}

/// Full-screen picture with pinch to zoom and save to gallery.
class ChatImageViewer extends StatelessWidget {
  final String chatId, fileId, thumb, tag, caption, url;
  const ChatImageViewer({super.key, required this.chatId, required this.fileId, required this.thumb, required this.tag, this.caption = '', this.url = ''});

  Uint8List? _t() {
    try {
      final i = thumb.indexOf(',');
      return base64Decode(i >= 0 ? thumb.substring(i + 1) : thumb);
    } catch (_) {
      return null;
    }
  }

  Future<void> _save(BuildContext context, Uint8List? legacy) async {
    final m = ScaffoldMessenger.of(context);
    try {
      Uint8List? b = legacy;
      if (b == null && isHostedUrl(url)) {
        final f = await FileHost.download(url);
        b = f == null ? null : await f.readAsBytes();
      }
      if (b == null) throw Exception('no data');
      await Gal.putImageBytes(b, album: 'RGC Routine');
      m.showSnackBar(const SnackBar(content: Text('গ্যালারিতে সেভ হয়েছে।')));
    } catch (_) {
      m.showSnackBar(const SnackBar(content: Text('সেভ করা যায়নি।')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = _t();
    final hosted = isHostedUrl(url);
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(backgroundColor: Colors.black, foregroundColor: Colors.white, elevation: 0),
      body: FutureBuilder<Uint8List?>(
        future: hosted ? Future<Uint8List?>.value(null) : fetchChatFile(chatId, fileId),
        builder: (context, snap) {
          final legacy = snap.data;
          Widget pic;
          if (hosted) {
            pic = Image.network(
              url,
              fit: BoxFit.contain,
              loadingBuilder: (c, child, p) {
                if (p == null) return child;
                return Stack(alignment: Alignment.center, children: [
                  if (t != null) Image.memory(t, fit: BoxFit.contain),
                  CircularProgressIndicator(value: p.expectedTotalBytes == null ? null : p.cumulativeBytesLoaded / p.expectedTotalBytes!),
                ]);
              },
              errorBuilder: (_, __, ___) => t != null ? Image.memory(t, fit: BoxFit.contain) : const Icon(Icons.broken_image, color: Colors.white54, size: 60),
            );
          } else {
            pic = legacy != null ? Image.memory(legacy, fit: BoxFit.contain) : (t != null ? Image.memory(t, fit: BoxFit.contain) : const SizedBox());
          }
          return Column(children: [
            Expanded(child: Center(child: Hero(tag: tag, child: InteractiveViewer(maxScale: 6, child: pic)))),
            if (!hosted && snap.connectionState != ConnectionState.done) const LinearProgressIndicator(minHeight: 2),
            if (caption.isNotEmpty) Container(width: double.infinity, color: Colors.black87, padding: const EdgeInsets.all(12), child: Text(caption, style: const TextStyle(color: Colors.white))),
            SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.all(8),
                child: TextButton.icon(onPressed: () => _save(context, legacy), icon: const Icon(Icons.download_rounded, color: Colors.white), label: const Text('সেভ করুন', style: TextStyle(color: Colors.white))),
              ),
            ),
          ]);
        },
      ),
    );
  }
}

/// Plays a chat video from the host, with play/pause, a seek bar and a mute button (sound is ON by default).
class ChatVideoPage extends StatefulWidget {
  final String url, title;
  const ChatVideoPage({super.key, required this.url, this.title = ''});
  @override
  State<ChatVideoPage> createState() => _ChatVideoPageState();
}

class _ChatVideoPageState extends State<ChatVideoPage> {
  VideoPlayerController? _c;
  bool _muted = false, _err = false;

  @override
  void initState() {
    super.initState();
    if (!isHostedUrl(widget.url)) {
      _err = true;
      return;
    }
    final c = VideoPlayerController.networkUrl(Uri.parse(widget.url));
    _c = c;
    c.initialize().then((_) {
      if (!mounted) return;
      setState(() {});
      c.play();
    }).catchError((_) {
      if (mounted) setState(() => _err = true);
    });
  }

  @override
  void dispose() {
    _c?.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final m = ScaffoldMessenger.of(context);
    m.showSnackBar(const SnackBar(content: Text('ভিডিও নামানো হচ্ছে...'), duration: Duration(seconds: 2)));
    final f = await FileHost.download(widget.url);
    if (f == null) {
      m.showSnackBar(const SnackBar(content: Text('ভিডিও নামানো যায়নি।')));
      return;
    }
    try {
      await Gal.putVideo(f.path, album: 'RGC Routine');
      m.showSnackBar(const SnackBar(content: Text('গ্যালারিতে সেভ হয়েছে।')));
    } catch (_) {
      m.showSnackBar(const SnackBar(content: Text('সেভ করা যায়নি।')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = _c;
    final ready = c != null && c.value.isInitialized;
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(backgroundColor: Colors.black, foregroundColor: Colors.white, elevation: 0, actions: [IconButton(onPressed: ready ? _save : null, icon: const Icon(Icons.download_rounded))]),
      body: _err
          ? const Center(child: Text('ভিডিও চালানো যায়নি।', style: TextStyle(color: Colors.white70)))
          : !ready
              ? const Center(child: CircularProgressIndicator())
              : Column(children: [
                  Expanded(child: Center(child: AspectRatio(aspectRatio: c.value.aspectRatio, child: VideoPlayer(c)))),
                  VideoProgressIndicator(c, allowScrubbing: true, padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8)),
                  SafeArea(
                    top: false,
                    child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                      IconButton(
                        iconSize: 40,
                        color: Colors.white,
                        onPressed: () => setState(() => c.value.isPlaying ? c.pause() : c.play()),
                        icon: Icon(c.value.isPlaying ? Icons.pause_circle_filled : Icons.play_circle_fill),
                      ),
                      const SizedBox(width: 12),
                      IconButton(
                        color: Colors.white,
                        onPressed: () {
                          setState(() => _muted = !_muted);
                          c.setVolume(_muted ? 0 : 1);
                        },
                        icon: Icon(_muted ? Icons.volume_off_rounded : Icons.volume_up_rounded),
                      ),
                    ]),
                  ),
                ]),
    );
  }
}

/// One shared player for voice notes.
class VoicePlayer {
  static final AudioPlayer _p = AudioPlayer();
  static final ValueNotifier<String?> current = ValueNotifier<String?>(null);
  static bool _wired = false;

  static void _wire() {
    if (_wired) return;
    _wired = true;
    _p.onPlayerComplete.listen((_) => current.value = null);
  }

  static Stream<Duration> get position => _p.onPositionChanged;

  static Future<void> toggle(String id, Uint8List bytes) async {
    _wire();
    if (current.value == id) {
      await stop();
      return;
    }
    try {
      final f = File('${Directory.systemTemp.path}/voice_$id.m4a');
      if (!await f.exists()) await f.writeAsBytes(bytes, flush: true);
      current.value = id;
      await _p.stop();
      await _p.setReleaseMode(ReleaseMode.stop);
      await _p.play(DeviceFileSource(f.path));
    } catch (_) {
      current.value = null;
    }
  }

  static Future<void> toggleUrl(String id, String url) async {
    _wire();
    if (current.value == id) {
      await stop();
      return;
    }
    if (!isHostedUrl(url)) return;
    try {
      current.value = id;
      await _p.stop();
      await _p.setReleaseMode(ReleaseMode.stop);
      await _p.play(UrlSource(url));
    } catch (_) {
      current.value = null;
    }
  }

  static Future<void> stop() async {
    try {
      await _p.stop();
    } catch (_) {}
    current.value = null;
  }
}

/// WhatsApp-style voice note: play button, progress bar and length.
class VoiceBubble extends StatefulWidget {
  final String id, chatId;
  final int seconds;
  final Color color;
  final String url;
  const VoiceBubble({super.key, required this.id, required this.chatId, required this.seconds, required this.color, this.url = ''});
  @override
  State<VoiceBubble> createState() => _VoiceBubbleState();
}

class _VoiceBubbleState extends State<VoiceBubble> {
  bool _loading = false;

  Future<void> _tap() async {
    if (_loading) return;
    if (VoicePlayer.current.value == widget.id) {
      await VoicePlayer.stop();
      return;
    }
    if (isHostedUrl(widget.url)) {
      await VoicePlayer.toggleUrl(widget.id, widget.url);
      return;
    }
    setState(() => _loading = true);
    final b = await fetchChatFile(widget.chatId, widget.id);
    if (mounted) setState(() => _loading = false);
    if (b != null) await VoicePlayer.toggle(widget.id, b);
  }

  @override
  Widget build(BuildContext context) {
    final total = math.max(1, widget.seconds);
    return SizedBox(
      width: 220,
      child: Row(children: [
        ValueListenableBuilder<String?>(
          valueListenable: VoicePlayer.current,
          builder: (_, cur, __) {
            final on = cur == widget.id;
            return IconButton(
              onPressed: _tap,
              visualDensity: VisualDensity.compact,
              icon: _loading
                  ? SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2, color: widget.color))
                  : Icon(on ? Icons.pause_circle_filled_rounded : Icons.play_circle_fill_rounded, size: 36, color: widget.color),
            );
          },
        ),
        Expanded(
          child: ValueListenableBuilder<String?>(
            valueListenable: VoicePlayer.current,
            builder: (_, cur, __) {
              if (cur != widget.id) {
                return Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                  LinearProgressIndicator(value: 0, minHeight: 3, backgroundColor: widget.color.withValues(alpha: .25), color: widget.color),
                  const SizedBox(height: 4),
                  Text(_mmss(total), style: TextStyle(fontSize: 11, color: widget.color)),
                ]);
              }
              return StreamBuilder<Duration>(
                stream: VoicePlayer.position,
                builder: (_, s) {
                  final pos = s.data?.inSeconds ?? 0;
                  return Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                    LinearProgressIndicator(value: (pos / total).clamp(0.0, 1.0).toDouble(), minHeight: 3, backgroundColor: widget.color.withValues(alpha: .25), color: widget.color),
                    const SizedBox(height: 4),
                    Text('${_mmss(pos)} / ${_mmss(total)}', style: TextStyle(fontSize: 11, color: widget.color)),
                  ]);
                },
              );
            },
          ),
        ),
      ]),
    );
  }

  String _mmss(int s) => '${(s ~/ 60).toString().padLeft(2, '0')}:${(s % 60).toString().padLeft(2, '0')}';
}

/// Three bouncing dots, shown while the other person is typing.
class TypingDots extends StatefulWidget {
  final Color color;
  const TypingDots({super.key, required this.color});
  @override
  State<TypingDots> createState() => _TypingDotsState();
}

class _TypingDotsState extends State<TypingDots> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 900))..repeat();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _c,
      builder: (_, __) => Row(mainAxisSize: MainAxisSize.min, children: [
        for (var i = 0; i < 3; i++)
          Container(
            width: 5,
            height: 5,
            margin: const EdgeInsets.symmetric(horizontal: 1.5),
            transform: Matrix4.translationValues(0, -3 * math.sin((_c.value * 2 * math.pi) - i * 0.9).clamp(0.0, 1.0).toDouble(), 0),
            decoration: BoxDecoration(color: widget.color, shape: BoxShape.circle),
          ),
      ]),
    );
  }
}
