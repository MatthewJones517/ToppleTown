/// The toy-block look: thick outline, a darker lip along the bottom, a soft
/// shadow underneath. Panels and buttons are both made of it.
library;

import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../../game/contract/audio.dart';
import '../sounds.dart';
import '../theme.dart';
import 'glyphs.dart';
import 'outlined_text.dart';

/// A face colour with the darker colour of its lip.
@immutable
class Tone {
  const Tone(this.face, this.lip);

  final Color face;
  final Color lip;

  static const Tone cream = Tone(UiColors.cream, UiColors.creamShade);
  static const Tone wood = Tone(UiColors.wood, UiColors.woodShade);
  static const Tone sky = Tone(UiColors.sky, UiColors.skyShade);
  static const Tone grass = Tone(UiColors.grass, UiColors.grassShade);
  static const Tone sun = Tone(UiColors.sun, UiColors.sunShade);
  static const Tone tomato = Tone(UiColors.tomato, UiColors.tomatoShade);
  static const Tone stone = Tone(Color(0xFFC9CED4), Color(0xFF8C949D));
}

/// Paints one toy block the size of its canvas: the shadow, then the lip,
/// then the face sitting on top of the lip, then the ink outlines.
class ChunkyPainter extends CustomPainter {
  const ChunkyPainter({
    required this.tone,
    this.radius = 22,
    this.outlineWidth = 4,
    this.lipHeight = 6,
    this.press = 0,
    this.grain = false,
    this.gloss = false,
    this.shadow = true,
  });

  final Tone tone;

  /// Corner radius. A block too small for it gets fully round ends instead.
  final double radius;

  /// Width of the ink outline.
  final double outlineWidth;

  /// Height of the darker strip that shows below the face.
  final double lipHeight;

  /// 0 at rest, 1 fully pushed in (the face sits down on the lip).
  final double press;

  /// Draws wood grain on the face.
  final bool grain;

  /// Draws a shiny band across the top, for buttons.
  final bool gloss;

  /// Draws the soft shadow underneath.
  final bool shadow;

  /// A face shorter than this inside its outline is left plain: there is no
  /// room on it for a gloss band or a highlight.
  static const int _minFaceHeightForShine = 12;

  /// The gloss band covers this much of the face's height, from the top.
  static const double _glossBandHeightFraction = 0.36;

  /// One line of wood grain for about this much height of the face.
  static const int _grainRowSpacing = 26;

  @override
  void paint(Canvas canvas, Size size) {
    final cornerRadius = Radius.circular(
      math.min(radius, size.shortestSide / 2),
    );
    // Pressing moves the top of the block down by up to one lip, and the
    // bottom of the face with it, until the lip is covered.
    final pressedTop = lipHeight * press;
    final block = RRect.fromRectAndRadius(
      Rect.fromLTRB(0, pressedTop, size.width, size.height),
      cornerRadius,
    );
    final face = RRect.fromRectAndRadius(
      Rect.fromLTRB(
        0,
        pressedTop,
        size.width,
        size.height - lipHeight + pressedTop,
      ),
      cornerRadius,
    );

    if (shadow) _paintShadow(canvas, size, cornerRadius);
    // The lip is the part of the whole block that the face leaves showing.
    canvas.drawRRect(block, Paint()..color = tone.lip);
    canvas.drawRRect(face, Paint()..color = tone.face);
    _paintFaceDecoration(canvas, face, cornerRadius);
    _paintOutlines(canvas, block, face);
  }

