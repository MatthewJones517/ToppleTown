// Level search: plays a level many times with the headless runner to find
// out how hard it is. Not a test (the name keeps it out of plain
// "flutter test"); run it on purpose:
//
//   LEVEL=first_fling MODE=careless N=60 SEED=1 OUT=out.json \
//       flutter test tools/levels/level_search.dart
//
// Several runs at once: write a JSON list of such settings to a file and
//   JOBS=jobs.json flutter test -j 8 tools/levels/job_*.dart
// (starting several "flutter test" commands side by side does not work on
// Windows: they fight over the native physics library).
//
// Environment:
//   LEVEL   level id (default: the first registry level)
//   MODE    stability  untouched for SECONDS (default 20): drift, sleep, hurt
//           careless   N games by a sloppy but on-target player: each rock
//                      is aimed at a random standing villager (sometimes a
//                      random block) with aiming error, mostly at the
//                      default elevation. Reports the rocks needed.
//           methodical one game by a player who aims exactly at the first
//                      villager still standing, at the default elevation
//                      when a pull reaches it there, until none is left.
//                      WAIT is a pause in seconds before every rock.
//           best       beam search for the shortest clearing sequence. Each
//                      step tries a rock at every villager and block at a
//                      few elevations. SHARD/SHARDS split the first rock.
//                      MIN_DEPTH keeps going to that many rocks even when a
//                      shorter clearance was found.
//           pick       replay the clearing sequences of a "best" run (IN,
//                      its JSON; LENGTH picks those of one length) in N
//                      variants each and rank them by how often they still
//                      clear, to choose one worth recording.
//           play       fire SHOTS ("yaw/pitch/power;yaw/pitch/power") and
//                      print every report. REPEAT plays it again to check
//                      the simulation repeats itself.
//           robust     play SHOTS in N variants (see playVariant: exact,
//                      exact after pauses, then with small aiming error and
//                      random pauses) and report how often it still clears
//                      within its length (+EXTRA rocks).
//           next       after SHOTS (may be empty), try one more rock at every
//                      villager and block at PITCHES, each in N variants,
//                      and rank them by the villagers left in the worst
//                      variant. Run it once per rock to build a sequence
//                      that does not depend on luck. SHARD/SHARDS split it.
//           scan       after SHOTS (may be empty), try one more rock at every
//                      point of a yaw by power grid at PITCH (default 20)
//                      and print how many villagers each knocks out. The
//                      grid covers the level unless YAW0, YAW1, YAW_STEP,
//                      P0, P1, P_STEP say otherwise. SHARD/SHARDS split it.
//           look       fire SHOTS (may be empty) and save SVG pictures of
//                      the level to DIR: before, a few moments after the
//                      last rock lands, and at rest (see snapshot.dart).
//   OUT     write a JSON summary here
//
// The tool only reads levels; thresholds are set by hand from what it says.

import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:topple_town/game/contract/level_spec.dart';
import 'package:topple_town/game/levels.dart';
import 'package:topple_town/game/tuning.dart';
import 'package:vector_math/vector_math.dart' as vm;

import '../../test/support/level_runner.dart';
import 'snapshot.dart';

/// Settings of this run: the environment, or one job of a JOBS file.
Map<String, String> settings = Platform.environment;

String env(String name, [String fallback = '']) => settings[name] ?? fallback;
int envInt(String name, int fallback) => int.tryParse(env(name)) ?? fallback;
double envDouble(String name, double fallback) =>
    double.tryParse(env(name)) ?? fallback;

/// The elevations, in degrees, that the setting PITCHES lists ("12;20;30").
List<double> envPitches(String fallback) =>
    env('PITCHES', fallback).split(';').map(double.parse).toList();

/// More rocks than any sequence the search plays, so it never runs out.
const int _plentyOfRocks = 30;

/// The weakest pull given to a rock: just over the one at which the game
/// cancels the shot.
const double _weakestPull = Tuning.cancelPull + 0.01;

/// The elevations tried, in this order, for a target that no pull reaches
/// at the elevation asked for.
const List<double> _steeperPitchesDeg = [26.0, 32.0, 38.0, 44.0, 50.0];

/// The part of a search that this run does, when the work is split over
/// several runs (the settings SHARD and SHARDS): of a list of options, the
/// ones whose place in the list leaves [index] when divided by [count].
class Shard {
  Shard.fromSettings()
    : index = envInt('SHARD', 0),
      count = envInt('SHARDS', 1);

  final int index;
  final int count;

  bool get isWholeSearch => count <= 1;

  bool includes(int placeInList) => placeInList % count == index;

  List<T> partOf<T>(List<T> options) => [
    for (var i = 0; i < options.length; i++)
      if (includes(i)) options[i],
  ];
}

/// What a run has to tell: lines that are printed as they come, and a
/// summary that is saved as JSON at the end if the setting OUT says where.
class SearchReport {
  SearchReport({
    required String levelId,
    required String mode,
    required this.savePath,
  }) : result = {'level': levelId, 'mode': mode} {
    result['lines'] = _lines;
  }

  /// Where [save] writes the summary. Empty for nowhere.
  final String savePath;

  /// The summary. Every mode adds entries of its own.
  final Map<String, Object?> result;

  final List<String> _lines = [];

  void say(Object line) {
    _lines.add('$line');
    // ignore: avoid_print
    print('[search] $line');
  }

  void save() {
    if (savePath.isEmpty) return;
    File(savePath)
      ..parent.createSync(recursive: true)
      ..writeAsStringSync(const JsonEncoder.withIndent(' ').convert(result));
  }
}

