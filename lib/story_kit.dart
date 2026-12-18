import 'dart:math' as math;
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:image/image.dart' as img;

/// Shared pieces of the story editor and the story viewer, so both draw a story the same way.

/// Font families that exist on every Android phone (no download needed). Shown as friendly names.
/// Longest story (seconds).
const kStoryMaxSeconds = 60;

const kStoryFonts = <String, String>{
  'সাধারণ': 'sans-serif',
  'মোটা': 'sans-serif-black',
  'চিকন': 'sans-serif-light',
  'সরু': 'sans-serif-condensed',
  'সেরিফ': 'serif',
  'টাইপরাইটার': 'monospace',
  'হাতের লেখা': 'cursive',
  'ক্যাজুয়াল': 'casual',
};

const kStoryStyles = <String, String>{
  'plain': 'সাদামাটা',
  'box': 'বক্স',
  'outline': 'আউটলাইন',
  'glow': 'গ্লো',
  'shadow': 'ছায়া',
};

const kStoryColors = <int>[
  0xFFFFFFFF, 0xFF000000, 0xFFFF3B30, 0xFFFF9500, 0xFFFFD60A,
  0xFF34C759, 0xFF00C7BE, 0xFF0A84FF, 0xFFBF5AF2, 0xFFFF2D92,
];

const kStoryGradients = <List<int>>[
  [0xFF6A11CB, 0xFF2575FC],
  [0xFFFF512F, 0xFFDD2476],
  [0xFF11998E, 0xFF38EF7D],
  [0xFFFC466B, 0xFF3F5EFB],
  [0xFFF7971E, 0xFFFFD200],
  [0xFF232526, 0xFF414345],
  [0xFF8E2DE2, 0xFF4A00E0],
  [0xFF00C6FF, 0xFF0072FF],
];

const kStoryEmojis = [
  '😀', '😂', '🥹', '😍', '😎', '🥳', '😭', '😡', '🤯', '🤔', '🙏', '👍', '👏', '🔥', '💯', '❤️',
  '💙', '💚', '✨', '🎉', '🎓', '📚', '✏️', '📝', '⏰', '📅', '🏫', '🚌', '☕', '🍕', '🍔', '🍟',
  '⚽', '🏏', '🎮', '🎧', '🎵', '🎶', '📸', '🌙', '☀️', '🌧️', '❄️', '🌈', '🌹', '🌸', '🌴', '🇧🇩',
];

List<double>? _m(String name) {
  switch (name) {
    case 'bw':
      return [0.2126, 0.7152, 0.0722, 0, 0, 0.2126, 0.7152, 0.0722, 0, 0, 0.2126, 0.7152, 0.0722, 0, 0, 0, 0, 0, 1, 0];
    case 'sepia':
      return [0.393, 0.769, 0.189, 0, 0, 0.349, 0.686, 0.168, 0, 0, 0.272, 0.534, 0.131, 0, 0, 0, 0, 0, 1, 0];
    case 'warm':
      return [1.1, 0, 0, 0, 10, 0, 1.0, 0, 0, 0, 0, 0, 0.85, 0, 0, 0, 0, 0, 1, 0];
    case 'cool':
      return [0.9, 0, 0, 0, 0, 0, 1.0, 0, 0, 0, 0, 0, 1.15, 0, 10, 0, 0, 0, 1, 0];
    case 'vivid':
      return [
        1.3405, -0.3225, -0.108, 0, 0,
        -0.1595, 1.2775, -0.108, 0, 0,
        -0.1595, -0.3225, 1.392, 0, 0,
        0, 0, 0, 1, 0,
      ];
    case 'fade':
      return [0.9, 0, 0, 0, 25, 0, 0.9, 0, 0, 25, 0, 0, 0.9, 0, 25, 0, 0, 0, 1, 0];
    case 'night':
      return [0.6, 0, 0, 0, 0, 0, 0.7, 0, 0, 0, 0, 0, 1.0, 0, 15, 0, 0, 0, 1, 0];
  }
  return null;
}

const kStoryFilters = <String, String>{
  'none': 'অরিজিনাল',
  'vivid': 'ভিভিড',
  'warm': 'গরম',
  'cool': 'ঠান্ডা',
  'sepia': 'সেপিয়া',
  'bw': 'সাদাকালো',
  'fade': 'ফেড',
  'night': 'রাত',
};

/// Wraps [child] in the chosen colour filter (does nothing for 'none').
Widget storyFiltered(String name, Widget child) {
  final m = _m(name);
  return m == null ? child : ColorFiltered(colorFilter: ColorFilter.matrix(m), child: child);
}

/// One piece of text or one emoji placed on a story. Position is a fraction of the canvas (0..1) so it looks the
/// same on every phone.
class StoryOverlay {
  String kind; // text | emoji | music
  String text;
  double x, y, scale, rot;
  String font, style;
  int color;
  /// Visible from second [a] until second [b] of the story (b < 0 means until the end). Edited on the timeline.
  double a, b;

