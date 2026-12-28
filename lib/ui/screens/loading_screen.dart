import 'dart:math' as math;
import 'dart:ui' show AppExitType;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../../game/contract/audio.dart';
import '../../game/contract/hud.dart';
import '../keys.dart';
import '../theme.dart';
import '../widgets/chunky.dart';
import '../widgets/hud_selector.dart';
import '../widgets/title_logo.dart';

/// Covers the scene while it loads: logo and a fat progress bar. If loading
/// fails ([HudState.loadError]) the bar gives way to the reason and a Quit
/// button, because nothing else will ever happen on this screen.
class LoadingScreen extends StatelessWidget {
  const LoadingScreen({super.key, required this.hud});

  final ValueListenable<HudState> hud;

  /// Something to read while waiting; [progress] is 0 to 1.
  static String _statusMessageFor(double progress) {
    if (progress < 0.34) return 'Stacking blocks...';
    if (progress < 0.67) return 'Polishing rocks...';
    if (progress < 0.99) return 'Waking the townsfolk...';
    return 'Ready!';
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      key: UiKeys.loading,
      // Takes every tap that misses a button, so none reaches the 3D view
      // behind this screen.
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
              HudSelector<(double, String?)>(
                hud: hud,
                select: (hudState) => (
                  hudState.loadingProgress.clamp(0.0, 1.0),
                  hudState.loadError,
                ),
                builder: (context, selected) {
                  final (progress, loadError) = selected;
                  if (loadError != null) return _LoadFailed(loadError);
                  return _buildProgress(progress);
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildProgress(double progress) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        ChunkyProgressBar(value: progress),
        const SizedBox(height: 14),
        Text(
          _statusMessageFor(progress),
          style: UiText.body(22, color: UiColors.ink, weight: 600),
        ),
      ],
    );
  }
}

/// What went wrong, and the one thing left to do about it.
class _LoadFailed extends StatelessWidget {
  const _LoadFailed(this.error);

  final String error;

  // Asks the framework to close the app instead of calling exit(): the
  // request goes to the Windows runner and comes back as an exit request,
  // the same one closing the window makes, so whoever listens for it
  // (lib/main.dart shuts the game and the audio engine down there) still
  // runs and the engine closes cleanly.
  static void _quit() {
    ServicesBinding.instance.exitApplication(AppExitType.cancelable);
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        ChunkyBox(
          padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 16),
          // Narrower than the narrowest design canvas (1000 units), so a
          // long error wraps inside the panel and then stops.
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 620),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'The game could not start.',
                  textAlign: TextAlign.center,
                  style: UiText.body(26, color: UiColors.ink, weight: 700),
                ),
                const SizedBox(height: 8),
                Text(
                  error,
                  textAlign: TextAlign.center,
                  maxLines: 4,
                  overflow: TextOverflow.ellipsis,
                  style: UiText.body(16, color: UiColors.inkSoft, weight: 500),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 22),
        ChunkyButton(
          key: UiKeys.loadingQuit,
          onPressed: _quit,
          label: 'QUIT',
          tone: Tone.tomato,
          height: 68,
          minWidth: 220,
          sound: Sfx.uiBack,
        ),
      ],
    );
  }
}

/// Sky, sun rays and a rolling hill, so loading never shows a black window.
class _SkyPainter extends CustomPainter {
  const _SkyPainter();

  static const Color _skyTop = Color(0xFF45B6F7);
  static const Color _skyMiddle = Color(0xFFA8E2FB);
  static const Color _skyHorizon = Color(0xFFE4F7FF);

  static const int _rayCount = 14;

  @override
  void paint(Canvas canvas, Size size) {
    _paintSky(canvas, size);
    _paintSunRays(canvas, size);
    _paintHills(canvas, size);
  }

