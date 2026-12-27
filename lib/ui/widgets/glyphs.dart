/// Every icon in the interface, drawn in code so they share one outline
/// weight and one sense of humour.
library;

import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../theme.dart';

enum Glyph {
  rock,
  rockSpent,
  face,
  faceKo,
  star,
  starEmpty,
  lock,
  pause,
  play,
  restart,
  arrowRight,
  arrowLeft,
  home,
  soundOn,
  soundOff,
  fullscreen,
  fullscreenExit,
  drag,
  check,
}

class GlyphIcon extends StatelessWidget {
  const GlyphIcon(this.glyph, {super.key, this.size = 32, this.color});

  final Glyph glyph;
  final double size;

  /// Overrides the fill of the single-colour glyphs (pause, arrows and so
  /// on). Ignored by the illustrated ones.
  final Color? color;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      size: Size.square(size),
      painter: GlyphPainter(glyph, color: color),
    );
  }
}

class GlyphPainter extends CustomPainter {
  const GlyphPainter(this.glyph, {this.color});

  final Glyph glyph;
  final Color? color;

  static const Color _ink = UiColors.ink;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    // Everything below is drawn on a 100 by 100 board.
    canvas.scale(size.shortestSide / 100);
    switch (glyph) {
      case Glyph.rock:
        _rock(canvas, spent: false);
      case Glyph.rockSpent:
        _rock(canvas, spent: true);
      case Glyph.face:
        _face(canvas, ko: false);
      case Glyph.faceKo:
        _face(canvas, ko: true);
      case Glyph.star:
        _star(canvas, filled: true);
      case Glyph.starEmpty:
        _star(canvas, filled: false);
      case Glyph.lock:
        _lock(canvas);
      case Glyph.pause:
        _stamp(
          canvas,
          Path()
            ..addRRect(
              RRect.fromLTRBR(26, 22, 42, 78, const Radius.circular(4)),
            )
            ..addRRect(
              RRect.fromLTRBR(58, 22, 74, 78, const Radius.circular(4)),
            ),
        );
      case Glyph.play:
        _stamp(
          canvas,
          _poly(const [Offset(34, 22), Offset(80, 50), Offset(34, 78)]),
        );
      case Glyph.restart:
        _restart(canvas);
      case Glyph.arrowRight:
        _stamp(canvas, _arrow());
      case Glyph.arrowLeft:
        canvas.translate(100, 0);
        canvas.scale(-1, 1);
        _stamp(canvas, _arrow());
      case Glyph.home:
        _stamp(
          canvas,
          _poly(const [
            Offset(50, 16),
            Offset(86, 48),
            Offset(74, 48),
            Offset(74, 82),
            Offset(26, 82),
            Offset(26, 48),
            Offset(14, 48),
          ]),
        );
        canvas.drawRRect(
          RRect.fromLTRBR(42, 58, 58, 86, const Radius.circular(5)),
          Paint()..color = _ink,
        );
      case Glyph.soundOn:
        _speaker(canvas, on: true);
      case Glyph.soundOff:
        _speaker(canvas, on: false);
      case Glyph.fullscreen:
        _corners(canvas, outward: true);
      case Glyph.fullscreenExit:
        _corners(canvas, outward: false);
      case Glyph.drag:
        _stamp(
          canvas,
          Path()..addOval(
            Rect.fromCircle(center: const Offset(50, 22), radius: 10),
          ),
        );
        _stamp(
          canvas,
          _poly(const [
            Offset(44, 46),
            Offset(56, 46),
            Offset(56, 66),
            Offset(68, 66),
            Offset(50, 88),
            Offset(32, 66),
            Offset(44, 66),
          ]),
        );
      case Glyph.check:
        final path = Path()
          ..moveTo(22, 52)
          ..lineTo(42, 72)
          ..lineTo(80, 28);
        _line(canvas, path, 28, _ink);
        _line(canvas, path, 12, color ?? UiColors.white);
    }
    canvas.restore();
  }

  static Path _poly(List<Offset> points) => Path()..addPolygon(points, true);

  static Path _arrow() => _poly(const [
    Offset(18, 40),
    Offset(50, 40),
    Offset(50, 22),
    Offset(84, 50),
    Offset(50, 78),
    Offset(50, 60),
    Offset(18, 60),
  ]);

  static void _line(Canvas canvas, Path path, double width, Color color) {
    canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = width
        ..strokeJoin = StrokeJoin.round
        ..strokeCap = StrokeCap.round
        ..color = color,
    );
  }

  /// Fills [path] with rounded corners and an ink outline around it.
  static void _blob(
    Canvas canvas,
    Path path,
    Paint fill, {
    double outline = 8,
    double round = 6,
    Color ink = _ink,
  }) {
    _line(canvas, path, round + outline * 2, ink);
    canvas.drawPath(path, Paint()..color = ink);
    if (round > 0) {
      final edge = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = round
        ..strokeJoin = StrokeJoin.round
        ..strokeCap = StrokeCap.round
        ..color = fill.color
        ..shader = fill.shader;
      canvas.drawPath(path, edge);
    }
    canvas.drawPath(path, fill);
  }

  void _stamp(Canvas canvas, Path path) {
    _blob(
      canvas,
      path,
      Paint()..color = color ?? UiColors.white,
      outline: 8,
      round: 5,
    );
  }

  void _rock(Canvas canvas, {required bool spent}) {
    const raw = [
      Offset(48, 14),
      Offset(74, 18),
      Offset(90, 44),
      Offset(84, 72),
      Offset(60, 88),
      Offset(30, 86),
      Offset(12, 64),
      Offset(14, 36),
      Offset(28, 18),
    ];
    final path = _poly([
      for (final p in raw)
        Offset(50 + (p.dx - 50) * 0.84, 51 + (p.dy - 51) * 0.84),
    ]);
    if (spent) {
      // A used rock is just the dent it left behind.
      _line(canvas, path, 12, _ink.withValues(alpha: 0.20));
      canvas.drawPath(path, Paint()..color = _ink.withValues(alpha: 0.20));
      return;
    }
    _blob(canvas, path, Paint()..color = UiColors.rock, outline: 8, round: 8);
    canvas.save();
    canvas.clipPath(path);
    canvas.drawPath(
      _poly(const [
        Offset(100, 38),
        Offset(100, 100),
        Offset(18, 100),
        Offset(46, 74),
        Offset(70, 62),
      ]),
      Paint()..color = UiColors.rockShade,
    );
    canvas.drawPath(
      _poly(const [
        Offset(24, 30),
        Offset(46, 20),
        Offset(52, 30),
        Offset(30, 42),
      ]),
      Paint()..color = UiColors.white.withValues(alpha: 0.55),
    );
    canvas.restore();
  }

  void _face(Canvas canvas, {required bool ko}) {
    final skin = ko ? const Color(0xFFD9CFC2) : const Color(0xFFFFD8A6);
    final hat = ko ? const Color(0xFF9FA7B0) : UiColors.tomato;
    final head = Path()
      ..addOval(Rect.fromCircle(center: const Offset(50, 60), radius: 29));
    _blob(canvas, head, Paint()..color = skin, outline: 8, round: 0);
    // Cheeks.
    final cheek = Paint()
      ..color = const Color(0xFFFF8B7B).withValues(alpha: ko ? 0.0 : 0.65);
    canvas.drawCircle(const Offset(29, 70), 6, cheek);
    canvas.drawCircle(const Offset(71, 70), 6, cheek);
    if (ko) {
      for (final cx in const [38.0, 62.0]) {
        final cross = Path()
          ..moveTo(cx - 5, 58)
          ..lineTo(cx + 5, 68)
          ..moveTo(cx + 5, 58)
          ..lineTo(cx - 5, 68);
        _line(canvas, cross, 4.5, _ink);
      }
      final mouth = Path()
        ..moveTo(40, 78)
        ..quadraticBezierTo(45, 73, 50, 78)
        ..quadraticBezierTo(55, 83, 60, 78);
      _line(canvas, mouth, 4, _ink);
    } else {
      final eye = Paint()..color = _ink;
      canvas.drawOval(
        Rect.fromCenter(center: const Offset(38, 62), width: 9, height: 11),
        eye,
      );
      canvas.drawOval(
        Rect.fromCenter(center: const Offset(62, 62), width: 9, height: 11),
        eye,
      );
      final glint = Paint()..color = UiColors.white;
      canvas.drawCircle(const Offset(39.5, 60), 2, glint);
      canvas.drawCircle(const Offset(63.5, 60), 2, glint);
      final mouth = Path()
        ..moveTo(42, 73)
        ..quadraticBezierTo(50, 82, 58, 73);
      _line(canvas, mouth, 4.5, _ink);
    }
    // Cap with a bobble.
    final cap = Path()
      ..moveTo(21, 50)
      ..cubicTo(21, 12, 79, 12, 79, 50)
      ..quadraticBezierTo(50, 38, 21, 50)
      ..close();
    _blob(canvas, cap, Paint()..color = hat, outline: 7, round: 3);
    final band = Path()
      ..moveTo(25, 46)
      ..quadraticBezierTo(50, 35, 75, 46);
    _line(canvas, band, 4, UiColors.white.withValues(alpha: ko ? 0.25 : 0.45));
    _blob(
      canvas,
      Path()..addOval(Rect.fromCircle(center: const Offset(50, 16), radius: 6)),
      Paint()..color = UiColors.cream,
      outline: 6,
      round: 0,
    );
  }

  static Path starPath({
    double cx = 50,
    double cy = 54,
    double outer = 35,
    double inner = 18.5,
  }) {
    final points = <Offset>[];
    for (var i = 0; i < 10; i++) {
      final radius = i.isEven ? outer : inner;
      final a = -math.pi / 2 + i * math.pi / 5;
      points.add(Offset(cx + math.cos(a) * radius, cy + math.sin(a) * radius));
    }
    return _poly(points);
  }

  void _star(Canvas canvas, {required bool filled}) {
    final path = starPath();
    if (!filled) {
      _line(canvas, path, 24, _ink.withValues(alpha: 0.16));
      canvas.drawPath(path, Paint()..color = _ink.withValues(alpha: 0.16));
      return;
    }
    final fill = Paint()
      ..shader = const LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [Color(0xFFFFE76A), UiColors.sun, Color(0xFFFFA91F)],
      ).createShader(const Rect.fromLTWH(0, 10, 100, 85));
    _blob(canvas, path, fill, outline: 8, round: 8);
    final shine = Path()
      ..moveTo(33, 43)
      ..quadraticBezierTo(38, 35, 46, 32);
    _line(canvas, shine, 5, UiColors.white.withValues(alpha: 0.75));
  }

  void _lock(Canvas canvas) {
    final shackle = Path()
      ..moveTo(32, 50)
      ..lineTo(32, 36)
      ..arcToPoint(const Offset(68, 36), radius: const Radius.circular(18))
      ..lineTo(68, 50);
    _line(canvas, shackle, 24, _ink);
    _line(canvas, shackle, 9, const Color(0xFFDCE1E6));
    _blob(
      canvas,
      Path()
        ..addRRect(RRect.fromLTRBR(22, 48, 78, 86, const Radius.circular(8))),
      Paint()..color = color ?? UiColors.sun,
      outline: 8,
      round: 6,
    );
    canvas.drawCircle(const Offset(50, 62), 6.5, Paint()..color = _ink);
    canvas.drawRRect(
      RRect.fromLTRBR(46.5, 62, 53.5, 77, const Radius.circular(2)),
      Paint()..color = _ink,
    );
  }

  void _restart(Canvas canvas) {
    const center = Offset(50, 54);
    const radius = 25.0;
    const start = -10 * math.pi / 180;
    const sweep = 235 * math.pi / 180;
    const end = start + sweep;
    final arc = Path()
      ..addArc(Rect.fromCircle(center: center, radius: radius), start, sweep);
    final tip = center + Offset(math.cos(end), math.sin(end)) * radius;
    final tangent = Offset(-math.sin(end), math.cos(end));
    final normal = Offset(math.cos(end), math.sin(end));
    final head = _poly([
      tip + tangent * 24,
      tip + normal * 19 - tangent * 4,
      tip - normal * 19 - tangent * 4,
    ]);
    final fill = color ?? UiColors.white;
    _line(canvas, arc, 30, _ink);
    _line(canvas, head, 20, _ink);
    canvas.drawPath(head, Paint()..color = _ink);
    _line(canvas, arc, 14, fill);
    _line(canvas, head, 4, fill);
    canvas.drawPath(head, Paint()..color = fill);
  }

  void _speaker(Canvas canvas, {required bool on}) {
    final fill = color ?? UiColors.white;
    final body = _poly(const [
      Offset(14, 40),
      Offset(30, 40),
      Offset(50, 24),
      Offset(50, 76),
      Offset(30, 60),
      Offset(14, 60),
    ]);
    final extra = Path();
    if (on) {
      extra
        ..addArc(
          Rect.fromCircle(center: const Offset(52, 50), radius: 18),
          -0.8,
          1.6,
        )
        ..addArc(
          Rect.fromCircle(center: const Offset(52, 50), radius: 33),
          -0.8,
          1.6,
        );
    } else {
      extra
        ..moveTo(66, 39)
        ..lineTo(88, 61)
        ..moveTo(88, 39)
        ..lineTo(66, 61);
    }
    _line(canvas, extra, 22, _ink);
    _blob(canvas, body, Paint()..color = fill, outline: 8, round: 5);
    _line(canvas, extra, 7, on ? fill : UiColors.tomato);
  }

  /// Four corner brackets: at the corners of the board for "go fullscreen",
  /// turned to point at its middle for "leave fullscreen".
  void _corners(Canvas canvas, {required bool outward}) {
    final path = Path();
    for (final sx in const [-1.0, 1.0]) {
      for (final sy in const [-1.0, 1.0]) {
        // The elbow of the bracket and the ends of its two arms.
        final elbow = outward ? 30.0 : 14.0;
        final arm = outward ? 10.0 : 34.0;
        path
          ..moveTo(50 + sx * elbow, 50 + sy * arm)
          ..lineTo(50 + sx * elbow, 50 + sy * elbow)
          ..lineTo(50 + sx * arm, 50 + sy * elbow);
      }
    }
    _line(canvas, path, 23, _ink);
    _line(canvas, path, 9, color ?? UiColors.white);
  }

  @override
  bool shouldRepaint(GlyphPainter old) =>
      old.glyph != glyph || old.color != color;
}