  StoryOverlay({
    this.kind = 'text',
    this.text = '',
    this.x = .5,
    this.y = .5,
    this.scale = 1,
    this.rot = 0,
    this.font = 'sans-serif',
    this.style = 'plain',
    this.color = 0xFFFFFFFF,
    this.a = 0,
    this.b = -1,
  });

  StoryOverlay copy() => StoryOverlay(kind: kind, text: text, x: x, y: y, scale: scale, rot: rot, font: font, style: style, color: color, a: a, b: b);

  bool visibleAt(double t) => t >= a - 0.01 && (b < 0 || t <= b + 0.01);

  Map<String, dynamic> toMap() => {
        'k': kind,
        't': text,
        'x': double.parse(x.toStringAsFixed(4)),
        'y': double.parse(y.toStringAsFixed(4)),
        's': double.parse(scale.toStringAsFixed(3)),
        'r': double.parse(rot.toStringAsFixed(3)),
        'f': font,
        'st': style,
        'c': color,
        if (a > 0.01) 'a': double.parse(a.toStringAsFixed(2)),
        if (b >= 0) 'b': double.parse(b.toStringAsFixed(2)),
      };

  static StoryOverlay fromMap(Map m) => StoryOverlay(
        kind: '${m['k'] ?? 'text'}',
        text: '${m['t'] ?? ''}',
        x: ((m['x'] as num?) ?? .5).toDouble(),
        y: ((m['y'] as num?) ?? .5).toDouble(),
        scale: ((m['s'] as num?) ?? 1).toDouble(),
        rot: ((m['r'] as num?) ?? 0).toDouble(),
        font: '${m['f'] ?? 'sans-serif'}',
        style: '${m['st'] ?? 'plain'}',
        color: ((m['c'] as num?) ?? 0xFFFFFFFF).toInt(),
        a: ((m['a'] as num?) ?? 0).toDouble(),
        b: ((m['b'] as num?) ?? -1).toDouble(),
      );
}

List<StoryOverlay> overlaysFrom(dynamic raw) {
  final out = <StoryOverlay>[];
  if (raw is List) {
    for (final e in raw) {
      if (e is Map) out.add(StoryOverlay.fromMap(e));
    }
  }
  return out;
}

/// The look of one overlay (text with its style, or a big emoji). [w] is the canvas width, used to scale the size.
Widget storyOverlayContent(StoryOverlay o, double w) {
  final unit = w / 360;
  if (o.kind == 'music') {
    // text = song title, font = artist, style = cover picture link (a draggable "music sticker")
    final sc = o.scale * unit;
    return Container(
      padding: EdgeInsets.fromLTRB(7 * sc, 7 * sc, 16 * sc, 7 * sc),
      decoration: BoxDecoration(color: Colors.white.withValues(alpha: .94), borderRadius: BorderRadius.circular(40 * sc), boxShadow: const [BoxShadow(color: Colors.black26, blurRadius: 8)]),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(8 * sc),
          child: o.style.isEmpty
              ? Container(width: 40 * sc, height: 40 * sc, color: const Color(0xFFE5E7EB), child: Icon(Icons.music_note, size: 22 * sc))
              : Image.network(o.style, width: 40 * sc, height: 40 * sc, fit: BoxFit.cover, errorBuilder: (_, __, ___) => Container(width: 40 * sc, height: 40 * sc, color: const Color(0xFFE5E7EB), child: Icon(Icons.music_note, size: 22 * sc))),
        ),
        SizedBox(width: 9 * sc),
        ConstrainedBox(
          constraints: BoxConstraints(maxWidth: 150 * sc),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(o.text, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13.5 * sc, fontWeight: FontWeight.w700, color: Colors.black87)),
            Text(o.font, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11 * sc, color: Colors.black54)),
          ]),
        ),
        SizedBox(width: 6 * sc),
        Icon(Icons.graphic_eq_rounded, size: 18 * sc, color: const Color(0xFF6366F1)),
      ]),
    );
  }
  if (o.kind == 'emoji') {
    return Text(o.text, style: TextStyle(fontSize: 64 * o.scale * unit));
  }
  final size = 30 * o.scale * unit;
  final color = Color(o.color);
  TextStyle base = TextStyle(fontFamily: o.font, fontSize: size, color: color, height: 1.15, fontWeight: FontWeight.w600);
  switch (o.style) {
    case 'shadow':
      base = base.copyWith(shadows: const [Shadow(blurRadius: 6, color: Colors.black87, offset: Offset(1.5, 2.5))]);
      break;
    case 'glow':
      base = base.copyWith(shadows: [Shadow(color: color, blurRadius: 10), Shadow(color: color, blurRadius: 24)]);
      break;
    case 'box':
      final dark = color.computeLuminance() < 0.5;
      return Container(
        padding: EdgeInsets.symmetric(horizontal: 12 * unit, vertical: 6 * unit),
        decoration: BoxDecoration(color: dark ? Colors.white : Colors.black87, borderRadius: BorderRadius.circular(10 * unit)),
        child: Text(o.text, textAlign: TextAlign.center, style: base),
      );
    case 'outline':
      return Stack(children: [
        Text(o.text,
            textAlign: TextAlign.center,
            style: TextStyle(
                fontFamily: o.font,
                fontSize: size,
                height: 1.15,
                fontWeight: FontWeight.w600,
                foreground: Paint()
                  ..style = PaintingStyle.stroke
                  ..strokeWidth = 4 * unit
                  ..color = Colors.black)),
        Text(o.text, textAlign: TextAlign.center, style: base),
      ]);
  }
  return Text(o.text, textAlign: TextAlign.center, style: base);
}

