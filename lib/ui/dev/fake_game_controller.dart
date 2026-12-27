/// A stand-in for the real game, for previews and widget tests. It follows
/// the contract in lib/game/contract/hud.dart and nothing else.
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../../game/contract/catalog.dart';
import '../../game/contract/hud.dart';
import '../../game/contract/scoring.dart';

/// What the fake draws where the 3D scene would be.
enum FakeBackdrop {
  /// A calm sky-to-grass gradient.
  gradient,

  /// A cluttered, high-contrast scene with speckle noise, for checking that
  /// the interface stays readable over a busy picture.
  busy,
}

const List<LevelInfo> kFakeLevels = [
  LevelInfo(
    index: 0,
    id: 'fake_first_fling',
    name: 'First Fling',
    tagline: 'A wobbly welcome.',
    maxShots: 4,
    threeStarShots: 1,
    twoStarShots: 2,
    villagerCount: 2,
  ),
  LevelInfo(
    index: 1,
    id: 'fake_tipsy_towers',
    name: 'Tipsy Towers',
    tagline: 'Two towers, one bad idea.',
    maxShots: 5,
    threeStarShots: 2,
    twoStarShots: 3,
    villagerCount: 4,
  ),
  LevelInfo(
    index: 2,
    id: 'fake_glasshouse',
    name: 'The Glasshouse',
    tagline: 'Whatever you do, throw stones.',
    maxShots: 5,
    threeStarShots: 2,
    twoStarShots: 3,
    villagerCount: 5,
  ),
  LevelInfo(
    index: 3,
    id: 'fake_kings_keep',
    name: 'Keep of the Very Tall King',
    tagline: 'Heavy is the head.',
    maxShots: 6,
    threeStarShots: 3,
    twoStarShots: 4,
    villagerCount: 6,
  ),
];

class FakeGameController implements GameController {
  FakeGameController({
    List<LevelInfo> levels = kFakeLevels,
    this.backdrop = FakeBackdrop.gradient,
    this.simulate = false,
    HudState initial = const HudState(),
  }) : levels = List.unmodifiable(levels),
       _hud = ValueNotifier(initial);

  final FakeBackdrop backdrop;

  /// When true the fake plays itself forward like a game would: intros
  /// end, drags on the view pull the sling, shots knock people over and
  /// levels finish. When false it only moves when told to, which is what
  /// tests want.
  final bool simulate;

  final ValueNotifier<HudState> _hud;
  final StreamController<GameEvent> _events = StreamController.broadcast(
    sync: true,
  );
  final List<Timer> _timers = [];
  bool _disposed = false;
  int _run = 0;
  Size _viewSize = const Size(1280, 720);

  /// Command calls received, oldest first, such as "startLevel(1)".
  final List<String> calls = [];

  /// How many pointers went down on the view and how many drags it saw.
  int viewPointerDowns = 0;
  int viewDragStarts = 0;
  int viewDragUpdates = 0;

  @override
  ValueListenable<HudState> get hud => _hud;

  @override
  Stream<GameEvent> get events => _events.stream;

  @override
  final List<LevelInfo> levels;

  HudState get state => _hud.value;

  // ---------------------------------------------------------------------
  // Driving it by hand.

  void emit(HudState next) {
    if (!_disposed) _hud.value = next;
  }

  void update(HudState Function(HudState s) change) => emit(change(_hud.value));

  void send(GameEvent event) {
    if (!_disposed) _events.add(event);
  }

  void setLoading(double progress) =>
      emit(HudState(phase: GamePhase.loading, loadingProgress: progress));

  void finishLoading() =>
      emit(const HudState(phase: GamePhase.menu, loadingProgress: 1));

  /// Loading that went wrong where it had got to: the loading screen shows
  /// [message] and a Quit button from then on.
  void failLoading(String message) {
    _cancelTimers();
    emit(
      HudState(
        phase: GamePhase.loading,
        loadingProgress: state.loadingProgress,
        loadError: message,
      ),
    );
  }

  /// Puts level [index] on screen in [phase] with nothing used yet.
  void beginLevel(int index, {GamePhase phase = GamePhase.aiming}) {
    final level = levels[index];
    emit(
      HudState(
        phase: phase,
        loadingProgress: 1,
        levelIndex: index,
        levelName: level.name,
        shotsAllowed: level.maxShots,
        villagersRemaining: level.villagerCount,
        villagersTotal: level.villagerCount,
      ),
    );
  }

