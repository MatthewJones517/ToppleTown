/// Scripted play for captures and smoke runs: start a level, wait for the
/// aiming phase, draw the sling the way a player would, let go, repeat.
/// The syntax is documented at the top of lib/main.dart.
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show WidgetsBinding;
import 'package:vector_math/vector_math.dart' as vm;

import 'aim.dart';
import 'contract/hud.dart';
import 'contract/level_spec.dart';
import 'levels.dart';
import 'sling.dart';
import 'slingshot_game.dart';
import 'tuning.dart';

/// One scripted shot: explicit numbers, "aim at villager N", or a pointer
/// gesture (press somewhere, pull to a power, let go). Also used for a
/// step that only moves the aim point (see [ScenarioShot.nudge]).
class ScenarioShot {
  /// A shot with a hand-set heading, elevation and pull.
  const ScenarioShot.aim(this.yawDeg, this.pitchDeg, this.power)
    : villagerIndex = null,
      isGesture = false,
      onSling = false,
      pressAt = null,
      slide = 0,
      keys = '',
      seconds = 0,
      wheel = 0;

  /// A shot at villager [villagerIndex] with elevation [pitchDeg]; the heading
  /// and the pull that get there are worked out when the shot is made.
  const ScenarioShot.at(int this.villagerIndex, this.pitchDeg)
    : yawDeg = 0,
      power = 0,
      isGesture = false,
      onSling = false,
      pressAt = null,
      slide = 0,
      keys = '',
      seconds = 0,
      wheel = 0;

  /// Not a shot: holds the aim keys in [keys] (letters of "wasd") for
  /// [seconds], or turns the mouse wheel [wheel] notches (positive is away
  /// from the player), to move the aim point.
  const ScenarioShot.nudge({this.keys = '', this.seconds = 0, this.wheel = 0})
    : villagerIndex = null,
      isGesture = false,
      onSling = false,
      pressAt = null,
      slide = 0,
      power = 0,
      yawDeg = 0,
      pitchDeg = Tuning.defaultPitchDeg;

  /// A press on villager [villagerIndex], on the slingshot ([onSling]) or at
  /// [pressAt] (shares of the view's width and height from its top left),
  /// a pull to [power] with a sideways drag of [slide] view widths, and a
  /// release.
  const ScenarioShot.press({
    this.villagerIndex,
    this.onSling = false,
    this.pressAt,
    required this.power,
    this.slide = 0,
  }) : isGesture = true,
       yawDeg = 0,
       pitchDeg = Tuning.defaultPitchDeg,
       keys = '',
       seconds = 0,
       wheel = 0;

  final double yawDeg;
  final double pitchDeg;

  /// How far the sling is drawn, 0 to 1.
  final double power;

  /// Index of the villager to aim at or press on, if any.
  final int? villagerIndex;

  /// True for a pointer gesture, which is always made with pointer events.
  final bool isGesture;
  final bool onSling;
  final Offset? pressAt;
  final double slide;

  // A nudge of the aim point with the keyboard or the wheel.
  final String keys;
  final double seconds;
  final double wheel;

  bool get isNudge => keys.isNotEmpty || wheel != 0;

  static const double _defaultPower = 0.6;
  static const double _defaultKeyHoldSeconds = 0.5;

  /// Reads one shot token of a scenario (the text between two colons), or
  /// returns null when it cannot be read. Its values are separated by
  /// slashes; the first letter says which kind of step it is.
  static ScenarioShot? parse(String text) {
    final parts = text.split('/');
    if (text.startsWith('k')) return _parseKeyNudge(parts);
    if (text.startsWith('w')) return _parseWheelNudge(parts);
    if (text.startsWith('p')) return _parsePress(parts);
    if (text.startsWith('@')) return _parseShotAtVillager(parts);
    return _parseShotByNumbers(parts);
  }

  /// The number in [parts] at [index]: [fallback] when it is left out,
  /// empty or "x", and null when it is not a number.
  static double? _numberAt(List<String> parts, int index, double fallback) =>
      index >= parts.length || parts[index] == 'x' || parts[index].isEmpty
      ? fallback
      : double.tryParse(parts[index]);

  /// kKEYS/SECONDS: hold some of w, a, s, d.
  static ScenarioShot? _parseKeyNudge(List<String> parts) {
    final keys = parts[0].substring(1);
    final seconds = _numberAt(parts, 1, _defaultKeyHoldSeconds);
    if (keys.isEmpty || seconds == null) return null;
    if (keys.split('').any((key) => !'wasd'.contains(key))) return null;
    return ScenarioShot.nudge(keys: keys, seconds: seconds);
  }

