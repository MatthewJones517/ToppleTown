/// Small reusable bits of bounce.
library;

import 'dart:math' as math;

import 'package:flutter/widgets.dart';

/// How a widget that is changing size is drawn.
///
/// Text drawn at a new size on every frame has its letters drawn afresh for
/// each size, which costs the picture thread 1.5 to 2.5 ms a frame while a
/// card, a panel or a popup with text in it grows or shrinks. With
/// [throughLayer] such a child is drawn once at its resting size and that
/// picture is stretched instead. The picture is a little softer than fresh
/// letters while it is larger than its resting size (the overshoot of a
/// pop); side by side the two could not be told apart, and it halves the
/// late frames when a card or panel pops, so it is on. --no-layer-scale
/// turns it off to measure or compare.
abstract final class MovingScale {
  static bool throughLayer = true;

  /// [child] at [scale]; at rest (a scale of 1) always drawn directly.
  static Widget of({
    required double scale,
    Alignment alignment = Alignment.center,
    required Widget? child,
  }) {
    final isResting = scale == 1;
    return Transform.scale(
      scale: scale,
      alignment: alignment,
      // Giving a transform a filter quality is what makes Flutter draw the
      // child into a picture of its own and stretch that.
      filterQuality: throughLayer && !isResting ? FilterQuality.medium : null,
      child: child,
    );
  }
}

/// Scales its child in with an elastic overshoot after [delay].
class PopIn extends StatefulWidget {
  const PopIn({
    super.key,
    required this.child,
    this.delay = Duration.zero,
    this.duration = const Duration(milliseconds: 520),
    this.curve = Curves.elasticOut,
    this.fromScale = 0.0,
    this.slide = Offset.zero,
  });

  final Widget child;

  /// How long the child stays invisible before it pops.
  final Duration delay;

  /// How long the pop itself takes, not counting [delay].
  final Duration duration;
  final Curve curve;

  /// Starting scale.
  final double fromScale;

  /// Starting offset in design units; the child settles at zero.
  final Offset slide;

  @override
  State<PopIn> createState() => _PopInState();
}

class _PopInState extends State<PopIn> with SingleTickerProviderStateMixin {
  /// Runs once through the delay and then the pop.
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: widget.delay + widget.duration,
  )..forward();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  /// The share of the controller's run that is the delay, from 0 to 1.
  double get _delayFraction {
    final totalMicroseconds = _controller.duration!.inMicroseconds;
    if (totalMicroseconds == 0) return 0.0;
    return widget.delay.inMicroseconds / totalMicroseconds;
  }

  /// How far through the pop itself the controller is: 0 for the whole of
  /// the delay, then up to 1.
  double _popProgress(double delayFraction) {
    if (delayFraction >= 1) return 1.0;
    final sinceDelay = _controller.value - delayFraction;
    return (sinceDelay / (1 - delayFraction)).clamp(0.0, 1.0);
  }

  @override
  Widget build(BuildContext context) {
    final delayFraction = _delayFraction;
    return AnimatedBuilder(
      animation: _controller,
      child: widget.child,
      builder: (context, child) {
        final progress = _popProgress(delayFraction);
        if (progress <= 0) return Opacity(opacity: 0, child: child);
        final scaleProgress = widget.curve.transform(progress);
        final scale = widget.fromScale + (1 - widget.fromScale) * scaleProgress;
        final slideProgress = Curves.easeOutCubic.transform(progress);
        return Opacity(
          // Fully solid a fifth of the way into the pop.
          opacity: (progress * 5).clamp(0.0, 1.0),
          child: Transform.translate(
            offset: widget.slide * (1 - slideProgress),
            child: MovingScale.of(scale: scale, child: child),
          ),
        );
      },
    );
  }
}

/// Gives its child a quick squash-and-pop whenever [value] changes.
class PopOnChange extends StatefulWidget {
  const PopOnChange({
    super.key,
    required this.value,
    required this.child,
    this.amount = 0.35,
  });

  final Object? value;
  final Widget child;

  /// How much bigger than normal the child jumps: 0.35 is 35% bigger.
  final double amount;

  @override
  State<PopOnChange> createState() => _PopOnChangeState();
}

