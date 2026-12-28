import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../../game/contract/hud.dart';
import '../keys.dart';
import '../progress.dart' show kMaxStarsPerLevel;
import '../theme.dart';
import '../widgets/chunky.dart';
import '../widgets/glyphs.dart';
import '../widgets/hud_selector.dart';
import '../widgets/motion.dart';
import '../widgets/outlined_text.dart';
import '../widgets/safe_set_state.dart';

/// The level at [index], or null when the list has no such level.
LevelInfo? _levelAt(List<LevelInfo> levels, int index) =>
    index >= 0 && index < levels.length ? levels[index] : null;

/// Everything shown while a level is being played.
///
/// Only the two round buttons take pointer events. The rest sits inside an
/// [IgnorePointer], so a drag that starts on the score or on empty space
/// goes straight to the 3D view underneath.
class GameHud extends StatelessWidget {
  const GameHud({
    super.key,
    required this.controller,
    required this.areButtonsEnabled,
  });

  final GameController controller;

  /// False while paused or once the level is decided.
  final bool areButtonsEnabled;

  /// Space kept clear between the HUD and the edges of the window.
  static const double margin = 18;

  static const double _buttonSize = 58;
  static const double _gapBetweenButtons = 10;
  static const double _gapFromScoreToButtons = 12;

  /// The score sits just left of the two round buttons in the corner.
  static const double _scoreRightInset =
      margin + _buttonSize * 2 + _gapBetweenButtons + _gapFromScoreToButtons;

  // Each piece of the HUD drops in from its own edge of the window.
  static const Offset _fromAbove = Offset(0, -80);
  static const Offset _fromBelow = Offset(0, 80);

  /// Pops [child] in from [slide] away. The pieces arrive one after
  /// another, so each gets its own [delay].
  static Widget _popInFrom(
    Offset slide, {
    Duration delay = Duration.zero,
    required Widget child,
  }) {
    return PopIn(delay: delay, slide: slide, fromScale: 0.8, child: child);
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      key: UiKeys.hud,
      fit: StackFit.expand,
      children: [
        IgnorePointer(child: _buildReadouts()),
        Positioned(
          right: margin,
          top: margin,
          // Inert rather than greyed out when off: they are only off under
          // the pause panel or in the last second before results.
          child: IgnorePointer(
            ignoring: !areButtonsEnabled,
            child: _buildButtons(),
          ),
        ),
      ],
    );
  }

  /// Everything that only shows information, each piece in its own place
  /// around the window.
  Widget _buildReadouts() {
    final hud = controller.hud;
    final levels = controller.levels;
    return Stack(
      fit: StackFit.expand,
      children: [
        Positioned(
          left: margin,
          top: margin,
          child: _popInFrom(
            _fromAbove,
            child: Transform.rotate(
              angle: -0.025,
              child: _LevelPlaque(hud: hud, levels: levels),
            ),
          ),
        ),
        Positioned(
          left: 0,
          right: 0,
          top: margin,
          child: Center(
            child: _popInFrom(
              _fromAbove,
              delay: const Duration(milliseconds: 80),
              child: _GoalCounter(hud: hud),
            ),
          ),
        ),
        Positioned(
          right: _scoreRightInset,
          top: margin,
          child: _popInFrom(
            _fromAbove,
            delay: const Duration(milliseconds: 160),
            child: _ScorePill(hud: hud),
          ),
        ),
        Positioned(
          left: margin,
          bottom: margin,
          child: _popInFrom(
            _fromBelow,
            delay: const Duration(milliseconds: 240),
            child: Transform.rotate(
              angle: 0.018,
              child: _RockRack(hud: hud, levels: levels),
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
          child: _IntroCard(hud: hud, levels: levels),
        ),
      ],
    );
  }

  Widget _buildButtons() {
    return _popInFrom(
      _fromAbove,
      delay: const Duration(milliseconds: 200),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          ChunkyButton(
            key: UiKeys.hudRestart,
            onPressed: controller.restartLevel,
            glyph: Glyph.restart,
            tone: Tone.sun,
            height: _buttonSize,
            semanticLabel: 'Restart level',
          ),
          const SizedBox(width: _gapBetweenButtons),
          ChunkyButton(
            key: UiKeys.hudPause,
            onPressed: () => controller.setPaused(true),
            glyph: Glyph.pause,
            tone: Tone.sky,
            height: _buttonSize,
            semanticLabel: 'Pause',
          ),
        ],
      ),
    );
  }
}