  /// wNOTCHES: turn the wheel.
  static ScenarioShot? _parseWheelNudge(List<String> parts) {
    final notches = double.tryParse(parts[0].substring(1));
    if (notches == null || notches == 0) return null;
    return ScenarioShot.nudge(wheel: notches);
  }

  /// p@N/POWER[/SLIDE], p@sling/POWER[/SLIDE] or pXxY/POWER[/SLIDE].
  static ScenarioShot? _parsePress(List<String> parts) {
    final where = parts[0].substring(1);
    final power = _numberAt(parts, 1, _defaultPower);
    final slide = _numberAt(parts, 2, 0);
    if (power == null || slide == null) return null;
    if (where == '@sling') {
      return ScenarioShot.press(onSling: true, power: power, slide: slide);
    }
    if (where.startsWith('@')) {
      final index = int.tryParse(where.substring(1));
      if (index == null) return null;
      return ScenarioShot.press(
        villagerIndex: index,
        power: power,
        slide: slide,
      );
    }
    final xAndY = where.split('x');
    if (xAndY.length != 2) return null;
    final x = double.tryParse(xAndY[0]);
    final y = double.tryParse(xAndY[1]);
    if (x == null || y == null) return null;
    return ScenarioShot.press(
      pressAt: Offset(x, y),
      power: power,
      slide: slide,
    );
  }

  /// @N[/PITCH]: aim at villager N.
  static ScenarioShot? _parseShotAtVillager(List<String> parts) {
    final index = int.tryParse(parts[0].substring(1));
    final pitch = _numberAt(parts, 1, Tuning.defaultPitchDeg);
    if (index == null || pitch == null) return null;
    return ScenarioShot.at(index, pitch);
  }

  /// YAW/PITCH/POWER, where an "x" stands for the usual value.
  static ScenarioShot? _parseShotByNumbers(List<String> parts) {
    if (parts.length < 3) return null;
    final yaw = _numberAt(parts, 0, 0);
    final pitch = _numberAt(parts, 1, Tuning.defaultPitchDeg);
    final power = _numberAt(parts, 2, _defaultPower);
    if (yaw == null || pitch == null || power == null) return null;
    return ScenarioShot.aim(yaw, pitch, power);
  }
}

class Scenario {
  const Scenario({
    this.name = '',
    this.level,
    this.shots = const [],
    this.pullSeconds = 0.9,
    this.holdSeconds = 0.4,
    this.then = '',
    this.usePointer = false,
    this.pauseAt = 0,
    this.menuSeconds = 0,
    this.sweepDeg = 0,
    this.afterSeconds = 0,
    this.lingerSeconds = 0,
  });

  /// 'menu', 'level' or 'play'.
  final String name;

  /// Level index or id; null for the menu.
  final String? level;
  final List<ScenarioShot> shots;

  /// How long the scripted draw takes, and how long it is held.
  final double pullSeconds;
  final double holdSeconds;

  /// What to do when the shots are spent: '' (nothing), 'menu', 'restart'
  /// or 'next' (start the level after this one).
  final String then;

  /// Make "aim at villager N" shots with synthetic pointer events (a press
  /// on the villager and a pull) instead of calling the game directly, to
  /// exercise the real input path. Gesture shots always use the pointer;
  /// shots given as numbers never do, because the player's gesture has no
  /// way to ask for an elevation.
  final bool usePointer;

  /// When above zero: pause the game at this scenario time for
  /// [pauseSeconds], then resume (to check that pausing freezes the world).
  final double pauseAt;
  static const double pauseSeconds = 1.5;

  /// How long to sit on the menu before the level starts.
  final double menuSeconds;

  /// When above zero: while the pull is held the aim swings this many
  /// degrees side to side (and half as far up and down), then returns to
  /// the shot before it is let go.
  final double sweepDeg;

  /// Waits between the last shot and the [then] step, and between that and
  /// the end of the scenario.
  final double afterSeconds;
  final double lingerSeconds;

  bool get startsLevel => level != null;