  /// A blurred dark shape a little narrower than the block and a little
  /// below it. It stays put when the block is pressed.
  void _paintShadow(Canvas canvas, Size size, Radius cornerRadius) {
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTRB(2, 8, size.width - 2, size.height + 7),
        cornerRadius,
      ),
      Paint()
        ..color = UiColors.ink.withValues(alpha: 0.34)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 7),
    );
  }

  /// The grain and the shine, clipped so neither spills off the face.
  void _paintFaceDecoration(Canvas canvas, RRect face, Radius cornerRadius) {
    canvas.save();
    canvas.clipRRect(face);
    if (grain) _paintGrain(canvas, face.outerRect);
    final insideOutline = face.outerRect.deflate(outlineWidth + 2);
    final hasRoomForShine = insideOutline.height > _minFaceHeightForShine;
    if (gloss && hasRoomForShine) {
      _paintGlossBand(canvas, insideOutline);
    } else if (hasRoomForShine) {
      _paintInnerHighlight(canvas, face, cornerRadius);
    }
    canvas.restore();
  }

  void _paintGlossBand(Canvas canvas, Rect insideOutline) {
    final band = Rect.fromLTRB(
      insideOutline.left + 3,
      insideOutline.top + 1,
      insideOutline.right - 3,
      insideOutline.top + 1 + insideOutline.height * _glossBandHeightFraction,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(band, Radius.circular(band.height / 2)),
      Paint()..color = UiColors.white.withValues(alpha: 0.26),
    );
  }

  /// A thin light edge just inside the outline.
  void _paintInnerHighlight(Canvas canvas, RRect face, Radius cornerRadius) {
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        face.outerRect.deflate(outlineWidth + 1.5),
        cornerRadius - Radius.circular(outlineWidth),
      ),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3
        ..color = UiColors.white.withValues(alpha: 0.30),
    );
  }

  /// One outline around the face and one around the whole block. Together
  /// they frame the lip as well.
  void _paintOutlines(Canvas canvas, RRect block, RRect face) {
    final outline = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = outlineWidth
      ..color = UiColors.ink;
    // A stroke is centred on its path, so half of it would fall outside.
    canvas.drawRRect(face.deflate(outlineWidth / 2), outline);
    canvas.drawRRect(block.deflate(outlineWidth / 2), outline);
  }

  /// A few gentle S-shaped lines across [faceRect]. Odd and even rows start
  /// and end in different places and bend opposite ways, so the grain does
  /// not look ruled.
  void _paintGrain(Canvas canvas, Rect faceRect) {
    final grainPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.5
      ..strokeCap = StrokeCap.round
      ..color = tone.lip.withValues(alpha: 0.45);
    final rowCount = math.max(2, (faceRect.height / _grainRowSpacing).round());
    for (var row = 0; row < rowCount; row++) {
      final y = faceRect.top + faceRect.height * (row + 0.62) / rowCount;
      final bend = (row.isEven ? 1 : -1) * 3.0;
      final startX =
          faceRect.left + faceRect.width * (row.isEven ? 0.06 : 0.30);
      final endX = faceRect.left + faceRect.width * (row.isEven ? 0.62 : 0.95);
      final grainLine = Path()
        ..moveTo(startX, y)
        ..cubicTo(
          startX + (endX - startX) * 0.3,
          y - bend,
          startX + (endX - startX) * 0.7,
          y + bend,
          endX,
          y,
        );
      canvas.drawPath(grainLine, grainPaint);
    }
  }

  @override
  bool shouldRepaint(ChunkyPainter old) =>
      old.tone != tone ||
      old.radius != radius ||
      old.outlineWidth != outlineWidth ||
      old.lipHeight != lipHeight ||
      old.press != press ||
      old.grain != grain ||
      old.gloss != gloss ||
      old.shadow != shadow;
}

/// A static panel. [radius], [outlineWidth], [lipHeight], [grain] and
/// [shadow] mean what they mean on [ChunkyPainter].
class ChunkyBox extends StatelessWidget {
  const ChunkyBox({
    super.key,
    required this.child,
    this.tone = Tone.cream,
    this.radius = 22,
    this.outlineWidth = 4,
    this.lipHeight = 6,
    this.padding = const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
    this.grain = false,
    this.shadow = true,
  });

  final Widget child;
  final Tone tone;
  final double radius;
  final double outlineWidth;
  final double lipHeight;
  final bool grain;
  final bool shadow;

  /// Space around [child] on the face. The lip is added below it, so the
  /// child never sits on the lip.
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      painter: ChunkyPainter(
        tone: tone,
        radius: radius,
        outlineWidth: outlineWidth,
        lipHeight: lipHeight,
        grain: grain,
        shadow: shadow,
      ),
      child: Padding(
        padding: padding + EdgeInsets.only(bottom: lipHeight),
        child: child,
      ),
    );
  }
}

/// Handles press, hover and the click sound, and hands the builder a
/// press amount (0 up, 1 down, briefly negative as it springs back).
class Pressable extends StatefulWidget {
  const Pressable({
    super.key,
    required this.onPressed,
    required this.builder,
    this.sound = Sfx.uiClick,
    this.semanticLabel,
  });

  /// Null disables the control.
  final VoidCallback? onPressed;
  final Widget Function(BuildContext context, double press) builder;
  final Sfx sound;
  final String? semanticLabel;

  @override
  State<Pressable> createState() => _PressableState();
}

