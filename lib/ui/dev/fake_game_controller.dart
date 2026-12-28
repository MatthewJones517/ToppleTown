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

/// The levels the fake offers unless it is given others.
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

  /// Letting go of a pull shorter than this puts the rock back down
  /// instead of firing it.
  static const double _shortestFiringPull = 0.08;

  /// A shot harder than this breaks a pane of glass.
  static const double _glassBreakingPower = 0.5;

  // A pretend shot, in milliseconds after it is fired: the rock lands, the
  // wreckage starts to settle, and the shot is over.
  static const int _impactAtMilliseconds = 750;
  static const int _settlingAtMilliseconds = 1500;
  static const int _shotOverAtMilliseconds = 2400;

  /// The time between one little person going down and the next, when a
  /// shot knocks over more than one.
  static const int _knockOutGapMilliseconds = 180;

  /// How soon a timer that came due while the game was paused looks again.
  static const int _pausedRetryMilliseconds = 200;

  final ValueNotifier<HudState> _hud;
  final StreamController<GameEvent> _events = StreamController.broadcast(
    sync: true,
  );
  final List<Timer> _timers = [];
  bool _isDisposed = false;

  /// Goes up every time the timers are cancelled. A timer remembers the
  /// number it was started under and does nothing if that has changed.
  int _timerGeneration = 0;

  /// The size of the view on screen, for placing pretend hits inside it.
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

  /// Publishes [next] as the whole HUD state.
  void emit(HudState next) {
    if (!_isDisposed) _hud.value = next;
  }

  /// Publishes the current HUD state with [change] made to it.
  void update(HudState Function(HudState current) change) =>
      emit(change(_hud.value));

  /// Sends a one-off [event], as the game does when a rock is fired or
  /// something is hit.
  void send(GameEvent event) {
    if (!_isDisposed) _events.add(event);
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
  ///
  /// A cleared level has everybody down, whatever [villagersDown] says.
  LevelResult resultFor(
    int index, {
    required int shotsUsed,
    required bool cleared,
    int? villagersDown,
    int glassBroken = 2,
  }) {
    final level = levels[index];
    final knockedDown = cleared ? level.villagerCount : (villagersDown ?? 0);
    final unusedShots = level.maxShots - shotsUsed;
    final scoreLines = <ScoreLine>[
      if (knockedDown > 0)
        ScoreLine(
          'Little people x$knockedDown',
          knockedDown * Scoring.villagerKnockedOut,
        ),
      if (glassBroken > 0)
        ScoreLine(
          'Glass smashed x$glassBroken',
          glassBroken * Scoring.glassBroken,
        ),
      if (cleared) const ScoreLine('Level cleared', Scoring.levelClear),
      if (cleared && unusedShots > 0)
        ScoreLine(
          'Rocks to spare x$unusedShots',
          unusedShots * Scoring.unusedShot,
        ),
      if (cleared && shotsUsed == 1)
        const ScoreLine('First-rock wonder', Scoring.holeInOne),
    ];
    return LevelResult(
      levelIndex: index,
      cleared: cleared,
      shotsUsed: shotsUsed,
      shotsAllowed: level.maxShots,
      villagersDown: knockedDown,
      villagersTotal: level.villagerCount,
      score: scoreLines.fold(0, (sum, line) => sum + line.points),
      stars: _starsFor(level, shotsUsed: shotsUsed, cleared: cleared),
      breakdown: scoreLines,
    );
  }

  /// No stars for a loss; for a win, more stars the fewer rocks it took.
  static int _starsFor(
    LevelInfo level, {
    required int shotsUsed,
    required bool cleared,
  }) {
    if (!cleared) return 0;
    if (shotsUsed <= level.threeStarShots) return 3;
    if (shotsUsed <= level.twoStarShots) return 2;
    return 1;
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
    // The HUD shows what was scored during play. The bonuses for clearing
    // the level are only in the result.
    final scoreDuringPlay =
        result.score - (cleared ? _clearBonuses(level, shotsUsed) : 0);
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
        score: scoreDuringPlay,
        result: result,
      ),
    );
  }

  /// Everything a win adds on top of the points scored during play.
  int _clearBonuses(LevelInfo level, int shotsUsed) =>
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
    if (simulate) _after(2400, _startAiming);
  }

  @override
  void restartLevel() {
    calls.add('restartLevel');
    _cancelTimers();
    beginLevel(state.levelIndex, phase: GamePhase.intro);
    if (simulate) _after(1200, _startAiming);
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
    update((current) => current.copyWith(paused: paused));
  }

  @override
  void dispose() {
    _isDisposed = true;
    _cancelTimers();
    _events.close();
    _hud.dispose();
  }

  // ---------------------------------------------------------------------
  // Pretending to be a game.

  /// Does [action] in [milliseconds] from now, or once the game is no
  /// longer paused if it is paused then. Cancelling the timers calls it
  /// off.
  void _after(int milliseconds, VoidCallback action) {
    final generation = _timerGeneration;
    _timers.add(
      Timer(Duration(milliseconds: milliseconds), () {
        final wasCalledOff = _isDisposed || generation != _timerGeneration;
        if (wasCalledOff) return;
        if (state.paused) {
          // Good enough for a fake: try again shortly.
          _after(_pausedRetryMilliseconds, action);
          return;
        }
        action();
      }),
    );
  }

  void _cancelTimers() {
    _timerGeneration++;
    for (final timer in _timers) {
      timer.cancel();
    }
    _timers.clear();
  }

  /// Fake loading, then the menu. Call once after constructing.
  void boot({int milliseconds = 1800}) {
    const stepCount = 18;
    for (var step = 0; step <= stepCount; step++) {
      _after(
        milliseconds * step ~/ stepCount,
        () => setLoading(step / stepCount),
      );
    }
    // A moment with the bar full before the menu appears.
    _after(milliseconds + 250, finishLoading);
  }

  void _startAiming() =>
      update((current) => current.copyWith(phase: GamePhase.aiming));

  void _pullTo(double pull) {
    if (state.phase != GamePhase.aiming || state.paused) return;
    update((current) => current.copyWith(pull: pull.clamp(0.0, 1.0)));
  }

  void _release() {
    if (state.phase != GamePhase.aiming) return;
    final power = state.pull;
    if (power < _shortestFiringPull) {
      update((current) => current.copyWith(pull: 0));
      return;
    }
    fire(power);
  }

  /// Plays out one shot: flight, a hit whose damage depends on [power],
  /// settling, and then the next rock or the end of the level.
  void fire(double power) {
    final shotNumber = state.shotsUsed + 1;
    update(
      (current) => current.copyWith(
        phase: GamePhase.flying,
        pull: 0,
        shotsUsed: shotNumber,
      ),
    );
    send(ShotFired(shotNumber: shotNumber, power: power));
    _after(_impactAtMilliseconds, () => _playImpact(shotNumber, power));
    _after(
      _settlingAtMilliseconds,
      () => update((current) => current.copyWith(phase: GamePhase.settling)),
    );
    _after(_shotOverAtMilliseconds, _endShot);
  }

  /// The rock lands: a hard enough shot breaks some glass, and little
  /// people go down one after another.
  void _playImpact(int shotNumber, double power) {
    // Seeded from the shot and the level, so a replay of the same shot
    // lands in the same places.
    final random = math.Random(shotNumber * 31 + state.levelIndex);
    Offset pickSpotNearMiddleOfView() => Offset(
      _viewSize.width * (0.42 + random.nextDouble() * 0.2),
      _viewSize.height * (0.36 + random.nextDouble() * 0.2),
    );

    if (power > _glassBreakingPower) {
      update(
        (current) =>
            current.copyWith(score: current.score + Scoring.glassBroken),
      );
      send(
        BlockDestroyed(
          material: BlockMaterial.glass,
          points: Scoring.glassBroken,
          screenPosition: pickSpotNearMiddleOfView(),
        ),
      );
    }
    final knockOutCount = _knockOutsFor(power);
    for (var i = 0; i < knockOutCount; i++) {
      _after(
        _knockOutGapMilliseconds * i,
        () => _knockOutVillager(i, pickSpotNearMiddleOfView),
      );
    }
  }

  /// How many little people a shot of [power] knocks over.
  static int _knockOutsFor(double power) {
    if (power > 0.75) return 2;
    if (power > 0.3) return 1;
    return 0;
  }

  /// Knocks over one little person, if any is still standing. [knockOutIndex]
  /// only varies which kind of villager it is said to be.
  void _knockOutVillager(int knockOutIndex, Offset Function() pickSpot) {
    if (state.villagersRemaining <= 0) return;
    update(
      (current) => current.copyWith(
        villagersRemaining: current.villagersRemaining - 1,
        score: current.score + Scoring.villagerKnockedOut,
      ),
    );
    send(
      VillagerKnockedOut(
        kind: VillagerKind.values[knockOutIndex % VillagerKind.values.length],
        points: Scoring.villagerKnockedOut,
        remaining: state.villagersRemaining,
        screenPosition: pickSpot(),
      ),
    );
  }

  /// With the shot played out: a win if nobody is left standing, a loss if
  /// the rocks have run out, otherwise the next rock.
  void _endShot() {
    final current = state;
    final level = levels[current.levelIndex];
    if (current.villagersRemaining <= 0) {
      final result = _resultFromState(current, level, cleared: true);
      emit(current.copyWith(phase: GamePhase.won, result: result));
    } else if (current.shotsRemaining <= 0) {
      final result = _resultFromState(current, level, cleared: false);
      emit(current.copyWith(phase: GamePhase.lost, result: result));
    } else {
      emit(current.copyWith(phase: GamePhase.aiming));
    }
  }

  LevelResult _resultFromState(
    HudState hudState,
    LevelInfo level, {
    required bool cleared,
  }) {
    final knockedDown = hudState.villagersTotal - hudState.villagersRemaining;
    // A pretend shot only ever scores for little people and for glass, so
    // whatever the little people do not account for was glass.
    final glassBroken =
        (hudState.score - knockedDown * Scoring.villagerKnockedOut) ~/
        Scoring.glassBroken;
    return resultFor(
      hudState.levelIndex,
      shotsUsed: hudState.shotsUsed,
      cleared: cleared,
      villagersDown: knockedDown,
      glassBroken: glassBroken,
    );
  }

  /// A hands-off tour: loads, starts the first level, takes two shots and
  /// wins. Handy for recording or for watching every screen go by.
  void runDemo() {
    _cancelTimers();
    boot(milliseconds: 1500);
    // The time, from now, of the next thing the demo does.
    var atMilliseconds = 3600;
    _after(atMilliseconds, () => startLevelForDemo(0));
    atMilliseconds += 2800;
    const pullSteps = 20;
    for (final power in const [0.45, 0.95]) {
      // Draws the sling back a step at a time, holds it, and lets go.
      for (var step = 1; step <= pullSteps; step++) {
        _after(
          atMilliseconds + step * 40,
          () => _pullTo(power * step / pullSteps),
        );
      }
      atMilliseconds += 1200;
      _after(atMilliseconds, _release);
      atMilliseconds += 3200;
    }
  }

  /// Like [startLevel] but always plays forward, even when [simulate] is
  /// off.
  void startLevelForDemo(int index) {
    beginLevel(index, phase: GamePhase.intro);
    _after(2200, _startAiming);
  }
}

