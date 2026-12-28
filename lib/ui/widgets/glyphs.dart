/// Every icon in the interface, drawn in code so they share one outline
/// weight and one sense of humour.
library;

import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../theme.dart';

enum Glyph {
  rock,

  /// The faint mark left where a rock that has been thrown used to be.
  rockSpent,
  face,

  /// A face that has been knocked out: grey, with crosses for eyes.
  faceKnockedOut,
  star,

  /// The faint mark where a star that was not earned would be.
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

  /// A dot with an arrow down from it: "press here and pull back".
  drag,
  check,
}

/// One [Glyph] as a square widget.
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

/// Paints one [Glyph].
///
/// Every glyph is drawn on a board 100 units wide and 100 high, which
/// [paint] scales to the size asked for. So every coordinate in this class
/// is a position on that board: (0, 0) is its top left corner and (50, 50)
/// its middle.
///
/// The thick outlines come from drawing each shape twice: first fatter and
/// in ink, then at its real size in colour on top. Where a glyph has
/// several parts, the order they are painted in decides which outline
/// shows in front.
class GlyphPainter extends CustomPainter {
  const GlyphPainter(this.glyph, {this.color});

  final Glyph glyph;

  /// See [GlyphIcon.color].
  final Color? color;

  static const Color _ink = UiColors.ink;