/// Puts [child] at the overlay's place on a canvas of [w] x [h].
Widget storyPlace(StoryOverlay o, double w, double h, Widget child) {
  return Positioned(
    left: o.x * w - w / 2,
    top: o.y * h,
    width: w,
    child: FractionalTranslation(
      translation: const Offset(0, -0.5),
      child: Transform.rotate(angle: o.rot, child: Center(child: child)),
    ),
  );
}

img.Image _fitSide(img.Image s, int side) {
  if (s.width <= side && s.height <= side) return s;
  return s.width >= s.height ? img.copyResize(s, width: side) : img.copyResize(s, height: side);
}

/// Background isolate job: compress a picture so it fits one Firestore document, and make a tiny thumbnail.
Map<String, Uint8List> prepStoryImage(Uint8List bytes) {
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

/// Background isolate job: tiny thumbnail only (used for videos).
Uint8List prepStoryThumb(Uint8List bytes) {
  final decoded = img.decodeImage(bytes);
  if (decoded == null) return Uint8List(0);
  return Uint8List.fromList(img.encodeJpg(_fitSide(img.bakeOrientation(decoded), 200), quality: 60));
}

/// A freehand line drawn on a story. Points are fractions of the canvas (x, y, x, y, ...).
class StoryStroke {
  int color;
  double width;
  final List<double> pts;
  StoryStroke(this.color, this.width, [List<double>? p]) : pts = p ?? [];

  Map<String, dynamic> toMap() => {
        'c': color,
        'w': double.parse(width.toStringAsFixed(2)),
        'p': pts.map((e) => double.parse(e.toStringAsFixed(4))).toList(),
      };

  static StoryStroke fromMap(Map m) => StoryStroke(
        ((m['c'] as num?) ?? 0xFFFFFFFF).toInt(),
        ((m['w'] as num?) ?? 4).toDouble(),
        ((m['p'] as List?) ?? const []).map((e) => (e as num).toDouble()).toList(),
      );
}

List<StoryStroke> strokesFrom(dynamic raw) {
  final out = <StoryStroke>[];
  if (raw is List) {
    for (final e in raw) {
      if (e is Map) out.add(StoryStroke.fromMap(e));
    }
  }
  return out;
}

class StoryDrawPainter extends CustomPainter {
  final List<StoryStroke> strokes;
  const StoryDrawPainter(this.strokes);

  @override
  void paint(Canvas canvas, Size size) {
    for (final s in strokes) {
      final w = s.width * size.width / 360;
      final paint = Paint()
        ..color = Color(s.color)
        ..strokeWidth = w
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..style = PaintingStyle.stroke;
      if (s.pts.length < 4) {
        if (s.pts.length >= 2) canvas.drawCircle(Offset(s.pts[0] * size.width, s.pts[1] * size.height), w / 2, paint..style = PaintingStyle.fill);
        continue;
      }
      final path = Path()..moveTo(s.pts[0] * size.width, s.pts[1] * size.height);
      for (var i = 2; i + 1 < s.pts.length; i += 2) {
        path.lineTo(s.pts[i] * size.width, s.pts[i + 1] * size.height);
      }
      canvas.drawPath(path, paint);
    }
  }

  @override
  bool shouldRepaint(covariant StoryDrawPainter old) => true;
}

/// Background job for hosted story pictures: high quality (no Firestore size limit), a fallback that fits Firestore, and a preview.
Map<String, Uint8List> prepStoryImageHosted(Uint8List bytes) {
  final decoded = img.decodeImage(bytes);
  if (decoded == null) throw const FormatException('bad image');
  final src = img.bakeOrientation(decoded);
  final hd = Uint8List.fromList(img.encodeJpg(_fitSide(src, 1600), quality: 85));
  final small = prepStoryImage(bytes);
  return {'hd': hd, 'small': small['full']!, 'thumb': small['thumb']!};
}
