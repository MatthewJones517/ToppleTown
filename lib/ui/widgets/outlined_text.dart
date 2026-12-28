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

  /// Colour of the outline.
  final Color outline;

  /// Width of the outline. It is centred on the edge of each letter, so
  /// half of it shows outside the letter.
  final double strokeWidth;

  /// How far the outline is repeated downward, like the lip of a button.
  final double drop;
  final TextAlign? textAlign;
  final int? maxLines;

  @override
  Widget build(BuildContext context) {
    final outlinePaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeJoin = StrokeJoin.round
      ..color = outline;
    final outlineStyle = style.copyWith(foreground: outlinePaint);

    // The same text three times, back to front: the outline moved down by
    // the drop, the outline, and the filled letters. Only the letters take
    // part in layout; the outlines are pinned to them, so the widget is the
    // size of plain text.
    return Stack(
      clipBehavior: Clip.none,
      children: [
        if (drop > 0)
          Positioned(
            left: 0,
            right: 0,
            top: drop,
            child: _buildOutlineLayer(outlineStyle),
          ),
        Positioned(
          left: 0,
          right: 0,
          top: 0,
          child: _buildOutlineLayer(outlineStyle),
        ),
        _buildFillLayer(),
      ],
    );
  }

  Text _buildTextLayer(TextStyle layerStyle) => Text(
    text,
    style: layerStyle,
    textAlign: textAlign,
    maxLines: maxLines,
    softWrap: maxLines != 1,
    overflow: maxLines == null ? null : TextOverflow.visible,
  );

  /// Hidden from screen readers, which should read the text out once and
  /// not once per layer.
  Widget _buildOutlineLayer(TextStyle outlineStyle) =>
      ExcludeSemantics(child: _buildTextLayer(outlineStyle));

  Widget _buildFillLayer() {
    final gradient = this.gradient;
    if (gradient == null) {
      return _buildTextLayer(style.copyWith(color: color));
    }
    // White letters are the stencil; the gradient shows wherever they are.
    return ShaderMask(
      blendMode: BlendMode.srcIn,
      shaderCallback: (bounds) => gradient.createShader(bounds),
      child: _buildTextLayer(style.copyWith(color: UiColors.white)),
    );
  }
}