/// The wooden sign in the top-left corner: "LEVEL 3" and the level's name.
class _LevelPlaque extends StatelessWidget {
  const _LevelPlaque({required this.hud, required this.levels});

  final ValueListenable<HudState> hud;
  final List<LevelInfo> levels;

  @override
  Widget build(BuildContext context) {
    return HudSelector<(int, String)>(
      hud: hud,
      select: (hudState) => (hudState.levelIndex, hudState.levelName),
      builder: (context, selected) {
        final (levelIndex, nameFromHud) = selected;
        final name = nameFromHud.isNotEmpty
            ? nameFromHud
            : (_levelAt(levels, levelIndex)?.name ?? '');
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
                  'LEVEL ${levelIndex + 1}',
                  style: UiText.body(
                    14,
                    color: UiColors.inkOnWood,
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

/// The goal, top centre: how many little people are still to be knocked
/// out, of how many.
class _GoalCounter extends StatelessWidget {
  const _GoalCounter({required this.hud});

  final ValueListenable<HudState> hud;

  @override
  Widget build(BuildContext context) {
    return HudSelector<(int, int)>(
      hud: hud,
      select: (hudState) =>
          (hudState.villagersRemaining, hudState.villagersTotal),
      builder: (context, selected) {
        final (remaining, total) = selected;
        final isEveryoneOut = remaining <= 0;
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
                      isEveryoneOut ? Glyph.faceKnockedOut : Glyph.face,
                      size: 52,
                    ),
                  ),
                  const SizedBox(width: 6),
                  PopOnChange(
                    value: remaining,
                    child: isEveryoneOut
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
                  _buildCaption(isEveryoneOut: isEveryoneOut, total: total),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildCaption({required bool isEveryoneOut, required int total}) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          isEveryoneOut ? 'ALL OUT' : 'TO GO',
          style: UiText.body(14, color: UiColors.ink, weight: 700, spacing: 1),
        ),
        Text(
          'of $total',
          style: UiText.body(13.5, color: UiColors.inkSoft, weight: 600),
        ),
      ],
    );
  }
}

/// The running score, top right, counting up to each new value.
class _ScorePill extends StatelessWidget {
  const _ScorePill({required this.hud});

  final ValueListenable<HudState> hud;

  @override
  Widget build(BuildContext context) {
    return HudSelector<int>(
      hud: hud,
      select: (hudState) => hudState.score,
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
                  // Right-aligned in a box with a minimum width, so the pill
                  // does not grow with each of the first few digits.
                  ConstrainedBox(
                    constraints: const BoxConstraints(minWidth: 52),
                    child: Align(
                      alignment: Alignment.centerRight,
                      widthFactor: 1,
                      child: CountUp(
                        value: score,
                        builder: (context, shownScore) => Text(
                          formatPoints(shownScore),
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

/// The rack of rocks in the bottom-left corner: one slot per rock the level
/// allows, and the stars a clear with the next rock would earn.
class _RockRack extends StatelessWidget {
  const _RockRack({required this.hud, required this.levels});

  final ValueListenable<HudState> hud;
  final List<LevelInfo> levels;

  // Up to six rocks are drawn at full size. More than that share the width
  // of a crowded rack and shrink to fit, down to a smallest size.
  static const int _rocksAtFullSize = 6;
  static const double _fullRockSize = 44.0;
  static const double _smallestRockSize = 20.0;
  static const int _crowdedRackWidth = 280;

  static double _rockSizeFor(int rockCount) {
    if (rockCount <= _rocksAtFullSize) return _fullRockSize;
    return (_crowdedRackWidth / rockCount).clamp(
      _smallestRockSize,
      _fullRockSize,
    );
  }

  /// Stars earned by clearing the level with rock number [shotNumber]
  /// (1-based).
  static int _starsForClearingWith(LevelInfo? level, int shotNumber) {
    if (level == null) return 0;
    if (shotNumber <= level.threeStarShots) return 3;
    if (shotNumber <= level.twoStarShots) return 2;
    return 1;
  }

  @override
  Widget build(BuildContext context) {
    return HudSelector<(int, int, int)>(
      hud: hud,
      select: (hudState) =>
          (hudState.shotsUsed, hudState.shotsAllowed, hudState.levelIndex),
      builder: (context, selected) {
        final (shotsUsed, shotsAllowed, levelIndex) = selected;
        final level = _levelAt(levels, levelIndex);
        final rockCount = math.max(shotsAllowed, 0);
        // What a clear with the rock now in the pouch would earn.
        final nextShotNumber = math.min(shotsUsed + 1, math.max(rockCount, 1));
        final starsOnOffer = _starsForClearingWith(level, nextShotNumber);
        return Semantics(
          key: UiKeys.hudRocks,
          label:
              '${math.max(shotsAllowed - shotsUsed, 0)} of $shotsAllowed rocks left',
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
                    _buildHeader(
                      showStars: level != null,
                      starsOnOffer: starsOnOffer,
                    ),
                    const SizedBox(height: 1),
                    _buildRocks(rockCount: rockCount, shotsUsed: shotsUsed),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildHeader({required bool showStars, required int starsOnOffer}) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 3, right: 10),
          child: Text(
            'ROCKS',
            style: UiText.body(
              14,
              color: UiColors.inkOnWood,
              weight: 700,
              spacing: 2,
            ),
          ),
        ),
        if (showStars)
          PopOnChange(
            value: starsOnOffer,
            amount: 0.6,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (var star = 0; star < kMaxStarsPerLevel; star++)
                  GlyphIcon(
                    star < starsOnOffer ? Glyph.star : Glyph.starEmpty,
                    size: 22,
                  ),
              ],
            ),
          ),
      ],
    );
  }

  Widget _buildRocks({required int rockCount, required int shotsUsed}) {
    final rockSize = _rockSizeFor(rockCount);
    return Row(
      mainAxisSize: MainAxisSize.min,
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        for (var slot = 0; slot < rockCount; slot++)
          _RackSlot(
            size: rockSize,
            isSpent: slot < shotsUsed,
            isNext: slot == shotsUsed,
          ),
      ],
    );
  }
}

/// One rock in the rack. The next one to be thrown bobs; a thrown one is
/// drawn spent.
class _RackSlot extends StatelessWidget {
  const _RackSlot({
    required this.size,
    required this.isSpent,
    required this.isNext,
  });

  final double size;
  final bool isSpent;
  final bool isNext;

  @override
  Widget build(BuildContext context) {
    Widget rock = GlyphIcon(isSpent ? Glyph.rockSpent : Glyph.rock, size: size);
    if (isNext) {
      rock = Idle(
        bob: 2.5,
        period: const Duration(milliseconds: 1100),
        child: rock,
      );
    }
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: size * 0.03),
      child: PopOnChange(value: isSpent, child: rock),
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
  /// How far the sling is drawn right now, 0 to 1. The meter is only
  /// visible while this is above 0.
  double _pull = 0;

  /// The last non-zero pull, kept so the bar does not empty as it fades.
  double _shownPull = 0;

  @override
  void initState() {
    super.initState();
    widget.hud.addListener(_onHudChanged);
    _setPull(widget.hud.value.pull);
  }

  @override
  void didUpdateWidget(PowerMeter oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.hud != widget.hud) {
      oldWidget.hud.removeListener(_onHudChanged);
      widget.hud.addListener(_onHudChanged);
    }
  }

  @override
  void dispose() {
    widget.hud.removeListener(_onHudChanged);
    super.dispose();
  }

  void _setPull(double pull) {
    _pull = pull.clamp(0.0, 1.0);
    if (_pull > 0) _shownPull = _pull;
  }

  void _onHudChanged() {
    final pull = widget.hud.value.pull;
    if (pull == _pull) return;
    safeSetState(() => _setPull(pull));
  }

  @override
  Widget build(BuildContext context) {
    final isPulling = _pull > 0;
    // Appears quickly with a little overshoot, and fades away more slowly.
    return AnimatedOpacity(
      key: UiKeys.powerMeter,
      opacity: isPulling ? 1 : 0,
      duration: Duration(milliseconds: isPulling ? 90 : 260),
      child: AnimatedScale(
        scale: isPulling ? 1 : 0.6,
        alignment: Alignment.centerLeft,
        duration: Duration(milliseconds: isPulling ? 260 : 220),
        curve: isPulling ? Curves.easeOutBack : Curves.easeIn,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(width: 84, child: Center(child: _buildPercentage())),
            const SizedBox(height: 8),
            RepaintBoundary(
              child: CustomPaint(
                size: const Size(50, 230),
                painter: _MeterPainter(_shownPull),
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

  /// "73%", or a golden "MAX!" at full pull.
  Widget _buildPercentage() {
    final percent = (_shownPull * 100).round();
    final isMax = percent >= 99;
    return OutlinedText(
      isMax ? 'MAX!' : '$percent%',
      style: isMax ? UiText.display(26) : uiNumberStyle(29),
      color: isMax ? UiColors.sun : UiColors.white,
      strokeWidth: 6,
      drop: 2,
      maxLines: 1,
    );
  }
}

/// An upright tube that fills from the bottom, green through yellow to red.
class _MeterPainter extends CustomPainter {
  const _MeterPainter(this.pull);

  /// How full the tube is, 0 to 1.
  final double pull;

  static const double _outlineWidth = 5;
  static const Color _trackColor = Color(0xFF4C3120);

  @override
  void paint(Canvas canvas, Size size) {
    final tubeRadius = Radius.circular(size.width / 2);
    final outer = RRect.fromRectAndRadius(Offset.zero & size, tubeRadius);
    final softShadow = Paint()
      ..color = UiColors.ink.withValues(alpha: 0.32)
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 6);
    canvas.drawRRect(outer.shift(const Offset(0, 6)), softShadow);
    canvas.drawRRect(outer, Paint()..color = UiColors.ink);
    final track = outer.deflate(_outlineWidth);
    canvas.drawRRect(track, Paint()..color = _trackColor);

    canvas.save();
    canvas.clipRRect(track);
    _paintFill(canvas, track);
    _paintShine(canvas, track);
    _paintQuarterMarks(canvas, track);
    canvas.restore();
  }

  /// The coloured fill up to the current pull, with a bright cap on top.
  void _paintFill(Canvas canvas, RRect track) {
    final fillTop = track.bottom - track.height * pull;
    canvas.drawRect(
      Rect.fromLTRB(track.left, fillTop, track.right, track.bottom),
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.bottomCenter,
          end: Alignment.topCenter,
          colors: [UiColors.grass, UiColors.sun, UiColors.tomato],
          stops: [0.1, 0.55, 0.95],
        ).createShader(track.outerRect),
    );
    canvas.drawRect(
      Rect.fromLTRB(
        track.left,
        fillTop,
        track.right,
        math.min(fillTop + 5, track.bottom),
      ),
      Paint()..color = UiColors.white.withValues(alpha: 0.55),
    );
  }

  /// A pale streak down the left side, as on a glass tube.
  void _paintShine(Canvas canvas, RRect track) {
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
  }

  /// Short ticks on the right at a quarter, a half and three quarters.
  void _paintQuarterMarks(Canvas canvas, RRect track) {
    final tickPaint = Paint()
      ..color = UiColors.ink.withValues(alpha: 0.55)
      ..strokeWidth = 3
      ..strokeCap = StrokeCap.round;
    for (final fraction in const [0.25, 0.5, 0.75]) {
      final y = track.bottom - track.height * fraction;
      canvas.drawLine(
        Offset(track.right - 16, y),
        Offset(track.right - 4, y),
        tickPaint,
      );
    }
  }

  @override
  bool shouldRepaint(_MeterPainter oldDelegate) => oldDelegate.pull != pull;
}

/// How to shoot, in one sentence at the bottom of the window.
class _Hint extends StatelessWidget {
  const _Hint({required this.hud});

  final ValueListenable<HudState> hud;

  /// Only before the very first rock of the first level.
  static bool _isNeeded(HudState hudState) =>
      hudState.levelIndex == 0 &&
      hudState.shotsUsed == 0 &&
      hudState.phase == GamePhase.aiming;

  @override
  Widget build(BuildContext context) {
    return HudSelector<bool>(
      hud: hud,
      select: _isNeeded,
      builder: (context, isShown) {
        return AnimatedSlide(
          offset: isShown ? Offset.zero : const Offset(0, 0.6),
          duration: const Duration(milliseconds: 380),
          curve: isShown ? Curves.easeOutBack : Curves.easeIn,
          child: AnimatedOpacity(
            opacity: isShown ? 1 : 0,
            duration: const Duration(milliseconds: 260),
            child: ChunkyBox(
              // Keyed only while showing: a hidden hint cannot be found by
              // key.
              key: isShown ? UiKeys.hint : null,
              radius: 30,
              lipHeight: 5,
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
                    'Press on what you want to hit, pull back, and let go.',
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
  // The banner's time on screen, as shares of the whole: it bounces in over
  // the first part, holds, then flies up and away over the last part.
  static const double _enterShare = 0.3;
  static const double _leaveStart = 0.8;
  static const double _leaveShare = 0.2;

  /// Runs from 0 to 1 once for each showing. It rests at 1, where nothing
  /// is drawn.
  late final AnimationController _showing = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 2400),
    value: 1,
  );
  bool _wasLastRock = false;

  /// A level that allows a single rock gets no banner for it.
  static bool _isLastRockInPouch(HudState hudState) =>
      hudState.phase == GamePhase.aiming &&
      hudState.shotsAllowed > 1 &&
      hudState.shotsRemaining == 1;

  @override
  void initState() {
    super.initState();
    widget.hud.addListener(_onHudChanged);
    _wasLastRock = _isLastRockInPouch(widget.hud.value);
    if (_wasLastRock) _showing.forward(from: 0);
  }

  @override
  void dispose() {
    widget.hud.removeListener(_onHudChanged);
    _showing.dispose();
    super.dispose();
  }

  void _onHudChanged() {
    final hudState = widget.hud.value;
    final isLastRock = _isLastRockInPouch(hudState);
    if (isLastRock && !_wasLastRock) _showing.forward(from: 0);
    // Do not leave it hanging if the level is restarted mid-banner.
    final isShotInProgress =
        hudState.phase == GamePhase.aiming ||
        hudState.phase == GamePhase.flying;
    if (!isLastRock && !isShotInProgress) _showing.value = 1;
    _wasLastRock = isLastRock;
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _showing,
      builder: (context, _) {
        final progress = _showing.value;
        if (progress >= 1) return const SizedBox.shrink();
        final enter = Curves.elasticOut.transform(
          (progress / _enterShare).clamp(0.0, 1.0),
        );
        final leave = Curves.easeInBack.transform(
          ((progress - _leaveStart) / _leaveShare).clamp(0.0, 1.0),
        );
        return Align(
          alignment: const Alignment(0, -0.42),
          child: Opacity(
            opacity: (1 - leave).clamp(0.0, 1.0),
            child: Transform.translate(
              offset: Offset(0, -120 * leave),
              child: Transform.rotate(
                // Swings into a slight tilt as it grows.
                angle: -0.05 + 0.05 * (1 - enter),
                child: Transform.scale(scale: enter, child: _buildBanner()),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildBanner() {
    return ChunkyBox(
      key: UiKeys.lastRockBanner,
      tone: Tone.tomato,
      radius: 26,
      lipHeight: 8,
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
                style: UiText.body(19, color: UiColors.cream, weight: 600),
              ),
            ],
          ),
        ],
      ),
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
  )..addStatusListener(_onHoldStatusChanged);

  /// Whether the game was in its intro phase at the last HUD change.
  bool _wasIntro = false;

  /// The level the card is written for.
  int _levelIndex = 0;
  String _levelName = '';

  /// The level the card was last shown for. A retry of that level starts
  /// another (short) intro, and the card does not come back for it; going
  /// through the menu clears this.
  int? _shownForIndex;
  String? _shownForName;

  @override
  void initState() {
    super.initState();
    widget.hud.addListener(_onHudChanged);
    _onHudChanged();
  }

  @override
  void dispose() {
    widget.hud.removeListener(_onHudChanged);
    _enter.dispose();
    _leave.dispose();
    _hold.dispose();
    super.dispose();
  }

  void _onHoldStatusChanged(AnimationStatus status) {
    if (status == AnimationStatus.completed) _startLeaving();
  }

  void _startLeaving() {
    final isNotShown = _enter.value == 0;
    final isAlreadyLeaving = _leave.value > 0 || _leave.isAnimating;
    if (isNotShown || isAlreadyLeaving) return;
    _leave.forward(from: 0);
  }

  void _onHudChanged() {
    final hudState = widget.hud.value;
    final hasLeftTheLevel =
        hudState.phase == GamePhase.menu || hudState.phase == GamePhase.loading;
    if (hasLeftTheLevel) {
      _shownForIndex = null;
      _shownForName = null;
    }
    final isIntro = hudState.phase == GamePhase.intro;
    final isNewIntro =
        isIntro &&
        (!_wasIntro ||
            hudState.levelIndex != _levelIndex ||
            hudState.levelName != _levelName);
    if (isNewIntro) {
      _onIntroStarted(hudState);
    } else if (!isIntro && _wasIntro) {
      _hold.stop();
      _startLeaving();
    }
    _wasIntro = isIntro;
  }

  void _onIntroStarted(HudState hudState) {
    final isRetry =
        hudState.levelIndex == _shownForIndex &&
        hudState.levelName == _shownForName;
    _levelIndex = hudState.levelIndex;
    _levelName = hudState.levelName;
    if (isRetry) return;
    _shownForIndex = hudState.levelIndex;
    _shownForName = hudState.levelName;
    _leave.value = 0;
    _enter.forward(from: 0);
    _hold.forward(from: 0);
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: Listenable.merge([_enter, _leave]),
      builder: (context, _) {
        final isHidden = _enter.value == 0 || _leave.value >= 1;
        if (isHidden) return const SizedBox.shrink();
        final level = _levelAt(widget.levels, _levelIndex);
        final enter = Curves.elasticOut.transform(_enter.value);
        final leave = Curves.easeInCubic.transform(_leave.value);
        final designSize = UiScale.of(context).designSize;
        // Heads for the top-left corner, where the plaque lives.
        final offsetTowardPlaque =
            Offset(-designSize.width * 0.36, -designSize.height * 0.40) * leave;
        return Align(
          alignment: const Alignment(0, -0.18),
          child: Opacity(
            // Fully opaque a quarter of the way into the entrance, and
            // fading again as it leaves.
            opacity: ((1 - leave) * (_enter.value * 4)).clamp(0.0, 1.0),
            child: Transform.translate(
              offset: offsetTowardPlaque,
              child: MovingScale.of(
                // Grows from 40% as it enters; shrinks to 30% as it leaves.
                scale: (0.4 + 0.6 * enter) * (1 - 0.7 * leave),
                child: Transform.rotate(
                  angle: -0.03,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 760),
                    child: _buildCard(level),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  /// The card itself: level number, name and, when the level is known, its
  /// tagline and what the player is given.
  Widget _buildCard(LevelInfo? level) {
    return ChunkyBox(
      key: UiKeys.introCard,
      tone: Tone.wood,
      grain: true,
      radius: 34,
      lipHeight: 12,
      outlineWidth: 5,
      padding: const EdgeInsets.fromLTRB(40, 20, 40, 22),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ChunkyBox(
            tone: Tone.sun,
            radius: 18,
            lipHeight: 4,
            shadow: false,
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 3),
            child: Text(
              'LEVEL ${_levelIndex + 1}',
              style: UiText.display(22, color: UiColors.ink, spacing: 2),
            ),
          ),
          const SizedBox(height: 12),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: OutlinedText(
              _levelName.isNotEmpty ? _levelName : (level?.name ?? ''),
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
              style: UiText.body(24, color: UiColors.inkOnWood, weight: 600),
            ),
          ],
          if (level != null) ...[
            const SizedBox(height: 14),
            _buildAllowances(level),
          ],
        ],
      ),
    );
  }

  /// What the level gives the player to work with: little people to knock
  /// out and rocks to do it with.
  Widget _buildAllowances(LevelInfo level) {
    return ChunkyBox(
      radius: 24,
      lipHeight: 4,
      shadow: false,
      padding: const EdgeInsets.fromLTRB(10, 3, 16, 3),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const GlyphIcon(Glyph.face, size: 38),
          Text(
            ' x${level.villagerCount}',
            style: uiNumberStyle(27, color: UiColors.ink),
          ),
          const SizedBox(width: 18),
          const GlyphIcon(Glyph.rock, size: 36),
          Text(
            ' x${level.maxShots}',
            style: uiNumberStyle(27, color: UiColors.ink),
          ),
        ],
      ),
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
  _Popup({
    required this.id,
    required this.position,
    required this.points,
    required this.isBig,
  });

  final int id;

  /// In the game view's logical pixels.
  final Offset position;
  final int points;

  /// A knocked-out little person gets a bigger popup than a broken block.
  final bool isBig;
}

class _ScorePopupsState extends State<ScorePopups> with SafeSetState {
  StreamSubscription<GameEvent>? _subscription;
  final List<_Popup> _popups = [];
  int _nextId = 0;

  /// More than this at once is noise, and a collapsing glasshouse can send
  /// dozens in a frame.
  static const int _maxPopups = 14;

  // Room kept between a popup's centre and the top of the window, for the
  // distance it rises, and the bottom.
  static const double _topRoomForBig = 150.0;
  static const double _topRoomForSmall = 100.0;
  static const int _bottomRoom = 40;

  @override
  void initState() {
    super.initState();
    _subscription = widget.events.listen(_onEvent);
  }

  @override
  void didUpdateWidget(ScorePopups oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.events != widget.events) {
      _subscription?.cancel();
      _subscription = widget.events.listen(_onEvent);
    }
  }

  @override
  void dispose() {
    _subscription?.cancel();
    super.dispose();
  }

  void _onEvent(GameEvent event) {
    final (Offset? position, int points, bool isBig) = switch (event) {
      VillagerKnockedOut(:final screenPosition, :final points) => (
        screenPosition,
        points,
        true,
      ),
      BlockDestroyed(:final screenPosition, :final points) => (
        screenPosition,
        points,
        false,
      ),
      ShotFired _ => (null, 0, false),
    };
    if (position == null || points <= 0 || !mounted) return;
    safeSetState(() {
      final isFull = _popups.length >= _maxPopups;
      if (isFull) _popups.removeAt(0);
      _popups.add(
        _Popup(id: _nextId++, position: position, points: points, isBig: isBig),
      );
    });
  }

  void _removePopup(int id) {
    if (!mounted) return;
    setState(() => _popups.removeWhere((popup) => popup.id == id));
  }

  /// Half the widest a popup of this kind gets, with a little to spare.
  static double _sideRoomFor(_Popup popup) {
    const plusSign = 1;
    final characterCount = formatPoints(popup.points).length + plusSign;
    final halfCharacterWidth = popup.isBig ? 17.0 : 10.5;
    return halfCharacterWidth * characterCount + 16;
  }

  /// Where the middle of [popup] goes, in design units.
  ///
  /// Keeps the text on screen even when the event is at the edge: room at
  /// the sides for half its width, and at the top for the distance it
  /// rises.
  static Offset _centerFor(_Popup popup, UiScale ui) {
    final sideRoom = _sideRoomFor(popup);
    final double x = (popup.position.dx / ui.scale).clamp(
      sideRoom,
      math.max(sideRoom, ui.designSize.width - sideRoom),
    );
    final double y = (popup.position.dy / ui.scale).clamp(
      popup.isBig ? _topRoomForBig : _topRoomForSmall,
      math.max(_topRoomForBig, ui.designSize.height - _bottomRoom),
    );
    return Offset(x, y);
  }

  @override
  Widget build(BuildContext context) {
    final ui = UiScale.of(context);
    return IgnorePointer(
      child: Stack(
        fit: StackFit.expand,
        clipBehavior: Clip.none,
        children: [
          for (final popup in _popups)
            _buildPopup(popup, _centerFor(popup, ui)),
        ],
      ),
    );
  }

  Widget _buildPopup(_Popup popup, Offset center) {
    return Positioned(
      key: ValueKey(popup.id),
      left: center.dx,
      top: center.dy,
      // Positioned by its middle rather than its top-left corner.
      child: FractionalTranslation(
        translation: const Offset(-0.5, -0.5),
        child: _RisingScore(
          points: popup.points,
          isBig: popup.isBig,
          onDone: () => _removePopup(popup.id),
        ),
      ),
    );
  }
}

/// One "+500": pops in, drifts upward and fades out, then calls [onDone].
class _RisingScore extends StatefulWidget {
  const _RisingScore({
    required this.points,
    required this.isBig,
    required this.onDone,
  });

  final int points;
  final bool isBig;
  final VoidCallback onDone;

  @override
  State<_RisingScore> createState() => _RisingScoreState();
}

class _RisingScoreState extends State<_RisingScore>
    with SingleTickerProviderStateMixin {
  // As shares of the popup's life: it pops in over the first part and fades
  // out over the last part.
  static const double _popInShare = 0.35;
  static const double _fadeOutShare = 0.3;

  /// Runs from 0 to 1 once, over the popup's whole life.
  late final AnimationController _life = AnimationController(
    vsync: this,
    duration: Duration(milliseconds: widget.isBig ? 1500 : 1100),
  );

  @override
  void initState() {
    super.initState();
    _life.forward().whenComplete(() {
      if (mounted) widget.onDone();
    });
  }

  @override
  void dispose() {
    _life.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final fontSize = widget.isBig ? 46.0 : 28.0;
    return AnimatedBuilder(
      animation: _life,
      child: OutlinedText(
        '+${formatPoints(widget.points)}',
        key: UiKeys.scorePopup,
        style: UiText.display(fontSize),
        color: widget.isBig ? UiColors.sun : UiColors.white,
        strokeWidth: widget.isBig ? 10 : 7,
        drop: widget.isBig ? 4 : 3,
        maxLines: 1,
      ),
      builder: (context, child) {
        final age = _life.value;
        final pop = Curves.elasticOut.transform(
          (age / _popInShare).clamp(0.0, 1.0),
        );
        final rise =
            Curves.easeOutCubic.transform(age) * (widget.isBig ? 90 : 60);
        final opacity = ((1 - age) / _fadeOutShare).clamp(0.0, 1.0);
        return Opacity(
          opacity: opacity,
          child: Transform.translate(
            offset: Offset(0, -rise),
            child: Transform.rotate(
              angle: widget.isBig ? -0.06 : 0.0,
              child: MovingScale.of(scale: 0.3 + 0.7 * pop, child: child),
            ),
          ),
        );
      },
    );
  }
}