  void _paintSky(Canvas canvas, Size size) {
    final wholeCanvas = Offset.zero & size;
    canvas.drawRect(
      wholeCanvas,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [_skyTop, _skyMiddle, _skyHorizon],
        ).createShader(wholeCanvas),
    );
  }

  /// A fan of pale wedges spreading from the middle of the sky, each as
  /// wide as the gap to the next.
  void _paintSunRays(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height * 0.40);
    final reach = size.longestSide;
    final rayPaint = Paint()..color = UiColors.white.withValues(alpha: 0.16);
    const halfRayAngle = math.pi / _rayCount / 2;
    for (var i = 0; i < _rayCount; i++) {
      final rayAngle = i * 2 * math.pi / _rayCount;
      canvas.drawPath(
        Path()
          ..moveTo(center.dx, center.dy)
          ..lineTo(
            center.dx + math.cos(rayAngle - halfRayAngle) * reach,
            center.dy + math.sin(rayAngle - halfRayAngle) * reach,
          )
          ..lineTo(
            center.dx + math.cos(rayAngle + halfRayAngle) * reach,
            center.dy + math.sin(rayAngle + halfRayAngle) * reach,
          )
          ..close(),
        rayPaint,
      );
    }
  }

  void _paintHills(Canvas canvas, Size size) {
    final outline = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 5
      ..color = UiColors.ink;
    final backHill = _hillPath(size, leftEdgeTop: 0.87, crestAcross: 0.72);
    canvas.drawPath(backHill, Paint()..color = UiColors.grassShade);
    canvas.drawPath(backHill, outline);
    final frontHill = _hillPath(size, leftEdgeTop: 0.93, crestAcross: 0.28);
    canvas.drawPath(frontHill, Paint()..color = UiColors.grass);
    canvas.drawPath(frontHill, outline);
  }

  /// A hill that fills the canvas below one curve. Both numbers are
  /// fractions of the canvas: [leftEdgeTop] is how far down the hill meets
  /// the left edge, [crestAcross] how far across the curve bulges upward.
  Path _hillPath(
    Size size, {
    required double leftEdgeTop,
    required double crestAcross,
  }) {
    return Path()
      ..moveTo(0, size.height)
      ..lineTo(0, size.height * leftEdgeTop)
      ..quadraticBezierTo(
        size.width * crestAcross,
        size.height * (leftEdgeTop - 0.16),
        size.width,
        size.height * (leftEdgeTop + 0.04),
      )
      ..lineTo(size.width, size.height)
      ..close();
  }

  @override
  bool shouldRepaint(_SkyPainter oldDelegate) => false;
}

/// A pill-shaped bar that fills from the left, with the percentage written
/// on it. [value] is 0 to 1.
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
    // The bar glides to each new value instead of jumping.
    return TweenAnimationBuilder<double>(
      tween: Tween(end: value.clamp(0.0, 1.0)),
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOut,
      builder: (context, shownValue, _) {
        return SizedBox(
          width: width,
          height: height,
          child: CustomPaint(
            painter: _BarPainter(shownValue),
            child: Center(
              child: Text(
                '${(shownValue * 100).round()}%',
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

  /// How full the bar is, 0 to 1.
  final double value;

  static const double _outlineWidth = 5;
  static const Color _trackColor = Color(0xFF5B3B22);
  static const Color _fillHighlight = Color(0xFFFFE566);

  @override
  void paint(Canvas canvas, Size size) {
    final pillRadius = Radius.circular(size.height / 2);
    final outer = RRect.fromRectAndRadius(Offset.zero & size, pillRadius);
    final softShadow = Paint()
      ..color = UiColors.ink.withValues(alpha: 0.30)
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 6);
    canvas.drawRRect(outer.shift(const Offset(0, 6)), softShadow);
    canvas.drawRRect(outer, Paint()..color = UiColors.ink);
    final track = outer.deflate(_outlineWidth);
    canvas.drawRRect(track, Paint()..color = _trackColor);
    if (value > 0) _paintFill(canvas, track);
  }

  void _paintFill(Canvas canvas, RRect track) {
    // Never narrower than it is tall, so both ends stay round.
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
          colors: [_fillHighlight, UiColors.sun, UiColors.sunShade],
        ).createShader(fill.outerRect),
    );
    _paintCandyStripes(canvas, track, fill);
    canvas.restore();
  }

  /// Pale slanted bands along the fill. The caller clips them to it.
  void _paintCandyStripes(Canvas canvas, RRect track, RRect fill) {
    final stripePaint = Paint()..color = UiColors.white.withValues(alpha: 0.22);
    final spacing = track.height * 0.9;
    final stripeWidth = spacing * 0.45;
    // How far right the top of a stripe is from its bottom.
    final lean = track.height * 0.6;
    for (var x = track.left - track.height; x < fill.right; x += spacing) {
      canvas.drawPath(
        Path()
          ..moveTo(x, track.bottom)
          ..lineTo(x + stripeWidth, track.bottom)
          ..lineTo(x + stripeWidth + lean, track.top)
          ..lineTo(x + lean, track.top)
          ..close(),
        stripePaint,
      );
    }
  }

  @override
  bool shouldRepaint(_BarPainter oldDelegate) => oldDelegate.value != value;
}