/// Stands where the 3D view would be. It paints the backdrop, counts the
/// pointer events that reach it and, when the fake is simulating, turns
/// drags into pulls of the sling.
class _FakeView extends StatefulWidget {
  const _FakeView(this.controller);

  final FakeGameController controller;

  @override
  State<_FakeView> createState() => _FakeViewState();
}

class _FakeViewState extends State<_FakeView> {
  /// A drag this long, as a share of the height of the view, is a full pull.
  static const double _fullPullDragFraction = 0.4;

  Offset _dragStart = Offset.zero;

  @override
  Widget build(BuildContext context) {
    final game = widget.controller;
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.biggest.isFinite) game._viewSize = constraints.biggest;
        return Listener(
          behavior: HitTestBehavior.opaque,
          onPointerDown: (_) => game.viewPointerDowns++,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onPanStart: (details) {
              game.viewDragStarts++;
              _dragStart = details.localPosition;
            },
            onPanUpdate: (details) {
              game.viewDragUpdates++;
              if (!game.simulate) return;
              final dragLength = (details.localPosition - _dragStart).distance;
              final fullPullLength =
                  game._viewSize.height * _fullPullDragFraction;
              game._pullTo(dragLength / fullPullLength);
            },
            onPanEnd: (_) {
              if (game.simulate) game._release();
            },
            child: CustomPaint(
              painter: _BackdropPainter(game.backdrop),
              child: const SizedBox.expand(),
            ),
          ),
        );
      },
    );
  }
}