  /// Reads a scenario from the text of the --scenario argument: a name,
  /// then (for most names) a level, shots and options, separated by colons.
  static Scenario parse(String text) {
    final tokens = text.split(':').where((token) => token.isNotEmpty).toList();
    if (tokens.isEmpty || tokens.first == 'menu') {
      return const Scenario(name: 'menu');
    }
    final rest = tokens.sublist(1);
    switch (tokens.first) {
      case 'demo':
        // Short for three set shots at the first level.
        return _parseShotsAndOptions(
          name: 'play',
          level: '0',
          tokens: ['0/14/0.6', '11/14/0.6', '-12/14/0.55', ...rest],
        );
      case 'stress':
        // Short for playing the stress level, with two set shots unless
        // the scenario brings its own.
        final hasOnlyOptions = rest.every((token) => token.contains('='));
        return _parseShotsAndOptions(
          name: 'play',
          level: 'stress',
          tokens: hasOnlyOptions ? ['0/12/0.9', '-8/16/0.8', ...rest] : rest,
        );
      case 'level':
      case 'play':
        return _parseShotsAndOptions(
          name: tokens.first,
          level: rest.isEmpty ? '0' : rest.first,
          tokens: rest.isEmpty ? rest : rest.sublist(1),
        );
      default:
        debugPrint('[scenario] unknown scenario "$text"; staying on the menu');
        return const Scenario(name: 'menu');
    }
  }

  /// Builds the scenario [name] on [level] from [tokens]: each is either an
  /// option (KEY=VALUE) or a shot. Only 'play' makes its shots.
  static Scenario _parseShotsAndOptions({
    required String name,
    required String level,
    required List<String> tokens,
  }) {
    final shots = <ScenarioShot>[];
    var pullSeconds = 0.9;
    var holdSeconds = 0.4;
    var then = '';
    var usePointer = false;
    var pauseAt = 0.0;
    var menuSeconds = 0.0;
    var sweepDeg = 0.0;
    var afterSeconds = 0.0;
    var lingerSeconds = 0.0;
    for (final token in tokens) {
      final equalsIndex = token.indexOf('=');
      final isOption = equalsIndex > 0;
      if (isOption) {
        final key = token.substring(0, equalsIndex);
        final value = token.substring(equalsIndex + 1);
        switch (key) {
          case 'pull':
            pullSeconds = double.tryParse(value) ?? pullSeconds;
          case 'hold':
            holdSeconds = double.tryParse(value) ?? holdSeconds;
          case 'then':
            then = value;
          case 'pause':
            pauseAt = double.tryParse(value) ?? 0;
          case 'input':
            usePointer = value == 'pointer';
          case 'menu':
            menuSeconds = double.tryParse(value) ?? 0;
          case 'sweep':
            sweepDeg = double.tryParse(value) ?? 0;
          case 'after':
            afterSeconds = double.tryParse(value) ?? 0;
          case 'linger':
            lingerSeconds = double.tryParse(value) ?? 0;
          default:
            debugPrint('[scenario] unknown option "$token"');
        }
        continue;
      }
      final shot = ScenarioShot.parse(token);
      if (shot == null) {
        debugPrint('[scenario] cannot read shot "$token"');
      } else if (name == 'play') {
        shots.add(shot);
      }
    }
    return Scenario(
      name: name,
      level: level,
      shots: shots,
      pullSeconds: pullSeconds,
      holdSeconds: holdSeconds,
      then: then,
      usePointer: usePointer,
      pauseAt: pauseAt,
      menuSeconds: menuSeconds,
      sweepDeg: sweepDeg,
      afterSeconds: afterSeconds,
      lingerSeconds: lingerSeconds,
    );
  }

  /// The level list the game should run with: [base], plus the off-menu
  /// test level this scenario names, if any.
  List<LevelSpec> levelsFor(List<LevelSpec> base) {
    final extra = switch (level) {
      'stress' => Levels.stress(),
      'tnt' || 'test_tnt' => Levels.testTnt(),
      'meadow' || 'test_meadow' => Levels.testMeadow(),
      'cliff' || 'test_cliff' => Levels.testCliff(),
      _ => null,
    };
    return extra == null ? base : [...base, extra];
  }

  /// Index of [level] in [levels]: a number, an id, or the appended extra.
  int levelIndex(List<LevelSpec> levels) {
    final wanted = level;
    if (wanted == null) return 0;
    final number = int.tryParse(wanted);
    if (number != null) return number.clamp(0, levels.length - 1);
    for (var i = 0; i < levels.length; i++) {
      final id = levels[i].id;
      if (id == wanted || id == 'test_$wanted') return i;
    }
    debugPrint('[scenario] no level "$wanted"; using the first');
    return 0;
  }
}

/// Where the runner is in its script. One shot goes from [waitAim] to
/// [resting]; then the next shot starts, or the scenario winds down
/// through [after] and [lingering] to [done].
enum _Step {
  /// The game is still loading, or the menu is being shown for a while.
  waitLoad,

  /// Waiting for the game to hand over the slingshot.
  waitAim,

  /// Aiming, but giving the camera a moment to arrive before acting.
  steady,

  /// Moving the aim point with held keys or the wheel.
  nudging,

