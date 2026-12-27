import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../../game/contract/audio.dart';
import '../../game/contract/hud.dart';
import '../keys.dart';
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
    required this.newBest,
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
  final bool newBest;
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
  static const double _starGap = 0.42;
  static const double _lineGap = 0.5;
  static const double _lineTick = 0.42;
  static const double _tickEvery = 0.085;

  late final AnimationController _c;
  late final AnimationController _spin = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 8),
  )..repeat();

  /// Timeline marks, in seconds from the moment the panel appears.
  late final List<double> _starAt;
  late final double _linesAt;
  late final double _totalAt;
  late final double _end;
  double _last = 0;
  bool _started = false;

  LevelResult get _r => widget.result;
  bool get _won => _r.cleared;
  bool get _finale => _won && widget.isLastLevel;

  @override
  void initState() {
    super.initState();
    if (_won) {
      _starAt = [
        for (var i = 0; i < _r.stars.clamp(0, 3); i++) 0.55 + _starGap * i,
      ];
      _linesAt = 0.55 + _starGap * _starAt.length + 0.2;
      _totalAt = _linesAt + _r.breakdown.length * _lineGap + 0.05;
      _end = _totalAt + 1.2;
    } else {
      _starAt = const [];
      _linesAt = 0;
      _totalAt = 0.9;
      _end = 1.7;
    }
    _c = AnimationController(
      vsync: this,
      duration: Duration(milliseconds: (_end * 1000).round()),
    )..addListener(_onTick);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    UiSoundScope.of(context).play(_won ? Sfx.levelWin : Sfx.levelFail);
    _c.forward();
  }

  @override
  void dispose() {
    _c.dispose();
    _spin.dispose();
    super.dispose();
  }

  double get _t => _c.value * _end;

  /// 0 before [start], 1 after [start] + [length], linear between.
  double _seg(double start, double length) =>
      ((_t - start) / length).clamp(0.0, 1.0);

  void _onTick() {
    final t = _t;
    final sounds = UiSoundScope.of(context);
    const starSfx = [Sfx.star1, Sfx.star2, Sfx.star3];
    for (var i = 0; i < _starAt.length; i++) {
      if (_last < _starAt[i] && t >= _starAt[i]) sounds.play(starSfx[i]);
    }
    if (_won && t > _linesAt && _last < _totalAt) {
      final before = ((math.max(_last, _linesAt) - _linesAt) / _tickEvery)
          .floor();
      final now = ((math.min(t, _totalAt) - _linesAt) / _tickEvery).floor();
      if (now > before) {
        final along = ((t - _linesAt) / (_totalAt - _linesAt)).clamp(0.0, 1.0);
        sounds.play(Sfx.scoreTick, volume: 0.7, pitch: 1 + 0.6 * along);
      }
    }
    _last = t;
  }

  void _skip() {
    if (_c.value >= 1) return;
    // Jump silently rather than firing every missed sound at once.
    _last = _end;
    _c.value = 1;
  }

  double _lineProgress(int i) => Curves.easeOutCubic.transform(
    _seg(_linesAt + i * _lineGap + 0.08, _lineTick),
  );

  int get _shownTotal {
    if (_t >= _totalAt) return _r.score;
    var sum = 0.0;
    for (var i = 0; i < _r.breakdown.length; i++) {
      sum += _r.breakdown[i].points * _lineProgress(i);
    }
    return sum.round();
  }

  @override
  Widget build(BuildContext context) {
    // The backdrop effects turn for as long as the panel is up; the panel
    // itself only rebuilds while its reveal is playing.
    final both = Listenable.merge([_c, _spin]);
    return Scrim(
      key: UiKeys.results,
      opacity: 0.5,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _skip,
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (_won)
              Positioned.fill(
                child: RepaintBoundary(
                  child: AnimatedBuilder(
                    animation: both,
                    builder: (context, _) => Opacity(
                      opacity: _seg(0.1, 0.5),
                      child: CustomPaint(painter: _RaysPainter(_spin.value)),
                    ),
                  ),
                ),
              ),
            if (_finale)
              Positioned.fill(
                child: RepaintBoundary(
                  child: AnimatedBuilder(
                    animation: both,
                    builder: (context, _) => Opacity(
                      opacity: _seg(_totalAt, 0.4),
                      child: CustomPaint(
                        painter: _ConfettiPainter(_spin.value),
                      ),
                    ),
                  ),
                ),
              ),
            Center(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(40, 84, 40, 30),
                  child: RepaintBoundary(
                    child: AnimatedBuilder(
                      animation: _c,
                      builder: (context, _) => Transform.scale(
                        scale:
                            0.5 +
                            0.5 * Curves.elasticOut.transform(_seg(0, 0.6)),
                        child: Opacity(
                          opacity: _seg(0, 0.12),
                          child: _won ? _wonPanel() : _lostPanel(),
                        ),
                      ),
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

  // -------------------------------------------------------------------
  // Won.

  String get _headline => switch (_r.stars) {
    >= 3 => 'FLAWLESS!',
    2 => 'SMASHING!',
    _ => 'CLEARED!',
  };

  Widget _wonPanel() {
    final rocks = _r.shotsUsed == 1 ? 'one rock' : '${_r.shotsUsed} rocks';
    return SizedBox(
      width: 600,
      child: Stack(
        clipBehavior: Clip.none,
        alignment: Alignment.topCenter,
        children: [
          ChunkyBox(
            radius: 38,
            lip: 10,
            border: 5,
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
                    colors: [
                      Color(0xFFFFF27E),
                      UiColors.sun,
                      Color(0xFFFF9F1C),
                    ],
                  ),
                  strokeWidth: 11,
                  drop: 5,
                  maxLines: 1,
                ),
                const SizedBox(height: 10),
                Text(
                  '${widget.levelName}, cleared with $rocks',
                  textAlign: TextAlign.center,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: UiText.body(19, color: UiColors.inkSoft, weight: 600),
                ),
                const SizedBox(height: 12),
                for (var i = 0; i < _r.breakdown.length; i++) _line(i),
                const SizedBox(height: 6),
                const _Rule(),
                const SizedBox(height: 4),
                _totalRow(),
                if (_finale) ...[const SizedBox(height: 12), _finaleBanner()],
                const SizedBox(height: 16),
                _buttons(),
              ],
            ),
          ),
          Positioned(top: -66, child: _crest()),
        ],
      ),
    );
  }

  Widget _crest() {
    return ChunkyBox(
      tone: Tone.wood,
      grain: true,
      radius: 30,
      lip: 9,
      border: 5,
      padding: const EdgeInsets.fromLTRB(22, 2, 22, 2),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [for (var i = 0; i < 3; i++) _star(i)],
      ),
    );
  }

  Widget _star(int i) {
    final middle = i == 1;
    final size = middle ? 128.0 : 100.0;
    final earned = i < _starAt.length;
    final p = earned ? _seg(_starAt[i], 0.6) : 0.0;
    final pop = Curves.elasticOut.transform(p);
    final tilt = (i - 1) * 0.2;
    return Padding(
      padding: EdgeInsets.only(bottom: middle ? 8 : 0, top: middle ? 0 : 10),
      child: Transform.rotate(
        angle: tilt,
        child: SizedBox(
          width: size,
          height: size,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              GlyphIcon(Glyph.starEmpty, size: size),
              if (p > 0) ...[
                Positioned.fill(
                  child: CustomPaint(
                    painter: _SparkPainter(_seg(_starAt[i] + 0.05, 0.55)),
                  ),
                ),
                Transform.rotate(
                  angle: -0.9 * (1 - Curves.easeOutCubic.transform(p)),
                  child: Transform.scale(
                    scale: 0.2 + 0.8 * pop,
                    child: GlyphIcon(
                      Glyph.star,
                      key: UiKeys.resultsStar(i),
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

  Widget _line(int i) {
    final line = _r.breakdown[i];
    final appear = _seg(_linesAt + i * _lineGap, 0.22);
    final shown = (line.points * _lineProgress(i)).round();
    final ticking = _lineProgress(i) > 0 && _lineProgress(i) < 1;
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
                scale: ticking ? 1.12 : 1,
                alignment: Alignment.centerRight,
                child: Text(
                  '+${formatPoints(shown)}',
                  style: uiNumberStyle(25, color: UiColors.ink),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _totalRow() {
    final landed = _seg(_totalAt, 0.5);
    final bump = math.sin(landed * math.pi) * 0.18;
    final counting = _t > _linesAt && _t < _totalAt;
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
              opacity: _seg(_linesAt + 0.08, 0.15),
              child: Transform.scale(
                scale: 1 + bump + (counting ? 0.03 * math.sin(_t * 40) : 0),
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
        if (widget.newBest && _t >= _totalAt + 0.15)
          Positioned(
            left: 118,
            top: 2,
            child: _stamp(
              _seg(_totalAt + 0.15, 0.35),
              ChunkyBox(
                key: UiKeys.resultsNewBest,
                tone: Tone.tomato,
                radius: 14,
                lip: 5,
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

  /// Slams [child] down from oversized, like a rubber stamp.
  Widget _stamp(double p, Widget child) {
    final scale = 2.4 - 1.4 * Curves.easeOutBack.transform(p);
    return Opacity(
      opacity: (p * 3).clamp(0.0, 1.0),
      child: Transform.rotate(
        angle: -0.13,
        child: Transform.scale(scale: scale, child: child),
      ),
    );
  }

  Widget _finaleBanner() {
    final p = _seg(_totalAt + 0.25, 0.6);
    return Opacity(
      opacity: (p * 4).clamp(0.0, 1.0),
      child: Transform.scale(
        scale: 0.6 + 0.4 * Curves.elasticOut.transform(p),
        child: ChunkyBox(
          key: UiKeys.resultsFinale,
          tone: Tone.sun,
          radius: 22,
          lip: 6,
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
                      style: UiText.body(
                        17,
                        color: const Color(0xFF6B4208),
                        weight: 600,
                      ),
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

  Widget _lostPanel() {
    final survivors = math.max(_r.villagersTotal - _r.villagersDown, 0);
    final shownFaces = math.min(survivors, 8);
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
            lip: 10,
            border: 5,
            padding: const EdgeInsets.fromLTRB(34, 66, 34, 22),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (var i = 0; i < shownFaces; i++)
                      Transform.scale(
                        scale: Curves.elasticOut.transform(
                          _seg(0.35 + i * 0.12, 0.5),
                        ),
                        child: Idle(
                          rock: 0.16,
                          bob: 3,
                          period: const Duration(milliseconds: 900),
                          phase: i * 0.37,
                          child: GlyphIcon(
                            Glyph.face,
                            size: shownFaces > 5 ? 56 : 76,
                          ),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 10),
                Text(
                  '$people still standing',
                  textAlign: TextAlign.center,
                  style: UiText.display(30, color: UiColors.ink),
                ),
                const SizedBox(height: 6),
                Text(
                  _r.villagersDown == 0
                      ? 'Not a scratch on them. Try a harder pull.'
                      : 'You knocked out ${_r.villagersDown} of ${_r.villagersTotal}. So close!',
                  textAlign: TextAlign.center,
                  style: UiText.body(20, color: UiColors.inkSoft, weight: 600),
                ),
                const SizedBox(height: 20),
                _buttons(),
              ],
            ),
          ),
          Positioned(
            top: -40,
            child: Transform.rotate(
              angle: -0.03,
              child: ChunkyBox(
                tone: Tone.tomato,
                radius: 24,
                lip: 9,
                border: 5,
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
            ),
          ),
        ],
      ),
    );
  }

  // -------------------------------------------------------------------
  // Shared.

  Widget _buttons() {
    final at = _totalAt + 0.3;
    Widget arrive(int order, Widget child) {
      final p = _seg(at + order * 0.09, 0.5);
      return Opacity(
        opacity: (p * 4).clamp(0.0, 1.0),
        child: Transform.scale(
          scale: Curves.elasticOut.transform(p),
          child: child,
        ),
      );
    }

    final next = widget.onNext;
    final hasNext = _won && next != null;
    return IgnorePointer(
      // Not pressable until they have actually shown up.
      ignoring: _seg(at, 0.25) < 1,
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            arrive(
              0,
              ChunkyButton(
                key: UiKeys.resultsMenu,
                onPressed: widget.onMenu,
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
            arrive(
              1,
              ChunkyButton(
                key: UiKeys.resultsRetry,
                onPressed: widget.onRetry,
                label: 'RETRY',
                glyph: Glyph.restart,
                tone: _won ? Tone.sun : Tone.grass,
                height: 72,
                minWidth: hasNext ? 0 : 230,
              ),
            ),
            if (hasNext) ...[
              const SizedBox(width: 14),
              arrive(
                2,
                ChunkyButton(
                  key: UiKeys.resultsNext,
                  onPressed: next,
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
}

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
    const gap = 12.0;
    // Counted from the right so the dots line up from row to row.
    for (var x = size.width - 2.5; x > 2; x -= gap) {
      canvas.drawCircle(Offset(x, size.height / 2), 2.5, paint);
    }
  }

  @override
  bool shouldRepaint(_DotsPainter oldDelegate) => false;
}

/// Slowly turning rays behind the panel.
class _RaysPainter extends CustomPainter {
  const _RaysPainter(this.turn);

  final double turn;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height * 0.42);
    final reach = size.longestSide * 0.75;
    final paint = Paint()
      ..blendMode = BlendMode.plus
      ..shader = RadialGradient(
        colors: [
          const Color(0xFFFFE9A8).withValues(alpha: 0.30),
          const Color(0xFFFFE9A8).withValues(alpha: 0.0),
        ],
      ).createShader(Rect.fromCircle(center: center, radius: reach));
    const rays = 12;
    for (var i = 0; i < rays; i++) {
      final a = turn * 2 * math.pi / rays * 3 + i * 2 * math.pi / rays;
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
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_RaysPainter old) => old.turn != turn;
}

/// A ring of little dashes thrown out as a star lands.
class _SparkPainter extends CustomPainter {
  const _SparkPainter(this.progress);

  final double progress;

  @override
  void paint(Canvas canvas, Size size) {
    if (progress <= 0 || progress >= 1) return;
    final center = size.center(Offset.zero);
    final base = size.shortestSide / 2;
    final out = Curves.easeOutCubic.transform(progress);
    final paint = Paint()
      ..strokeCap = StrokeCap.round
      ..strokeWidth = base * 0.10 * (1 - progress)
      ..color = UiColors.white.withValues(
        alpha: (1 - progress).clamp(0.0, 1.0),
      );
    for (var i = 0; i < 10; i++) {
      final a = i * 2 * math.pi / 10 + 0.3;
      final dir = Offset(math.cos(a), math.sin(a));
      final from = center + dir * base * (0.55 + 0.55 * out);
      final to = center + dir * base * (0.70 + 0.75 * out);
      canvas.drawLine(from, to, paint);
    }
  }

  @override
  bool shouldRepaint(_SparkPainter old) => old.progress != progress;
}

class _ConfettiPainter extends CustomPainter {
  const _ConfettiPainter(this.time);

  /// 0 to 1, looping.
  final double time;

  static const List<Color> _colors = [
    UiColors.sun,
    UiColors.tomato,
    UiColors.sky,
    UiColors.grass,
    UiColors.white,
  ];

  @override
  void paint(Canvas canvas, Size size) {
    final rng = math.Random(11);
    for (var i = 0; i < 90; i++) {
      final x0 = rng.nextDouble();
      final phase = rng.nextDouble();
      final speed = 1 + rng.nextInt(3);
      final sway = 0.01 + rng.nextDouble() * 0.03;
      final w = 8 + rng.nextDouble() * 10;
      final color = _colors[i % _colors.length];
      final fall = (phase + time * speed) % 1.0;
      final x =
          (x0 + math.sin((time * speed + phase) * 2 * math.pi) * sway) *
          size.width;
      final y = fall * (size.height + 60) - 30;
      canvas.save();
      canvas.translate(x, y);
      canvas.rotate((time * speed * 4 + phase) * 2 * math.pi);
      final piece = RRect.fromRectAndRadius(
        Rect.fromCenter(center: Offset.zero, width: w, height: w * 0.55),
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
  bool shouldRepaint(_ConfettiPainter old) => old.time != time;
}
