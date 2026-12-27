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
    return Transform.scale(
      scale: scale,
      alignment: alignment,
      filterQuality: throughLayer && scale != 1 ? FilterQuality.medium : null,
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
    this.from = 0.0,
    this.slide = Offset.zero,
  });

  final Widget child;
  final Duration delay;
  final Duration duration;
  final Curve curve;

  /// Starting scale.
  final double from;

  /// Starting offset in design units; the child settles at zero.
  final Offset slide;

  @override
  State<PopIn> createState() => _PopInState();
}

class _PopInState extends State<PopIn> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: widget.delay + widget.duration,
  )..forward();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final total = _c.duration!.inMicroseconds;
    final start = total == 0 ? 0.0 : widget.delay.inMicroseconds / total;
    return AnimatedBuilder(
      animation: _c,
      child: widget.child,
      builder: (context, child) {
        final raw = start >= 1
            ? 1.0
            : ((_c.value - start) / (1 - start)).clamp(0.0, 1.0);
        if (raw <= 0) return Opacity(opacity: 0, child: child);
        final t = widget.curve.transform(raw);
        final scale = widget.from + (1 - widget.from) * t;
        final ease = Curves.easeOutCubic.transform(raw);
        return Opacity(
          opacity: (raw * 5).clamp(0.0, 1.0),
          child: Transform.translate(
            offset: widget.slide * (1 - ease),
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
  final double amount;

  @override
  State<PopOnChange> createState() => _PopOnChangeState();
}

class _PopOnChangeState extends State<PopOnChange>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 520),
    value: 1,
  );

  @override
  void didUpdateWidget(PopOnChange oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.value != widget.value) _c.forward(from: 0);
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _c,
      child: widget.child,
      builder: (context, child) {
        // Jumps to the big size, then springs back.
        final t = Curves.elasticOut.transform(_c.value);
        return Transform.scale(
          scale: 1 + widget.amount * (1 - t),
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
  final Widget Function(BuildContext context, int shown) builder;
  final Duration duration;
  final double pop;

  @override
  State<CountUp> createState() => _CountUpState();
}

class _CountUpState extends State<CountUp> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: widget.duration,
    value: 1,
  );
  late int _from = widget.value;

  int get _shown {
    final t = Curves.easeOutCubic.transform(_c.value);
    return (_from + (widget.value - _from) * t).round();
  }

  @override
  void didUpdateWidget(CountUp oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.value != widget.value) {
      // Start from whatever is on screen, or snap when the score resets.
      final t = Curves.easeOutCubic.transform(_c.value);
      final current = (_from + (oldWidget.value - _from) * t).round();
      if (widget.value < oldWidget.value) {
        _from = widget.value;
        _c.value = 1;
      } else {
        _from = current;
        _c.forward(from: 0);
      }
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _c,
      builder: (context, _) {
        final bump = math.sin(_c.value * math.pi) * widget.pop;
        return Transform.scale(
          scale: 1 + bump,
          child: widget.builder(context, _shown),
        );
      },
    );
  }
}

/// Endless gentle motion: bobbing up and down and rocking side to side.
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
  final Duration period;

  /// 0 to 1, to keep neighbours out of step.
  final double phase;

  @override
  State<Idle> createState() => _IdleState();
}

class _IdleState extends State<Idle> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: widget.period,
  )..repeat();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _c,
      child: widget.child,
      builder: (context, child) {
        final a = (_c.value + widget.phase) * 2 * math.pi;
        Widget out = child!;
        if (widget.pulse != 0) {
          out = Transform.scale(
            scale: 1 + math.sin(a) * widget.pulse,
            child: out,
          );
        }
        if (widget.rock != 0) {
          out = Transform.rotate(angle: math.sin(a) * widget.rock, child: out);
        }
        if (widget.bob != 0) {
          out = Transform.translate(
            offset: Offset(0, math.sin(a) * widget.bob),
            child: out,
          );
        }
        return out;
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
      onTap: () {},
      onPanDown: (_) {},
      child: ColoredBox(
        color: tint.withValues(alpha: opacity),
        child: child ?? const SizedBox.expand(),
      ),
    );
  }
}