/// The same level with a different number of rocks.
LevelSpec withMaxShots(LevelSpec spec, int maxShots) => LevelSpec(
  id: spec.id,
  name: spec.name,
  tagline: spec.tagline,
  blocks: spec.blocks,
  villagers: spec.villagers,
  statics: spec.statics,
  maxShots: maxShots,
  threeStarShots: math.min(spec.threeStarShots, maxShots),
  twoStarShots: math.min(spec.twoStarShots, maxShots),
  focus: spec.focus,
  focusRadius: spec.focusRadius,
);

/// The launch level or test level called [id]; the first launch level when
/// [id] is empty.
LevelSpec findLevel(String id) {
  final testLevels = [
    Levels.testMeadow(),
    Levels.testCliff(),
    Levels.testTnt(),
  ];
  final all = [...Levels.all(), ...testLevels];
  if (id.isEmpty) return all.first;
  return all.firstWhere(
    (level) => level.id == id,
    orElse: () => throw ArgumentError('no level "$id"'),
  );
}

/// [aim] as "yaw/pitch/power", the way the setting SHOTS takes it.
String aimText(SlingAim aim) =>
    '${aim.yawDeg.toStringAsFixed(2)}/${aim.pitchDeg.toStringAsFixed(1)}/'
    '${aim.power.toStringAsFixed(3)}';

/// Rounded the way [aimText] prints, so a printed aim replays exactly.
SlingAim rounded(SlingAim aim) => SlingAim(
  yawDeg: double.parse(aim.yawDeg.toStringAsFixed(2)),
  pitchDeg: double.parse(aim.pitchDeg.toStringAsFixed(1)),
  power: double.parse(aim.power.toStringAsFixed(3)),
);

/// Reads aims written the way [aimText] prints them, joined by ";".
List<SlingAim> parseShots(String text) => [
  for (final part in text.split(';'))
    if (part.trim().isNotEmpty) _parseAim(part),
];

SlingAim _parseAim(String text) {
  final numbers = text.trim().split('/').map(double.parse).toList();
  return SlingAim(yawDeg: numbers[0], pitchDeg: numbers[1], power: numbers[2]);
}

/// A random number from close to a standard bell curve: around 0, mostly
/// within 1 of it, and never far out.
double drawRoughlyNormal(math.Random rng) {
  // The sum of six uniform draws has a mean of 3 and a variance of 6/12.
  var total = 0.0;
  for (var i = 0; i < 6; i++) {
    total += rng.nextDouble();
  }
  return (total - 3) / math.sqrt(0.5);
}

/// [aim] as an unsteady hand delivers it: the turn off by about [yawError]
/// degrees and the pull by about [powerError], both kept within what the
/// slingshot allows.
SlingAim jitter(
  SlingAim aim,
  math.Random rng, {
  required double yawError,
  required double powerError,
}) => rounded(
  SlingAim(
    yawDeg: (aim.yawDeg + drawRoughlyNormal(rng) * yawError).clamp(
      -Tuning.maxYawDeg,
      Tuning.maxYawDeg,
    ),
    pitchDeg: aim.pitchDeg,
    power: (aim.power + drawRoughlyNormal(rng) * powerError).clamp(
      _weakestPull,
      1,
    ),
  ),
);

/// How far the slingshot has to be turned, in degrees, to face [target].
double yawDegToward(vm.Vector3 target) =>
    math.atan2(target.x, -target.z) * 180 / math.pi;

/// An aim through [target]: at [pitchDeg] if a pull reaches it there, else
/// at the first steeper elevation that does.
SlingAim? aimFor(vm.Vector3 target, double pitchDeg) {
  for (final pitchToTry in [pitchDeg, ..._steeperPitchesDeg]) {
    if (pitchToTry < pitchDeg) continue;
    final aim = Sling.aimAt(target, pitchDeg: pitchToTry);
    if (aim != null && aim.yawDeg.abs() <= Tuning.maxYawDeg) return aim;
  }
  return null;
}

/// What a player does about a [target] that [aimFor] finds no aim for: the
/// hardest pull there is, high, in its direction.
SlingAim fullPowerLobToward(vm.Vector3 target) =>
    SlingAim(yawDeg: yawDegToward(target), pitchDeg: 40, power: 1);

/// One rock straight at each of [targets] at each of [pitchesDeg], leaving
/// out the ones no pull reaches, the ones that need more turn than the
/// slingshot has, and repeats.
List<SlingAim> aimsAtEverything(
  List<vm.Vector3> targets,
  List<double> pitchesDeg,
) {
  final seenAimTexts = <String>{};
  final aims = <SlingAim>[];
  for (final target in targets) {
    for (final pitchDeg in pitchesDeg) {
      final aim = Sling.aimAt(target, pitchDeg: pitchDeg);
      if (aim == null || aim.yawDeg.abs() > Tuning.maxYawDeg) continue;
      final roundedAim = rounded(aim);
      final isNew = seenAimTexts.add(aimText(roundedAim));
      if (isNew) aims.add(roundedAim);
    }
  }
  return aims;
}

List<vm.Vector3> standingVillagerPositions(GameSim sim) => [
  for (final villager in sim.villagers)
    if (villager.isStanding) villager.position,
];

List<vm.Vector3> liveBlockPositions(GameSim sim) => [
  for (final block in sim.blocks)
    if (block.alive) block.position,
];