class _PressableState extends State<Pressable>
    with SingleTickerProviderStateMixin {
  /// How far past its resting position the control may bounce on the way
  /// back up. The elastic curve overshoots, and a controller cuts off
  /// anything outside its bounds.
  static const double _springBackOvershoot = -0.6;

  /// How much bigger the control is drawn while the mouse is over it.
  static const double _hoverScale = 1.06;

  /// The press amount: 0 up, 1 down.
  late final AnimationController _pressController = AnimationController(
    vsync: this,
    lowerBound: _springBackOvershoot,
    upperBound: 1,
    value: 0,
  );
  bool _isHovered = false;

  bool get _isEnabled => widget.onPressed != null;

  void _pushDown() {
    if (!_isEnabled) return;
    _pressController.animateTo(
      1,
      duration: const Duration(milliseconds: 60),
      curve: Curves.easeOut,
    );
  }

  void _springBack() {
    _pressController.animateTo(
      0,
      duration: const Duration(milliseconds: 480),
      curve: Curves.elasticOut,
    );
  }

  void _setHovered(bool isHovered) {
    if (!_isEnabled || _isHovered == isHovered) return;
    setState(() => _isHovered = isHovered);
    if (isHovered) UiSoundScope.of(context).hover();
  }

  void _playSoundAndPress() {
    UiSoundScope.of(context).play(widget.sound);
    widget.onPressed!();
  }

  @override
  void dispose() {
    _pressController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      enabled: _isEnabled,
      label: widget.semanticLabel,
      child: MouseRegion(
        cursor: _isEnabled ? SystemMouseCursors.click : MouseCursor.defer,
        onEnter: (_) => _setHovered(true),
        onExit: (_) => _setHovered(false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: (_) => _pushDown(),
          onTapUp: (_) => _springBack(),
          onTapCancel: _springBack,
          onTap: _isEnabled ? _playSoundAndPress : null,
          child: AnimatedScale(
            scale: _isHovered ? _hoverScale : 1,
            duration: const Duration(milliseconds: 260),
            curve: Curves.easeOutBack,
            child: AnimatedBuilder(
              animation: _pressController,
              builder: (context, _) =>
                  widget.builder(context, _pressController.value),
            ),
          ),
        ),
      ),
    );
  }
}

/// The standard button: a coloured block with a label, an icon, or both.
///
/// Everything about it is sized from [height], so a taller button is the
/// same button, bigger.
class ChunkyButton extends StatelessWidget {
  const ChunkyButton({
    super.key,
    required this.onPressed,
    this.label,
    this.glyph,
    this.tone = Tone.grass,
    this.height = 64,
    this.minWidth = 0,
    this.fontSize,
    this.sound = Sfx.uiClick,
    this.semanticLabel,
  }) : assert(label != null || glyph != null);

  /// Null disables the button and turns it grey.
  final VoidCallback? onPressed;
  final String? label;
  final Glyph? glyph;
  final Tone tone;

  /// Total height including the lip.
  final double height;
  final double minWidth;

  /// Size of the label. Left out, it follows [height].
  final double? fontSize;
  final Sfx sound;

  /// What a screen reader says. Left out, it is [label].
  final String? semanticLabel;

  bool get _isIconOnly => label == null;

  @override
  Widget build(BuildContext context) {
    final lipHeight = (height * 0.12).clamp(5.0, 10.0);
    final isEnabled = onPressed != null;
    final content = _buildContent();
    return Pressable(
      onPressed: onPressed,
      sound: sound,
      semanticLabel: semanticLabel ?? label,
      builder: (context, press) {
        return Opacity(
          opacity: isEnabled ? 1 : 0.55,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              // Never narrower than it is tall: an icon button is a circle.
              minWidth: _isIconOnly ? height : math.max(minWidth, height),
              minHeight: height,
              maxHeight: height,
            ),
            child: CustomPaint(
              painter: ChunkyPainter(
                tone: isEnabled ? tone : Tone.stone,
                radius: _isIconOnly ? height / 2 : height * 0.36,
                outlineWidth: 4,
                lipHeight: lipHeight,
                press: press,
                gloss: true,
              ),
              child: Padding(
                padding: EdgeInsets.only(
                  left: _isIconOnly ? 0 : height * 0.40,
                  right: _isIconOnly ? 0 : height * 0.40,
                  bottom: lipHeight,
                ),
                // The label and icon ride down with the face as it is
                // pressed.
                child: Transform.translate(
                  offset: Offset(0, lipHeight * press),
                  child: Center(widthFactor: 1, child: content),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  /// The icon, the label, or the icon then the label.
  Widget _buildContent() {
    final labelFontSize = fontSize ?? height * 0.42;
    return Row(
      mainAxisSize: MainAxisSize.min,
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        if (glyph != null)
          GlyphIcon(glyph!, size: _isIconOnly ? height * 0.62 : height * 0.58),
        if (glyph != null && !_isIconOnly) SizedBox(width: height * 0.08),
        if (!_isIconOnly)
          OutlinedText(
            label!,
            style: UiText.display(labelFontSize, spacing: 0.5),
            color: UiColors.white,
            strokeWidth: math.max(4, labelFontSize * 0.22),
            drop: math.max(2, labelFontSize * 0.09),
            maxLines: 1,
          ),
      ],
    );
  }
}