  /// Builds the result the real scoring rules would give.
  LevelResult resultFor(
    int index, {
    required int shotsUsed,
    required bool cleared,
    int? villagersDown,
    int glassBroken = 2,
  }) {
    final level = levels[index];
    final down = cleared ? level.villagerCount : (villagersDown ?? 0);
    final unused = level.maxShots - shotsUsed;
    final lines = <ScoreLine>[
      if (down > 0) ScoreLine('Little people x$down', down * Scoring.villager),
      if (glassBroken > 0)
        ScoreLine(
          'Glass smashed x$glassBroken',
          glassBroken * Scoring.glassBroken,
        ),
      if (cleared) const ScoreLine('Level cleared', Scoring.levelClear),
      if (cleared && unused > 0)
        ScoreLine('Rocks to spare x$unused', unused * Scoring.unusedShot),
      if (cleared && shotsUsed == 1)
        const ScoreLine('First-rock wonder', Scoring.holeInOne),
    ];
    final stars = !cleared
        ? 0
        : shotsUsed <= level.threeStarShots
        ? 3
        : shotsUsed <= level.twoStarShots
        ? 2
        : 1;
    return LevelResult(
      levelIndex: index,
      cleared: cleared,
      shotsUsed: shotsUsed,
      shotsAllowed: level.maxShots,
      villagersDown: down,
      villagersTotal: level.villagerCount,
      score: lines.fold(0, (sum, line) => sum + line.points),
      stars: stars,
      breakdown: lines,
    );
  }

  /// Ends level [index] as a win or a loss.
  void finishLevel(
    int index, {
    required int shotsUsed,
    bool cleared = true,
    int? villagersDown,
    int glassBroken = 2,
  }) {
    final result = resultFor(
      index,
      shotsUsed: shotsUsed,
      cleared: cleared,
      villagersDown: villagersDown,
      glassBroken: glassBroken,
    );
    final level = levels[index];
    emit(
      HudState(
        phase: cleared ? GamePhase.won : GamePhase.lost,
        loadingProgress: 1,
        levelIndex: index,
        levelName: level.name,
        shotsUsed: shotsUsed,
        shotsAllowed: level.maxShots,
        villagersRemaining: level.villagerCount - result.villagersDown,
        villagersTotal: level.villagerCount,
        score: result.score - (cleared ? _clearBonus(level, shotsUsed) : 0),
        result: result,
      ),
    );
  }

  int _clearBonus(LevelInfo level, int shotsUsed) =>
      Scoring.levelClear +
      (level.maxShots - shotsUsed) * Scoring.unusedShot +
      (shotsUsed == 1 ? Scoring.holeInOne : 0);

  // ---------------------------------------------------------------------
  // The contract.

  @override
  Widget buildView() => _FakeView(this);

  @override
  void startLevel(int index) {
    calls.add('startLevel($index)');
    _cancelTimers();
    beginLevel(index, phase: GamePhase.intro);
    if (simulate) {
      _after(2400, () => update((s) => s.copyWith(phase: GamePhase.aiming)));
    }
  }

  @override
  void restartLevel() {
    calls.add('restartLevel');
    _cancelTimers();
    beginLevel(state.levelIndex, phase: GamePhase.intro);
    if (simulate) {
      _after(1200, () => update((s) => s.copyWith(phase: GamePhase.aiming)));
    }
  }

  @override
  void showMenu() {
    calls.add('showMenu');
    _cancelTimers();
    emit(const HudState(phase: GamePhase.menu, loadingProgress: 1));
  }

  @override
  void setPaused(bool paused) {
    calls.add('setPaused($paused)');
    update((s) => s.copyWith(paused: paused));
  }

  @override
  void dispose() {
    _disposed = true;
    _cancelTimers();
    _events.close();
    _hud.dispose();
  }

  // ---------------------------------------------------------------------
  // Pretending to be a game.

  void _after(int ms, VoidCallback action) {
    final run = _run;
    _timers.add(
      Timer(Duration(milliseconds: ms), () {
        if (_disposed || run != _run) return;
        if (state.paused) {
          // Good enough for a fake: try again shortly.
          _after(200, action);
          return;
        }
        action();
      }),
    );
  }

  void _cancelTimers() {
    _run++;
    for (final t in _timers) {
      t.cancel();
    }
    _timers.clear();
  }

  /// Fake loading, then the menu. Call once after constructing.
  void boot({int milliseconds = 1800}) {
    const steps = 18;
    for (var i = 0; i <= steps; i++) {
      _after(milliseconds * i ~/ steps, () => setLoading(i / steps));
    }
    _after(milliseconds + 250, finishLoading);
  }

  void _pullTo(double pull) {
    if (state.phase != GamePhase.aiming || state.paused) return;
    update((s) => s.copyWith(pull: pull.clamp(0.0, 1.0)));
  }

  void _release() {
    if (state.phase != GamePhase.aiming) return;
    final power = state.pull;
    if (power < 0.08) {
      update((s) => s.copyWith(pull: 0));
      return;
    }
    fire(power);
  }