  /// The colour of the single-colour glyphs.
  Color get _flatColor => color ?? UiColors.white;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.shortestSide / 100);
    switch (glyph) {
      case Glyph.rock:
        _paintRock(canvas, isSpent: false);
      case Glyph.rockSpent:
        _paintRock(canvas, isSpent: true);
      case Glyph.face:
        _paintFace(canvas, isKnockedOut: false);
      case Glyph.faceKnockedOut:
        _paintFace(canvas, isKnockedOut: true);
      case Glyph.star:
        _paintStar(canvas, isFilled: true);
      case Glyph.starEmpty:
        _paintStar(canvas, isFilled: false);
      case Glyph.lock:
        _paintLock(canvas);
      case Glyph.pause:
        _paintPause(canvas);
      case Glyph.play:
        _paintPlay(canvas);
      case Glyph.restart:
        _paintRestart(canvas);
      case Glyph.arrowRight:
        _paintFlatShape(canvas, _rightArrow());
      case Glyph.arrowLeft:
        _mirrorLeftToRight(canvas);
        _paintFlatShape(canvas, _rightArrow());
      case Glyph.home:
        _paintHome(canvas);
      case Glyph.soundOn:
        _paintSpeaker(canvas, isOn: true);
      case Glyph.soundOff:
        _paintSpeaker(canvas, isOn: false);
      case Glyph.fullscreen:
        _paintFullscreenBrackets(canvas, pointOutward: true);
      case Glyph.fullscreenExit:
        _paintFullscreenBrackets(canvas, pointOutward: false);
      case Glyph.drag:
        _paintDragHint(canvas);
      case Glyph.check:
        _paintCheck(canvas);
    }
    canvas.restore();
  }

  // ---------------------------------------------------------------------
  // The strokes and fills every glyph is built from.

  static Path _closedPolygon(List<Offset> corners) =>
      Path()..addPolygon(corners, true);

  /// Flips the board, so what is drawn next comes out facing the other way.
  static void _mirrorLeftToRight(Canvas canvas) {
    canvas.translate(100, 0);
    canvas.scale(-1, 1);
  }

  /// Draws along [path] with a round-ended, round-cornered pen.
  static void _strokePath(
    Canvas canvas,
    Path path, {
    required double width,
    required Color color,
  }) {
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

  /// A line along [path] that is [width] wide in [color], on an ink line
  /// [widthWithOutline] wide. What shows of the ink either side is the
  /// outline.
  static void _paintOutlinedLine(
    Canvas canvas,
    Path path, {
    required double widthWithOutline,
    required double width,
    required Color color,
  }) {
    _strokePath(canvas, path, width: widthWithOutline, color: _ink);
    _strokePath(canvas, path, width: width, color: color);
  }

  /// Fills [path] with [fill], softens its corners and puts an ink outline
  /// around it.
  ///
  /// Both the soft corners and the outline are round-cornered strokes drawn
  /// along the edge of the shape. A stroke is centred on the edge, so half
  /// of its width lands outside the shape. A stroke [cornerRounding] wide
  /// in the fill colour therefore swells the shape a little and rounds it
  /// off, and a wider ink stroke underneath shows [outlineWidth] beyond
  /// that.
  static void _paintOutlinedShape(
    Canvas canvas,
    Path path,
    Paint fill, {
    required double outlineWidth,
    required double cornerRounding,
  }) {
    _strokePath(
      canvas,
      path,
      width: cornerRounding + outlineWidth * 2,
      color: _ink,
    );
    canvas.drawPath(path, Paint()..color = _ink);
    if (cornerRounding > 0) {
      final roundedEdge = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = cornerRounding
        ..strokeJoin = StrokeJoin.round
        ..strokeCap = StrokeCap.round
        ..color = fill.color
        ..shader = fill.shader;
      canvas.drawPath(path, roundedEdge);
    }
    canvas.drawPath(path, fill);
  }

  /// An outlined shape in the glyph's one colour.
  void _paintFlatShape(Canvas canvas, Path path) {
    _paintOutlinedShape(
      canvas,
      path,
      Paint()..color = _flatColor,
      outlineWidth: 8,
      cornerRounding: 5,
    );
  }

  /// A faint ink shadow of [path], for a place with nothing in it: a rock
  /// already thrown, a star not earned.
  static void _paintGhost(
    Canvas canvas,
    Path path, {
    required double edgeWidth,
    required double opacity,
  }) {
    final faintInk = _ink.withValues(alpha: opacity);
    _strokePath(canvas, path, width: edgeWidth, color: faintInk);
    canvas.drawPath(path, Paint()..color = faintInk);
  }

  // ---------------------------------------------------------------------
  // The single-colour glyphs.

  void _paintPause(Canvas canvas) {
    const barCorner = Radius.circular(4);
    final twoBars = Path()
      ..addRRect(RRect.fromLTRBR(26, 22, 42, 78, barCorner))
      ..addRRect(RRect.fromLTRBR(58, 22, 74, 78, barCorner));
    _paintFlatShape(canvas, twoBars);
  }

  void _paintPlay(Canvas canvas) {
    final triangle = _closedPolygon(const [
      Offset(34, 22),
      Offset(80, 50),
      Offset(34, 78),
    ]);
    _paintFlatShape(canvas, triangle);
  }

  static Path _rightArrow() => _closedPolygon(const [
    Offset(18, 40),
    Offset(50, 40),
    Offset(50, 22),
    Offset(84, 50),
    Offset(50, 78),
    Offset(50, 60),
    Offset(18, 60),
  ]);

  void _paintHome(Canvas canvas) {
    final house = _closedPolygon(const [
      Offset(50, 16),
      Offset(86, 48),
      Offset(74, 48),
      Offset(74, 82),
      Offset(26, 82),
      Offset(26, 48),
      Offset(14, 48),
    ]);
    _paintFlatShape(canvas, house);
    final door = RRect.fromLTRBR(42, 58, 58, 86, const Radius.circular(5));
    canvas.drawRRect(door, Paint()..color = _ink);
  }

  void _paintDragHint(Canvas canvas) {
    final dot = Path()
      ..addOval(Rect.fromCircle(center: const Offset(50, 22), radius: 10));
    _paintFlatShape(canvas, dot);
    final downArrow = _closedPolygon(const [
      Offset(44, 46),
      Offset(56, 46),
      Offset(56, 66),
      Offset(68, 66),
      Offset(50, 88),
      Offset(32, 66),
      Offset(44, 66),
    ]);
    _paintFlatShape(canvas, downArrow);
  }

  void _paintCheck(Canvas canvas) {
    final tick = Path()
      ..moveTo(22, 52)
      ..lineTo(42, 72)
      ..lineTo(80, 28);
    _paintOutlinedLine(
      canvas,
      tick,
      widthWithOutline: 28,
      width: 12,
      color: _flatColor,
    );
  }

  void _paintRestart(Canvas canvas) {
    // Most of a circle, clockwise, with an arrowhead on its end.
    const center = Offset(50, 54);
    const radius = 25.0;
    const startRadians = -10 * math.pi / 180;
    const sweepRadians = 235 * math.pi / 180;
    const endRadians = startRadians + sweepRadians;
    final arc = Path()
      ..addArc(
        Rect.fromCircle(center: center, radius: radius),
        startRadians,
        sweepRadians,
      );

    // Two directions at the end of the arc: away from the middle of the
    // circle, and onward the way the arc was heading.
    final outward = Offset(math.cos(endRadians), math.sin(endRadians));
    final onward = Offset(-math.sin(endRadians), math.cos(endRadians));
    final arcEnd = center + outward * radius;
    final arrowhead = _closedPolygon([
      arcEnd + onward * 24,
      arcEnd + outward * 19 - onward * 4,
      arcEnd - outward * 19 - onward * 4,
    ]);

    // All the ink goes down before any colour, so the arc and the arrowhead
    // read as one shape with one outline around it.
    _strokePath(canvas, arc, width: 30, color: _ink);
    _strokePath(canvas, arrowhead, width: 20, color: _ink);
    canvas.drawPath(arrowhead, Paint()..color = _ink);
    _strokePath(canvas, arc, width: 14, color: _flatColor);
    _strokePath(canvas, arrowhead, width: 4, color: _flatColor);
    canvas.drawPath(arrowhead, Paint()..color = _flatColor);
  }

  void _paintSpeaker(Canvas canvas, {required bool isOn}) {
    final speaker = _closedPolygon(const [
      Offset(14, 40),
      Offset(30, 40),
      Offset(50, 24),
      Offset(50, 76),
      Offset(30, 60),
      Offset(14, 60),
    ]);
    final besideSpeaker = isOn ? _soundWaves() : _mutedCross();
    _strokePath(canvas, besideSpeaker, width: 22, color: _ink);
    _paintOutlinedShape(
      canvas,
      speaker,
      Paint()..color = _flatColor,
      outlineWidth: 8,
      cornerRounding: 5,
    );
    _strokePath(
      canvas,
      besideSpeaker,
      width: 7,
      color: isOn ? _flatColor : UiColors.tomato,
    );
  }

  /// Two arcs to the right of the speaker, one inside the other.
  static Path _soundWaves() {
    const center = Offset(52, 50);
    const startRadians = -0.8;
    const sweepRadians = 1.6;
    return Path()
      ..addArc(
        Rect.fromCircle(center: center, radius: 18),
        startRadians,
        sweepRadians,
      )
      ..addArc(
        Rect.fromCircle(center: center, radius: 33),
        startRadians,
        sweepRadians,
      );
  }

  static Path _mutedCross() => Path()
    ..moveTo(66, 39)
    ..lineTo(88, 61)
    ..moveTo(88, 39)
    ..lineTo(66, 61);

  /// Four corner brackets: at the corners of the board for "go fullscreen",
  /// turned to point at its middle for "leave fullscreen".
  void _paintFullscreenBrackets(Canvas canvas, {required bool pointOutward}) {
    // Distances from the middle of the board, the same across and down: to
    // the elbow of each bracket, and to the ends of its two arms.
    final elbow = pointOutward ? 30.0 : 14.0;
    final armEnd = pointOutward ? 10.0 : 34.0;
    final brackets = Path();
    // -1 is the left or the top half of the board, 1 the right or bottom.
    for (final sideX in const [-1.0, 1.0]) {
      for (final sideY in const [-1.0, 1.0]) {
        brackets
          ..moveTo(50 + sideX * elbow, 50 + sideY * armEnd)
          ..lineTo(50 + sideX * elbow, 50 + sideY * elbow)
          ..lineTo(50 + sideX * armEnd, 50 + sideY * elbow);
      }
    }
    _paintOutlinedLine(
      canvas,
      brackets,
      widthWithOutline: 23,
      width: 9,
      color: _flatColor,
    );
  }

  // ---------------------------------------------------------------------
  // The illustrated glyphs.

  void _paintRock(Canvas canvas, {required bool isSpent}) {
    const cornersBeforeShrinking = [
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
    // Pulled in towards the middle, so the thick outline fits on the board.
    Offset shrink(Offset corner) =>
        Offset(50 + (corner.dx - 50) * 0.84, 51 + (corner.dy - 51) * 0.84);
    final rock = _closedPolygon([
      for (final corner in cornersBeforeShrinking) shrink(corner),
    ]);
    if (isSpent) {
      // A used rock is just the dent it left behind.
      _paintGhost(canvas, rock, edgeWidth: 12, opacity: 0.20);
      return;
    }
    _paintOutlinedShape(
      canvas,
      rock,
      Paint()..color = UiColors.rock,
      outlineWidth: 8,
      cornerRounding: 8,
    );

    // Two flat facets, cut off at the edge of the rock.
    canvas.save();
    canvas.clipPath(rock);
    final shadedSide = _closedPolygon(const [
      Offset(100, 38),
      Offset(100, 100),
      Offset(18, 100),
      Offset(46, 74),
      Offset(70, 62),
    ]);
    canvas.drawPath(shadedSide, Paint()..color = UiColors.rockShade);
    final glint = _closedPolygon(const [
      Offset(24, 30),
      Offset(46, 20),
      Offset(52, 30),
      Offset(30, 42),
    ]);
    canvas.drawPath(
      glint,
      Paint()..color = UiColors.white.withValues(alpha: 0.55),
    );
    canvas.restore();
  }

  void _paintFace(Canvas canvas, {required bool isKnockedOut}) {
    final skinColor = isKnockedOut
        ? const Color(0xFFD9CFC2)
        : const Color(0xFFFFD8A6);
    final head = Path()
      ..addOval(Rect.fromCircle(center: const Offset(50, 60), radius: 29));
    _paintOutlinedShape(
      canvas,
      head,
      Paint()..color = skinColor,
      outlineWidth: 8,
      cornerRounding: 0,
    );
    final blushOpacity = isKnockedOut ? 0.0 : 0.65;
    final cheek = Paint()
      ..color = const Color(0xFFFF8B7B).withValues(alpha: blushOpacity);
    canvas.drawCircle(const Offset(29, 70), 6, cheek);
    canvas.drawCircle(const Offset(71, 70), 6, cheek);
    if (isKnockedOut) {
      _paintCrossedEyesAndWavyMouth(canvas);
    } else {
      _paintBrightEyesAndSmile(canvas);
    }
    // The cap goes on last, over the top of the head.
    _paintBobbleCap(canvas, isFaded: isKnockedOut);
  }

  void _paintCrossedEyesAndWavyMouth(Canvas canvas) {
    for (final eyeCenterX in const [38.0, 62.0]) {
      final cross = Path()
        ..moveTo(eyeCenterX - 5, 58)
        ..lineTo(eyeCenterX + 5, 68)
        ..moveTo(eyeCenterX + 5, 58)
        ..lineTo(eyeCenterX - 5, 68);
      _strokePath(canvas, cross, width: 4.5, color: _ink);
    }
    final wavyMouth = Path()
      ..moveTo(40, 78)
      ..quadraticBezierTo(45, 73, 50, 78)
      ..quadraticBezierTo(55, 83, 60, 78);
    _strokePath(canvas, wavyMouth, width: 4, color: _ink);
  }

  void _paintBrightEyesAndSmile(Canvas canvas) {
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
    final smile = Path()
      ..moveTo(42, 73)
      ..quadraticBezierTo(50, 82, 58, 73);
    _strokePath(canvas, smile, width: 4.5, color: _ink);
  }

  /// A cap with a lighter band above its brim and a bobble on top.
  void _paintBobbleCap(Canvas canvas, {required bool isFaded}) {
    final capColor = isFaded ? const Color(0xFF9FA7B0) : UiColors.tomato;
    final cap = Path()
      ..moveTo(21, 50)
      ..cubicTo(21, 12, 79, 12, 79, 50)
      ..quadraticBezierTo(50, 38, 21, 50)
      ..close();
    _paintOutlinedShape(
      canvas,
      cap,
      Paint()..color = capColor,
      outlineWidth: 7,
      cornerRounding: 3,
    );
    final band = Path()
      ..moveTo(25, 46)
      ..quadraticBezierTo(50, 35, 75, 46);
    _strokePath(
      canvas,
      band,
      width: 4,
      color: UiColors.white.withValues(alpha: isFaded ? 0.25 : 0.45),
    );
    final bobble = Path()
      ..addOval(Rect.fromCircle(center: const Offset(50, 16), radius: 6));
    _paintOutlinedShape(
      canvas,
      bobble,
      Paint()..color = UiColors.cream,
      outlineWidth: 6,
      cornerRounding: 0,
    );
  }

  /// A five-pointed star with one point straight up.
  static Path starPath({
    double centerX = 50,
    double centerY = 54,
    double outerRadius = 35,
    double innerRadius = 18.5,
  }) {
    // Ten corners a tenth of a turn apart, starting at the top: the five
    // points on the outer radius, and between them the five notches on the
    // inner one.
    final corners = <Offset>[];
    for (var i = 0; i < 10; i++) {
      final radius = i.isEven ? outerRadius : innerRadius;
      final angle = -math.pi / 2 + i * math.pi / 5;
      corners.add(
        Offset(
          centerX + math.cos(angle) * radius,
          centerY + math.sin(angle) * radius,
        ),
      );
    }
    return _closedPolygon(corners);
  }

  void _paintStar(Canvas canvas, {required bool isFilled}) {
    final star = starPath();
    if (!isFilled) {
      _paintGhost(canvas, star, edgeWidth: 24, opacity: 0.16);
      return;
    }
    final goldGradient = Paint()
      ..shader = const LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [Color(0xFFFFE76A), UiColors.sun, Color(0xFFFFA91F)],
      ).createShader(const Rect.fromLTWH(0, 10, 100, 85));
    _paintOutlinedShape(
      canvas,
      star,
      goldGradient,
      outlineWidth: 8,
      cornerRounding: 8,
    );
    final shine = Path()
      ..moveTo(33, 43)
      ..quadraticBezierTo(38, 35, 46, 32);
    _strokePath(
      canvas,
      shine,
      width: 5,
      color: UiColors.white.withValues(alpha: 0.75),
    );
  }

  void _paintLock(Canvas canvas) {
    final shackle = Path()
      ..moveTo(32, 50)
      ..lineTo(32, 36)
      ..arcToPoint(const Offset(68, 36), radius: const Radius.circular(18))
      ..lineTo(68, 50);
    _paintOutlinedLine(
      canvas,
      shackle,
      widthWithOutline: 24,
      width: 9,
      color: const Color(0xFFDCE1E6),
    );
    final body = Path()
      ..addRRect(RRect.fromLTRBR(22, 48, 78, 86, const Radius.circular(8)));
    _paintOutlinedShape(
      canvas,
      body,
      Paint()..color = color ?? UiColors.sun,
      outlineWidth: 8,
      cornerRounding: 6,
    );
    // The keyhole: a round hole with a slot below it.
    canvas.drawCircle(const Offset(50, 62), 6.5, Paint()..color = _ink);
    canvas.drawRRect(
      RRect.fromLTRBR(46.5, 62, 53.5, 77, const Radius.circular(2)),
      Paint()..color = _ink,
    );
  }

  @override
  bool shouldRepaint(GlyphPainter old) =>
      old.glyph != glyph || old.color != color;
}