class _PopOnChangeState extends State<PopOnChange>
    with SingleTickerProviderStateMixin {
  /// 0 at the moment of a change, 1 when the pop is over. It starts at 1,
  /// so nothing pops until the first change.
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 520),
    value: 1,
  );

  @override
  void didUpdateWidget(PopOnChange oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.value != widget.value) _controller.forward(from: 0);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      child: widget.child,
      builder: (context, child) {
        // Jumps to the big size, then springs back.
        final springBack = Curves.elasticOut.transform(_controller.value);
        return Transform.scale(
          scale: 1 + widget.amount * (1 - springBack),
          child: child,
        );
      },
    );
  }
}

/// Shows a whole number that rolls smoothly to each new [value] and pops
/// while it does.
class CountUp extends StatefulWidget {
  const CountUp({
    super.key,
    required this.value,
    required this.builder,
    this.duration = const Duration(milliseconds: 650),
    this.pop = 0.22,
  });

  final int value;

  /// Builds the number; [shown] is the one to show right now.
  final Widget Function(BuildContext context, int shown) builder;
  final Duration duration;

  /// How much bigger than normal the number swells in the middle of a roll:
  /// 0.22 is 22% bigger.
  final double pop;

  @override
  State<CountUp> createState() => _CountUpState();
}

class _CountUpState extends State<CountUp> with SingleTickerProviderStateMixin {
  /// 0 when a roll starts, 1 when the number has arrived.
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: widget.duration,
    value: 1,
  );

  /// The number the current roll started from.
  late int _rollStart = widget.value;

  /// The number on screen right now in a roll that ends at [target].
  int _shownOnTheWayTo(int target) {
    final rollProgress = Curves.easeOutCubic.transform(_controller.value);
    return (_rollStart + (target - _rollStart) * rollProgress).round();
  }

  @override
  void didUpdateWidget(CountUp oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.value == widget.value) return;
    final wasReset = widget.value < oldWidget.value;
    if (wasReset) {
      // A number that goes down is a score starting again: snap to it.
      _rollStart = widget.value;
      _controller.value = 1;
    } else {
      // Roll on from whatever is on screen, even in the middle of a roll.
      _rollStart = _shownOnTheWayTo(oldWidget.value);
      _controller.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) {
        // Swells up to the middle of the roll and back down by its end.
        final swell = math.sin(_controller.value * math.pi) * widget.pop;
        return Transform.scale(
          scale: 1 + swell,
          child: widget.builder(context, _shownOnTheWayTo(widget.value)),
        );
      },
    );
  }
}

/// Endless gentle motion: bobbing up and down, rocking side to side and
/// swelling and shrinking, each only if asked for.
class Idle extends StatefulWidget {
  const Idle({
    super.key,
    required this.child,
    this.bob = 0,
    this.rock = 0,
    this.pulse = 0,
    this.period = const Duration(milliseconds: 2200),
    this.phase = 0,
  });

  final Widget child;

  /// Vertical travel in design units.
  final double bob;

  /// Rotation either way, in radians.
  final double rock;

  /// Scale either way.
  final double pulse;

  /// How long one full swing there and back takes.
  final Duration period;

  /// 0 to 1, to keep neighbours out of step.
  final double phase;

  @override
  State<Idle> createState() => _IdleState();
}

class _IdleState extends State<Idle> with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: widget.period,
  )..repeat();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      child: widget.child,
      builder: (context, child) {
        // One sine wave drives all three motions, so they stay in step.
        final swingRadians = (_controller.value + widget.phase) * 2 * math.pi;
        Widget moving = child!;
        if (widget.pulse != 0) {
          moving = Transform.scale(
            scale: 1 + math.sin(swingRadians) * widget.pulse,
            child: moving,
          );
        }
        if (widget.rock != 0) {
          moving = Transform.rotate(
            angle: math.sin(swingRadians) * widget.rock,
            child: moving,
          );
        }
        if (widget.bob != 0) {
          moving = Transform.translate(
            offset: Offset(0, math.sin(swingRadians) * widget.bob),
            child: moving,
          );
        }
        return moving;
      },
    );
  }
}

/// A dim layer behind modal panels. It swallows pointer events, which is
/// what makes the panel modal.
class Scrim extends StatelessWidget {
  const Scrim({super.key, this.opacity = 0.5, this.child});

  /// A dusk blue rather than brown, so skies behind it stay skies.
  static const Color tint = Color(0xFF131B33);

  final double opacity;
  final Widget? child;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      // Empty handlers: claiming taps and drags is all the scrim does with
      // them.
      onTap: () {},
      onPanDown: (_) {},
      child: ColoredBox(
        color: tint.withValues(alpha: opacity),
        child: child ?? const SizedBox.expand(),
      ),
    );
  }
}