  /// Plays out one shot: flight, a hit whose damage depends on [power],
  /// settling, and then the next rock or the end of the level.
  void fire(double power) {
    final shot = state.shotsUsed + 1;
    update(
      (s) => s.copyWith(phase: GamePhase.flying, pull: 0, shotsUsed: shot),
    );
    send(ShotFired(shotNumber: shot, power: power));
    final hits = power > 0.75 ? 2 : (power > 0.3 ? 1 : 0);
    _after(750, () {
      final rng = math.Random(shot * 31 + state.levelIndex);
      Offset spot() => Offset(
        _viewSize.width * (0.42 + rng.nextDouble() * 0.2),
        _viewSize.height * (0.36 + rng.nextDouble() * 0.2),
      );
      if (power > 0.5) {
        update((s) => s.copyWith(score: s.score + Scoring.glassBroken));
        send(
          BlockDestroyed(
            material: BlockMaterial.glass,
            points: Scoring.glassBroken,
            screenPosition: spot(),
          ),
        );
      }
      for (var i = 0; i < hits; i++) {
        _after(180 * i, () {
          if (state.villagersRemaining <= 0) return;
          update(
            (s) => s.copyWith(
              villagersRemaining: s.villagersRemaining - 1,
              score: s.score + Scoring.villager,
            ),
          );
          send(
            VillagerKnockedOut(
              kind: VillagerKind.values[i % VillagerKind.values.length],
              points: Scoring.villager,
              remaining: state.villagersRemaining,
              screenPosition: spot(),
            ),
          );
        });
      }
    });
    _after(1500, () => update((s) => s.copyWith(phase: GamePhase.settling)));
    _after(2400, _decide);
  }

  void _decide() {
    final s = state;
    final level = levels[s.levelIndex];
    if (s.villagersRemaining <= 0) {
      final result = _resultFromState(s, level, cleared: true);
      emit(s.copyWith(phase: GamePhase.won, result: result));
    } else if (s.shotsRemaining <= 0) {
      final result = _resultFromState(s, level, cleared: false);
      emit(s.copyWith(phase: GamePhase.lost, result: result));
    } else {
      emit(s.copyWith(phase: GamePhase.aiming));
    }
  }

  LevelResult _resultFromState(
    HudState s,
    LevelInfo level, {
    required bool cleared,
  }) {
    final down = s.villagersTotal - s.villagersRemaining;
    final glass = (s.score - down * Scoring.villager) ~/ Scoring.glassBroken;
    return resultFor(
      s.levelIndex,
      shotsUsed: s.shotsUsed,
      cleared: cleared,
      villagersDown: down,
      glassBroken: glass,
    );
  }

  /// A hands-off tour: loads, starts the first level, takes two shots and
  /// wins. Handy for recording or for watching every screen go by.
  void runDemo() {
    _cancelTimers();
    boot(milliseconds: 1500);
    var t = 3600;
    _after(t, () => startLevelForDemo(0));
    t += 2800;
    for (final power in const [0.45, 0.95]) {
      for (var i = 1; i <= 20; i++) {
        _after(t + i * 40, () => _pullTo(power * i / 20));
      }
      t += 1200;
      _after(t, _release);
      t += 3200;
    }
  }

  /// Like [startLevel] but always plays forward, even when [simulate] is
  /// off.
  void startLevelForDemo(int index) {
    beginLevel(index, phase: GamePhase.intro);
    _after(2200, () => update((s) => s.copyWith(phase: GamePhase.aiming)));
  }
}

class _FakeView extends StatefulWidget {
  const _FakeView(this.controller);

  final FakeGameController controller;

  @override
  State<_FakeView> createState() => _FakeViewState();
}

class _FakeViewState extends State<_FakeView> {
  Offset _dragStart = Offset.zero;

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.biggest.isFinite) c._viewSize = constraints.biggest;
        return Listener(
          behavior: HitTestBehavior.opaque,
          onPointerDown: (_) => c.viewPointerDowns++,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onPanStart: (details) {
              c.viewDragStarts++;
              _dragStart = details.localPosition;
            },
            onPanUpdate: (details) {
              c.viewDragUpdates++;
              if (c.simulate) {
                c._pullTo(
                  (details.localPosition - _dragStart).distance /
                      (c._viewSize.height * 0.4),
                );
              }
            },
            onPanEnd: (_) {
              if (c.simulate) c._release();
            },
            child: CustomPaint(
              painter: _BackdropPainter(c.backdrop),
              child: const SizedBox.expand(),
            ),
          ),
        );
      },
    );
  }
}

class _BackdropPainter extends CustomPainter {
  const _BackdropPainter(this.kind);