  /// Drawing the sling.
  pulling,

  /// Holding the drawn sling before letting go.
  holding,

  /// The rock is in the air, or the level is still settling after it.
  flying,

  /// A short rest once a shot or a nudge is over.
  resting,

  /// The shots are spent: waiting to do the scenario's "then" step.
  after,

  /// The "then" step is done: waiting for the scenario to end.
  lingering,

  /// Nothing left to do.
  done,
}

/// Drives a [SlingshotGame] through a [Scenario], one frame at a time.
class ScenarioRunner {
  ScenarioRunner(this.game, this.scenario, {this.capture, this.onDone});

  final SlingshotGame game;
  final Scenario scenario;

  /// Saves the current frame under a name (CaptureHarness.captureNow).
  final void Function(String name)? capture;

  /// Called once when the scenario has nothing left to do.
  final VoidCallback? onDone;

  // Seconds into the [_Step.steady] step at which things happen.
  static const double _hoverAtSeconds = 0.3;
  static const double _aimCaptureAtSeconds = 0.5;
  static const double _steadySeconds = 0.7;

  /// How long the aim point is watched after the wheel was turned.
  static const double _wheelNudgeSeconds = 0.6;

  /// How long before the release a sweeping aim is back on the shot, so
  /// the game's smoothing settles.
  static const double _sweepSettleSeconds = 0.6;

  /// Seconds into the flight at which it is captured.
  static const double _flightCaptureAtSeconds = 0.3;

  // Seconds after the rock first hit at which the two captures are taken.
  static const double _impactCaptureDelaySeconds = 0.1;
  static const double _collapseCaptureDelaySeconds = 0.8;

  // How long to rest after a shot, and after the one that ended the level.
  static const double _restSeconds = 0.5;
  static const double _restAfterResultSeconds = 1.6;

  /// The pull used when no pull reaches the villager at the pitch asked
  /// for.
  static const double _fallbackPower = 0.7;

  /// The scripted mouse: its device id, also used as its pointer id.
  static const int _mouseId = 71;

  /// What the mouse reports for one notch of its wheel.
  static const int _scrollDeltaPerNotch = 100;

  _Step _step = _Step.waitLoad;
  double _scenarioSeconds = 0;
  double _stepSeconds = 0;
  int _shotIndex = 0;
  SlingAim _aim = const SlingAim(power: 0);

  // The pointer gesture in progress: whether this shot is one, where it
  // pressed, how far it pulls and slides.
  bool _isPointerShot = false;
  Offset _pressPosition = Offset.zero;
  double _targetPull = 0;
  double _targetSlidePixels = 0;
  bool _hasHovered = false;
  bool _isMouseAdded = false;

  /// The villager this gesture pressed on, or -1.
  int _pressedVillagerIndex = -1;
  bool _hasSeenHit = false;

  /// The step time at which the rock was first seen to have hit.
  double _hitAtStepSeconds = 0;
  final Set<String> _capturedLabels = {};
  bool _hasPaused = false;

  /// The shot's number as people count, for logs and capture names.
  int get _shotNumber => _shotIndex + 1;

  void attach() {
    if (!scenario.startsLevel) return;
    game.onFrame = _onFrame;
    game.loaded.then((_) {
      if (scenario.menuSeconds > 0) {
        Timer(
          Duration(milliseconds: (scenario.menuSeconds * 1000).round()),
          _startLevel,
        );
      } else {
        _startLevel();
      }
    }, onError: (Object _) {});
  }

  void _startLevel() {
    game.startLevel(scenario.levelIndex(game.levelSpecs));
    if (scenario.shots.isNotEmpty) {
      _goTo(_Step.waitAim);
    } else if (scenario.lingerSeconds > 0) {
      _finishShots();
    } else {
      // With no shots the level is simply left to a human.
      _goTo(_Step.done);
    }
  }

  void _log(String message) => debugPrint(
    '[scenario] t=${_scenarioSeconds.toStringAsFixed(2)} $message',
  );

  void _goTo(_Step step) {
    _step = step;
    _stepSeconds = 0;
  }

  /// Saves the frame as this shot's capture [name], the first time only.
  void _captureOnce(String name) {
    final label = 'shot${_shotNumber}_$name';
    if (_capturedLabels.add(label)) capture?.call(label);
  }

  bool _isStandingVillager(int index) {
    final villagers = game.sim.villagers;
    return index >= 0 &&
        index < villagers.length &&
        villagers[index].isStanding;
  }

  /// What a shot at villager [index] aims for: the villager while it
  /// stands, otherwise the level's focus.
  vm.Vector3 _targetForVillager(int index) => _isStandingVillager(index)
      ? game.sim.villagers[index].position
      : game.levelSpecs[game.levelIndex].focus;