/// How a sequence of rocks went.
class Outcome {
  Outcome(this.aims, this.shots, this.villagersLeft, this.won, this.targets);

  /// The aims that were fired: fewer than asked for when the level ended
  /// first.
  final List<SlingAim> aims;
  final List<ShotReport> shots;
  final int villagersLeft;
  final bool won;

  /// What is left to aim at afterwards, as positions: the standing
  /// villagers, then the live blocks.
  final List<vm.Vector3> targets;

  int get blocksDisplaced =>
      shots.fold(0, (total, shot) => total + shot.blocksDisplaced);
  int get blocksBroken =>
      shots.fold(0, (total, shot) => total + shot.blocksBroken);
  List<int> get killsPerShot => [
    for (final shot in shots) shot.knockouts.length,
  ];

  /// The outcome on one line, with its aims in the form SHOTS takes.
  String get line =>
      '${aims.map(aimText).join(';')} => '
      '${won ? 'WON' : '$villagersLeft left'} '
      'kills $killsPerShot displaced $blocksDisplaced broken $blocksBroken';
}

/// Plays [aims] in order. [secondsBeforeEachRock] are the pauses the player
/// takes (none when left out): the level is at rest then, but a pile goes
/// on creeping by fractions of a millimetre, and that is enough to change
/// how a marginal collapse goes.
Future<Outcome> playAims(
  LevelSpec spec,
  List<SlingAim> aims, {
  List<double>? secondsBeforeEachRock,
}) async {
  final runner = await LevelRunner.load(withMaxShots(spec, _plentyOfRocks));
  try {
    final shots = <ShotReport>[];
    for (var i = 0; i < aims.length; i++) {
      if (runner.sim.phase != SimPhase.ready) break;
      if (secondsBeforeEachRock != null && secondsBeforeEachRock[i] > 0) {
        await runner.advance(secondsBeforeEachRock[i]);
      }
      shots.add(await runner.fireAim(aims[i]));
    }
    final sim = runner.sim;
    return Outcome(
      aims.sublist(0, shots.length),
      shots,
      sim.villagersRemaining,
      sim.phase == SimPhase.won,
      [...standingVillagerPositions(sim), ...liveBlockPositions(sim)],
    );
  } finally {
    runner.dispose();
  }
}

/// The two variants of [playVariant] that deliver the aims exactly.
const int _exactVariant = 0;
const int _exactWithPausesVariant = 1;

/// One of the ways a player might deliver [aims]. Variant 0 is exact and
/// without pauses, variant 1 exact with a six second pause before every
/// rock (what the tests do); the others add small aiming error and random
/// pauses. The same variant always errs the same way on the same rock, so
/// sequences that share a start can be compared.
Future<Outcome> playVariant(
  LevelSpec spec,
  List<SlingAim> aims,
  int variant, {
  required double yawError,
  required double powerError,
  double longestPauseSeconds = 6,
}) {
  if (variant == _exactVariant) return playAims(spec, aims);
  if (variant == _exactWithPausesVariant) {
    return playAims(
      spec,
      aims,
      secondsBeforeEachRock: [for (final _ in aims) longestPauseSeconds],
    );
  }
  // A seed of its own for every variant, the same in every run.
  final rng = math.Random(7919 * variant);
  final aimsWithError = <SlingAim>[];
  final pauses = <double>[];
  for (final aim in aims) {
    aimsWithError.add(
      jitter(aim, rng, yawError: yawError, powerError: powerError),
    );
    pauses.add(rng.nextDouble() * longestPauseSeconds);
  }
  return playAims(spec, aimsWithError, secondsBeforeEachRock: pauses);
}

void main() => runSearch();

/// Runs job [index] of the JSON list of settings in the file named by the
/// JOBS environment variable (see job_0.dart and friends: several jobs in
/// one "flutter test" run in parallel, each in its own process).
void runJob(int index) {
  final path = Platform.environment['JOBS'] ?? '';
  final jobs = path.isEmpty
      ? const <Object?>[]
      : jsonDecode(File(path).readAsStringSync()) as List<Object?>;
  if (index >= jobs.length) {
    test('no job $index', () {});
    return;
  }
  settings = {
    for (final entry in (jobs[index]! as Map<String, Object?>).entries)
      entry.key: '${entry.value}',
  };
  runSearch();
}

/// Declares the one test that does what the settings ask for.
void runSearch() {
  final spec = findLevel(env('LEVEL'));
  final mode = env('MODE', 'careless');
  final report = SearchReport(
    levelId: spec.id,
    mode: mode,
    savePath: env('OUT'),
  );

  test('search ${spec.id} $mode', timeout: Timeout.none, () async {
    final watch = Stopwatch()..start();
    switch (mode) {
      case 'stability':
        await _reportStability(spec, report);
      case 'play':
        await _playShots(spec, report);
      case 'look':
        await _savePicturesOfShots(spec, report);
      case 'scan':
        await _scanGridOfShots(spec, report);
      case 'pick':
        await _rankFoundSequences(spec, report);
      case 'robust':
        await _countClearsOverVariants(spec, report);
      case 'next':
        await _rankNextRocks(spec, report);
      case 'methodical':
        await _playMethodically(spec, report);
      case 'careless':
        await _playCarelessGames(spec, report);
      case 'best':
        await _searchForShortestClearance(spec, report, watch);
      default:
        fail('unknown MODE "$mode"');
    }
    report.result['seconds'] = watch.elapsedMilliseconds / 1000;
    report.save();
  });
}