/// Paints a [FakeBackdrop]. Everything is placed and sized as a share of the
/// canvas, so the picture is the same at every window size.
class _BackdropPainter extends CustomPainter {
  const _BackdropPainter(this.backdrop);

  final FakeBackdrop backdrop;

  /// Wood, stone, glass and a few loud colours, for blocks and litter.
  static const List<Color> _clutterColors = [
    Color(0xFFD9A05B),
    Color(0xFFA56A2E),
    Color(0xFF9AA3AD),
    Color(0xFF6E7781),
    Color(0xFF9FE8F5),
    Color(0xFFE2503C),
    Color(0xFFF7F1E3),
  ];

  @override
  void paint(Canvas canvas, Size size) {
    _paintSkyAndGrass(canvas, size);
    if (backdrop == FakeBackdrop.gradient) return;

    // A fixed seed: the clutter looks random but is the same picture every
    // time, so screenshots can be compared. Every step below takes its
    // numbers from this one source, so their order is part of the picture.
    final random = math.Random(7);
    _paintSunAndClouds(canvas, size, random);
    _paintClashingHills(canvas, size, random);
    _paintTrees(canvas, size, random);
    _paintBlockTowers(canvas, size, random);
    _paintGroundClutter(canvas, size, random);
    _paintSpeckle(canvas, size, random);
    _paintSlingshot(canvas, size);
  }