  /// The heading, elevation and pull to make [shot] with by calling the
  /// game directly.
  SlingAim _resolveAim(ScenarioShot shot) {
    final index = shot.villagerIndex;
    if (index == null) {
      return SlingAim(
        yawDeg: shot.yawDeg,
        pitchDeg: shot.pitchDeg,
        power: shot.power,
      );
    }
    final solved = Sling.aimAt(
      _targetForVillager(index),
      pitchDeg: shot.pitchDeg,
      rest: game.slingRest,
    );
    if (solved == null) {
      _log(
        'no pull reaches villager $index at pitch ${shot.pitchDeg}; using 0.7',
      );
      return SlingAim(pitchDeg: shot.pitchDeg, power: _fallbackPower);
    }
    return solved;
  }

  void _onFrame(double dt) {
    _scenarioSeconds += dt;
    _stepSeconds += dt;
    _pauseOnceWhenDue();
    final phase = game.phase;
    switch (_step) {
      case _Step.waitLoad:
      case _Step.done:
        break;
      case _Step.waitAim:
        _waitForAiming(phase);
      case _Step.steady:
        _steadyThenBegin();
      case _Step.nudging:
        _measureNudge(dt);
      case _Step.pulling:
        _drawSling();
      case _Step.holding:
        _holdThenRelease();
      case _Step.flying:
        _watchFlight(phase);
      case _Step.resting:
        _restThenMoveOn(phase);
      case _Step.after:
        _waitThenDoThenStep();
      case _Step.lingering:
        _lingerThenEnd();
    }
  }

  void _pauseOnceWhenDue() {
    final isDue =
        scenario.pauseAt > 0 &&
        !_hasPaused &&
        _scenarioSeconds >= scenario.pauseAt;
    if (!isDue) return;
    _hasPaused = true;
    _log('pausing for ${Scenario.pauseSeconds} s');
    game.setPaused(true);
    Timer(Duration(milliseconds: (Scenario.pauseSeconds * 1000).round()), () {
      game.setPaused(false);
      _log('resumed');
    });
  }

  void _waitForAiming(GamePhase phase) {
    if (phase == GamePhase.won || phase == GamePhase.lost) {
      _finishShots();
    } else if (phase == GamePhase.aiming) {
      _goTo(_Step.steady);
    }
  }

  /// Lets the camera arrive before drawing, then begins the shot. A gesture
  /// first hovers over the spot it is about to press, as a mouse would.
  void _steadyThenBegin() {
    final shot = scenario.shots[_shotIndex];
    _isPointerShot =
        shot.isGesture || (scenario.usePointer && shot.villagerIndex != null);
    if (_isPointerShot && !_hasHovered && _stepSeconds >= _hoverAtSeconds) {
      _hasHovered = true;
      _planGesture(shot);
      _sendPointer(_pressPosition, hover: true);
    }
    if (_stepSeconds >= _aimCaptureAtSeconds) _captureOnce('0_aim');
    if (_stepSeconds < _steadySeconds) return;
    _hasHovered = false;
    if (shot.isNudge) {
      _beginNudge(shot);
      _goTo(_Step.nudging);
    } else if (_isPointerShot) {
      _beginPullWithPointer(shot);
    } else {
      _beginPullDirectly(shot);
    }
  }

  void _beginPullWithPointer(ScenarioShot shot) {
    _planGesture(shot);
    _sendPointer(_pressPosition, down: true);
    final aimPoint = game.aimPoint;
    _log(
      'shot $_shotNumber: pressed at '
      '${_pressPosition.dx.toStringAsFixed(0)}, '
      '${_pressPosition.dy.toStringAsFixed(0)}, '
      'aim point ${aimPoint.x.toStringAsFixed(2)}, '
      '${aimPoint.y.toStringAsFixed(2)}, '
      '${aimPoint.z.toStringAsFixed(2)}, pulling to '
      '${_targetPull.toStringAsFixed(2)}',
    );
    _goTo(_Step.pulling);
  }

  void _beginPullDirectly(ScenarioShot shot) {
    _aim = _resolveAim(shot);
    if (game.beginPull()) {
      _log('shot $_shotNumber: pulling to $_aim');
      _goTo(_Step.pulling);
    }
  }