/// MODE=stability: leaves the level untouched and reports whether it
/// stands still.
Future<void> _reportStability(LevelSpec spec, SearchReport report) async {
  final result = report.result;
  final seconds = envDouble('SECONDS', 20);
  final runner = await LevelRunner.load(spec);
  final stability = await runner.checkStability(seconds: seconds);
  report.say(stability);
  result['stable'] = stability.isStable;
  result['report'] = '$stability';
  result['blocks'] = spec.blocks.length;
  result['villagers'] = spec.villagers.length;
  runner.dispose();
}

/// MODE=play: fires SHOTS and prints every report, REPEAT times over to
/// check that the simulation repeats itself.
Future<void> _playShots(LevelSpec spec, SearchReport report) async {
  final result = report.result;
  final aims = parseShots(env('SHOTS'));
  final repeatCount = envInt('REPEAT', 1);
  final summaries = <String>[];
  for (var repeat = 0; repeat < repeatCount; repeat++) {
    // Every repeat should say the same, so only the first is printed.
    final isFirstRepeat = repeat == 0;
    final runner = await LevelRunner.load(
      withMaxShots(spec, math.max(spec.maxShots, aims.length)),
    );
    for (final aim in aims) {
      if (runner.sim.phase != SimPhase.ready) break;
      final shot = await runner.fireAim(aim);
      if (isFirstRepeat) report.say(shot);
    }
    final summary = runner.summary();
    summaries.add(summary);
    if (isFirstRepeat) report.say(summary);
    runner.dispose();
  }
  result['summary'] = summaries.first;
  result['repeats'] = repeatCount;
  result['identical'] = summaries.every(
    (summary) => summary == summaries.first,
  );
  report.say('repeated $repeatCount times, identical: ${result['identical']}');
}

/// MODE=look: fires SHOTS and saves SVG pictures of the level to DIR:
/// before, a few moments after the last rock lands, and at rest.
Future<void> _savePicturesOfShots(LevelSpec spec, SearchReport report) async {
  final aims = parseShots(env('SHOTS'));
  final directory = env('DIR', 'captures/look');
  Directory(directory).createSync(recursive: true);
  final runner = await LevelRunner.load(
    withMaxShots(spec, math.max(spec.maxShots, aims.length + 1)),
  );
  void savePicture(String name, String caption) {
    File('$directory/$name.svg').writeAsStringSync(
      snapshotSvg(runner.sim, spec, caption: '${spec.id} $caption'),
    );
  }

  savePicture('0_before', 'before');
  for (var i = 0; i < aims.length; i++) {
    final isLastRock = i == aims.length - 1;
    if (runner.sim.phase != SimPhase.ready) break;
    if (!isLastRock) {
      report.say(await runner.fireAim(aims[i]));
      continue;
    }
    await _fireAndPictureTheCollapse(
      runner,
      aims[i],
      rockNumber: i + 1,
      savePicture: savePicture,
      report: report,
    );
  }
  runner.dispose();
}

/// Fires [aim] by hand, without [LevelRunner.fireAim], so that there is
/// time to look: a picture when the rock lands, four in the moments after
/// it, and one when everything is at rest.
Future<void> _fireAndPictureTheCollapse(
  LevelRunner runner,
  SlingAim aim, {
  required int rockNumber,
  required void Function(String name, String caption) savePicture,
  required SearchReport report,
}) async {
  final sim = runner.sim;
  sim.fire(
    Sling.pouchPosition(Sling.defaultRest, aim),
    Sling.velocity(aim),
    power: aim.power,
  );
  final rock = sim.rock;
  await runner.runUntil(
    () => rock == null || rock.hasHit || sim.phase != SimPhase.flying,
    maxSeconds: 9,
  );
  savePicture('1_hit', 'rock $rockNumber lands');
  // The pictures are numbered on from the one of the landing.
  var pictureNumber = 2;
  for (final secondsToNextPicture in [0.25, 0.35, 0.6, 1.0]) {
    await runner.advance(secondsToNextPicture);
    savePicture(
      '${pictureNumber}_after',
      'rock $rockNumber, a moment later ($pictureNumber)',
    );
    pictureNumber++;
  }
  await runner.runUntil(
    () => sim.phase != SimPhase.flying && sim.phase != SimPhase.settling,
    maxSeconds: 40,
  );
  savePicture('9_rest', 'at rest: ${sim.villagersRemaining} left');
  report.say(
    'last rock: knockouts ${sim.knockouts.join('; ')}; '
    '${sim.villagersRemaining} left, phase ${sim.phase.name}',
  );
}

/// The grid of a scan: every yaw from [yawMin] to [yawMax], [yawStep]
/// apart, at every power from [powerMin] to [powerMax], [powerStep] apart.
class ScanGrid {
  ScanGrid({
    required this.yawMin,
    required this.yawMax,
    required this.yawStep,
    required this.powerMin,
    required this.powerMax,
    required this.powerStep,
  });

