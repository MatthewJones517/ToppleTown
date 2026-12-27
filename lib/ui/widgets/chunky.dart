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

class ChunkyPainter extends CustomPainter {
  const ChunkyPainter({
    required this.tone,
    this.radius = 22,
    this.border = 4,
    this.lip = 6,
    this.press = 0,
    this.grain = false,
    this.gloss = false,
    this.shadow = true,
  });

  final Tone tone;
  final double radius;
  final double border;
  final double lip;

  /// 0 at rest, 1 fully pushed in (the face sits down on the lip).
  final double press;

  /// Draws wood grain on the face.
  final bool grain;

  /// Draws a shiny band across the top, for buttons.
  final bool gloss;
  final bool shadow;

  @override
  void paint(Canvas canvas, Size size) {
    final r = Radius.circular(math.min(radius, size.shortestSide / 2));
    final top = lip * press;
    final body = RRect.fromRectAndRadius(
      Rect.fromLTRB(0, top, size.width, size.height),
      r,
    );
    final face = RRect.fromRectAndRadius(
      Rect.fromLTRB(0, top, size.width, size.height - lip + top),
      r,
    );
    if (shadow) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTRB(2, 8, size.width - 2, size.height + 7),
          r,
        ),
        Paint()
          ..color = UiColors.ink.withValues(alpha: 0.34)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 7),
      );
    }
    canvas.drawRRect(body, Paint()..color = tone.lip);
    canvas.drawRRect(face, Paint()..color = tone.face);

    canvas.save();
    canvas.clipRRect(face);
    if (grain) _paintGrain(canvas, face.outerRect);
    final inner = face.outerRect.deflate(border + 2);
    if (gloss && inner.height > 12) {
      final band = Rect.fromLTRB(
        inner.left + 3,
        inner.top + 1,
        inner.right - 3,
        inner.top + 1 + inner.height * 0.36,
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(band, Radius.circular(band.height / 2)),
        Paint()..color = UiColors.white.withValues(alpha: 0.26),
      );
    } else if (inner.height > 12) {
      // A thin light edge under the top outline.
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          face.outerRect.deflate(border + 1.5),
          r - Radius.circular(border),
        ),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3
          ..color = UiColors.white.withValues(alpha: 0.30),
      );
    }
    canvas.restore();

    final line = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = border
      ..color = UiColors.ink;
    canvas.drawRRect(face.deflate(border / 2), line);
    canvas.drawRRect(body.deflate(border / 2), line);
  }

  void _paintGrain(Canvas canvas, Rect rect) {
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.5
      ..strokeCap = StrokeCap.round
      ..color = tone.lip.withValues(alpha: 0.45);
    final rows = math.max(2, (rect.height / 26).round());
    for (var i = 0; i < rows; i++) {
      final y = rect.top + rect.height * (i + 0.62) / rows;
      final wave = (i.isEven ? 1 : -1) * 3.0;
      final start = rect.left + rect.width * (i.isEven ? 0.06 : 0.30);
      final end = rect.left + rect.width * (i.isEven ? 0.62 : 0.95);
      final path = Path()
        ..moveTo(start, y)
        ..cubicTo(
          start + (end - start) * 0.3,
          y - wave,
          start + (end - start) * 0.7,
          y + wave,
          end,
          y,
        );
      canvas.drawPath(path, paint);
    }
  }

  @override
  bool shouldRepaint(ChunkyPainter old) =>
      old.tone != tone ||
      old.radius != radius ||
      old.border != border ||
      old.lip != lip ||
      old.press != press ||
      old.grain != grain ||
      old.gloss != gloss ||
      old.shadow != shadow;
}

/// A static panel.
class ChunkyBox extends StatelessWidget {
  const ChunkyBox({
    super.key,
    required this.child,
    this.tone = Tone.cream,
    this.radius = 22,
    this.border = 4,
    this.lip = 6,
    this.padding = const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
    this.grain = false,
    this.shadow = true,
  });