  /// Watches how evenly the aim point moves, frame by frame, until the
  /// nudge is over.
  void _measureNudge(double dt) {
    final shot = scenario.shots[_shotIndex];
    final aimPoint = game.aimPoint;
    final movedMeters = math.sqrt(
      math.pow(aimPoint.x - _nudgePrevious.x, 2) +
          math.pow(aimPoint.y - _nudgePrevious.y, 2),
    );
    _nudgePrevious.setFrom(aimPoint);
    if (dt > 0 && _stepSeconds > dt) {
      _nudgeFrameCount++;
      if (movedMeters > 1e-6) _nudgeMovedFrameCount++;
      final speed = movedMeters / dt;
      if (speed > _nudgeFastestSpeed) _nudgeFastestSpeed = speed;
      if (speed < _nudgeSlowestSpeed) _nudgeSlowestSpeed = speed;
    }
    final nudgeSeconds = shot.keys.isEmpty ? _wheelNudgeSeconds : shot.seconds;
    if (_stepSeconds >= nudgeSeconds) {
      _sendKeys(shot.keys, down: false);
      _log(
        'step $_shotNumber: aim point moved from '
        '${_nudgeStart.x.toStringAsFixed(2)}, '
        '${_nudgeStart.y.toStringAsFixed(2)} to '
        '${aimPoint.x.toStringAsFixed(2)}, '
        '${aimPoint.y.toStringAsFixed(2)}; it moved '
        'in $_nudgeMovedFrameCount of $_nudgeFrameCount frames, at '
        '${_nudgeSlowestSpeed.toStringAsFixed(2)} to '
        '${_nudgeFastestSpeed.toStringAsFixed(2)} m/s',
      );
      _goTo(_Step.resting);
    }
  }

  /// Draws the sling a little further each frame, starting and ending
  /// gently.
  void _drawSling() {
    final progress = (_stepSeconds / scenario.pullSeconds).clamp(0.0, 1.0);
    final eased = progress * progress * (3 - 2 * progress);
    if (_isPointerShot) {
      _sendPointer(_pointerPositionAt(eased));
    } else {
      game.setAim(
        yawDeg: _aim.yawDeg * eased,
        pitchDeg: _aim.pitchDeg,
        power: _aim.power * eased,
      );
    }
    if (progress >= 1) _goTo(_Step.holding);
  }

  void _holdThenRelease() {
    if (scenario.sweepDeg > 0 && !scenario.usePointer) _sweepAim();
    if (_stepSeconds >= scenario.holdSeconds * 0.6) _captureOnce('1_pull');
    if (_stepSeconds >= scenario.holdSeconds) _release();
  }

  /// Swings the held aim around the shot (see [Scenario.sweepDeg]).
  void _sweepAim() {
    final isSwinging =
        _stepSeconds < scenario.holdSeconds - _sweepSettleSeconds;
    final sweepAngle = isSwinging ? _stepSeconds * 2 * math.pi : 0.0;
    game.setAim(
      yawDeg: _aim.yawDeg + scenario.sweepDeg * math.sin(sweepAngle * 0.7),
      pitchDeg:
          _aim.pitchDeg + scenario.sweepDeg * 0.5 * math.sin(sweepAngle * 0.45),
      power: _aim.power * (isSwinging ? 0.85 + 0.15 * math.cos(sweepAngle) : 1),
    );
  }

  void _release() {
    final shown = game.aim;
    final reach = game.aimReach.name;
    final bool fired;
    if (_isPointerShot) {
      _sendPointer(_pointerPositionAt(1), up: true);
      fired = game.phase == GamePhase.flying;
      final aimPoint = game.aimPoint;
      _log(
        'shot $_shotNumber: released $shown ($reach) at aim point '
        '${aimPoint.x.toStringAsFixed(2)}, '
        '${aimPoint.y.toStringAsFixed(2)}, '
        '${aimPoint.z.toStringAsFixed(2)}, fired $fired',
      );
    } else {
      fired = game.releasePull();
      _log('shot $_shotNumber: released $shown, fired $fired');
    }
    _hasSeenHit = false;
    _goTo(fired ? _Step.flying : _Step.resting);
  }

  /// Follows the rock: captures the flight, the impact and the collapse,
  /// and moves on when the game has finished with the shot.
  void _watchFlight(GamePhase phase) {
    final rock = game.sim.rock;
    if (!_hasSeenHit) {
      if (_stepSeconds >= _flightCaptureAtSeconds) _captureOnce('2_flight');
      if (rock != null && _isPointerShot) _trackMiss(rock.position);
      if (rock == null || rock.hasHit || phase != GamePhase.flying) {
        _hasSeenHit = true;
        _hitAtStepSeconds = _stepSeconds;
        _log(
          _isPointerShot
              ? 'shot $_shotNumber: impact; the rock passed '
                    '${_closestMissMeters.toStringAsFixed(2)} m from the aim '
                    'point'
              : 'shot $_shotNumber: impact',
        );
      }
    } else {
      final secondsSinceHit = _stepSeconds - _hitAtStepSeconds;
      if (secondsSinceHit >= _impactCaptureDelaySeconds) {
        _captureOnce('3_impact');
      }
      if (secondsSinceHit >= _collapseCaptureDelaySeconds) {
        _captureOnce('4_collapse');
      }
    }
    if (phase != GamePhase.flying && phase != GamePhase.settling) {
      _goTo(_Step.resting);
    }
  }

