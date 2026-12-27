/// Scripted play for captures and smoke runs: start a level, wait for the
/// aiming phase, draw the sling the way a player would, let go, repeat.
/// The syntax is documented at the top of lib/main.dart.
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart' show WidgetsBinding;
import 'package:vector_math/vector_math.dart' as vm;

import 'contract/hud.dart';
import 'contract/level_spec.dart';
import 'levels.dart';
import 'sling.dart';
import 'slingshot_game.dart';
import 'tuning.dart';

/// One scripted shot: either explicit numbers or "aim at villager N".
class ScenarioShot {
  const ScenarioShot.aim(this.yawDeg, this.pitchDeg, this.power)
    : villager = null;
  const ScenarioShot.at(int this.villager, this.pitchDeg)
    : yawDeg = 0,
      power = 0;

  final double yawDeg;
  final double pitchDeg;
  final double power;
  final int? villager;

  static ScenarioShot? parse(String text) {
    final parts = text.split('/');
    double? number(int i, double fallback) =>
        i >= parts.length || parts[i] == 'x' || parts[i].isEmpty
        ? fallback
        : double.tryParse(parts[i]);
    if (text.startsWith('@')) {
      final index = int.tryParse(parts[0].substring(1));
      final pitch = number(1, Tuning.defaultPitchDeg);
      if (index == null || pitch == null) return null;
      return ScenarioShot.at(index, pitch);
    }
    if (parts.length < 3) return null;
    final yaw = number(0, 0);
    final pitch = number(1, Tuning.defaultPitchDeg);
    final power = number(2, 0.6);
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

  /// What to do when the shots are spent: '' (nothing), 'menu', 'restart'.
  final String then;

  /// Draw the sling with synthetic pointer events (a press in the middle of
  /// the window and a drag) instead of calling the game directly, to
  /// exercise the real input path.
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

  static Scenario parse(String text) {
    final tokens = text.split(':').where((t) => t.isNotEmpty).toList();
    if (tokens.isEmpty || tokens.first == 'menu') {
      return const Scenario(name: 'menu');
    }
    var name = tokens.first;
    String? level;
    var rest = tokens.sublist(1);
    switch (name) {
      case 'demo':
        name = 'play';
        level = '0';
        rest = ['0/14/0.6', '11/14/0.6', '-12/14/0.55', ...rest];
      case 'stress':
        name = 'play';
        level = 'stress';
        if (rest.every((t) => t.contains('='))) {
          rest = ['0/12/0.9', '-8/16/0.8', ...rest];
        }
      case 'level':
      case 'play':
        level = rest.isEmpty ? '0' : rest.first;
        rest = rest.isEmpty ? rest : rest.sublist(1);
      default:
        debugPrint('[scenario] unknown scenario "$text"; staying on the menu');
        return const Scenario(name: 'menu');
    }
    final shots = <ScenarioShot>[];
    var pull = 0.9;
    var hold = 0.4;
    var then = '';
    var usePointer = false;
    var pauseAt = 0.0;
    var menuSeconds = 0.0;
    var sweepDeg = 0.0;
    var afterSeconds = 0.0;
    var lingerSeconds = 0.0;
    for (final token in rest) {
      final eq = token.indexOf('=');
      if (eq > 0) {
        final key = token.substring(0, eq);
        final value = token.substring(eq + 1);
        switch (key) {
          case 'pull':
            pull = double.tryParse(value) ?? pull;
          case 'hold':
            hold = double.tryParse(value) ?? hold;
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
      pullSeconds: pull,
      holdSeconds: hold,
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

enum _Step {
  waitLoad,
  waitAim,
  steady,
  pulling,
  holding,
  flying,
  resting,
  after,
  lingering,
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

  _Step _step = _Step.waitLoad;
  double _clock = 0;
  double _stepTime = 0;
  int _shot = 0;
  SlingAim _aim = const SlingAim(power: 0);
  bool _sawHit = false;
  double _hitAt = 0;
  final Set<String> _captured = {};
  bool _pausedOnce = false;

  void attach() {
    if (!scenario.startsLevel) return;
    game.onFrame = _onFrame;
    game.loaded.then((_) {
      if (scenario.menuSeconds > 0) {
        Timer(
          Duration(milliseconds: (scenario.menuSeconds * 1000).round()),
          _start,
        );
      } else {
        _start();
      }
    }, onError: (Object _) {});
  }

  void _start() {
    game.startLevel(scenario.levelIndex(game.levelSpecs));
    if (scenario.shots.isNotEmpty) {
      _go(_Step.waitAim);
    } else if (scenario.lingerSeconds > 0) {
      _finish();
    } else {
      // With no shots the level is simply left to a human.
      _go(_Step.done);
    }
  }

  void _log(String message) =>
      debugPrint('[scenario] t=${_clock.toStringAsFixed(2)} $message');

  void _go(_Step step) {
    _step = step;
    _stepTime = 0;
  }

  void _snap(String name) {
    final label = 'shot${_shot + 1}_$name';
    if (_captured.add(label)) capture?.call(label);
  }

  SlingAim _resolve(ScenarioShot shot) {
    final index = shot.villager;
    if (index == null) {
      return SlingAim(
        yawDeg: shot.yawDeg,
        pitchDeg: shot.pitchDeg,
        power: shot.power,
      );
    }
    final villagers = game.sim.villagers;
    final vm.Vector3 target =
        index >= 0 && index < villagers.length && villagers[index].isStanding
        ? villagers[index].position
        : game.levelSpecs[game.levelIndex].focus;
    final solved = Sling.aimAt(
      target,
      pitchDeg: shot.pitchDeg,
      rest: game.slingRest,
    );
    if (solved == null) {
      _log(
        'no pull reaches villager $index at pitch ${shot.pitchDeg}; using 0.7',
      );
      return SlingAim(pitchDeg: shot.pitchDeg, power: 0.7);
    }
    return solved;
  }

  void _onFrame(double dt) {
    _clock += dt;
    _stepTime += dt;
    if (scenario.pauseAt > 0 && !_pausedOnce && _clock >= scenario.pauseAt) {
      _pausedOnce = true;
      _log('pausing for ${Scenario.pauseSeconds} s');
      game.setPaused(true);
      Timer(Duration(milliseconds: (Scenario.pauseSeconds * 1000).round()), () {
        game.setPaused(false);
        _log('resumed');
      });
    }
    final phase = game.phase;
    switch (_step) {
      case _Step.waitLoad:
      case _Step.done:
        break;
      case _Step.waitAim:
        if (phase == GamePhase.won || phase == GamePhase.lost) {
          _finish();
        } else if (phase == GamePhase.aiming) {
          _go(_Step.steady);
        }
      case _Step.steady:
        // Let the camera arrive before drawing.
        if (_stepTime < 0.7) break;
        _aim = _resolve(scenario.shots[_shot]);
        if (scenario.usePointer) {
          // The elevation has no pointer gesture; set it as the wheel would.
          game.setAim(pitchDeg: _aim.pitchDeg);
          _pointer(const Offset(0, 0), down: true);
          _log('shot ${_shot + 1}: dragging to $_aim');
          _go(_Step.pulling);
        } else if (game.beginPull()) {
          _log('shot ${_shot + 1}: pulling to $_aim');
          _go(_Step.pulling);
        }
      case _Step.pulling:
        final u = (_stepTime / scenario.pullSeconds).clamp(0.0, 1.0);
        final eased = u * u * (3 - 2 * u);
        if (scenario.usePointer) {
          _pointer(_dragFor(_aim) * eased);
        } else {
          game.setAim(
            yawDeg: _aim.yawDeg * eased,
            pitchDeg: _aim.pitchDeg,
            power: _aim.power * eased,
          );
        }
        if (u >= 1) _go(_Step.holding);
      case _Step.after:
        if (_stepTime < scenario.afterSeconds) break;
        switch (scenario.then) {
          case 'menu':
            game.showMenu();
          case 'restart':
            game.restartLevel();
          case 'next':
            game.startLevel(game.levelIndex + 1);
        }
        _go(_Step.lingering);
      case _Step.lingering:
        if (_stepTime < scenario.lingerSeconds) break;
        _go(_Step.done);
        _log('scenario over');
        onDone?.call();
      case _Step.holding:
        if (scenario.sweepDeg > 0 && !scenario.usePointer) {
          // Back on the shot for the last 0.6 s, so the smoothing settles.
          final swinging = _stepTime < scenario.holdSeconds - 0.6;
          final a = swinging ? _stepTime * 2 * math.pi : 0.0;
          game.setAim(
            yawDeg: _aim.yawDeg + scenario.sweepDeg * math.sin(a * 0.7),
            pitchDeg:
                _aim.pitchDeg + scenario.sweepDeg * 0.5 * math.sin(a * 0.45),
            power: _aim.power * (swinging ? 0.85 + 0.15 * math.cos(a) : 1),
          );
        }
        if (_stepTime >= scenario.holdSeconds * 0.6) _snap('1_pull');
        if (_stepTime >= scenario.holdSeconds) {
          final shown = game.aim;
          final bool fired;
          if (scenario.usePointer) {
            _pointer(_dragFor(_aim), up: true);
            fired = game.phase == GamePhase.flying;
          } else {
            fired = game.releasePull();
          }
          _log('shot ${_shot + 1}: released $shown, fired $fired');
          _sawHit = false;
          _go(fired ? _Step.flying : _Step.resting);
        }
      case _Step.flying:
        final rock = game.sim.rock;
        if (!_sawHit) {
          if (_stepTime >= 0.3) _snap('2_flight');
          if (rock == null || rock.hasHit || phase != GamePhase.flying) {
            _sawHit = true;
            _hitAt = _stepTime;
            _log('shot ${_shot + 1}: impact');
          }
        } else {
          if (_stepTime - _hitAt >= 0.1) _snap('3_impact');
          if (_stepTime - _hitAt >= 0.8) _snap('4_collapse');
        }
        if (phase != GamePhase.flying && phase != GamePhase.settling) {
          _go(_Step.resting);
        }
      case _Step.resting:
        final over = phase == GamePhase.won || phase == GamePhase.lost;
        if (_stepTime < (over ? 1.6 : 0.5)) break;
        _snap(over ? '5_result' : '5_rest');
        _log(
          'shot ${_shot + 1} done: ${phase.name}, score ${game.hud.value.score}, '
          '${game.hud.value.villagersRemaining} villagers left',
        );
        _shot++;
        if (over || _shot >= scenario.shots.length) {
          _finish();
        } else {
          _go(_Step.waitAim);
        }
    }
  }

  /// The drag (in logical pixels from the press) that asks for [aim].
  Offset _dragFor(SlingAim aim) {
    final size = game.viewSize;
    return Offset(
      -aim.yawDeg / Tuning.maxYawDeg * size.width * Tuning.yawScreenFraction,
      aim.power * size.height * Tuning.pullScreenFraction,
    );
  }

  void _pointer(Offset drag, {bool down = false, bool up = false}) {
    final size = game.viewSize;
    final position = Offset(size.width / 2, size.height * 0.4) + drag;
    final PointerEvent event = down
        ? PointerDownEvent(pointer: 71, position: position)
        : up
        ? PointerUpEvent(pointer: 71, position: position)
        : PointerMoveEvent(pointer: 71, position: position, delta: Offset.zero);
    WidgetsBinding.instance.handlePointerEvent(event);
  }

  // The shots are over: the then= step and the end of the scenario follow
  // from the frame loop, after the waits the scenario asks for.
  void _finish() {
    if (_step == _Step.done ||
        _step == _Step.after ||
        _step == _Step.lingering) {
      return;
    }
    _go(_Step.after);
    _log('finished in phase ${game.phase.name}');
  }
}