  /// The grid the settings ask for (YAW0, YAW1, YAW_STEP, P0, P1, P_STEP).
  /// What they leave out is chosen so that the grid is wide enough for
  /// every one of [targets] at [pitchDeg].
  factory ScanGrid.fromSettings(List<vm.Vector3> targets, double pitchDeg) {
    final needed = _AimRange.covering(targets, pitchDeg);
    // The edges go a little beyond what is needed, at round numbers: whole
    // degrees of yaw, and multiples of 1/50 = 0.02 of power.
    const yawMarginDeg = 1;
    const powerMarginBelow = 0.04;
    const powerMarginAbove = 0.06;
    const powerStepsPerUnit = 50;
    const weakestPowerWorthTrying = 0.14;
    final defaultYawMin = (needed.yawLow - yawMarginDeg).floorToDouble();
    final defaultYawMax = (needed.yawHigh + yawMarginDeg).ceilToDouble();
    final powerLowRoundedDown =
        ((needed.powerLow - powerMarginBelow) * powerStepsPerUnit).floor() /
        powerStepsPerUnit;
    final powerHighRoundedUp =
        ((needed.powerHigh + powerMarginAbove) * powerStepsPerUnit).ceil() /
        powerStepsPerUnit;
    final defaultPowerMin = math.max(
      weakestPowerWorthTrying,
      powerLowRoundedDown,
    );
    final defaultPowerMax = math.min(1.0, powerHighRoundedUp);
    return ScanGrid(
      yawMin: envDouble('YAW0', defaultYawMin),
      yawMax: envDouble('YAW1', defaultYawMax),
      yawStep: envDouble('YAW_STEP', 0.5),
      powerMin: envDouble('P0', defaultPowerMin),
      powerMax: envDouble('P1', defaultPowerMax),
      powerStep: envDouble('P_STEP', 0.02),
    );
  }

  final double yawMin;
  final double yawMax;
  final double yawStep;
  final double powerMin;
  final double powerMax;
  final double powerStep;

  int get yawCount => ((yawMax - yawMin) / yawStep).round() + 1;
  int get powerCount => ((powerMax - powerMin) / powerStep).round() + 1;

  double yawAt(int index) => yawMin + index * yawStep;
  double powerAt(int index) => powerMin + index * powerStep;
}

/// The turns and pulls it takes to aim at a set of targets.
class _AimRange {
  _AimRange(this.yawLow, this.yawHigh, this.powerLow, this.powerHigh);

  /// The range for aiming at each of [targets], and at the ground under
  /// each of them, at [pitchDeg].
  factory _AimRange.covering(List<vm.Vector3> targets, double pitchDeg) {
    const heightOfGroundTarget = 0.2;
    // Each bound starts at the far end from where the targets will push it.
    var yawLow = 90.0;
    var yawHigh = -90.0;
    var powerLow = 1.0;
    var powerHigh = 0.0;
    for (final position in targets) {
      final groundBelow = vm.Vector3(
        position.x,
        heightOfGroundTarget,
        position.z,
      );
      for (final target in [position, groundBelow]) {
        final aim = Sling.aimAt(target, pitchDeg: pitchDeg);
        final yaw = yawDegToward(target);
        yawLow = math.min(yawLow, yaw);
        yawHigh = math.max(yawHigh, yaw);
        if (aim != null) {
          powerLow = math.min(powerLow, aim.power);
          powerHigh = math.max(powerHigh, aim.power);
        } else {
          // No pull reaches it: go all the way up to the hardest one.
          powerHigh = 1.0;
        }
      }
    }
    return _AimRange(yawLow, yawHigh, powerLow, powerHigh);
  }

  final double yawLow;
  final double yawHigh;
  final double powerLow;
  final double powerHigh;
}

/// How one shot of a scan shows in its picture: W when it cleared the
/// level, a dot when it knocked nobody out, else how many it knocked out.
String _scanMark({required bool won, required int kills}) {
  if (won) return 'W';
  if (kills == 0) return '.';
  return kills.toString();
}

/// [counts] as it goes into the JSON summary: in the order of its keys.
Map<String, int?> _sortedByKey(Map<int, int> counts) => {
  for (final key in counts.keys.toList()..sort()) '$key': counts[key],
};

/// MODE=scan: after SHOTS, tries one more rock at every point of a yaw by
/// power grid and prints a picture of how many villagers each knocks out:
/// one line for every power, the hardest pull first, and one character for
/// every yaw.
Future<void> _scanGridOfShots(LevelSpec spec, SearchReport report) async {
  final result = report.result;
  final shotsBefore = parseShots(env('SHOTS'));
  final pitch = envDouble('PITCH', Tuning.defaultPitchDeg);
  final before = await playAims(spec, shotsBefore);
  final grid = ScanGrid.fromSettings(before.targets, pitch);
  final shard = Shard.fromSettings();
  final standingBefore = before.villagersLeft;
  final rows = <String>[];
  final shotsThatKnockedSomeoneOut = <Map<String, Object?>>[];
  final shotCountByKills = <int, int>{};
  var wins = 0;
  var tried = 0;
  for (var powerIndex = grid.powerCount - 1; powerIndex >= 0; powerIndex--) {
    final power = grid.powerAt(powerIndex);
    final row = StringBuffer('${power.toStringAsFixed(2)} ');
    for (var yawIndex = 0; yawIndex < grid.yawCount; yawIndex++) {
      if (!shard.includes(yawIndex)) {
        row.write(' ');
        continue;
      }
      final aim = rounded(
        SlingAim(yawDeg: grid.yawAt(yawIndex), pitchDeg: pitch, power: power),
      );
      final outcome = await playAims(spec, [...shotsBefore, aim]);
      tried++;
      final kills = standingBefore - outcome.villagersLeft;
      shotCountByKills[kills] = (shotCountByKills[kills] ?? 0) + 1;
      if (outcome.won) wins++;
      row.write(_scanMark(won: outcome.won, kills: kills));
      if (kills > 0) {
        shotsThatKnockedSomeoneOut.add({
          'aim': aimText(aim),
          'kills': kills,
          'won': outcome.won,
        });
      }
    }
    rows.add(row.toString());
    report.say(row);
  }
  report.say(
    'scan ${spec.id} pitch $pitch after ${shotsBefore.length} rocks: yaw '
    '${grid.yawMin}..${grid.yawMax} step ${grid.yawStep}, power '
    '${grid.powerMin}..${grid.powerMax} step ${grid.powerStep}; $tried '
    'tried, $wins clear the level; kills tally $shotCountByKills',
  );
  result['pitch'] = pitch;
  result['yaw'] = [grid.yawMin, grid.yawMax, grid.yawStep];
  result['power'] = [grid.powerMin, grid.powerMax, grid.powerStep];
  result['tried'] = tried;
  result['wins'] = wins;
  result['tally'] = _sortedByKey(shotCountByKills);
  result['rows'] = rows;
  result['cells'] = shotsThatKnockedSomeoneOut;
}