  final Widget child;
  final Tone tone;
  final double radius;
  final double border;
  final double lip;
  final EdgeInsets padding;
  final bool grain;
  final bool shadow;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      painter: ChunkyPainter(
        tone: tone,
        radius: radius,
        border: border,
        lip: lip,
        grain: grain,
        shadow: shadow,
      ),
      child: Padding(
        padding: padding + EdgeInsets.only(bottom: lip),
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
  late final AnimationController _c = AnimationController(
    vsync: this,
    lowerBound: -0.6,
    upperBound: 1,
    value: 0,
  );
  bool _hover = false;

  bool get _enabled => widget.onPressed != null;

  void _down() {
    if (!_enabled) return;
    _c.animateTo(
      1,
      duration: const Duration(milliseconds: 60),
      curve: Curves.easeOut,
    );
  }

  void _up() {
    _c.animateTo(
      0,
      duration: const Duration(milliseconds: 480),
      curve: Curves.elasticOut,
    );
  }

  void _setHover(bool value) {
    if (!_enabled || _hover == value) return;
    setState(() => _hover = value);
    if (value) UiSoundScope.of(context).hover();
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      enabled: _enabled,
      label: widget.semanticLabel,
      child: MouseRegion(
        cursor: _enabled ? SystemMouseCursors.click : MouseCursor.defer,
        onEnter: (_) => _setHover(true),
        onExit: (_) => _setHover(false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: (_) => _down(),
          onTapUp: (_) => _up(),
          onTapCancel: _up,
          onTap: !_enabled
              ? null
              : () {
                  UiSoundScope.of(context).play(widget.sound);
                  widget.onPressed!();
                },
          child: AnimatedScale(
            scale: _hover ? 1.06 : 1,
            duration: const Duration(milliseconds: 260),
            curve: Curves.easeOutBack,
            child: AnimatedBuilder(
              animation: _c,
              builder: (context, _) => widget.builder(context, _c.value),
            ),
          ),
        ),
      ),
    );
  }
}

/// The standard button: a coloured block with a label, an icon, or both.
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

  final VoidCallback? onPressed;
  final String? label;
  final Glyph? glyph;
  final Tone tone;

  /// Total height including the lip.
  final double height;
  final double minWidth;
  final double? fontSize;
  final Sfx sound;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final lip = (height * 0.12).clamp(5.0, 10.0);
    final iconOnly = label == null;
    final size = fontSize ?? height * 0.42;
    final content = Row(
      mainAxisSize: MainAxisSize.min,
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        if (glyph != null)
          GlyphIcon(glyph!, size: iconOnly ? height * 0.62 : height * 0.58),
        if (glyph != null && !iconOnly) SizedBox(width: height * 0.08),
        if (!iconOnly)
          OutlinedText(
            label!,
            style: UiText.display(size, spacing: 0.5),
            color: UiColors.white,
            strokeWidth: math.max(4, size * 0.22),
            drop: math.max(2, size * 0.09),
            maxLines: 1,
          ),
      ],
    );
    final enabled = onPressed != null;
    return Pressable(
      onPressed: onPressed,
      sound: sound,
      semanticLabel: semanticLabel ?? label,
      builder: (context, press) {
        return Opacity(
          opacity: enabled ? 1 : 0.55,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              minWidth: iconOnly ? height : math.max(minWidth, height),
              minHeight: height,
              maxHeight: height,
            ),
            child: CustomPaint(
              painter: ChunkyPainter(
                tone: enabled ? tone : Tone.stone,
                radius: iconOnly ? height / 2 : height * 0.36,
                border: 4,
                lip: lip,
                press: press,
                gloss: true,
              ),
              child: Padding(
                padding: EdgeInsets.only(
                  left: iconOnly ? 0 : height * 0.40,
                  right: iconOnly ? 0 : height * 0.40,
                  bottom: lip,
                ),
                child: Transform.translate(
                  offset: Offset(0, lip * press),
                  child: Center(widthFactor: 1, child: content),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