  final FakeBackdrop kind;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    canvas.drawRect(
      rect,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Color(0xFF58BDF2),
            Color(0xFFBFE9FA),
            Color(0xFF8FD460),
            Color(0xFF55AE3A),
          ],
          stops: [0, 0.55, 0.56, 1],
        ).createShader(rect),
    );
    if (kind == FakeBackdrop.gradient) return;

    final w = size.width;
    final h = size.height;
    final rng = math.Random(7);
    final ink = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = h * 0.004
      ..color = const Color(0xFF2A1A10);

    // Sun and clouds.
    canvas.drawCircle(
      Offset(w * 0.82, h * 0.16),
      h * 0.09,
      Paint()..color = const Color(0xFFFFF3B0),
    );
    for (var i = 0; i < 9; i++) {
      final c = Offset(
        rng.nextDouble() * w,
        h * (0.04 + rng.nextDouble() * 0.3),
      );
      for (var j = 0; j < 4; j++) {
        canvas.drawOval(
          Rect.fromCenter(
            center:
                c +
                Offset((j - 1.5) * h * 0.05, (j.isEven ? 0 : -1) * h * 0.02),
            width: h * 0.13,
            height: h * 0.07,
          ),
          Paint()..color = const Color(0xFFFFFFFF),
        );
      }
    }
    // Hills in clashing greens.
    for (var i = 0; i < 6; i++) {
      final cx = rng.nextDouble() * w;
      final r = h * (0.25 + rng.nextDouble() * 0.3);
      canvas.drawCircle(
        Offset(cx, h * 0.62 + r * 0.72),
        r,
        Paint()
          ..color = Color.lerp(
            const Color(0xFF2F8F3A),
            const Color(0xFFB6E35A),
            rng.nextDouble(),
          )!,
      );
    }
    // Trees.
    for (var i = 0; i < 26; i++) {
      final x = rng.nextDouble() * w;
      final y = h * (0.5 + rng.nextDouble() * 0.16);
      final s = h * (0.03 + rng.nextDouble() * 0.04);
      canvas.drawRect(
        Rect.fromLTWH(x - s * 0.12, y, s * 0.24, s),
        Paint()..color = const Color(0xFF6B4423),
      );
      canvas.drawCircle(
        Offset(x, y),
        s * 0.6,
        Paint()..color = const Color(0xFF1F6B2B),
      );
      canvas.drawCircle(
        Offset(x - s * 0.2, y - s * 0.2),
        s * 0.3,
        Paint()..color = const Color(0xFF58B845),
      );
    }
    // A block structure, wood and stone and glass, in the middle distance.
    const palette = [
      Color(0xFFD9A05B),
      Color(0xFFA56A2E),
      Color(0xFF9AA3AD),
      Color(0xFF6E7781),
      Color(0xFF9FE8F5),
      Color(0xFFE2503C),
      Color(0xFFF7F1E3),
    ];
    final unit = h * 0.055;
    for (var tower = 0; tower < 5; tower++) {
      final baseX = w * (0.26 + tower * 0.115);
      final floors = 3 + rng.nextInt(5);
      for (var f = 0; f < floors; f++) {
        final bw = unit * (1 + rng.nextInt(3));
        final block = Rect.fromLTWH(
          baseX + rng.nextDouble() * unit - bw / 2,
          h * 0.70 - (f + 1) * unit,
          bw,
          unit,
        );
        canvas.drawRect(
          block,
          Paint()..color = palette[rng.nextInt(palette.length)],
        );
        canvas.drawRect(block, ink);
      }
    }
    // Ground clutter: flowers, stones, stripes of shadow.
    for (var i = 0; i < 260; i++) {
      final p = Offset(
        rng.nextDouble() * w,
        h * (0.6 + rng.nextDouble() * 0.4),
      );
      canvas.drawCircle(
        p,
        h * (0.003 + rng.nextDouble() * 0.006),
        Paint()..color = palette[rng.nextInt(palette.length)],
      );
    }
    // Speckle over everything, like film grain turned up too far.
    for (var i = 0; i < 5200; i++) {
      final p = Offset(rng.nextDouble() * w, rng.nextDouble() * h);
      final light = rng.nextBool();
      canvas.drawRect(
        Rect.fromLTWH(p.dx, p.dy, h * 0.004, h * 0.004),
        Paint()
          ..color = (light ? const Color(0xFFFFFFFF) : const Color(0xFF000000))
              .withValues(alpha: 0.10 + rng.nextDouble() * 0.25),
      );
    }
    // The slingshot, front and centre at the bottom.
    final fork = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = h * 0.035
      ..strokeCap = StrokeCap.round
      ..color = const Color(0xFF7A4A21);
    final stem = Offset(w * 0.5, h * 1.02);
    final joint = Offset(w * 0.5, h * 0.86);
    canvas.drawLine(stem, joint, fork);
    canvas.drawLine(joint, Offset(w * 0.44, h * 0.74), fork);
    canvas.drawLine(joint, Offset(w * 0.56, h * 0.74), fork);
  }

  @override
  bool shouldRepaint(_BackdropPainter old) => old.kind != kind;
}
