import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../theme.dart';

/// The game's name as a stack of fat letters. The top word is mid-topple:
/// its last letters lean further and further and the final one is on its
/// way off the edge.
class TitleLogo extends StatefulWidget {
  const TitleLogo({
    super.key,
    this.height = 260,
    this.animate = true,
    this.dropIn = true,
  });

  /// Height the logo is fitted into, in design units.
  final double height;

  /// Keeps the letters gently rocking.
  final bool animate;

  /// Letters fall into place one after another when first shown.
  final bool dropIn;

  @override
  State<TitleLogo> createState() => _TitleLogoState();
}

class _TitleLogoState extends State<TitleLogo> with TickerProviderStateMixin {
  late final AnimationController _idle = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 3200),
  );
  late final AnimationController _drop = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1500),
    value: widget.dropIn ? 0 : 1,
  );

  static const double _topSize = 112;
  static const double _bottomSize = 126;

  @override
  void initState() {
    super.initState();
    if (widget.animate) _idle.repeat();
    if (widget.dropIn) _drop.forward();
  }

  @override
  void dispose() {
    _idle.dispose();
    _drop.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final words = kGameTitle.toUpperCase().split(' ');
    final top = words.first;
    final bottom = words.skip(1).join(' ');
    return SizedBox(
      height: widget.height,
      child: FittedBox(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(30, 20, 44, 26),
          child: AnimatedBuilder(
            animation: Listenable.merge([_idle, _drop]),
            builder: (context, _) => Semantics(
              label: kGameTitle,
              excludeSemantics: true,
              // Built bottom-up so the top word paints last and its falling
              // letter lands in front of the word below.
              child: Column(
                mainAxisSize: MainAxisSize.min,
                verticalDirection: VerticalDirection.up,
                children: [
                  if (bottom.isNotEmpty)
                    _word(bottom, top.length, toppling: false),
                  Transform.translate(
                    offset: Offset(0, bottom.isEmpty ? 0 : 4),
                    child: _word(top, 0, toppling: bottom.isNotEmpty),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// One word. Outlines and fills are separate passes so a letter's
  /// outline never paints over its neighbour's face.
  Widget _word(String word, int firstIndex, {required bool toppling}) {
    return Stack(
      clipBehavior: Clip.none,
      children: [
        _line(word, firstIndex, stroke: true, toppling: toppling),
        _line(word, firstIndex, stroke: false, toppling: toppling),
      ],
    );
  }

  Widget _line(
    String word,
    int firstIndex, {
    required bool stroke,
    required bool toppling,
  }) {
    final size = toppling ? _topSize : _bottomSize;
    final n = word.length;
    final phase = _idle.value * 2 * math.pi;
    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        for (var i = 0; i < n; i++)
          _letter(
            word[i],
            size: size,
            stroke: stroke,
            order: firstIndex + i,
            lean: _lean(i, n, toppling, phase),
            sink: toppling ? _sink(i, n) : 0,
            warm: toppling,
          ),
      ],
    );
  }

  /// Rotation of letter [i] in radians.
  double _lean(int i, int n, bool toppling, double phase) {
    const deg = math.pi / 180;
    final wobble = math.sin(phase + i * 1.7);
    if (!toppling) return ((i.isEven ? -2.0 : 2.0) + wobble * 0.9) * deg;
    final u = n <= 1 ? 0.0 : i / (n - 1);
    if (u < 0.45) return ((i.isEven ? -3.0 : 2.5) + wobble * 0.9) * deg;
    final fall = (u - 0.45) / 0.55;
    return (3 + 25 * fall * fall * fall + wobble * (1 + 3 * fall)) * deg;
  }

  /// How far letter [i] has dropped below the baseline.
  double _sink(int i, int n) {
    final u = n <= 1 ? 0.0 : i / (n - 1);
    if (u < 0.45) return 0;
    final fall = (u - 0.45) / 0.55;
    return 22 * fall * fall * fall * fall;
  }

  Widget _letter(
    String char, {
    required double size,
    required bool stroke,
    required int order,
    required double lean,
    required double sink,
    required bool warm,
  }) {
    final start = (order * 0.07).clamp(0.0, 0.6);
    final t = ((_drop.value - start) / 0.4).clamp(0.0, 1.0);
    final landed = Curves.bounceOut.transform(t);
    final base = UiText.display(size);
    Widget glyph;
    if (stroke) {
      Paint paint(double width) => Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = width
        ..strokeJoin = StrokeJoin.round
        ..color = UiColors.ink;
      glyph = Stack(
        clipBehavior: Clip.none,
        children: [
          Transform.translate(
            offset: const Offset(0, 10),
            child: Text(char, style: base.copyWith(foreground: paint(20))),
          ),
          Text(char, style: base.copyWith(foreground: paint(20))),
        ],
      );
    } else {
      final gradient = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: warm
            ? const [Color(0xFFFFF27E), UiColors.sun, Color(0xFFFF9F1C)]
            : const [UiColors.white, UiColors.cream, Color(0xFFFFD08A)],
        stops: const [0.15, 0.55, 0.95],
      );
      glyph = ShaderMask(
        blendMode: BlendMode.srcIn,
        shaderCallback: gradient.createShader,
        child: Text(char, style: base.copyWith(color: UiColors.white)),
      );
    }
    return Opacity(
      opacity: t <= 0 ? 0 : 1,
      child: Transform.translate(
        offset: Offset(0, sink - 360 * (1 - landed)),
        child: Transform.rotate(
          angle: lean,
          alignment: Alignment.bottomLeft,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 3),
            child: glyph,
          ),
        ),
      ),
    );
  }
}
