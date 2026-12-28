import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../../game/contract/audio.dart';
import '../../game/contract/hud.dart';
import '../keys.dart';
import '../progress.dart' show kMaxStarsPerLevel;
import '../sounds.dart';
import '../theme.dart';
import '../widgets/chunky.dart';
import '../widgets/glyphs.dart';
import '../widgets/motion.dart';
import '../widgets/outlined_text.dart';

/// The end-of-level panel, for a win or a loss.
///
/// A win plays out on a timeline: the stars pop in one by one, each score
/// line ticks up into the total, then the badge and the buttons arrive.
/// Tapping anywhere jumps to the end.
class ResultsScreen extends StatefulWidget {
  const ResultsScreen({
    super.key,
    required this.result,
    required this.levelName,
    required this.isNewBest,
    required this.isLastLevel,
    required this.starsEarned,
    required this.starsPossible,
    required this.onNext,
    required this.onRetry,
    required this.onMenu,
  });

  final LevelResult result;
  final String levelName;

  /// The score beat an earlier cleared score for this level.
  final bool isNewBest;
  final bool isLastLevel;

  /// Stars across all levels, for the end-of-game flourish.
  final int starsEarned;
  final int starsPossible;

  /// Null hides the Next Level button.
  final VoidCallback? onNext;
  final VoidCallback onRetry;
  final VoidCallback onMenu;

  @override
  State<ResultsScreen> createState() => _ResultsScreenState();
}