  /// Rests a moment, reports how the shot went, then goes on to the next
  /// shot or winds the scenario down.
  void _restThenMoveOn(GamePhase phase) {
    final isLevelOver = phase == GamePhase.won || phase == GamePhase.lost;
    final restSeconds = isLevelOver ? _restAfterResultSeconds : _restSeconds;
    if (_stepSeconds < restSeconds) return;
    _captureOnce(isLevelOver ? '5_result' : '5_rest');
    _log(
      'shot $_shotNumber done: ${phase.name}, score ${game.hud.value.score}, '
      '${game.hud.value.villagersRemaining} villagers left'
      '${_describePressedVillager()}',
    );
    _shotIndex++;
    if (isLevelOver || _shotIndex >= scenario.shots.length) {
      _finishShots();
    } else {
      _goTo(_Step.waitAim);
    }
  }

  /// For a gesture that pressed on a villager: whether that villager went
  /// down, as the tail of a log line. Otherwise empty.
  String _describePressedVillager() {
    final villagers = game.sim.villagers;
    final pressed = _pressedVillagerIndex;
    if (!_isPointerShot || pressed < 0 || pressed >= villagers.length) {
      return '';
    }
    return villagers[pressed].isStanding
        ? ', the villager that was pressed ($pressed) still stands'
        : ', the villager that was pressed ($pressed) is down';
  }

  void _waitThenDoThenStep() {
    if (_stepSeconds < scenario.afterSeconds) return;
    switch (scenario.then) {
      case 'menu':
        game.showMenu();
      case 'restart':
        game.restartLevel();
      case 'next':
        game.startLevel(game.levelIndex + 1);
    }
    _goTo(_Step.lingering);
  }

  void _lingerThenEnd() {
    if (_stepSeconds < scenario.lingerSeconds) return;
    _goTo(_Step.done);
    _log('scenario over');
    onDone?.call();
  }

  // What a nudge step measures: where the aim point started, where it was
  // on the frame before, and how evenly it moved in between.
  final vm.Vector3 _nudgeStart = vm.Vector3.zero();
  final vm.Vector3 _nudgePrevious = vm.Vector3.zero();
  int _nudgeFrameCount = 0;
  int _nudgeMovedFrameCount = 0;
  double _nudgeFastestSpeed = 0;
  double _nudgeSlowestSpeed = double.infinity;

  void _beginNudge(ScenarioShot shot) {
    _nudgeStart.setFrom(game.aimPoint);
    _nudgePrevious.setFrom(game.aimPoint);
    _nudgeFrameCount = 0;
    _nudgeMovedFrameCount = 0;
    _nudgeFastestSpeed = 0;
    _nudgeSlowestSpeed = double.infinity;
    if (shot.wheel != 0) {
      _log('step $_shotNumber: wheel ${shot.wheel} notches');
      _sendPointer(_midViewPosition(), hover: true);
      WidgetsBinding.instance.handlePointerEvent(
        PointerScrollEvent(
          device: _mouseId,
          kind: PointerDeviceKind.mouse,
          position: _midViewPosition(),
          scrollDelta: Offset(0, -_scrollDeltaPerNotch * shot.wheel),
        ),
      );
    } else {
      _log('step $_shotNumber: holding ${shot.keys} for ${shot.seconds} s');
      _sendKeys(shot.keys, down: true);
    }
  }

  /// A spot over the level: the middle of the view, a little above center.
  Offset _midViewPosition() {
    final size = game.viewSize;
    return Offset(size.width / 2, size.height * 0.4);
  }

  static const Map<String, (PhysicalKeyboardKey, LogicalKeyboardKey)>
  _aimKeysByLetter = {
    'w': (PhysicalKeyboardKey.keyW, LogicalKeyboardKey.keyW),
    'a': (PhysicalKeyboardKey.keyA, LogicalKeyboardKey.keyA),
    's': (PhysicalKeyboardKey.keyS, LogicalKeyboardKey.keyS),
    'd': (PhysicalKeyboardKey.keyD, LogicalKeyboardKey.keyD),
  };

