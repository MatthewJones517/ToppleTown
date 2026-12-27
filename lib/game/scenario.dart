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
/// gesture (press somewhere, pull to a power, let go).
class ScenarioShot {
  const ScenarioShot.aim(this.yawDeg, this.pitchDeg, this.power)
    : villager = null,
      gesture = false,
      onSling = false,
      pressAt = null,
      slide = 0,
      keys = '',
      seconds = 0,
      wheel = 0;
  const ScenarioShot.at(int this.villager, this.pitchDeg)
    : yawDeg = 0,
      power = 0,
      gesture = false,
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
    : villager = null,
      gesture = false,
      onSling = false,
      pressAt = null,
      slide = 0,
      power = 0,
      yawDeg = 0,
      pitchDeg = Tuning.defaultPitchDeg;

  /// A press on villager [villager], on the slingshot ([onSling]) or at
  /// [pressAt] (shares of the view's width and height from its top left),
  /// a pull to [power] with a sideways drag of [slide] view widths, and a
  /// release.
  const ScenarioShot.press({
    this.villager,
    this.onSling = false,
    this.pressAt,
    required this.power,
    this.slide = 0,
  }) : gesture = true,
       yawDeg = 0,
       pitchDeg = Tuning.defaultPitchDeg,
       keys = '',
       seconds = 0,
       wheel = 0;

  final double yawDeg;
  final double pitchDeg;
  final double power;
  final int? villager;

  /// True for a pointer gesture, which is always made with pointer events.
  final bool gesture;
  final bool onSling;
  final Offset? pressAt;
  final double slide;

  // A nudge of the aim point with the keyboard or the wheel.
  final String keys;
  final double seconds;
  final double wheel;

  bool get isNudge => keys.isNotEmpty || wheel != 0;