  /// Sky above the horizon and grass below it, each fading top to bottom.
  void _paintSkyAndGrass(Canvas canvas, Size size) {
    final wholeCanvas = Offset.zero & size;
    canvas.drawRect(
      wholeCanvas,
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
          // The two stops a hair apart are the horizon: a hard edge.
          stops: [0, 0.55, 0.56, 1],
        ).createShader(wholeCanvas),
    );
  }

  void _paintSunAndClouds(Canvas canvas, Size size, math.Random random) {
    final width = size.width;
    final height = size.height;
    canvas.drawCircle(
      Offset(width * 0.82, height * 0.16),
      height * 0.09,
      Paint()..color = const Color(0xFFFFF3B0),
    );
    for (var cloud = 0; cloud < 9; cloud++) {
      final cloudCenter = Offset(
        random.nextDouble() * width,
        height * (0.04 + random.nextDouble() * 0.3),
      );
      // Four puffs in a row, every other one a little higher.
      for (var puff = 0; puff < 4; puff++) {
        final puffOffset = Offset(
          (puff - 1.5) * height * 0.05,
          (puff.isEven ? 0 : -1) * height * 0.02,
        );
        canvas.drawOval(
          Rect.fromCenter(
            center: cloudCenter + puffOffset,
            width: height * 0.13,
            height: height * 0.07,
          ),
          Paint()..color = const Color(0xFFFFFFFF),
        );
      }
    }
  }

  /// Hills in greens that do not go together. Each is a big circle sunk so
  /// that only its top shows over the horizon.
  void _paintClashingHills(Canvas canvas, Size size, math.Random random) {
    final width = size.width;
    final height = size.height;
    for (var hill = 0; hill < 6; hill++) {
      final centerX = random.nextDouble() * width;
      final radius = height * (0.25 + random.nextDouble() * 0.3);
      canvas.drawCircle(
        Offset(centerX, height * 0.62 + radius * 0.72),
        radius,
        Paint()
          ..color = Color.lerp(
            const Color(0xFF2F8F3A),
            const Color(0xFFB6E35A),
            random.nextDouble(),
          )!,
      );
    }
  }

  void _paintTrees(Canvas canvas, Size size, math.Random random) {
    final width = size.width;
    final height = size.height;
    for (var tree = 0; tree < 26; tree++) {
      // The crown is centred on the top of the trunk.
      final trunkX = random.nextDouble() * width;
      final trunkTop = height * (0.5 + random.nextDouble() * 0.16);
      final treeSize = height * (0.03 + random.nextDouble() * 0.04);
      canvas.drawRect(
        Rect.fromLTWH(
          trunkX - treeSize * 0.12,
          trunkTop,
          treeSize * 0.24,
          treeSize,
        ),
        Paint()..color = const Color(0xFF6B4423),
      );
      canvas.drawCircle(
        Offset(trunkX, trunkTop),
        treeSize * 0.6,
        Paint()..color = const Color(0xFF1F6B2B),
      );
      // A lighter patch on the crown, up and to the left.
      canvas.drawCircle(
        Offset(trunkX - treeSize * 0.2, trunkTop - treeSize * 0.2),
        treeSize * 0.3,
        Paint()..color = const Color(0xFF58B845),
      );
    }
  }

  /// A block structure, wood and stone and glass, in the middle distance.
  void _paintBlockTowers(Canvas canvas, Size size, math.Random random) {
    final width = size.width;
    final height = size.height;
    final blockOutline = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = height * 0.004
      ..color = const Color(0xFF2A1A10);
    // Every block is one unit high and one to three units wide.
    final unit = height * 0.055;
    for (var tower = 0; tower < 5; tower++) {
      final towerX = width * (0.26 + tower * 0.115);
      final floorCount = 3 + random.nextInt(5);
      for (var floor = 0; floor < floorCount; floor++) {
        final blockWidth = unit * (1 + random.nextInt(3));
        // Nudged sideways by a random amount, so the tower looks unsteady.
        final block = Rect.fromLTWH(
          towerX + random.nextDouble() * unit - blockWidth / 2,
          height * 0.70 - (floor + 1) * unit,
          blockWidth,
          unit,
        );
        canvas.drawRect(
          block,
          Paint()
            ..color = _clutterColors[random.nextInt(_clutterColors.length)],
        );
        canvas.drawRect(block, blockOutline);
      }
    }
  }

  /// Dots of every colour scattered over the grass, for flowers and stones.
  void _paintGroundClutter(Canvas canvas, Size size, math.Random random) {
    final width = size.width;
    final height = size.height;
    for (var dot = 0; dot < 260; dot++) {
      final position = Offset(
        random.nextDouble() * width,
        height * (0.6 + random.nextDouble() * 0.4),
      );
      canvas.drawCircle(
        position,
        height * (0.003 + random.nextDouble() * 0.006),
        Paint()..color = _clutterColors[random.nextInt(_clutterColors.length)],
      );
    }
  }

  /// Speckle over everything, like film grain turned up too far.
  void _paintSpeckle(Canvas canvas, Size size, math.Random random) {
    final width = size.width;
    final height = size.height;
    for (var speck = 0; speck < 5200; speck++) {
      final position = Offset(
        random.nextDouble() * width,
        random.nextDouble() * height,
      );
      final isLight = random.nextBool();
      final speckColor = isLight
          ? const Color(0xFFFFFFFF)
          : const Color(0xFF000000);
      canvas.drawRect(
        Rect.fromLTWH(position.dx, position.dy, height * 0.004, height * 0.004),
        Paint()
          ..color = speckColor.withValues(
            alpha: 0.10 + random.nextDouble() * 0.25,
          ),
      );
    }
  }

  /// The slingshot, front and centre at the bottom: a stem that runs off
  /// the canvas and two prongs.
  void _paintSlingshot(Canvas canvas, Size size) {
    final width = size.width;
    final height = size.height;
    final wood = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = height * 0.035
      ..strokeCap = StrokeCap.round
      ..color = const Color(0xFF7A4A21);
    final stemBottom = Offset(width * 0.5, height * 1.02);
    final fork = Offset(width * 0.5, height * 0.86);
    canvas.drawLine(stemBottom, fork, wood);
    canvas.drawLine(fork, Offset(width * 0.44, height * 0.74), wood);
    canvas.drawLine(fork, Offset(width * 0.56, height * 0.74), wood);
  }

  @override
  bool shouldRepaint(_BackdropPainter old) => old.backdrop != backdrop;
}