  /// Presses or lets go of keys as the keyboard would: one down event and,
  /// later, one up event, with no repeats in between.
  void _sendKeys(String letters, {required bool down}) {
    for (final letter in letters.split('')) {
      final key = _aimKeysByLetter[letter];
      if (key == null) continue;
      final (physicalKey, logicalKey) = key;
      HardwareKeyboard.instance.handleKeyEvent(
        down
            ? KeyDownEvent(
                physicalKey: physicalKey,
                logicalKey: logicalKey,
                timeStamp: Duration.zero,
              )
            : KeyUpEvent(
                physicalKey: physicalKey,
                logicalKey: logicalKey,
                timeStamp: Duration.zero,
              ),
      );
    }
  }

  /// Works out where the gesture for [shot] presses and how far it pulls.
  void _planGesture(ScenarioShot shot) {
    final size = game.viewSize;
    _pressedVillagerIndex = -1;
    _targetPull = shot.power;
    _targetSlidePixels = shot.slide * size.width;
    final index = shot.villagerIndex;
    if (shot.onSling) {
      _pressPosition = game.slingScreenPosition ?? _midViewPosition();
    } else if (shot.pressAt case final at?) {
      _pressPosition = Offset(at.dx * size.width, at.dy * size.height);
    } else if (index != null) {
      _planPressOnVillager(shot, index);
    } else {
      _pressPosition = _midViewPosition();
    }
    _closestMissMeters = double.infinity;
  }

  void _planPressOnVillager(ScenarioShot shot, int index) {
    final isStanding = _isStandingVillager(index);
    final target = _targetForVillager(index);
    final onScreen = game.projectToScreen(target);
    if (onScreen == null) {
      _log('villager $index is out of view; pressing mid-view');
    }
    _pressPosition = onScreen ?? _midViewPosition();
    if (isStanding && onScreen != null) _pressedVillagerIndex = index;
    if (!shot.isGesture) {
      // "@N/PITCH" through the pointer: the pull that arrives at that
      // elevation; the game then finds the elevation for that pull.
      final solved = Sling.aimAt(
        target,
        pitchDeg: shot.pitchDeg,
        rest: game.slingRest,
      );
      if (solved == null) {
        _log('no pull reaches villager $index at pitch ${shot.pitchDeg}');
      }
      _targetPull = solved?.power ?? _fallbackPower;
    }
  }

  /// Where the pointer is when [share] of the gesture has been made.
  Offset _pointerPositionAt(double share) => Offset(
    _pressPosition.dx + _targetSlidePixels * share,
    PullRule.pointerYFor(
      _pressPosition.dy,
      _targetPull * share,
      game.viewSize.height,
    ),
  );

  /// The closest the flying rock has come to the aim point, in meters.
  double _closestMissMeters = double.infinity;

  void _trackMiss(vm.Vector3 rock) {
    final distance = rock.distanceTo(game.aimPoint);
    if (distance < _closestMissMeters) _closestMissMeters = distance;
  }

  /// Sends one event of the scripted mouse at [position]: a hover, a press
  /// ([down]), a release ([up]) or, with none of those, a drag.
  void _sendPointer(
    Offset position, {
    bool down = false,
    bool up = false,
    bool hover = false,
  }) {
    const kind = PointerDeviceKind.mouse;
    final binding = WidgetsBinding.instance;
    if (!_isMouseAdded) {
      _isMouseAdded = true;
      binding.handlePointerEvent(
        PointerAddedEvent(device: _mouseId, kind: kind, position: position),
      );
    }
    final PointerEvent event;
    if (hover) {
      event = PointerHoverEvent(
        device: _mouseId,
        kind: kind,
        position: position,
      );
    } else if (down) {
      event = PointerDownEvent(
        pointer: _mouseId,
        device: _mouseId,
        kind: kind,
        position: position,
      );
    } else if (up) {
      event = PointerUpEvent(
        pointer: _mouseId,
        device: _mouseId,
        kind: kind,
        position: position,
      );
    } else {
      event = PointerMoveEvent(
        pointer: _mouseId,
        device: _mouseId,
        kind: kind,
        position: position,
        buttons: kPrimaryMouseButton,
      );
    }
    binding.handlePointerEvent(event);
  }

  // The shots are over: the then= step and the end of the scenario follow
  // from the frame loop, after the waits the scenario asks for.
  void _finishShots() {
    if (_step == _Step.done ||
        _step == _Step.after ||
        _step == _Step.lingering) {
      return;
    }
    _goTo(_Step.after);
    _log('finished in phase ${game.phase.name}');
  }
}