  static ScenarioShot? parse(String text) {
    final parts = text.split('/');
    double? number(int i, double fallback) =>
        i >= parts.length || parts[i] == 'x' || parts[i].isEmpty
        ? fallback
        : double.tryParse(parts[i]);
    if (text.startsWith('k')) {
      // kKEYS/SECONDS: hold some of w, a, s, d.
      final keys = parts[0].substring(1);
      final seconds = number(1, 0.5);
      if (keys.isEmpty || seconds == null) return null;
      if (keys.split('').any((key) => !'wasd'.contains(key))) return null;
      return ScenarioShot.nudge(keys: keys, seconds: seconds);
    }
    if (text.startsWith('w')) {
      // wNOTCHES: turn the wheel.
      final notches = double.tryParse(parts[0].substring(1));
      if (notches == null || notches == 0) return null;
      return ScenarioShot.nudge(wheel: notches);
    }
    if (text.startsWith('p')) {
      // p@N/POWER[/SLIDE], p@sling/POWER[/SLIDE] or pXxY/POWER[/SLIDE].
      final where = parts[0].substring(1);
      final power = number(1, 0.6);
      final slide = number(2, 0);
      if (power == null || slide == null) return null;
      if (where == '@sling') {
        return ScenarioShot.press(onSling: true, power: power, slide: slide);
      }
      if (where.startsWith('@')) {
        final index = int.tryParse(where.substring(1));
        if (index == null) return null;
        return ScenarioShot.press(villager: index, power: power, slide: slide);
      }
      final xy = where.split('x');
      if (xy.length != 2) return null;
      final x = double.tryParse(xy[0]);
      final y = double.tryParse(xy[1]);
      if (x == null || y == null) return null;
      return ScenarioShot.press(
        pressAt: Offset(x, y),
        power: power,
        slide: slide,
      );
    }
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
  nudging,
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

  // The pointer gesture in progress: whether this shot is one, where it
  // pressed, how far it pulls and slides.
  bool _byPointer = false;
  Offset _press = Offset.zero;
  double _pullTo = 0;
  double _slideTo = 0;
  bool _hovered = false;
  bool _mouseAdded = false;

  /// The villager this gesture pressed on, or -1.
  int _pressed = -1;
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
        // Let the camera arrive before drawing. A gesture first hovers
        // over the spot it is about to press, as a mouse would.
        final shot = scenario.shots[_shot];
        _byPointer =
            shot.gesture || (scenario.usePointer && shot.villager != null);
        if (_byPointer && !_hovered && _stepTime >= 0.3) {
          _hovered = true;
          _plan(shot);
          _pointer(_press, hover: true);
        }
        if (_stepTime >= 0.5) _snap('0_aim');
        if (_stepTime < 0.7) break;
        _hovered = false;
        if (shot.isNudge) {
          _beginNudge(shot);
          _go(_Step.nudging);
        } else if (_byPointer) {
          _plan(shot);
          _pointer(_press, down: true);
          final p = game.aimPoint;
          _log(
            'shot ${_shot + 1}: pressed at '
            '${_press.dx.toStringAsFixed(0)}, ${_press.dy.toStringAsFixed(0)}, '
            'aim point ${p.x.toStringAsFixed(2)}, ${p.y.toStringAsFixed(2)}, '
            '${p.z.toStringAsFixed(2)}, pulling to '
            '${_pullTo.toStringAsFixed(2)}',
          );
          _go(_Step.pulling);
        } else {
          _aim = _resolve(shot);
          if (game.beginPull()) {
            _log('shot ${_shot + 1}: pulling to $_aim');
            _go(_Step.pulling);
          }
        }
      case _Step.nudging:
        // How evenly the aim point moves, frame by frame.
        final shot = scenario.shots[_shot];
        final p = game.aimPoint;
        final step = math.sqrt(
          math.pow(p.x - _nudgeLast.x, 2) + math.pow(p.y - _nudgeLast.y, 2),
        );
        _nudgeLast.setFrom(p);
        if (dt > 0 && _stepTime > dt) {
          _nudgeFrames++;
          if (step > 1e-6) _nudgeMoved++;
          final speed = step / dt;
          if (speed > _nudgeFastest) _nudgeFastest = speed;
          if (speed < _nudgeSlowest) _nudgeSlowest = speed;
        }
        if (_stepTime >= (shot.keys.isEmpty ? 0.6 : shot.seconds)) {
          _keys(shot.keys, down: false);
          _log(
            'step ${_shot + 1}: aim point moved from '
            '${_nudgeFrom.x.toStringAsFixed(2)}, '
            '${_nudgeFrom.y.toStringAsFixed(2)} to '
            '${p.x.toStringAsFixed(2)}, ${p.y.toStringAsFixed(2)}; it moved '
            'in $_nudgeMoved of $_nudgeFrames frames, at '
            '${_nudgeSlowest.toStringAsFixed(2)} to '
            '${_nudgeFastest.toStringAsFixed(2)} m/s',
          );
          _go(_Step.resting);
        }
      case _Step.pulling:
        final u = (_stepTime / scenario.pullSeconds).clamp(0.0, 1.0);
        final eased = u * u * (3 - 2 * u);
        if (_byPointer) {
          _pointer(_dragged(eased));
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
          final reach = game.aimReach.name;
          final bool fired;
          if (_byPointer) {
            _pointer(_dragged(1), up: true);
            fired = game.phase == GamePhase.flying;
            final p = game.aimPoint;
            _log(
              'shot ${_shot + 1}: released $shown ($reach) at aim point '
              '${p.x.toStringAsFixed(2)}, ${p.y.toStringAsFixed(2)}, '
              '${p.z.toStringAsFixed(2)}, fired $fired',
            );
          } else {
            fired = game.releasePull();
            _log('shot ${_shot + 1}: released $shown, fired $fired');
          }
          _sawHit = false;
          _go(fired ? _Step.flying : _Step.resting);
        }
      case _Step.flying:
        final rock = game.sim.rock;
        if (!_sawHit) {
          if (_stepTime >= 0.3) _snap('2_flight');
          if (rock != null && _byPointer) _trackMiss(rock.position);
          if (rock == null || rock.hasHit || phase != GamePhase.flying) {
            _sawHit = true;
            _hitAt = _stepTime;
            _log(
              _byPointer
                  ? 'shot ${_shot + 1}: impact; the rock passed '
                        '${_miss.toStringAsFixed(2)} m from the aim point'
                  : 'shot ${_shot + 1}: impact',
            );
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
        final villagers = game.sim.villagers;
        final outcome =
            !_byPointer || _pressed < 0 || _pressed >= villagers.length
            ? ''
            : villagers[_pressed].isStanding
            ? ', the villager that was pressed ($_pressed) still stands'
            : ', the villager that was pressed ($_pressed) is down';
        _log(
          'shot ${_shot + 1} done: ${phase.name}, score ${game.hud.value.score}, '
          '${game.hud.value.villagersRemaining} villagers left$outcome',
        );
        _shot++;
        if (over || _shot >= scenario.shots.length) {
          _finish();
        } else {
          _go(_Step.waitAim);
        }
    }
  }

  final vm.Vector3 _nudgeFrom = vm.Vector3.zero();
  final vm.Vector3 _nudgeLast = vm.Vector3.zero();
  int _nudgeFrames = 0;
  int _nudgeMoved = 0;
  double _nudgeFastest = 0;
  double _nudgeSlowest = double.infinity;

  void _beginNudge(ScenarioShot shot) {
    _nudgeFrom.setFrom(game.aimPoint);
    _nudgeLast.setFrom(game.aimPoint);
    _nudgeFrames = 0;
    _nudgeMoved = 0;
    _nudgeFastest = 0;
    _nudgeSlowest = double.infinity;
    if (shot.wheel != 0) {
      final size = game.viewSize;
      _log('step ${_shot + 1}: wheel ${shot.wheel} notches');
      _pointer(Offset(size.width / 2, size.height * 0.4), hover: true);
      WidgetsBinding.instance.handlePointerEvent(
        PointerScrollEvent(
          device: 71,
          kind: PointerDeviceKind.mouse,
          position: Offset(size.width / 2, size.height * 0.4),
          scrollDelta: Offset(0, -100 * shot.wheel),
        ),
      );
    } else {
      _log('step ${_shot + 1}: holding ${shot.keys} for ${shot.seconds} s');
      _keys(shot.keys, down: true);
    }
  }

  static const Map<String, (PhysicalKeyboardKey, LogicalKeyboardKey)> _keyMap =
      {
        'w': (PhysicalKeyboardKey.keyW, LogicalKeyboardKey.keyW),
        'a': (PhysicalKeyboardKey.keyA, LogicalKeyboardKey.keyA),
        's': (PhysicalKeyboardKey.keyS, LogicalKeyboardKey.keyS),
        'd': (PhysicalKeyboardKey.keyD, LogicalKeyboardKey.keyD),
      };

  /// Presses or lets go of keys as the keyboard would: one down event and,
  /// later, one up event, with no repeats in between.
  void _keys(String keys, {required bool down}) {
    for (final name in keys.split('')) {
      final key = _keyMap[name];
      if (key == null) continue;
      HardwareKeyboard.instance.handleKeyEvent(
        down
            ? KeyDownEvent(
                physicalKey: key.$1,
                logicalKey: key.$2,
                timeStamp: Duration.zero,
              )
            : KeyUpEvent(
                physicalKey: key.$1,
                logicalKey: key.$2,
                timeStamp: Duration.zero,
              ),
      );
    }
  }

  /// Works out where the gesture for [shot] presses and how far it pulls.
  void _plan(ScenarioShot shot) {
    final size = game.viewSize;
    final middle = Offset(size.width / 2, size.height * 0.4);
    _pressed = -1;
    _pullTo = shot.power;
    _slideTo = shot.slide * size.width;
    final index = shot.villager;
    if (shot.onSling) {
      _press = game.slingScreenPosition ?? middle;
    } else if (shot.pressAt case final at?) {
      _press = Offset(at.dx * size.width, at.dy * size.height);
    } else if (index != null) {
      final villagers = game.sim.villagers;
      final standing =
          index >= 0 && index < villagers.length && villagers[index].isStanding;
      final vm.Vector3 target = standing
          ? villagers[index].position
          : game.levelSpecs[game.levelIndex].focus;
      final at = game.projectToScreen(target);
      if (at == null) _log('villager $index is out of view; pressing mid-view');
      _press = at ?? middle;
      if (standing && at != null) _pressed = index;
      if (!shot.gesture) {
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
        _pullTo = solved?.power ?? 0.7;
      }
    } else {
      _press = middle;
    }
    _miss = double.infinity;
  }

  /// Where the pointer is when [share] of the gesture has been made.
  Offset _dragged(double share) => Offset(
    _press.dx + _slideTo * share,
    PullRule.pointerYFor(_press.dy, _pullTo * share, game.viewSize.height),
  );

  double _miss = double.infinity;

  /// Remembers how close the flying rock has come to the aim point.
  void _trackMiss(vm.Vector3 rock) {
    final d = rock.distanceTo(game.aimPoint);
    if (d < _miss) _miss = d;
  }

  void _pointer(
    Offset position, {
    bool down = false,
    bool up = false,
    bool hover = false,
  }) {
    const id = 71;
    const kind = PointerDeviceKind.mouse;
    final binding = WidgetsBinding.instance;
    if (!_mouseAdded) {
      _mouseAdded = true;
      binding.handlePointerEvent(
        PointerAddedEvent(device: id, kind: kind, position: position),
      );
    }
    final PointerEvent event = hover
        ? PointerHoverEvent(device: id, kind: kind, position: position)
        : down
        ? PointerDownEvent(
            pointer: id,
            device: id,
            kind: kind,
            position: position,
          )
        : up
        ? PointerUpEvent(
            pointer: id,
            device: id,
            kind: kind,
            position: position,
          )
        : PointerMoveEvent(
            pointer: id,
            device: id,
            kind: kind,
            position: position,
            buttons: kPrimaryMouseButton,
          );
    binding.handlePointerEvent(event);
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
