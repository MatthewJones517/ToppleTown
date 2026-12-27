import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../../game/contract/hud.dart';
import '../keys.dart';
import '../theme.dart';
import '../widgets/chunky.dart';
import '../widgets/glyphs.dart';
import '../widgets/hud_selector.dart';
import '../widgets/motion.dart';
import '../widgets/outlined_text.dart';
import '../widgets/safe_set_state.dart';

/// Everything shown while a level is being played.
///
/// Only the two round buttons take pointer events. The rest sits inside an
/// [IgnorePointer], so a drag that starts on the score or on empty space
/// goes straight to the 3D view underneath.
class GameHud extends StatelessWidget {
  const GameHud({
    super.key,
    required this.controller,
    required this.buttonsEnabled,
  });

  final GameController controller;

  /// False while paused or once the level is decided.
  final bool buttonsEnabled;

  static const double margin = 18;
  static const double _button = 58;

  @override
  Widget build(BuildContext context) {
    final hud = controller.hud;
    return Stack(
      key: UiKeys.hud,
      fit: StackFit.expand,
      children: [
        IgnorePointer(
          child: Stack(
            fit: StackFit.expand,
            children: [
              Positioned(
                left: margin,
                top: margin,
                child: PopIn(
                  slide: const Offset(0, -80),
                  from: 0.8,
                  child: Transform.rotate(
                    angle: -0.025,
                    child: _LevelPlaque(hud: hud, levels: controller.levels),
                  ),
                ),
              ),
              Positioned(
                left: 0,
                right: 0,
                top: margin,
                child: Center(
                  child: PopIn(
                    delay: const Duration(milliseconds: 80),
                    slide: const Offset(0, -80),
                    from: 0.8,
                    child: _GoalCounter(hud: hud),
                  ),
                ),
              ),
              Positioned(
                right: margin + _button * 2 + 10 + 12,
                top: margin,
                child: PopIn(
                  delay: const Duration(milliseconds: 160),
                  slide: const Offset(0, -80),
                  from: 0.8,
                  child: _ScorePill(hud: hud),
                ),
              ),
              Positioned(
                left: margin,
                bottom: margin,
                child: PopIn(
                  delay: const Duration(milliseconds: 240),
                  slide: const Offset(0, 80),
                  from: 0.8,
                  child: Transform.rotate(
                    angle: 0.018,
                    child: _RockRack(hud: hud, levels: controller.levels),
                  ),
                ),
              ),
              Positioned(
                left: margin + 6,
                top: 0,
                bottom: 0,
                child: Center(child: PowerMeter(hud: hud)),
              ),
              Positioned(
                left: 0,
                right: 0,
                bottom: margin + 4,
                child: Center(child: _Hint(hud: hud)),
              ),
              Positioned.fill(child: _LastRockBanner(hud: hud)),
              Positioned.fill(
                child: _IntroCard(hud: hud, levels: controller.levels),
              ),
            ],
          ),
        ),
        Positioned(
          right: margin,
          top: margin,
          // Inert rather than greyed out when off: they are only off under
          // the pause panel or in the last second before results.
          child: IgnorePointer(
            ignoring: !buttonsEnabled,
            child: PopIn(
              delay: const Duration(milliseconds: 200),
              slide: const Offset(0, -80),
              from: 0.8,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  ChunkyButton(
                    key: UiKeys.hudRestart,
                    onPressed: controller.restartLevel,
                    glyph: Glyph.restart,
                    tone: Tone.sun,
                    height: _button,
                    semanticLabel: 'Restart level',
                  ),
                  const SizedBox(width: 10),
                  ChunkyButton(
                    key: UiKeys.hudPause,
                    onPressed: () => controller.setPaused(true),
                    glyph: Glyph.pause,
                    tone: Tone.sky,
                    height: _button,
                    semanticLabel: 'Pause',
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _LevelPlaque extends StatelessWidget {
  const _LevelPlaque({required this.hud, required this.levels});

  final ValueListenable<HudState> hud;
  final List<LevelInfo> levels;

  @override
  Widget build(BuildContext context) {
    return HudSelector<(int, String)>(
      hud: hud,
      select: (s) => (s.levelIndex, s.levelName),
      builder: (context, value) {
        final (index, given) = value;
        final name = given.isNotEmpty
            ? given
            : (index >= 0 && index < levels.length ? levels[index].name : '');
        return ConstrainedBox(
          key: UiKeys.hudPlaque,
          constraints: const BoxConstraints(maxWidth: 270),
          child: ChunkyBox(
            tone: Tone.wood,
            grain: true,
            radius: 18,
            padding: const EdgeInsets.fromLTRB(16, 8, 18, 8),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'LEVEL ${index + 1}',
                  style: UiText.body(
                    14,
                    color: const Color(0xFF4A2A0E),
                    weight: 700,
                    spacing: 2,
                  ),
                ),
                const SizedBox(height: 1),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: OutlinedText(
                    name,
                    style: UiText.display(23),
                    color: UiColors.cream,
                    strokeWidth: 5,
                    drop: 2,
                    maxLines: 1,
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _GoalCounter extends StatelessWidget {
  const _GoalCounter({required this.hud});

  final ValueListenable<HudState> hud;

  @override
  Widget build(BuildContext context) {
    return HudSelector<(int, int)>(
      hud: hud,
      select: (s) => (s.villagersRemaining, s.villagersTotal),
      builder: (context, value) {
        final (remaining, total) = value;
        final done = remaining <= 0;
        return Semantics(
          key: UiKeys.hudGoal,
          label: '$remaining of $total little people left',
          child: ExcludeSemantics(
            child: ChunkyBox(
              radius: 34,
              padding: const EdgeInsets.fromLTRB(8, 3, 18, 3),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  PopOnChange(
                    value: remaining,
                    amount: 0.5,
                    child: GlyphIcon(
                      done ? Glyph.faceKo : Glyph.face,
                      size: 52,
                    ),
                  ),
                  const SizedBox(width: 6),
                  PopOnChange(
                    value: remaining,
                    child: done
                        ? const GlyphIcon(
                            Glyph.check,
                            size: 40,
                            color: UiColors.grass,
                          )
                        : Text(
                            '$remaining',
                            style: UiText.display(38, color: UiColors.ink),
                          ),
                  ),
                  const SizedBox(width: 8),
                  Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        done ? 'ALL OUT' : 'TO GO',
                        style: UiText.body(
                          14,
                          color: UiColors.ink,
                          weight: 700,
                          spacing: 1,
                        ),
                      ),
                      Text(
                        'of $total',
                        style: UiText.body(
                          13.5,
                          color: UiColors.inkSoft,
                          weight: 600,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _ScorePill extends StatelessWidget {
  const _ScorePill({required this.hud});

  final ValueListenable<HudState> hud;

  @override
  Widget build(BuildContext context) {
    return HudSelector<int>(
      hud: hud,
      select: (s) => s.score,
      builder: (context, score) {
        return Semantics(
          label: 'Score $score',
          child: ExcludeSemantics(
            child: ChunkyBox(
              radius: 30,
              padding: const EdgeInsets.fromLTRB(18, 8, 18, 8),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Text(
                    'SCORE',
                    style: UiText.body(
                      14,
                      color: UiColors.inkSoft,
                      weight: 700,
                      spacing: 1,
                    ),
                  ),
                  const SizedBox(width: 10),
                  ConstrainedBox(
                    constraints: const BoxConstraints(minWidth: 52),
                    child: Align(
                      alignment: Alignment.centerRight,
                      widthFactor: 1,
                      child: CountUp(
                        value: score,
                        builder: (context, shown) => Text(
                          formatPoints(shown),
                          key: UiKeys.hudScore,
                          style: uiNumberStyle(33, color: UiColors.ink),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _RockRack extends StatelessWidget {
  const _RockRack({required this.hud, required this.levels});

  final ValueListenable<HudState> hud;
  final List<LevelInfo> levels;

  /// Stars earned by clearing the level with rock number [shot] (1-based).
  static int _starsAt(LevelInfo? level, int shot) {
    if (level == null) return 0;
    if (shot <= level.threeStarShots) return 3;
    if (shot <= level.twoStarShots) return 2;
    return 1;
  }

  @override
  Widget build(BuildContext context) {
    return HudSelector<(int, int, int)>(
      hud: hud,
      select: (s) => (s.shotsUsed, s.shotsAllowed, s.levelIndex),
      builder: (context, value) {
        final (used, allowed, levelIndex) = value;
        final level = levelIndex >= 0 && levelIndex < levels.length
            ? levels[levelIndex]
            : null;
        final count = math.max(allowed, 0);
        final size = count <= 6 ? 44.0 : (280 / count).clamp(20.0, 44.0);
        // What a clear with the rock now in the pouch would earn.
        final onOffer = _starsAt(level, math.min(used + 1, math.max(count, 1)));
        return Semantics(
          key: UiKeys.hudRocks,
          label: '${math.max(allowed - used, 0)} of $allowed rocks left',
          child: ExcludeSemantics(
            child: ChunkyBox(
              tone: Tone.wood,
              grain: true,
              radius: 20,
              padding: const EdgeInsets.fromLTRB(12, 6, 12, 5),
              child: IntrinsicWidth(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Padding(
                          padding: const EdgeInsets.only(left: 3, right: 10),
                          child: Text(
                            'ROCKS',
                            style: UiText.body(
                              14,
                              color: const Color(0xFF4A2A0E),
                              weight: 700,
                              spacing: 2,
                            ),
                          ),
                        ),
                        if (level != null)
                          PopOnChange(
                            value: onOffer,
                            amount: 0.6,
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                for (var i = 0; i < 3; i++)
                                  GlyphIcon(
                                    i < onOffer ? Glyph.star : Glyph.starEmpty,
                                    size: 22,
                                  ),
                              ],
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 1),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        for (var i = 0; i < count; i++)
                          _RackSlot(
                            size: size,
                            spent: i < used,
                            next: i == used,
                          ),
                      ],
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

class _RackSlot extends StatelessWidget {
  const _RackSlot({
    required this.size,
    required this.spent,
    required this.next,
  });

  final double size;
  final bool spent;
  final bool next;

  @override
  Widget build(BuildContext context) {
    Widget rock = GlyphIcon(spent ? Glyph.rockSpent : Glyph.rock, size: size);
    if (next) {
      rock = Idle(
        bob: 2.5,
        period: const Duration(milliseconds: 1100),
        child: rock,
      );
    }
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: size * 0.03),
      child: PopOnChange(value: spent, child: rock),
    );
  }
}

/// How hard the sling is drawn. The only part of the HUD that rebuilds on
/// every frame of a pull.
class PowerMeter extends StatefulWidget {
  const PowerMeter({super.key, required this.hud});

  final ValueListenable<HudState> hud;

  @override
  State<PowerMeter> createState() => _PowerMeterState();
}

class _PowerMeterState extends State<PowerMeter> with SafeSetState {
  double _pull = 0;

  /// The last non-zero pull, kept so the bar does not empty as it fades.
  double _shown = 0;

  @override
  void initState() {
    super.initState();
    widget.hud.addListener(_changed);
    _take(widget.hud.value.pull);
  }

  @override
  void didUpdateWidget(PowerMeter oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.hud != widget.hud) {
      oldWidget.hud.removeListener(_changed);
      widget.hud.addListener(_changed);
    }
  }

  @override
  void dispose() {
    widget.hud.removeListener(_changed);
    super.dispose();
  }

  void _take(double pull) {
    _pull = pull.clamp(0.0, 1.0);
    if (_pull > 0) _shown = _pull;
  }

  void _changed() {
    final pull = widget.hud.value.pull;
    if (pull == _pull) return;
    safeSetState(() => _take(pull));
  }

  @override
  Widget build(BuildContext context) {
    final visible = _pull > 0;
    final percent = (_shown * 100).round();
    return AnimatedOpacity(
      key: UiKeys.powerMeter,
      opacity: visible ? 1 : 0,
      duration: Duration(milliseconds: visible ? 90 : 260),
      child: AnimatedScale(
        scale: visible ? 1 : 0.6,
        alignment: Alignment.centerLeft,
        duration: Duration(milliseconds: visible ? 260 : 220),
        curve: visible ? Curves.easeOutBack : Curves.easeIn,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: 84,
              child: Center(
                child: OutlinedText(
                  percent >= 99 ? 'MAX!' : '$percent%',
                  style: percent >= 99 ? UiText.display(26) : uiNumberStyle(29),
                  color: percent >= 99 ? UiColors.sun : UiColors.white,
                  strokeWidth: 6,
                  drop: 2,
                  maxLines: 1,
                ),
              ),
            ),
            const SizedBox(height: 8),
            RepaintBoundary(
              child: CustomPaint(
                size: const Size(50, 230),
                painter: _MeterPainter(_shown),
              ),
            ),
            const SizedBox(height: 8),
            OutlinedText(
              'POWER',
              style: UiText.display(16, spacing: 1),
              color: UiColors.cream,
              strokeWidth: 5,
              drop: 2,
              maxLines: 1,
            ),
          ],
        ),
      ),
    );
  }
}

class _MeterPainter extends CustomPainter {
  const _MeterPainter(this.value);

  final double value;

  @override
  void paint(Canvas canvas, Size size) {
    final r = Radius.circular(size.width / 2);
    final outer = RRect.fromRectAndRadius(Offset.zero & size, r);
    canvas.drawRRect(
      outer.shift(const Offset(0, 6)),
      Paint()
        ..color = UiColors.ink.withValues(alpha: 0.32)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 6),
    );
    canvas.drawRRect(outer, Paint()..color = UiColors.ink);
    final track = outer.deflate(5);
    canvas.drawRRect(track, Paint()..color = const Color(0xFF4C3120));
    canvas.save();
    canvas.clipRRect(track);
    final top = track.bottom - track.height * value;
    canvas.drawRect(
      Rect.fromLTRB(track.left, top, track.right, track.bottom),
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.bottomCenter,
          end: Alignment.topCenter,
          colors: [UiColors.grass, UiColors.sun, UiColors.tomato],
          stops: [0.1, 0.55, 0.95],
        ).createShader(track.outerRect),
    );
    // A bright cap on the fill, a shine down the side, and quarter marks.
    canvas.drawRect(
      Rect.fromLTRB(
        track.left,
        top,
        track.right,
        math.min(top + 5, track.bottom),
      ),
      Paint()..color = UiColors.white.withValues(alpha: 0.55),
    );
    canvas.drawRRect(
      RRect.fromLTRBR(
        track.left + 6,
        track.top + 12,
        track.left + 13,
        track.bottom - 12,
        const Radius.circular(4),
      ),
      Paint()..color = UiColors.white.withValues(alpha: 0.22),
    );
    final tick = Paint()
      ..color = UiColors.ink.withValues(alpha: 0.55)
      ..strokeWidth = 3
      ..strokeCap = StrokeCap.round;
    for (final q in const [0.25, 0.5, 0.75]) {
      final y = track.bottom - track.height * q;
      canvas.drawLine(
        Offset(track.right - 16, y),
        Offset(track.right - 4, y),
        tick,
      );
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_MeterPainter old) => old.value != value;
}

class _Hint extends StatelessWidget {
  const _Hint({required this.hud});

  final ValueListenable<HudState> hud;

  @override
  Widget build(BuildContext context) {
    return HudSelector<bool>(
      hud: hud,
      select: (s) =>
          s.levelIndex == 0 && s.shotsUsed == 0 && s.phase == GamePhase.aiming,
      builder: (context, show) {
        return AnimatedSlide(
          offset: show ? Offset.zero : const Offset(0, 0.6),
          duration: const Duration(milliseconds: 380),
          curve: show ? Curves.easeOutBack : Curves.easeIn,
          child: AnimatedOpacity(
            opacity: show ? 1 : 0,
            duration: const Duration(milliseconds: 260),
            child: ChunkyBox(
              key: show ? UiKeys.hint : null,
              radius: 30,
              lip: 5,
              padding: const EdgeInsets.fromLTRB(12, 6, 22, 6),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Idle(
                    bob: 4,
                    period: Duration(milliseconds: 1300),
                    child: GlyphIcon(Glyph.drag, size: 40, color: UiColors.sun),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    'Drag back and let go to fire. Scroll or W/S to aim higher.',
                    style: UiText.body(21, color: UiColors.ink, weight: 600),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Pops up for a moment when the final rock goes into the pouch.
class _LastRockBanner extends StatefulWidget {
  const _LastRockBanner({required this.hud});

  final ValueListenable<HudState> hud;

  @override
  State<_LastRockBanner> createState() => _LastRockBannerState();
}

class _LastRockBannerState extends State<_LastRockBanner>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 2400),
    value: 1,
  );
  bool _wasLast = false;

  static bool _isLast(HudState s) =>
      s.phase == GamePhase.aiming &&
      s.shotsAllowed > 1 &&
      s.shotsRemaining == 1;

  @override
  void initState() {
    super.initState();
    widget.hud.addListener(_changed);
    _wasLast = _isLast(widget.hud.value);
    if (_wasLast) _c.forward(from: 0);
  }

  @override
  void dispose() {
    widget.hud.removeListener(_changed);
    _c.dispose();
    super.dispose();
  }

  void _changed() {
    final s = widget.hud.value;
    final last = _isLast(s);
    if (last && !_wasLast) _c.forward(from: 0);
    // Do not leave it hanging if the level is restarted mid-banner.
    if (!last && s.phase != GamePhase.aiming && s.phase != GamePhase.flying) {
      _c.value = 1;
    }
    _wasLast = last;
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _c,
      builder: (context, _) {
        final t = _c.value;
        if (t >= 1) return const SizedBox.shrink();
        final enter = Curves.elasticOut.transform((t / 0.3).clamp(0.0, 1.0));
        final leave = Curves.easeInBack.transform(
          ((t - 0.8) / 0.2).clamp(0.0, 1.0),
        );
        return Align(
          alignment: const Alignment(0, -0.42),
          child: Opacity(
            opacity: (1 - leave).clamp(0.0, 1.0),
            child: Transform.translate(
              offset: Offset(0, -120 * leave),
              child: Transform.rotate(
                angle: -0.05 + 0.05 * (1 - enter),
                child: Transform.scale(
                  scale: enter,
                  child: ChunkyBox(
                    key: UiKeys.lastRockBanner,
                    tone: Tone.tomato,
                    radius: 26,
                    lip: 8,
                    padding: const EdgeInsets.fromLTRB(16, 8, 26, 8),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const GlyphIcon(Glyph.rock, size: 60),
                        const SizedBox(width: 10),
                        Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            OutlinedText(
                              'LAST ROCK!',
                              style: UiText.display(44),
                              color: UiColors.white,
                              strokeWidth: 9,
                              drop: 4,
                              maxLines: 1,
                            ),
                            const SizedBox(height: 2),
                            Text(
                              'Make it count.',
                              style: UiText.body(
                                19,
                                color: UiColors.cream,
                                weight: 600,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// The big name card shown while the camera flies over the level. When the
/// intro ends it shrinks away toward the plaque in the corner.
class _IntroCard extends StatefulWidget {
  const _IntroCard({required this.hud, required this.levels});

  final ValueListenable<HudState> hud;
  final List<LevelInfo> levels;

  @override
  State<_IntroCard> createState() => _IntroCardState();
}

class _IntroCardState extends State<_IntroCard> with TickerProviderStateMixin {
  late final AnimationController _enter = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 650),
  );
  late final AnimationController _leave = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 520),
  );
  /// How long the card stays up before it leaves on its own, so the end of
  /// the fly-over (the pull back to the slingshot) is not hidden behind it.
  late final AnimationController _hold = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 2000),
  )..addStatusListener(_holdStatus);
  bool _intro = false;
  int _levelIndex = 0;
  String _name = '';

  /// The level the card was last shown for. A retry of that level starts
  /// another (short) intro, and the card does not come back for it; going
  /// through the menu clears this.
  int? _shownIndex;
  String? _shownName;

  @override
  void initState() {
    super.initState();
    widget.hud.addListener(_changed);
    _changed();
  }

  @override
  void dispose() {
    widget.hud.removeListener(_changed);
    _enter.dispose();
    _leave.dispose();
    _hold.dispose();
    super.dispose();
  }

  void _holdStatus(AnimationStatus status) {
    if (status == AnimationStatus.completed) _startLeaving();
  }

  void _startLeaving() {
    if (_enter.value == 0 || _leave.value > 0 || _leave.isAnimating) return;
    _leave.forward(from: 0);
  }

  void _changed() {
    final s = widget.hud.value;
    if (s.phase == GamePhase.menu || s.phase == GamePhase.loading) {
      _shownIndex = null;
      _shownName = null;
    }
    final intro = s.phase == GamePhase.intro;
    if (intro &&
        (!_intro || s.levelIndex != _levelIndex || s.levelName != _name)) {
      final retry = s.levelIndex == _shownIndex && s.levelName == _shownName;
      _levelIndex = s.levelIndex;
      _name = s.levelName;
      if (!retry) {
        _shownIndex = s.levelIndex;
        _shownName = s.levelName;
        _leave.value = 0;
        _enter.forward(from: 0);
        _hold.forward(from: 0);
      }
    } else if (!intro && _intro) {
      _hold.stop();
      _startLeaving();
    }
    _intro = intro;
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: Listenable.merge([_enter, _leave]),
      builder: (context, _) {
        if (_enter.value == 0 || _leave.value >= 1) {
          return const SizedBox.shrink();
        }
        final level = _levelIndex >= 0 && _levelIndex < widget.levels.length
            ? widget.levels[_levelIndex]
            : null;
        final enter = Curves.elasticOut.transform(_enter.value);
        final leave = Curves.easeInCubic.transform(_leave.value);
        final size = UiScale.of(context).designSize;
        // Heads for the top-left corner, where the plaque lives.
        final away = Offset(-size.width * 0.36, -size.height * 0.40) * leave;
        return Align(
          alignment: const Alignment(0, -0.18),
          child: Opacity(
            opacity: ((1 - leave) * (_enter.value * 4)).clamp(0.0, 1.0),
            child: Transform.translate(
              offset: away,
              child: Transform.scale(
                scale: (0.4 + 0.6 * enter) * (1 - 0.7 * leave),
                child: Transform.rotate(
                  angle: -0.03,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 760),
                    child: ChunkyBox(
                      key: UiKeys.introCard,
                      tone: Tone.wood,
                      grain: true,
                      radius: 34,
                      lip: 12,
                      border: 5,
                      padding: const EdgeInsets.fromLTRB(40, 20, 40, 22),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          ChunkyBox(
                            tone: Tone.sun,
                            radius: 18,
                            lip: 4,
                            shadow: false,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 18,
                              vertical: 3,
                            ),
                            child: Text(
                              'LEVEL ${_levelIndex + 1}',
                              style: UiText.display(
                                22,
                                color: UiColors.ink,
                                spacing: 2,
                              ),
                            ),
                          ),
                          const SizedBox(height: 12),
                          FittedBox(
                            fit: BoxFit.scaleDown,
                            child: OutlinedText(
                              _name.isNotEmpty ? _name : (level?.name ?? ''),
                              style: UiText.display(68),
                              color: UiColors.cream,
                              strokeWidth: 13,
                              drop: 6,
                              maxLines: 1,
                            ),
                          ),
                          if (level != null && level.tagline.isNotEmpty) ...[
                            const SizedBox(height: 12),
                            Text(
                              level.tagline,
                              textAlign: TextAlign.center,
                              style: UiText.body(
                                24,
                                color: const Color(0xFF4A2A0E),
                                weight: 600,
                              ),
                            ),
                          ],
                          if (level != null) ...[
                            const SizedBox(height: 14),
                            ChunkyBox(
                              radius: 24,
                              lip: 4,
                              shadow: false,
                              padding: const EdgeInsets.fromLTRB(10, 3, 16, 3),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  const GlyphIcon(Glyph.face, size: 38),
                                  Text(
                                    ' x${level.villagerCount}',
                                    style: uiNumberStyle(
                                      27,
                                      color: UiColors.ink,
                                    ),
                                  ),
                                  const SizedBox(width: 18),
                                  const GlyphIcon(Glyph.rock, size: 36),
                                  Text(
                                    ' x${level.maxShots}',
                                    style: uiNumberStyle(
                                      27,
                                      color: UiColors.ink,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Floating "+500" texts at the places the game reports.
class ScorePopups extends StatefulWidget {
  const ScorePopups({super.key, required this.events});

  final Stream<GameEvent> events;

  @override
  State<ScorePopups> createState() => _ScorePopupsState();
}

class _Popup {
  _Popup(this.id, this.position, this.points, this.big);

  final int id;

  /// In the game view's logical pixels.
  final Offset position;
  final int points;
  final bool big;
}

class _ScorePopupsState extends State<ScorePopups> with SafeSetState {
  StreamSubscription<GameEvent>? _sub;
  final List<_Popup> _popups = [];
  int _nextId = 0;

  /// More than this at once is noise, and a collapsing glasshouse can send
  /// dozens in a frame.
  static const int _max = 14;

  @override
  void initState() {
    super.initState();
    _sub = widget.events.listen(_onEvent);
  }

  @override
  void didUpdateWidget(ScorePopups oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.events != widget.events) {
      _sub?.cancel();
      _sub = widget.events.listen(_onEvent);
    }
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  void _onEvent(GameEvent event) {
    final (Offset? position, int points, bool big) = switch (event) {
      VillagerKnockedOut e => (e.screenPosition, e.points, true),
      BlockDestroyed e => (e.screenPosition, e.points, false),
      ShotFired _ => (null, 0, false),
    };
    if (position == null || points <= 0 || !mounted) return;
    safeSetState(() {
      if (_popups.length >= _max) _popups.removeAt(0);
      _popups.add(_Popup(_nextId++, position, points, big));
    });
  }

  void _remove(int id) {
    if (!mounted) return;
    setState(() => _popups.removeWhere((p) => p.id == id));
  }

  /// Half the widest a popup of this kind gets, with a little to spare.
  static double _sideRoom(_Popup p) {
    final digits = formatPoints(p.points).length + 1;
    return (p.big ? 17.0 : 10.5) * digits + 16;
  }

  @override
  Widget build(BuildContext context) {
    final ui = UiScale.of(context);
    return IgnorePointer(
      child: Stack(
        fit: StackFit.expand,
        clipBehavior: Clip.none,
        children: [
          for (final p in _popups)
            Positioned(
              key: ValueKey(p.id),
              // Keep the text on screen even when the event is at the edge:
              // room at the sides for half its width, and at the top for
              // the distance it rises.
              left: (p.position.dx / ui.scale).clamp(
                _sideRoom(p),
                math.max(_sideRoom(p), ui.designSize.width - _sideRoom(p)),
              ),
              top: (p.position.dy / ui.scale).clamp(
                p.big ? 150.0 : 100.0,
                math.max(150.0, ui.designSize.height - 40),
              ),
              child: FractionalTranslation(
                translation: const Offset(-0.5, -0.5),
                child: _RisingScore(
                  points: p.points,
                  big: p.big,
                  onDone: () => _remove(p.id),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _RisingScore extends StatefulWidget {
  const _RisingScore({
    required this.points,
    required this.big,
    required this.onDone,
  });

  final int points;
  final bool big;
  final VoidCallback onDone;

  @override
  State<_RisingScore> createState() => _RisingScoreState();
}

class _RisingScoreState extends State<_RisingScore>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: Duration(milliseconds: widget.big ? 1500 : 1100),
  );

  @override
  void initState() {
    super.initState();
    _c.forward().whenComplete(() {
      if (mounted) widget.onDone();
    });
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final size = widget.big ? 46.0 : 28.0;
    return AnimatedBuilder(
      animation: _c,
      child: OutlinedText(
        '+${formatPoints(widget.points)}',
        key: UiKeys.scorePopup,
        style: UiText.display(size),
        color: widget.big ? UiColors.sun : UiColors.white,
        strokeWidth: widget.big ? 10 : 7,
        drop: widget.big ? 4 : 3,
        maxLines: 1,
      ),
      builder: (context, child) {
        final t = _c.value;
        final pop = Curves.elasticOut.transform((t / 0.35).clamp(0.0, 1.0));
        final rise = Curves.easeOutCubic.transform(t) * (widget.big ? 90 : 60);
        final fade = ((1 - t) / 0.3).clamp(0.0, 1.0);
        return Opacity(
          opacity: fade,
          child: Transform.translate(
            offset: Offset(0, -rise),
            child: Transform.rotate(
              angle: widget.big ? -0.06 : 0.0,
              child: Transform.scale(scale: 0.3 + 0.7 * pop, child: child),
            ),
          ),
        );
      },
    );
  }
}