/// The clearing sequences in the JSON summary of a "best" run, each as the
/// text SHOTS takes: all of them when [length] is 0, else the ones of that
/// many rocks.
List<String> _clearingSequencesIn(Map<String, Object?> bestRun, int length) => [
  for (final win in bestRun['wins']! as List<Object?>)
    if (length == 0 || (win! as Map<String, Object?>)['length'] == length)
      (win! as Map<String, Object?>)['shots']! as String,
];

/// At most [limit] of [items], taken at even steps through the list.
List<T> _spreadOver<T>(List<T> items, int limit) {
  if (items.length <= limit) return items;
  final stride = items.length / limit;
  return [for (var i = 0; i < limit; i++) items[(i * stride).floor()]];
}

/// MODE=pick: replays the clearing sequences of a "best" run (IN) in N
/// variants each and ranks them by how often they still clear.
Future<void> _rankFoundSequences(LevelSpec spec, SearchReport report) async {
  final bestRun =
      jsonDecode(File(env('IN')).readAsStringSync()) as Map<String, Object?>;
  final length = envInt('LENGTH', 0);
  final limit = envInt('LIMIT', 40);
  final shard = Shard.fromSettings();
  final variantCount = envInt('N', 12);
  final yawError = envDouble('YAW_ERR', 0.25);
  final powerError = envDouble('POWER_ERR', 0.004);
  // Not every sequence is replayed when there are many: neighbours in the
  // list are near-duplicates, so the ones picked are spread over it.
  final sequences = _spreadOver(_clearingSequencesIn(bestRun, length), limit);
  final ranking = <Map<String, Object?>>[];
  for (var i = 0; i < sequences.length; i++) {
    if (!shard.includes(i)) continue;
    final aims = parseShots(sequences[i]);
    var clears = 0;
    for (var variant = 0; variant < variantCount; variant++) {
      final outcome = await playVariant(
        spec,
        aims,
        variant,
        yawError: yawError,
        powerError: powerError,
      );
      if (outcome.won) clears++;
    }
    ranking.add({'shots': sequences[i], 'clears': clears, 'n': variantCount});
    report.say('$clears/$variantCount  ${sequences[i]}');
  }
  ranking.sort((a, b) => (b['clears']! as int).compareTo(a['clears']! as int));
  report.result['ranking'] = ranking;
}

/// MODE=robust: plays SHOTS in N variants and reports how often it still
/// clears the level within its length plus EXTRA rocks.
Future<void> _countClearsOverVariants(
  LevelSpec spec,
  SearchReport report,
) async {
  final result = report.result;
  final aims = parseShots(env('SHOTS'));
  final variantCount = envInt('N', 30);
  final extraRocksAllowed = envInt('EXTRA', 0);
  final yawError = envDouble('YAW_ERR', 0.25);
  final powerError = envDouble('POWER_ERR', 0.004);
  var clears = 0;
  // For every variant, the rocks it took to clear, or -1 when it did not.
  final rocksUsed = <int>[];
  for (var variant = 0; variant < variantCount; variant++) {
    final outcome = await playVariant(
      spec,
      aims,
      variant,
      yawError: yawError,
      powerError: powerError,
    );
    if (outcome.won &&
        outcome.shots.length <= aims.length + extraRocksAllowed) {
      clears++;
    }
    rocksUsed.add(outcome.won ? outcome.shots.length : -1);
    report.say(outcome.line);
  }
  result['clears'] = clears;
  result['n'] = variantCount;
  result['used'] = rocksUsed;
  report.say(
    'robust: $clears/$variantCount clear with error yaw $yawError deg, power '
    '$powerError',
  );
}

