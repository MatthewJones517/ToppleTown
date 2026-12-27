import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../../game/contract/hud.dart';
import '../keys.dart';
import '../theme.dart';
import '../widgets/hud_selector.dart';
import '../widgets/title_logo.dart';

/// Covers the scene while it loads: logo and a fat progress bar.
class LoadingScreen extends StatelessWidget {
  const LoadingScreen({super.key, required this.hud});

  final ValueListenable<HudState> hud;

  static String _message(double progress) {
    if (progress < 0.34) return 'Stacking blocks...';
    if (progress < 0.67) return 'Polishing rocks...';
    if (progress < 0.99) return 'Waking the townsfolk...';
    return 'Ready!';
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      key: UiKeys.loading,
      behavior: HitTestBehavior.opaque,
      onTap: () {},
      child: CustomPaint(
        painter: const _SkyPainter(),
        child: Align(
          alignment: const Alignment(0, -0.3),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const TitleLogo(height: 280, dropIn: false),
              const SizedBox(height: 28),
              HudSelector<double>(
                hud: hud,
                select: (s) => s.loadingProgress.clamp(0.0, 1.0),
                builder: (context, progress) {
                  return Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      ChunkyProgressBar(value: progress),
                      const SizedBox(height: 14),
                      Text(
                        _message(progress),
                        style: UiText.body(
                          22,
                          color: UiColors.ink,
                          weight: 600,
                        ),
                      ),
                    ],
                  );
                },
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Sky, sun rays and a rolling hill, so loading never shows a black window.
class _SkyPainter extends CustomPainter {
  const _SkyPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    canvas.drawRect(
      rect,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFF45B6F7), Color(0xFFA8E2FB), Color(0xFFE4F7FF)],
        ).createShader(rect),
    );
    final center = Offset(size.width / 2, size.height * 0.40);
    final reach = size.longestSide;
    final ray = Paint()..color = UiColors.white.withValues(alpha: 0.16);
    const rays = 14;
    for (var i = 0; i < rays; i++) {
      final a = i * 2 * math.pi / rays;
      const half = math.pi / rays / 2;
      canvas.drawPath(
        Path()
          ..moveTo(center.dx, center.dy)
          ..lineTo(
            center.dx + math.cos(a - half) * reach,
            center.dy + math.sin(a - half) * reach,
          )
          ..lineTo(
            center.dx + math.cos(a + half) * reach,
            center.dy + math.sin(a + half) * reach,
          )
          ..close(),
        ray,
      );
    }
    Path hill(double top, double sway) => Path()
      ..moveTo(0, size.height)
      ..lineTo(0, size.height * top)
      ..quadraticBezierTo(
        size.width * sway,
        size.height * (top - 0.16),
        size.width,
        size.height * (top + 0.04),
      )
      ..lineTo(size.width, size.height)
      ..close();
    final outline = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 5
      ..color = UiColors.ink;
    final back = hill(0.87, 0.72);
    canvas.drawPath(back, Paint()..color = UiColors.grassShade);
    canvas.drawPath(back, outline);
    final front = hill(0.93, 0.28);
    canvas.drawPath(front, Paint()..color = UiColors.grass);
    canvas.drawPath(front, outline);
  }

  @override
  bool shouldRepaint(_SkyPainter oldDelegate) => false;
}

class ChunkyProgressBar extends StatelessWidget {
  const ChunkyProgressBar({
    super.key,
    required this.value,
    this.width = 460,
    this.height = 46,
  });

  final double value;
  final double width;
  final double height;

  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<double>(
      tween: Tween(end: value.clamp(0.0, 1.0)),
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOut,
      builder: (context, shown, _) {
        return SizedBox(
          width: width,
          height: height,
          child: CustomPaint(
            painter: _BarPainter(shown),
            child: Center(
              child: Text(
                '${(shown * 100).round()}%',
                style: uiNumberStyle(height * 0.50, color: UiColors.white)
                    .copyWith(
                      shadows: const [
                        Shadow(
                          color: UiColors.ink,
                          offset: Offset(0, 2),
                          blurRadius: 0,
                        ),
                      ],
                    ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _BarPainter extends CustomPainter {
  const _BarPainter(this.value);

  final double value;

  @override
  void paint(Canvas canvas, Size size) {
    final r = Radius.circular(size.height / 2);
    final outer = RRect.fromRectAndRadius(Offset.zero & size, r);
    canvas.drawRRect(
      outer.shift(const Offset(0, 6)),
      Paint()
        ..color = UiColors.ink.withValues(alpha: 0.30)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 6),
    );
    canvas.drawRRect(outer, Paint()..color = UiColors.ink);
    final track = outer.deflate(5);
    canvas.drawRRect(track, Paint()..color = const Color(0xFF5B3B22));
    if (value > 0) {
      final fillWidth = math.max(track.height, track.width * value);
      final fill = RRect.fromRectAndRadius(
        Rect.fromLTWH(track.left, track.top, fillWidth, track.height),
        Radius.circular(track.height / 2),
      );
      canvas.save();
      canvas.clipRRect(fill);
      canvas.drawRRect(
        fill,
        Paint()
          ..shader = const LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0xFFFFE566), UiColors.sun, UiColors.sunShade],
          ).createShader(fill.outerRect),
      );
      // Candy stripes.
      final stripe = Paint()..color = UiColors.white.withValues(alpha: 0.22);
      final step = track.height * 0.9;
      for (var x = track.left - track.height; x < fill.right; x += step) {
        canvas.drawPath(
          Path()
            ..moveTo(x, track.bottom)
            ..lineTo(x + step * 0.45, track.bottom)
            ..lineTo(x + step * 0.45 + track.height * 0.6, track.top)
            ..lineTo(x + track.height * 0.6, track.top)
            ..close(),
          stripe,
        );
      }
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(_BarPainter old) => old.value != value;
}
