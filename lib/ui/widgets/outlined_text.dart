import 'package:flutter/widgets.dart';

import '../theme.dart';

/// Text with a thick outline and a small hard drop below it, so it stays
/// readable over anything the 3D scene puts behind it.
///
/// [style] must not set a colour; pass [color] or [gradient] instead.
class OutlinedText extends StatelessWidget {
  const OutlinedText(
    this.text, {
    super.key,
    required this.style,
    this.color = UiColors.cream,
    this.gradient,
    this.outline = UiColors.ink,
    this.strokeWidth = 6,
    this.drop = 3,
    this.textAlign,
    this.maxLines,
  });

  final String text;
  final TextStyle style;
  final Color color;

  /// Fills the letters top to bottom instead of [color].
  final Gradient? gradient;
  final Color outline;
  final double strokeWidth;

  /// How far the outline is repeated downward, like the lip of a button.
  final double drop;
  final TextAlign? textAlign;
  final int? maxLines;

  @override
  Widget build(BuildContext context) {
    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeJoin = StrokeJoin.round
      ..color = outline;
    final strokeStyle = style.copyWith(foreground: stroke);
    Text layer(TextStyle s) => Text(
      text,
      style: s,
      textAlign: textAlign,
      maxLines: maxLines,
      softWrap: maxLines != 1,
      overflow: maxLines == null ? null : TextOverflow.visible,
    );
    Widget fill = layer(
      style.copyWith(color: gradient == null ? color : UiColors.white),
    );
    final g = gradient;
    if (g != null) {
      fill = ShaderMask(
        blendMode: BlendMode.srcIn,
        shaderCallback: (rect) => g.createShader(rect),
        child: fill,
      );
    }
    return Stack(
      clipBehavior: Clip.none,
      children: [
        if (drop > 0)
          Positioned(
            left: 0,
            right: 0,
            top: drop,
            child: ExcludeSemantics(child: layer(strokeStyle)),
          ),
        Positioned(
          left: 0,
          right: 0,
          top: 0,
          child: ExcludeSemantics(child: layer(strokeStyle)),
        ),
        fill,
      ],
    );
  }
}
