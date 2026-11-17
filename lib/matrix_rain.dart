import 'dart:math' as math;
import 'package:flutter/material.dart';

/// Falling green characters, used behind the splash screen of the Hacker theme.
class MatrixRain extends StatefulWidget {
  const MatrixRain({super.key});
  @override
  State<MatrixRain> createState() => _MatrixRainState();
}

class _MatrixRainState extends State<MatrixRain> with SingleTickerProviderStateMixin {
  late final AnimationController _c =
      AnimationController(vsync: this, duration: const Duration(seconds: 1000))..repeat();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      IgnorePointer(child: CustomPaint(painter: _RainPainter(_c), size: Size.infinite));
}

const _chars = '01{}[]<>/#%&*+=;:_|~^?!@';

// Glyphs are laid out once: level 0 is the bright head of a column, 1..6 fade out.
final List<List<TextPainter>> _levels = _build();

List<List<TextPainter>> _build() {
  const alphas = [1.0, .85, .65, .45, .3, .18, .08];
  return [
    for (var l = 0; l < alphas.length; l++)
      [
        for (final ch in _chars.split(''))
          TextPainter(
            text: TextSpan(
              text: ch,
              style: TextStyle(
                fontSize: 15,
                fontFamily: 'monospace',
                fontWeight: FontWeight.bold,
                color: (l == 0 ? const Color(0xFFD6FFEA) : const Color(0xFF00FF9C))
                    .withValues(alpha: alphas[l]),
              ),
            ),
            textDirection: TextDirection.ltr,
          )..layout(),
      ],
  ];
}

class _RainPainter extends CustomPainter {
  final AnimationController c;
  _RainPainter(this.c) : super(repaint: c);

  @override
  void paint(Canvas canvas, Size size) {
    final t = c.value * 1000; // seconds
    const cell = 18.0;
    final cols = (size.width / cell).ceil(), rows = (size.height / cell).ceil();
    for (var col = 0; col < cols; col++) {
      final seed = (col * 9301 + 49297) % 233280;
      final speed = 5 + seed % 8; // rows per second
      final len = 8 + seed % 14;
      final span = rows + len + 4;
      final head = (t * speed + (seed % 997) / 997 * span) % span;
      for (var k = 0; k < len; k++) {
        final row = head.floor() - k;
        if (row < 0 || row >= rows) continue;
       final int level = k == 0
    ? 0
    : 1 + math.min(5, (k - 1) * 6 ~/ len).toInt();

final int glyphIndex =
    (col * 31 + row * 17 + (t * 5).floor() * (k % 3)) %
        _chars.length;

final glyph = _levels[level][glyphIndex];
glyph.paint(canvas, Offset(col * cell + 1, row * cell)); 
      }
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => true;
}