/// MODE=next: after SHOTS, tries one more rock at every villager and block,
/// each in N variants, and ranks the rocks by the villagers left in their
/// worst variant (then by the villagers left over all of them).
Future<void> _rankNextRocks(LevelSpec spec, SearchReport report) async {
  final shotsBefore = parseShots(env('SHOTS'));
  final variantCount = envInt('N', 5);
  final shard = Shard.fromSettings();
  final yawError = envDouble('YAW_ERR', 0.25);
  final powerError = envDouble('POWER_ERR', 0.004);
  final pitches = envPitches('20');
  final before = await playAims(spec, shotsBefore);
  final nextRocks = aimsAtEverything(before.targets, pitches);
  final ranking = <Map<String, Object?>>[];
  for (var i = 0; i < nextRocks.length; i++) {
    if (!shard.includes(i)) continue;
    final sequence = [...shotsBefore, nextRocks[i]];
    final villagersLeftPerVariant = <int>[];
    for (var variant = 0; variant < variantCount; variant++) {
      final outcome = await playVariant(
        spec,
        sequence,
        variant,
        yawError: yawError,
        powerError: powerError,
      );
      villagersLeftPerVariant.add(outcome.villagersLeft);
    }
    ranking.add({
      'shots': sequence.map(aimText).join(';'),
      'left': villagersLeftPerVariant,
      'worst': villagersLeftPerVariant.reduce(math.max),
      'total': villagersLeftPerVariant.reduce((a, b) => a + b),
    });
  }
  ranking.sort((a, b) {
    final byWorst = (a['worst']! as int).compareTo(b['worst']! as int);
    if (byWorst != 0) return byWorst;
    return (a['total']! as int).compareTo(b['total']! as int);
  });
  const rocksToPrint = 5;
  for (final entry in ranking.take(rocksToPrint)) {
    report.say('${entry['left']}  ${entry['shots']}');
  }
  report.result['ranking'] = ranking;
}

/// MODE=methodical: one game by a player who aims exactly at the first
/// villager still standing until none is left, or CAP rocks are gone.
Future<void> _playMethodically(LevelSpec spec, SearchReport report) async {
  final result = report.result;
  final maxRocks = envInt('CAP', 20);
  final pauseSeconds = envDouble('WAIT', 0);
  final runner = await LevelRunner.load(withMaxShots(spec, maxRocks));
  final aims = <SlingAim>[];
  final kills = <int>[];
  while (runner.sim.phase == SimPhase.ready) {
    if (pauseSeconds > 0) await runner.advance(pauseSeconds);
    final target = runner.sim.villagers
        .firstWhere((villager) => villager.isStanding)
        .position;
    final aim = rounded(
      aimFor(target, Tuning.defaultPitchDeg) ?? fullPowerLobToward(target),
    );
    final shot = await runner.fireAim(aim);
    report.say(shot);
    aims.add(aim);
    kills.add(shot.knockouts.length);
  }
  result['won'] = runner.sim.phase == SimPhase.won;
  result['shots'] = aims.map(aimText).join(';');
  result['length'] = aims.length;
  result['kills'] = kills;
  report.say(
    'methodical ${spec.id}: ${runner.sim.phase.name} in ${aims.length} '
    'rocks, kills $kills: ${aims.map(aimText).join(';')}',
  );
  runner.dispose();
}

/// What a careless player aims the next rock at: usually one of
/// [standingVillagers], now and then one of [liveBlocks].
vm.Vector3 _pickCarelessTarget(
  math.Random rng,
  List<vm.Vector3> standingVillagers,
  List<vm.Vector3> liveBlocks,
) {
  const chanceOfAVillager = 0.75;
  final picksVillager =
      rng.nextDouble() < chanceOfAVillager || liveBlocks.isEmpty;
  return picksVillager
      ? standingVillagers[rng.nextInt(standingVillagers.length)]
      : liveBlocks[rng.nextInt(liveBlocks.length)];
}

/// The elevation a careless player gives the next rock: usually the
/// default one, now and then one of three others.
double _pickCarelessPitchDeg(math.Random rng) {
  const chanceOfTheDefault = 0.8;
  const otherPitchesDeg = [12.0, 28.0, 36.0];
  return rng.nextDouble() < chanceOfTheDefault
      ? Tuning.defaultPitchDeg
      : otherPitchesDeg[rng.nextInt(otherPitchesDeg.length)];
}

/// MODE=careless: N games by a sloppy but on-target player, and how many
/// rocks they took. A game that is not cleared within CAP rocks counts as
/// CAP + 1.
Future<void> _playCarelessGames(LevelSpec spec, SearchReport report) async {
  final result = report.result;
  final gameCount = envInt('N', 40);
  final maxRocks = envInt('CAP', 16);
  final rocksWhenNotCleared = maxRocks + 1;
  final yawError = envDouble('YAW_ERR', 1.0);
  final powerError = envDouble('POWER_ERR', 0.02);
  final rng = math.Random(envInt('SEED', 1));
  final rocksNeededPerGame = <int>[];
  final games = <Map<String, Object?>>[];
  for (var game = 0; game < gameCount; game++) {
    final runner = await LevelRunner.load(withMaxShots(spec, maxRocks));
    final aims = <SlingAim>[];
    final kills = <int>[];
    while (runner.sim.phase == SimPhase.ready) {
      final standingVillagers = standingVillagerPositions(runner.sim);
      final liveBlocks = liveBlockPositions(runner.sim);
      if (standingVillagers.isEmpty) break;
      final target = _pickCarelessTarget(rng, standingVillagers, liveBlocks);
      final pitch = _pickCarelessPitchDeg(rng);
      final exactAim = aimFor(target, pitch) ?? fullPowerLobToward(target);
      final aim = jitter(
        exactAim,
        rng,
        yawError: yawError,
        powerError: powerError,
      );
      final shot = await runner.fireAim(aim);
      aims.add(aim);
      kills.add(shot.knockouts.length);
    }
    final won = runner.sim.phase == SimPhase.won;
    final rocksNeeded = won ? aims.length : rocksWhenNotCleared;
    rocksNeededPerGame.add(rocksNeeded);
    games.add({
      'won': won,
      'used': rocksNeeded,
      'kills': kills,
      'aims': aims.map(aimText).join(';'),
    });
    report.say(
      'game ${game + 1}: '
      '${won ? 'cleared in ${aims.length}' : 'NOT cleared in $maxRocks'} '
      'kills $kills',
    );
    runner.dispose();
  }
  final fewestFirst = [...rocksNeededPerGame]..sort();
  // The rocks needed by the game that [fraction] of the games do no worse
  // than (0.5 is the median).
  int rocksNeededAt(double fraction) {
    final place = ((fewestFirst.length - 1) * fraction).round();
    return fewestFirst[place.clamp(0, gameCount - 1)];
  }

  final gameCountByRocksNeeded = <int, int>{};
  for (final rocksNeeded in rocksNeededPerGame) {
    gameCountByRocksNeeded[rocksNeeded] =
        (gameCountByRocksNeeded[rocksNeeded] ?? 0) + 1;
  }
  result['needed'] = rocksNeededPerGame;
  result['games'] = games;
  result['median'] = rocksNeededAt(0.5);
  result['p80'] = rocksNeededAt(0.8);
  result['p90'] = rocksNeededAt(0.9);
  result['min'] = fewestFirst.first;
  result['histogram'] = _sortedByKey(gameCountByRocksNeeded);
  report.say(
    'careless ${spec.id}: n $gameCount, min ${fewestFirst.first}, median '
    '${rocksNeededAt(0.5)}, p80 ${rocksNeededAt(0.8)}, p90 '
    '${rocksNeededAt(0.9)}, histogram '
    '${result['histogram']} ($rocksWhenNotCleared means not cleared)',
  );
}

