/// Shared look of the interface: palette, type, and the scaling rule.
library;

import 'dart:math' as math;

import 'package:flutter/widgets.dart';

/// Working title. Change it here and every screen follows.
const String kGameTitle = 'Topple Town';

abstract final class UiColors {
  /// Outline colour. A warm near-black reads friendlier than pure black.
  static const Color ink = Color(0xFF2A1A10);

  static const Color cream = Color(0xFFFFF4DA);
  static const Color creamShade = Color(0xFFE5C892);
  static const Color wood = Color(0xFFDDA35C);
  static const Color woodShade = Color(0xFFA96D33);
  static const Color woodLight = Color(0xFFF3CB8E);
  static const Color sky = Color(0xFF3DB8F5);
  static const Color skyShade = Color(0xFF1B80C2);
  static const Color grass = Color(0xFF6AD343);
  static const Color grassShade = Color(0xFF3A982A);
  static const Color sun = Color(0xFFFFCF33);
  static const Color sunShade = Color(0xFFE5950C);
  static const Color tomato = Color(0xFFF55A40);
  static const Color tomatoShade = Color(0xFFBC3122);
  static const Color rock = Color(0xFFAEB7C1);
  static const Color rockShade = Color(0xFF7A8591);
  static const Color white = Color(0xFFFFFFFF);

  /// Secondary text on cream.
  static const Color inkSoft = Color(0xFF7A5A3C);
}

abstract final class UiFonts {
  static const String display = 'Titan One';
  static const String body = 'Fredoka';
}

abstract final class UiText {
  /// Headings and numbers.
  static TextStyle display(
    double size, {
    Color? color,
    double height = 1.0,
    double spacing = 0,
  }) {
    return TextStyle(
      fontFamily: UiFonts.display,
      fontSize: size,
      color: color,
      height: height,
      letterSpacing: spacing,
      decoration: TextDecoration.none,
    );
  }

  /// Small text. [weight] is the variable-font weight, 300 to 700.
  static TextStyle body(
    double size, {
    Color? color,
    int weight = 600,
    double height = 1.15,
    double spacing = 0,
  }) {
    return TextStyle(
      fontFamily: UiFonts.body,
      fontSize: size,
      color: color,
      height: height,
      letterSpacing: spacing,
      fontWeight: FontWeight.values[(weight ~/ 100 - 1).clamp(0, 8)],
      fontVariations: [FontVariation('wght', weight.toDouble())],
      decoration: TextDecoration.none,
    );
  }
}

/// Running numbers at small sizes: clearer zeros than the display face, and
/// fixed-width digits so a counting score does not jiggle sideways.
TextStyle uiNumberStyle(double size, {Color? color}) => UiText.body(
  size,
  color: color,
  weight: 700,
  height: 1.0,
).copyWith(fontFeatures: const [FontFeature.tabularFigures()]);

/// 12500 becomes "12,500".
String formatPoints(int value) {
  final digits = value.abs().toString();
  final out = StringBuffer(value < 0 ? '-' : '');
  for (var i = 0; i < digits.length; i++) {
    if (i > 0 && (digits.length - i) % 3 == 0) out.write(',');
    out.write(digits[i]);
  }
  return out.toString();
}

/// The interface is designed on a canvas 720 units tall and at least 1000
/// wide, then scaled as a whole. So the scale follows the window's short
/// side, and a narrow window shrinks things rather than overflowing.
double uiScaleFor(Size size) {
  if (size.isEmpty || !size.isFinite) return 1;
  return math.min(size.height / 720, size.width / 1000).clamp(0.4, 4.0);
}

/// Lays [child] out in design units and paints it scaled to fill the space
/// it is given. Pointer events that hit nothing inside fall through.
class ScaledUi extends StatelessWidget {
  const ScaledUi({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final size = constraints.biggest;
        if (size.isEmpty || !size.isFinite) return const SizedBox.shrink();
        final scale = uiScaleFor(size);
        final design = size / scale;
        return FittedBox(
          fit: BoxFit.fill,
          child: SizedBox(
            width: design.width,
            height: design.height,
            child: UiScale(
              scale: scale,
              designSize: design,
              child: MediaQuery.withNoTextScaling(child: child),
            ),
          ),
        );
      },
    );
  }
}

/// Tells descendants how design units map to the game view's logical pixels.
class UiScale extends InheritedWidget {
  const UiScale({
    super.key,
    required this.scale,
    required this.designSize,
    required super.child,
  });

  final double scale;
  final Size designSize;

  static UiScale of(BuildContext context) {
    final found = context.dependOnInheritedWidgetOfExactType<UiScale>();
    assert(found != null, 'No ScaledUi above this widget');
    return found!;
  }

  @override
  bool updateShouldNotify(UiScale oldWidget) =>
      scale != oldWidget.scale || designSize != oldWidget.designSize;
}