class _ResultsScreenState extends State<ResultsScreen>
    with TickerProviderStateMixin {
  // The pace of a win's timeline, in seconds.
  static const double _firstStarSeconds = 0.55;
  static const double _secondsBetweenStars = 0.42;
  static const double _pauseAfterStarsSeconds = 0.2;
  static const double _secondsBetweenLines = 0.5;
  static const double _pauseAfterLinesSeconds = 0.05;

  /// Time left after the count for the badge, the banner and the buttons to
  /// arrive.
  static const double _closingSeconds = 1.2;

  /// A line's points start counting into the total a beat after the line
  /// begins to appear, and take [_lineCountSeconds] to get there.
  static const double _countDelaySeconds = 0.08;
  static const double _lineCountSeconds = 0.42;
  static const double _secondsBetweenTickSounds = 0.085;

  static const Color _headlineTop = Color(0xFFFFF27E);
  static const Color _headlineBottom = Color(0xFFFF9F1C);

  /// Small lettering on the sun-yellow finale banner.
  static const Color _inkOnSun = Color(0xFF6B4208);

  /// A loss shows one face per survivor, up to this many.
  static const int _maxFacesShown = 8;

  /// Plays the timeline once, from 0 to 1 over [_endSeconds].
  late final AnimationController _timeline;

  /// Loops for as long as the panel is up, to turn the rays and drop the
  /// confetti behind it.
  late final AnimationController _backdropLoop = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 8),
  )..repeat();

  // Timeline marks, in seconds from the moment the panel appears.

  /// When each earned star lands.
  late final List<double> _starSeconds;

  /// When the first score line appears.
  late final double _linesSeconds;

  /// When the total has finished counting up. The badge and the buttons
  /// arrive shortly after. A loss counts nothing, so there this only says
  /// when the buttons are due.
  late final double _countDoneSeconds;
  late final double _endSeconds;

  /// Where the timeline was at the last tick, to tell which sounds fell due
  /// since.
  double _previousSeconds = 0;
  bool _hasStarted = false;

  LevelResult get _result => widget.result;
  bool get _isWin => _result.cleared;
  bool get _isFinale => _isWin && widget.isLastLevel;

  @override
  void initState() {
    super.initState();
    if (_isWin) {
      final starCount = _result.stars.clamp(0, kMaxStarsPerLevel);
      _starSeconds = [
        for (var i = 0; i < starCount; i++)
          _firstStarSeconds + _secondsBetweenStars * i,
      ];
      _linesSeconds =
          _firstStarSeconds +
          _secondsBetweenStars * _starSeconds.length +
          _pauseAfterStarsSeconds;
      _countDoneSeconds =
          _linesSeconds +
          _result.breakdown.length * _secondsBetweenLines +
          _pauseAfterLinesSeconds;
      _endSeconds = _countDoneSeconds + _closingSeconds;
    } else {
      // A loss has no stars and nothing to count: the faces pop in, then the
      // buttons.
      _starSeconds = const [];
      _linesSeconds = 0;
      _countDoneSeconds = 0.9;
      _endSeconds = 1.7;
    }
    _timeline = AnimationController(
      vsync: this,
      duration: Duration(milliseconds: (_endSeconds * 1000).round()),
    )..addListener(_playSoundsNowDue);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_hasStarted) return;
    _hasStarted = true;
    UiSoundScope.of(context).play(_isWin ? Sfx.levelWin : Sfx.levelFail);
    _timeline.forward();
  }

  @override
  void dispose() {
    _timeline.dispose();
    _backdropLoop.dispose();
    super.dispose();
  }

  /// Seconds since the panel appeared.
  double get _elapsedSeconds => _timeline.value * _endSeconds;

  /// How far along a step of the timeline is: 0 before [startSeconds], 1
  /// once [lengthSeconds] more have passed, linear between.
  double _fractionDone(double startSeconds, double lengthSeconds) =>
      ((_elapsedSeconds - startSeconds) / lengthSeconds).clamp(0.0, 1.0);

  // -------------------------------------------------------------------
  // Sounds.

  void _playSoundsNowDue() {
    final nowSeconds = _elapsedSeconds;
    final sounds = UiSoundScope.of(context);
    _playStarSounds(sounds, nowSeconds);
    if (_isWin) _playCountingTick(sounds, nowSeconds);
    _previousSeconds = nowSeconds;
  }

  void _playStarSounds(UiSounds sounds, double nowSeconds) {
    const starSounds = [Sfx.star1, Sfx.star2, Sfx.star3];
    for (var i = 0; i < _starSeconds.length; i++) {
      final hasJustLanded =
          _previousSeconds < _starSeconds[i] && nowSeconds >= _starSeconds[i];
      if (hasJustLanded) sounds.play(starSounds[i]);
    }
  }

  /// While the total counts up it ticks every [_secondsBetweenTickSounds],
  /// rising in pitch as it nears the end.
  void _playCountingTick(UiSounds sounds, double nowSeconds) {
    final overlapsTheCount =
        nowSeconds > _linesSeconds && _previousSeconds < _countDoneSeconds;
    if (!overlapsTheCount) return;
    final ticksDueBefore = _ticksDueBy(
      math.max(_previousSeconds, _linesSeconds),
    );
    final ticksDueNow = _ticksDueBy(math.min(nowSeconds, _countDoneSeconds));
    if (ticksDueNow <= ticksDueBefore) return;
    final countProgress =
        ((nowSeconds - _linesSeconds) / (_countDoneSeconds - _linesSeconds))
            .clamp(0.0, 1.0);
    sounds.play(Sfx.scoreTick, volume: 0.7, pitch: 1 + 0.6 * countProgress);
  }

  int _ticksDueBy(double seconds) =>
      ((seconds - _linesSeconds) / _secondsBetweenTickSounds).floor();

  void _skipToEnd() {
    if (_timeline.value >= 1) return;
    // Jump silently rather than firing every missed sound at once.
    _previousSeconds = _endSeconds;
    _timeline.value = 1;
  }

  // -------------------------------------------------------------------
  // Counting up.

  /// How much of score line [lineIndex] has been counted into the total, 0
  /// to 1.
  double _lineCountProgress(int lineIndex) {
    final lineSeconds = _linesSeconds + lineIndex * _secondsBetweenLines;
    return Curves.easeOutCubic.transform(
      _fractionDone(lineSeconds + _countDelaySeconds, _lineCountSeconds),
    );
  }

  /// The total as it stands at this moment of the count.
  int get _shownTotal {
    if (_elapsedSeconds >= _countDoneSeconds) return _result.score;
    var sum = 0.0;
    for (var i = 0; i < _result.breakdown.length; i++) {
      sum += _result.breakdown[i].points * _lineCountProgress(i);
    }
    return sum.round();
  }

  // -------------------------------------------------------------------
  // Building.

  @override
  Widget build(BuildContext context) {
    return Scrim(
      key: UiKeys.results,
      opacity: 0.5,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _skipToEnd,
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (_isWin)
              _buildBackdrop(
                fadeInAtSeconds: 0.1,
                fadeInSeconds: 0.5,
                painterAt: (loopValue) => _RaysPainter(loopValue),
              ),
            if (_isFinale)
              _buildBackdrop(
                fadeInAtSeconds: _countDoneSeconds,
                fadeInSeconds: 0.4,
                painterAt: (loopValue) => _ConfettiPainter(loopValue),
              ),
            Center(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(40, 84, 40, 30),
                  child: RepaintBoundary(
                    child: AnimatedBuilder(
                      animation: _timeline,
                      builder: (context, _) => _buildPanel(),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// A moving effect that fills the window behind the panel and fades in at
  /// [fadeInAtSeconds].
  ///
  /// The backdrop effects turn for as long as the panel is up; the panel
  /// itself only rebuilds while its timeline is playing.
  Widget _buildBackdrop({
    required double fadeInAtSeconds,
    required double fadeInSeconds,
    required CustomPainter Function(double loopValue) painterAt,
  }) {
    return Positioned.fill(
      child: RepaintBoundary(
        child: AnimatedBuilder(
          animation: Listenable.merge([_timeline, _backdropLoop]),
          builder: (context, _) => Opacity(
            opacity: _fractionDone(fadeInAtSeconds, fadeInSeconds),
            child: CustomPaint(painter: painterAt(_backdropLoop.value)),
          ),
        ),
      ),
    );
  }

  /// The panel bounces up from half size as the timeline starts.
  Widget _buildPanel() {
    final bounce = Curves.elasticOut.transform(_fractionDone(0, 0.6));
    return MovingScale.of(
      scale: 0.5 + 0.5 * bounce,
      child: Opacity(
        opacity: _fractionDone(0, 0.12),
        child: _isWin ? _buildWinPanel() : _buildLossPanel(),
      ),
    );
  }

  // -------------------------------------------------------------------
  // Won.

  String get _headline => switch (_result.stars) {
    >= 3 => 'FLAWLESS!',
    2 => 'SMASHING!',
    _ => 'CLEARED!',
  };

  Widget _buildWinPanel() {
    final rocksUsed = _result.shotsUsed == 1
        ? 'one rock'
        : '${_result.shotsUsed} rocks';
    return SizedBox(
      width: 600,
      child: Stack(
        clipBehavior: Clip.none,
        alignment: Alignment.topCenter,
        children: [
          ChunkyBox(
            radius: 38,
            lipHeight: 10,
            outlineWidth: 5,
            padding: const EdgeInsets.fromLTRB(34, 96, 34, 22),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                OutlinedText(
                  _headline,
                  style: UiText.display(52, spacing: 1),
                  gradient: const LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [_headlineTop, UiColors.sun, _headlineBottom],
                  ),
                  strokeWidth: 11,
                  drop: 5,
                  maxLines: 1,
                ),
                const SizedBox(height: 10),
                Text(
                  '${widget.levelName}, cleared with $rocksUsed',
                  textAlign: TextAlign.center,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: UiText.body(19, color: UiColors.inkSoft, weight: 600),
                ),
                const SizedBox(height: 12),
                for (var i = 0; i < _result.breakdown.length; i++)
                  _buildScoreLine(i),
                const SizedBox(height: 6),
                const _Rule(),
                const SizedBox(height: 4),
                _buildTotalRow(),
                if (_isFinale) ...[
                  const SizedBox(height: 12),
                  _buildFinaleBanner(),
                ],
                const SizedBox(height: 16),
                _buildButtons(),
              ],
            ),
          ),
          // Straddles the panel's top edge.
          Positioned(top: -66, child: _buildStarCrest()),
        ],
      ),
    );
  }

  /// The wooden plaque that holds the three stars.
  Widget _buildStarCrest() {
    return ChunkyBox(
      tone: Tone.wood,
      grain: true,
      radius: 30,
      lipHeight: 9,
      outlineWidth: 5,
      padding: const EdgeInsets.fromLTRB(22, 2, 22, 2),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [for (var i = 0; i < kMaxStarsPerLevel; i++) _buildStar(i)],
      ),
    );
  }

  /// An empty star socket, and over it, once its moment on the timeline
  /// comes, the earned star spinning and bouncing into place.
  Widget _buildStar(int starIndex) {
    // The middle star is bigger and higher; the outer two lean away from it.
    final isMiddle = starIndex == 1;
    final size = isMiddle ? 128.0 : 100.0;
    final tilt = (starIndex - 1) * 0.2;
    final isEarned = starIndex < _starSeconds.length;
    final landing = isEarned
        ? _fractionDone(_starSeconds[starIndex], 0.6)
        : 0.0;
    final bounce = Curves.elasticOut.transform(landing);
    return Padding(
      padding: EdgeInsets.only(
        bottom: isMiddle ? 8 : 0,
        top: isMiddle ? 0 : 10,
      ),
      child: Transform.rotate(
        angle: tilt,
        child: SizedBox(
          width: size,
          height: size,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              GlyphIcon(Glyph.starEmpty, size: size),
              if (landing > 0) ...[
                Positioned.fill(
                  child: CustomPaint(
                    painter: _SparkPainter(
                      _fractionDone(_starSeconds[starIndex] + 0.05, 0.55),
                    ),
                  ),
                ),
                Transform.rotate(
                  angle: -0.9 * (1 - Curves.easeOutCubic.transform(landing)),
                  child: Transform.scale(
                    scale: 0.2 + 0.8 * bounce,
                    child: GlyphIcon(
                      Glyph.star,
                      key: UiKeys.resultsStar(starIndex),
                      size: size,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  /// One line of the score breakdown: label, a row of dots, and the points
  /// counting up. It slides in from the left as it appears.
  Widget _buildScoreLine(int lineIndex) {
    final line = _result.breakdown[lineIndex];
    final appear = _fractionDone(
      _linesSeconds + lineIndex * _secondsBetweenLines,
      0.22,
    );
    final countProgress = _lineCountProgress(lineIndex);
    final shownPoints = (line.points * countProgress).round();
    final isCounting = countProgress > 0 && countProgress < 1;
    return Opacity(
      opacity: appear,
      child: Transform.translate(
        offset: Offset(-30 * (1 - Curves.easeOutCubic.transform(appear)), 0),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 3),
          child: Row(
            children: [
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 380),
                child: Text(
                  line.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: UiText.body(21, color: UiColors.ink, weight: 600),
                ),
              ),
              const Expanded(
                child: Padding(
                  padding: EdgeInsets.fromLTRB(10, 12, 10, 0),
                  child: SizedBox(
                    height: 5,
                    child: CustomPaint(painter: _DotsPainter()),
                  ),
                ),
              ),
              Transform.scale(
                scale: isCounting ? 1.12 : 1,
                alignment: Alignment.centerRight,
                child: Text(
                  '+${formatPoints(shownPoints)}',
                  style: uiNumberStyle(25, color: UiColors.ink),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildTotalRow() {
    // The number swells once as the count finishes, and shivers while it
    // is still counting.
    final swell = _fractionDone(_countDoneSeconds, 0.5);
    final bump = math.sin(swell * math.pi) * 0.18;
    final isCounting =
        _elapsedSeconds > _linesSeconds && _elapsedSeconds < _countDoneSeconds;
    final shiver = isCounting ? 0.03 * math.sin(_elapsedSeconds * 40) : 0;
    final newBestAtSeconds = _countDoneSeconds + 0.15;
    return Stack(
      clipBehavior: Clip.none,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Text(
              'TOTAL',
              style: UiText.display(26, color: UiColors.inkSoft, spacing: 1),
            ),
            const Spacer(),
            Opacity(
              opacity: _fractionDone(_linesSeconds + _countDelaySeconds, 0.15),
              child: Transform.scale(
                scale: 1 + bump + shiver,
                alignment: Alignment.centerRight,
                child: OutlinedText(
                  formatPoints(_shownTotal),
                  key: UiKeys.resultsTotal,
                  style: UiText.display(54),
                  color: UiColors.sun,
                  strokeWidth: 10,
                  drop: 4,
                  maxLines: 1,
                ),
              ),
            ),
          ],
        ),
        if (widget.isNewBest && _elapsedSeconds >= newBestAtSeconds)
          Positioned(
            left: 118,
            top: 2,
            child: _buildStamped(
              _fractionDone(newBestAtSeconds, 0.35),
              ChunkyBox(
                key: UiKeys.resultsNewBest,
                tone: Tone.tomato,
                radius: 14,
                lipHeight: 5,
                padding: const EdgeInsets.fromLTRB(12, 4, 12, 4),
                child: Text(
                  'NEW BEST!',
                  style: UiText.display(22, color: UiColors.white, spacing: 1),
                ),
              ),
            ),
          ),
      ],
    );
  }

  /// Slams [child] down from oversized, like a rubber stamp. [progress]
  /// runs from 0 (just starting) to 1 (landed).
  Widget _buildStamped(double progress, Widget child) {
    final scale = 2.4 - 1.4 * Curves.easeOutBack.transform(progress);
    return Opacity(
      opacity: (progress * 3).clamp(0.0, 1.0),
      child: Transform.rotate(
        angle: -0.13,
        child: Transform.scale(scale: scale, child: child),
      ),
    );
  }

  /// Shown under the total after clearing the last level.
  Widget _buildFinaleBanner() {
    final arrival = _fractionDone(_countDoneSeconds + 0.25, 0.6);
    return Opacity(
      opacity: (arrival * 4).clamp(0.0, 1.0),
      child: Transform.scale(
        scale: 0.6 + 0.4 * Curves.elasticOut.transform(arrival),
        child: ChunkyBox(
          key: UiKeys.resultsFinale,
          tone: Tone.sun,
          radius: 22,
          lipHeight: 6,
          padding: const EdgeInsets.fromLTRB(10, 6, 20, 6),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const GlyphIcon(Glyph.star, size: 50),
              const SizedBox(width: 8),
              Flexible(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'YOU TOPPLED THE WHOLE TOWN!',
                      style: UiText.display(23, color: UiColors.ink),
                    ),
                    Text(
                      'Every level cleared. ${widget.starsEarned} of ${widget.starsPossible} stars so far.',
                      style: UiText.body(17, color: _inkOnSun, weight: 600),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // -------------------------------------------------------------------
  // Lost.

  Widget _buildLossPanel() {
    final survivors = math.max(
      _result.villagersTotal - _result.villagersDown,
      0,
    );
    final people = survivors == 1
        ? '1 little person'
        : '$survivors little people';
    return SizedBox(
      width: 560,
      child: Stack(
        clipBehavior: Clip.none,
        alignment: Alignment.topCenter,
        children: [
          ChunkyBox(
            radius: 38,
            lipHeight: 10,
            outlineWidth: 5,
            padding: const EdgeInsets.fromLTRB(34, 66, 34, 22),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                _buildSurvivorFaces(survivors),
                const SizedBox(height: 10),
                Text(
                  '$people still standing',
                  textAlign: TextAlign.center,
                  style: UiText.display(30, color: UiColors.ink),
                ),
                const SizedBox(height: 6),
                Text(
                  _result.villagersDown == 0
                      ? 'Not a scratch on them. Try a harder pull.'
                      : 'You knocked out ${_result.villagersDown} of ${_result.villagersTotal}. So close!',
                  textAlign: TextAlign.center,
                  style: UiText.body(20, color: UiColors.inkSoft, weight: 600),
                ),
                const SizedBox(height: 20),
                _buildButtons(),
              ],
            ),
          ),
          // Straddles the panel's top edge.
          Positioned(top: -40, child: _buildOutOfRocksSign()),
        ],
      ),
    );
  }

  /// A row of the little people left standing, popping up one after
  /// another and then rocking on the spot.
  Widget _buildSurvivorFaces(int survivors) {
    final faceCount = math.min(survivors, _maxFacesShown);
    // A long row gets smaller faces so it still fits the panel.
    final double faceSize = faceCount > 5 ? 56 : 76;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < faceCount; i++)
          Transform.scale(
            scale: Curves.elasticOut.transform(
              _fractionDone(0.35 + i * 0.12, 0.5),
            ),
            child: Idle(
              rock: 0.16,
              bob: 3,
              period: const Duration(milliseconds: 900),
              phase: i * 0.37,
              child: GlyphIcon(Glyph.face, size: faceSize),
            ),
          ),
      ],
    );
  }

  Widget _buildOutOfRocksSign() {
    return Transform.rotate(
      angle: -0.03,
      child: ChunkyBox(
        tone: Tone.tomato,
        radius: 24,
        lipHeight: 9,
        outlineWidth: 5,
        padding: const EdgeInsets.fromLTRB(30, 8, 30, 8),
        child: OutlinedText(
          'OUT OF ROCKS!',
          style: UiText.display(46, spacing: 1),
          color: UiColors.white,
          strokeWidth: 10,
          drop: 4,
          maxLines: 1,
        ),
      ),
    );
  }

  // -------------------------------------------------------------------
  // Shared.

  /// When the first button starts to arrive.
  double get _buttonsSeconds => _countDoneSeconds + 0.3;

  Widget _buildButtons() {
    final onNext = widget.onNext;
    final hasNext = _isWin && onNext != null;
    return IgnorePointer(
      // Not pressable until they have actually shown up.
      ignoring: _fractionDone(_buttonsSeconds, 0.25) < 1,
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            _buildArriving(
              order: 0,
              child: ChunkyButton(
                key: UiKeys.resultsMenu,
                onPressed: widget.onMenu,
                // With three buttons in the row, Menu shrinks to its glyph.
                label: hasNext ? null : 'MENU',
                glyph: Glyph.home,
                tone: Tone.tomato,
                height: 72,
                minWidth: 190,
                sound: Sfx.uiBack,
                semanticLabel: 'Menu',
              ),
            ),
            const SizedBox(width: 14),
            _buildArriving(
              order: 1,
              child: ChunkyButton(
                key: UiKeys.resultsRetry,
                onPressed: widget.onRetry,
                label: 'RETRY',
                glyph: Glyph.restart,
                tone: _isWin ? Tone.sun : Tone.grass,
                height: 72,
                minWidth: hasNext ? 0 : 230,
              ),
            ),
            if (hasNext) ...[
              const SizedBox(width: 14),
              _buildArriving(
                order: 2,
                child: ChunkyButton(
                  key: UiKeys.resultsNext,
                  onPressed: onNext,
                  label: 'NEXT LEVEL',
                  glyph: Glyph.arrowRight,
                  tone: Tone.grass,
                  height: 72,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  /// Pops [child] in, a little later for each step of [order] along the
  /// row.
  Widget _buildArriving({required int order, required Widget child}) {
    final arrival = _fractionDone(_buttonsSeconds + order * 0.09, 0.5);
    return Opacity(
      opacity: (arrival * 4).clamp(0.0, 1.0),
      child: Transform.scale(
        scale: Curves.elasticOut.transform(arrival),
        child: child,
      ),
    );
  }
}

/// The line drawn between the score lines and their total.
class _Rule extends StatelessWidget {
  const _Rule();

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 5,
      decoration: BoxDecoration(
        color: UiColors.creamShade,
        borderRadius: BorderRadius.circular(3),
      ),
    );
  }
}

/// A row of dots leading the eye from a label to its number.
class _DotsPainter extends CustomPainter {
  const _DotsPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = UiColors.creamShade;
    const dotRadius = 2.5;
    const dotSpacing = 12.0;
    // Counted from the right so the dots line up from row to row.
    for (var x = size.width - dotRadius; x > 2; x -= dotSpacing) {
      canvas.drawCircle(Offset(x, size.height / 2), dotRadius, paint);
    }
  }

  @override
  bool shouldRepaint(_DotsPainter oldDelegate) => false;
}

/// Slowly turning rays behind the panel.
class _RaysPainter extends CustomPainter {
  const _RaysPainter(this.turn);

  /// 0 to 1, looping.
  final double turn;

  static const int _rayCount = 12;
  static const Color _glow = Color(0xFFFFE9A8);

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height * 0.42);
    final reach = size.longestSide * 0.75;
    final paint = Paint()
      ..blendMode = BlendMode.plus
      ..shader = RadialGradient(
        colors: [_glow.withValues(alpha: 0.30), _glow.withValues(alpha: 0.0)],
      ).createShader(Rect.fromCircle(center: center, radius: reach));
    // One loop of [turn] moves the fan on by exactly three rays, so the
    // loop starts again without a jump.
    final fanAngle = turn * 2 * math.pi / _rayCount * 3;
    // Each ray is as wide as the gap to the next.
    const halfRayAngle = math.pi / _rayCount / 2;
    for (var i = 0; i < _rayCount; i++) {
      final rayAngle = fanAngle + i * 2 * math.pi / _rayCount;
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
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_RaysPainter oldDelegate) => oldDelegate.turn != turn;
}

/// A ring of little dashes thrown out as a star lands.
class _SparkPainter extends CustomPainter {
  const _SparkPainter(this.progress);

  /// 0 as the star lands, 1 when the dashes have flown out and faded.
  final double progress;

  static const int _dashCount = 10;

  @override
  void paint(Canvas canvas, Size size) {
    if (progress <= 0 || progress >= 1) return;
    final center = size.center(Offset.zero);
    final starRadius = size.shortestSide / 2;
    final spread = Curves.easeOutCubic.transform(progress);
    final paint = Paint()
      ..strokeCap = StrokeCap.round
      ..strokeWidth = starRadius * 0.10 * (1 - progress)
      ..color = UiColors.white.withValues(
        alpha: (1 - progress).clamp(0.0, 1.0),
      );
    for (var i = 0; i < _dashCount; i++) {
      final angle = i * 2 * math.pi / _dashCount + 0.3;
      final direction = Offset(math.cos(angle), math.sin(angle));
      final dashStart =
          center + direction * starRadius * (0.55 + 0.55 * spread);
      final dashEnd = center + direction * starRadius * (0.70 + 0.75 * spread);
      canvas.drawLine(dashStart, dashEnd, paint);
    }
  }

  @override
  bool shouldRepaint(_SparkPainter oldDelegate) =>
      oldDelegate.progress != progress;
}

/// Paper scraps tumbling down the whole window.
class _ConfettiPainter extends CustomPainter {
  const _ConfettiPainter(this.time);

  /// 0 to 1, looping.
  final double time;

  static const int _pieceCount = 90;

  /// The same seed on every frame, so each piece draws the same numbers and
  /// keeps its place, speed and size from one frame to the next.
  static const int _seed = 11;

  static const List<Color> _colors = [
    UiColors.sun,
    UiColors.tomato,
    UiColors.sky,
    UiColors.grass,
    UiColors.white,
  ];

  @override
  void paint(Canvas canvas, Size size) {
    final random = math.Random(_seed);
    for (var i = 0; i < _pieceCount; i++) {
      // How far across the canvas it falls and how far into its fall it
      // starts, both 0 to 1.
      final startX = random.nextDouble();
      final phase = random.nextDouble();
      // Whole falls per loop of [time], so the loop starts again without a
      // jump.
      final speed = 1 + random.nextInt(3);
      final sway = 0.01 + random.nextDouble() * 0.03;
      final pieceWidth = 8 + random.nextDouble() * 10;
      final color = _colors[i % _colors.length];
      final fall = (phase + time * speed) % 1.0;
      final x =
          (startX + math.sin((time * speed + phase) * 2 * math.pi) * sway) *
          size.width;
      // From just above the top edge to just below the bottom one.
      final y = fall * (size.height + 60) - 30;
      canvas.save();
      canvas.translate(x, y);
      canvas.rotate((time * speed * 4 + phase) * 2 * math.pi);
      final piece = RRect.fromRectAndRadius(
        Rect.fromCenter(
          center: Offset.zero,
          width: pieceWidth,
          height: pieceWidth * 0.55,
        ),
        const Radius.circular(2),
      );
      canvas.drawRRect(piece, Paint()..color = color);
      canvas.drawRRect(
        piece,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2
          ..color = UiColors.ink,
      );
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(_ConfettiPainter oldDelegate) => oldDelegate.time != time;
}