/// Orders unfinished sequences for the beam search, most promising first:
/// fewest villagers left, then most damage done (a broken block counting
/// for two displaced ones).
int _compareMostPromisingFirst(Outcome a, Outcome b) {
  if (a.villagersLeft != b.villagersLeft) {
    return a.villagersLeft - b.villagersLeft;
  }
  return (b.blocksDisplaced + 2 * b.blocksBroken) -
      (a.blocksDisplaced + 2 * a.blocksBroken);
}

/// The first [beamWidth] of [outcomes], passing over the ones that did the
/// same damage in the same way as one already kept (same kills per shot,
/// same counts of blocks displaced and broken).
List<Outcome> _keepFirstDistinct(List<Outcome> outcomes, int beamWidth) {
  final kept = <Outcome>[];
  final damageSeen = <String>{};
  for (final outcome in outcomes) {
    final damage =
        '${outcome.killsPerShot}/${outcome.blocksDisplaced}/'
        '${outcome.blocksBroken}';
    final isRepeat = !damageSeen.add(damage);
    if (isRepeat) continue;
    kept.add(outcome);
    if (kept.length >= beamWidth) break;
  }
  return kept;
}

/// MODE=best: beam search for the shortest sequence of rocks that clears
/// the level. Every round gives each sequence kept so far one more rock, at
/// every villager and block still there, and keeps the BEAM most promising
/// of the sequences that have not cleared yet. It stops at the first round
/// with a clearance (but not before MIN_DEPTH rounds), or after DEPTH.
Future<void> _searchForShortestClearance(
  LevelSpec spec,
  SearchReport report,
  Stopwatch watch,
) async {
  final result = report.result;
  final beamWidth = envInt('BEAM', 4);
  final maxDepth = envInt('DEPTH', 6);
  final shard = Shard.fromSettings();
  final pitches = envPitches('12;20;30');
  var evaluations = 0;

  final untouched = await playAims(spec, const []);
  var frontier = <Outcome>[untouched];
  final wins = <Outcome>[];
  final bestOfEachDepth = <String>[];
  final minDepth = envInt('MIN_DEPTH', 0);
  // The depth is the number of rocks in the sequences a round plays.
  for (
    var depth = 1;
    depth <= maxDepth && (wins.isEmpty || depth <= minDepth);
    depth++
  ) {
    final notCleared = <Outcome>[];
    for (final sequence in frontier) {
      var nextRocks = aimsAtEverything(sequence.targets, pitches);
      // Only the first rock is split between runs: every run then follows
      // its own part of the search all the way down.
      final isFirstRock = depth == 1;
      if (isFirstRock && !shard.isWholeSearch) {
        nextRocks = shard.partOf(nextRocks);
      }
      for (final aim in nextRocks) {
        final outcome = await playAims(spec, [...sequence.aims, aim]);
        evaluations++;
        if (outcome.won) {
          wins.add(outcome);
          report.say('WIN depth $depth: ${outcome.line}');
        } else {
          notCleared.add(outcome);
        }
      }
    }
    notCleared.sort(_compareMostPromisingFirst);
    final kept = _keepFirstDistinct(notCleared, beamWidth);
    frontier = kept;
    for (final outcome in kept) {
      report.say('depth $depth keep: ${outcome.line}');
    }
    bestOfEachDepth.add(kept.isEmpty ? 'win' : kept.first.line);
    report.say(
      'depth $depth done: ${notCleared.length} tried, ${wins.length} wins, '
      '$evaluations evaluations, ${watch.elapsed.inSeconds}s',
    );
    if (frontier.isEmpty) break;
  }
  result['wins'] = [
    for (final win in wins)
      {
        'shots': win.aims.map(aimText).join(';'),
        'length': win.aims.length,
        'kills': win.killsPerShot,
        'displaced': win.blocksDisplaced,
      },
  ];
  result['depthBest'] = bestOfEachDepth;
  result['evaluations'] = evaluations;
  result['bestLength'] = wins.isEmpty ? null : wins.first.aims.length;
}
