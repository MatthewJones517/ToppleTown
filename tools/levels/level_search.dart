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
import 'package:slingshot/game/contract/level_spec.dart';
import 'package:slingshot/game/levels.dart';
import 'package:slingshot/game/tuning.dart';
import 'package:vector_math/vector_math.dart' as vm;

import '../../test/support/level_runner.dart';
import 'snapshot.dart';

/// Settings of this run: the environment, or one job of a JOBS file.
Map<String, String> settings = Platform.environment;

String env(String name, [String fallback = '']) => settings[name] ?? fallback;
int envInt(String name, int fallback) => int.tryParse(env(name)) ?? fallback;
double envDouble(String name, double fallback) =>
    double.tryParse(env(name)) ?? fallback;

/// The same level with a different number of rocks.
LevelSpec withShots(LevelSpec s, int maxShots) => LevelSpec(
  id: s.id,
  name: s.name,
  tagline: s.tagline,
  blocks: s.blocks,
  villagers: s.villagers,
  statics: s.statics,
  maxShots: maxShots,
  threeStarShots: math.min(s.threeStarShots, maxShots),
  twoStarShots: math.min(s.twoStarShots, maxShots),
  focus: s.focus,
  focusRadius: s.focusRadius,
);

LevelSpec findLevel(String id) {
  final extras = [Levels.testMeadow(), Levels.testCliff(), Levels.testTnt()];
  final all = [...Levels.all(), ...extras];
  if (id.isEmpty) return all.first;
  return all.firstWhere(
    (level) => level.id == id,
    orElse: () => throw ArgumentError('no level "$id"'),
  );
}

String aimText(SlingAim aim) =>
    '${aim.yawDeg.toStringAsFixed(2)}/${aim.pitchDeg.toStringAsFixed(1)}/'
    '${aim.power.toStringAsFixed(3)}';

/// Rounded the way [aimText] prints, so a printed aim replays exactly.
SlingAim rounded(SlingAim aim) => SlingAim(
  yawDeg: double.parse(aim.yawDeg.toStringAsFixed(2)),
  pitchDeg: double.parse(aim.pitchDeg.toStringAsFixed(1)),
  power: double.parse(aim.power.toStringAsFixed(3)),
);

List<SlingAim> parseShots(String text) => [
  for (final part in text.split(';').where((p) => p.trim().isNotEmpty))
    () {
      final n = part.trim().split('/').map(double.parse).toList();
      return SlingAim(yawDeg: n[0], pitchDeg: n[1], power: n[2]);
    }(),
];

double gauss(math.Random rng) {
  // Sum of uniforms: close enough to a bell, and bounded.
  var total = 0.0;
  for (var i = 0; i < 6; i++) {
    total += rng.nextDouble();
  }
  return (total - 3) / math.sqrt(0.5);
}

SlingAim jitter(
  SlingAim aim,
  math.Random rng, {
  required double yaw,
  required double power,
}) => rounded(
  SlingAim(
    yawDeg: (aim.yawDeg + gauss(rng) * yaw).clamp(
      -Tuning.maxYawDeg,
      Tuning.maxYawDeg,
    ),
    pitchDeg: aim.pitchDeg,
    power: (aim.power + gauss(rng) * power).clamp(Tuning.cancelPull + 0.01, 1),
  ),
);

/// An aim through [target]: at [pitch] if a pull reaches it there, else at
/// the first steeper elevation that does.
SlingAim? aimFor(vm.Vector3 target, double pitch) {
  for (final p in [pitch, 26.0, 32.0, 38.0, 44.0, 50.0]) {
    if (p < pitch) continue;
    final aim = Sling.aimAt(target, pitchDeg: p);
    if (aim != null && aim.yawDeg.abs() <= Tuning.maxYawDeg) return aim;
  }
  return null;
}

class Outcome {
  Outcome(this.aims, this.shots, this.remaining, this.won, this.state);
  final List<SlingAim> aims;
  final List<ShotReport> shots;
  final int remaining;
  final bool won;

  /// Where things stand afterwards: standing villagers, then live blocks.
  final List<vm.Vector3> state;
  int get displaced => shots.fold(0, (n, s) => n + s.blocksDisplaced);
  int get broken => shots.fold(0, (n, s) => n + s.blocksBroken);
  List<int> get killsPerShot => [for (final s in shots) s.knockouts.length];
  String get line =>
      '${aims.map(aimText).join(';')} => ${won ? 'WON' : '$remaining left'} '
      'kills $killsPerShot displaced $displaced broken $broken';
}

/// Plays [aims] in order. [waits] are the seconds the player takes before
/// each rock (none when left out): the level is at rest then, but a pile
/// goes on creeping by fractions of a millimetre, and that is enough to
/// change how a marginal collapse goes.
Future<Outcome> playAims(
  LevelSpec spec,
  List<SlingAim> aims, {
  List<double>? waits,
}) async {
  final runner = await LevelRunner.load(withShots(spec, 30));
  try {
    final shots = <ShotReport>[];
    for (var i = 0; i < aims.length; i++) {
      if (runner.sim.phase != SimPhase.ready) break;
      if (waits != null && waits[i] > 0) await runner.advance(waits[i]);
      shots.add(await runner.fireAim(aims[i]));
    }
    final sim = runner.sim;
    return Outcome(
      aims.sublist(0, shots.length),
      shots,
      sim.villagersRemaining,
      sim.phase == SimPhase.won,
      [
        for (final v in sim.villagers)
          if (v.isStanding) v.position,
        for (final b in sim.blocks)
          if (b.alive) b.position,
      ],
    );
  } finally {
    runner.dispose();
  }
}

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
  double maxWait = 6,
}) {
  if (variant == 0) return playAims(spec, aims);
  if (variant == 1) {
    return playAims(spec, aims, waits: [for (final _ in aims) maxWait]);
  }
  final rng = math.Random(7919 * variant);
  final tried = <SlingAim>[];
  final waits = <double>[];
  for (final aim in aims) {
    tried.add(jitter(aim, rng, yaw: yawError, power: powerError));
    waits.add(rng.nextDouble() * maxWait);
  }
  return playAims(spec, tried, waits: waits);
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

void runSearch() {
  final spec = findLevel(env('LEVEL'));
  final mode = env('MODE', 'careless');
  final out = env('OUT');
  final result = <String, Object?>{'level': spec.id, 'mode': mode};

  final said = <String>[];
  result['lines'] = said;
  void say(Object line) {
    said.add('$line');
    // ignore: avoid_print
    print('[search] $line');
  }

  void save() {
    if (out.isEmpty) return;
    File(out)
      ..parent.createSync(recursive: true)
      ..writeAsStringSync(const JsonEncoder.withIndent(' ').convert(result));
  }

  test('search ${spec.id} $mode', timeout: Timeout.none, () async {
    final watch = Stopwatch()..start();
    switch (mode) {
      case 'stability':
        final seconds = envDouble('SECONDS', 20);
        final runner = await LevelRunner.load(spec);
        final report = await runner.checkStability(seconds: seconds);
        say(report);
        result['stable'] = report.stable;
        result['report'] = '$report';
        result['blocks'] = spec.blocks.length;
        result['villagers'] = spec.villagers.length;
        runner.dispose();

      case 'play':
        final aims = parseShots(env('SHOTS'));
        final repeat = envInt('REPEAT', 1);
        final lines = <String>[];
        for (var i = 0; i < repeat; i++) {
          final runner = await LevelRunner.load(
            withShots(spec, math.max(spec.maxShots, aims.length)),
          );
          for (final aim in aims) {
            if (runner.sim.phase != SimPhase.ready) break;
            final shot = await runner.fireAim(aim);
            if (i == 0) say(shot);
          }
          final text = runner.summary();
          lines.add(text);
          if (i == 0) say(text);
          runner.dispose();
        }
        result['summary'] = lines.first;
        result['repeats'] = repeat;
        result['identical'] = lines.every((l) => l == lines.first);
        say('repeated $repeat times, identical: ${result['identical']}');

      case 'look':
        final aims = parseShots(env('SHOTS'));
        final dir = env('DIR', 'captures/look');
        Directory(dir).createSync(recursive: true);
        final runner = await LevelRunner.load(
          withShots(spec, math.max(spec.maxShots, aims.length + 1)),
        );
        void snap(String name, String caption) {
          File('$dir/$name.svg').writeAsStringSync(
            snapshotSvg(runner.sim, spec, caption: '${spec.id} $caption'),
          );
        }

        snap('0_before', 'before');
        for (var i = 0; i < aims.length; i++) {
          final last = i == aims.length - 1;
          if (runner.sim.phase != SimPhase.ready) break;
          if (!last) {
            say(await runner.fireAim(aims[i]));
            continue;
          }
          // The last rock by hand, so there is time to look.
          final sim = runner.sim;
          sim.fire(
            Sling.pouchPosition(Sling.defaultRest, aims[i]),
            Sling.velocity(aims[i]),
            power: aims[i].power,
          );
          final rock = sim.rock;
          await runner.runUntil(
            () => rock == null || rock.hasHit || sim.phase != SimPhase.flying,
            maxSeconds: 9,
          );
          snap('1_hit', 'rock ${i + 1} lands');
          var n = 2;
          for (final wait in [0.25, 0.35, 0.6, 1.0]) {
            await runner.advance(wait);
            snap('${n}_after', 'rock ${i + 1}, a moment later ($n)');
            n++;
          }
          await runner.runUntil(
            () =>
                sim.phase != SimPhase.flying && sim.phase != SimPhase.settling,
            maxSeconds: 40,
          );
          snap('9_rest', 'at rest: ${sim.villagersRemaining} left');
          say(
            'last rock: knockouts ${sim.knockouts.join('; ')}; '
            '${sim.villagersRemaining} left, phase ${sim.phase.name}',
          );
        }
        runner.dispose();

      case 'scan':
        final prefix = parseShots(env('SHOTS'));
        final pitch = envDouble('PITCH', Tuning.defaultPitchDeg);
        final before = await playAims(spec, prefix);
        // Default grid: wide enough for everything still standing.
        var yawLow = 90.0;
        var yawHigh = -90.0;
        var powerLow = 1.0;
        var powerHigh = 0.0;
        for (final p in before.state) {
          for (final target in [p, vm.Vector3(p.x, 0.2, p.z)]) {
            final aim = Sling.aimAt(target, pitchDeg: pitch);
            final yaw = math.atan2(target.x, -target.z) * 180 / math.pi;
            yawLow = math.min(yawLow, yaw);
            yawHigh = math.max(yawHigh, yaw);
            if (aim != null) {
              powerLow = math.min(powerLow, aim.power);
              powerHigh = math.max(powerHigh, aim.power);
            } else {
              powerHigh = 1.0;
            }
          }
        }
        final yaw0 = envDouble('YAW0', (yawLow - 1).floorToDouble());
        final yaw1 = envDouble('YAW1', (yawHigh + 1).ceilToDouble());
        final yawStep = envDouble('YAW_STEP', 0.5);
        final p0 = envDouble(
          'P0',
          math.max(0.14, ((powerLow - 0.04) * 50).floor() / 50),
        );
        final p1 = envDouble(
          'P1',
          math.min(1.0, ((powerHigh + 0.06) * 50).ceil() / 50),
        );
        final pStep = envDouble('P_STEP', 0.02);
        final shard = envInt('SHARD', 0);
        final shards = envInt('SHARDS', 1);
        final standingBefore = before.remaining;
        final rows = <String>[];
        final cells = <Map<String, Object?>>[];
        final tally = <int, int>{};
        var wins = 0;
        var tried = 0;
        final yawCount = ((yaw1 - yaw0) / yawStep).round() + 1;
        final powerCount = ((p1 - p0) / pStep).round() + 1;
        for (var j = powerCount - 1; j >= 0; j--) {
          final power = p0 + j * pStep;
          final row = StringBuffer('${power.toStringAsFixed(2)} ');
          for (var i = 0; i < yawCount; i++) {
            if (i % shards != shard) {
              row.write(' ');
              continue;
            }
            final aim = rounded(
              SlingAim(
                yawDeg: yaw0 + i * yawStep,
                pitchDeg: pitch,
                power: power,
              ),
            );
            final outcome = await playAims(spec, [...prefix, aim]);
            tried++;
            final kills = standingBefore - outcome.remaining;
            tally[kills] = (tally[kills] ?? 0) + 1;
            if (outcome.won) wins++;
            row.write(
              outcome.won ? 'W' : (kills == 0 ? '.' : kills.toString()),
            );
            if (kills > 0) {
              cells.add({
                'aim': aimText(aim),
                'kills': kills,
                'won': outcome.won,
              });
            }
          }
          rows.add(row.toString());
          say(row);
        }
        say(
          'scan ${spec.id} pitch $pitch after ${prefix.length} rocks: yaw '
          '$yaw0..$yaw1 step $yawStep, power $p0..$p1 step $pStep; $tried '
          'tried, $wins clear the level; kills tally $tally',
        );
        result['pitch'] = pitch;
        result['yaw'] = [yaw0, yaw1, yawStep];
        result['power'] = [p0, p1, pStep];
        result['tried'] = tried;
        result['wins'] = wins;
        result['tally'] = {
          for (final k in tally.keys.toList()..sort()) '$k': tally[k],
        };
        result['rows'] = rows;
        result['cells'] = cells;

      case 'pick':
        final source = jsonDecode(
          File(env('IN')).readAsStringSync(),
        ) as Map<String, Object?>;
        final length = envInt('LENGTH', 0);
        final limit = envInt('LIMIT', 40);
        final shard = envInt('SHARD', 0);
        final shards = envInt('SHARDS', 1);
        final n = envInt('N', 12);
        final yawError = envDouble('YAW_ERR', 0.25);
        final powerError = envDouble('POWER_ERR', 0.004);
        var candidates = [
          for (final win in source['wins']! as List<Object?>)
            if (length == 0 ||
                (win! as Map<String, Object?>)['length'] == length)
              (win! as Map<String, Object?>)['shots']! as String,
        ];
        if (candidates.length > limit) {
          // Spread the picks over the list: neighbours are near-duplicates.
          final stride = candidates.length / limit;
          candidates = [
            for (var i = 0; i < limit; i++) candidates[(i * stride).floor()],
          ];
        }
        final ranking = <Map<String, Object?>>[];
        for (var c = 0; c < candidates.length; c++) {
          if (c % shards != shard) continue;
          final aims = parseShots(candidates[c]);
          var clears = 0;
          for (var i = 0; i < n; i++) {
            final outcome = await playVariant(
              spec,
              aims,
              i,
              yawError: yawError,
              powerError: powerError,
            );
            if (outcome.won) clears++;
          }
          ranking.add({'shots': candidates[c], 'clears': clears, 'n': n});
          say('$clears/$n  ${candidates[c]}');
        }
        ranking.sort(
          (a, b) => (b['clears']! as int).compareTo(a['clears']! as int),
        );
        result['ranking'] = ranking;

      case 'robust':
        final aims = parseShots(env('SHOTS'));
        final n = envInt('N', 30);
        final extra = envInt('EXTRA', 0);
        final yawError = envDouble('YAW_ERR', 0.25);
        final powerError = envDouble('POWER_ERR', 0.004);
        var clears = 0;
        final used = <int>[];
        for (var i = 0; i < n; i++) {
          final outcome = await playVariant(
            spec,
            aims,
            i,
            yawError: yawError,
            powerError: powerError,
          );
          if (outcome.won && outcome.shots.length <= aims.length + extra) {
            clears++;
          }
          used.add(outcome.won ? outcome.shots.length : -1);
          say(outcome.line);
        }
        result['clears'] = clears;
        result['n'] = n;
        result['used'] = used;
        say(
          'robust: $clears/$n clear with error yaw $yawError deg, power '
          '$powerError',
        );

      case 'next':
        final prefix = parseShots(env('SHOTS'));
        final n = envInt('N', 5);
        final shard = envInt('SHARD', 0);
        final shards = envInt('SHARDS', 1);
        final yawError = envDouble('YAW_ERR', 0.25);
        final powerError = envDouble('POWER_ERR', 0.004);
        final pitches = env(
          'PITCHES',
          '20',
        ).split(';').map(double.parse).toList();
        final before = await playAims(spec, prefix);
        final seen = <String>{};
        final options = <SlingAim>[];
        for (final target in before.state) {
          for (final pitch in pitches) {
            final aim = Sling.aimAt(target, pitchDeg: pitch);
            if (aim == null || aim.yawDeg.abs() > Tuning.maxYawDeg) continue;
            final r = rounded(aim);
            if (seen.add(aimText(r))) options.add(r);
          }
        }
        final ranking = <Map<String, Object?>>[];
        for (var c = 0; c < options.length; c++) {
          if (c % shards != shard) continue;
          final left = <int>[];
          for (var i = 0; i < n; i++) {
            final outcome = await playVariant(
              spec,
              [...prefix, options[c]],
              i,
              yawError: yawError,
              powerError: powerError,
            );
            left.add(outcome.remaining);
          }
          ranking.add({
            'shots': [...prefix, options[c]].map(aimText).join(';'),
            'left': left,
            'worst': left.reduce(math.max),
            'total': left.reduce((a, b) => a + b),
          });
        }
        ranking.sort((a, b) {
          final worst = (a['worst']! as int).compareTo(b['worst']! as int);
          if (worst != 0) return worst;
          return (a['total']! as int).compareTo(b['total']! as int);
        });
        for (final entry in ranking.take(5)) {
          say('${entry['left']}  ${entry['shots']}');
        }
        result['ranking'] = ranking;

      case 'methodical':
        final cap = envInt('CAP', 20);
        final pause = envDouble('WAIT', 0);
        final runner = await LevelRunner.load(withShots(spec, cap));
        final aims = <SlingAim>[];
        final kills = <int>[];
        while (runner.sim.phase == SimPhase.ready) {
          if (pause > 0) await runner.advance(pause);
          final target = runner.sim.villagers
              .firstWhere((v) => v.isStanding)
              .position;
          final aim = rounded(
            aimFor(target, Tuning.defaultPitchDeg) ??
                SlingAim(
                  yawDeg: math.atan2(target.x, -target.z) * 180 / math.pi,
                  pitchDeg: 40,
                  power: 1,
                ),
          );
          final shot = await runner.fireAim(aim);
          say(shot);
          aims.add(aim);
          kills.add(shot.knockouts.length);
        }
        result['won'] = runner.sim.phase == SimPhase.won;
        result['shots'] = aims.map(aimText).join(';');
        result['length'] = aims.length;
        result['kills'] = kills;
        say(
          'methodical ${spec.id}: ${runner.sim.phase.name} in ${aims.length} '
          'rocks, kills $kills: ${aims.map(aimText).join(';')}',
        );
        runner.dispose();

      case 'careless':
        final n = envInt('N', 40);
        final cap = envInt('CAP', 16);
        final yawError = envDouble('YAW_ERR', 1.0);
        final powerError = envDouble('POWER_ERR', 0.02);
        final rng = math.Random(envInt('SEED', 1));
        final needed = <int>[];
        final games = <Map<String, Object?>>[];
        for (var game = 0; game < n; game++) {
          final runner = await LevelRunner.load(withShots(spec, cap));
          final aims = <SlingAim>[];
          final kills = <int>[];
          while (runner.sim.phase == SimPhase.ready) {
            final sim = runner.sim;
            final standing = [
              for (final v in sim.villagers)
                if (v.isStanding) v.position,
            ];
            final blocks = [
              for (final b in sim.blocks)
                if (b.alive) b.position,
            ];
            if (standing.isEmpty) break;
            final target = rng.nextDouble() < 0.75 || blocks.isEmpty
                ? standing[rng.nextInt(standing.length)]
                : blocks[rng.nextInt(blocks.length)];
            final pitch = rng.nextDouble() < 0.8
                ? Tuning.defaultPitchDeg
                : const [12.0, 28.0, 36.0][rng.nextInt(3)];
            final exact =
                aimFor(target, pitch) ??
                SlingAim(
                  yawDeg: math.atan2(target.x, -target.z) * 180 / math.pi,
                  pitchDeg: 40,
                  power: 1,
                );
            final aim = jitter(exact, rng, yaw: yawError, power: powerError);
            final shot = await runner.fireAim(aim);
            aims.add(aim);
            kills.add(shot.knockouts.length);
          }
          final won = runner.sim.phase == SimPhase.won;
          final used = won ? aims.length : cap + 1;
          needed.add(used);
          games.add({
            'won': won,
            'used': used,
            'kills': kills,
            'aims': aims.map(aimText).join(';'),
          });
          say(
            'game ${game + 1}: '
            '${won ? 'cleared in ${aims.length}' : 'NOT cleared in $cap'} '
            'kills $kills',
          );
          runner.dispose();
        }
        final sorted = [...needed]..sort();
        int pct(double p) =>
            sorted[((sorted.length - 1) * p).round().clamp(0, n - 1)];
        final histogram = <int, int>{};
        for (final v in needed) {
          histogram[v] = (histogram[v] ?? 0) + 1;
        }
        result['needed'] = needed;
        result['games'] = games;
        result['median'] = pct(0.5);
        result['p80'] = pct(0.8);
        result['p90'] = pct(0.9);
        result['min'] = sorted.first;
        result['histogram'] = {
          for (final k in histogram.keys.toList()..sort()) '$k': histogram[k],
        };
        say(
          'careless ${spec.id}: n $n, min ${sorted.first}, median '
          '${pct(0.5)}, p80 ${pct(0.8)}, p90 ${pct(0.9)}, histogram '
          '${result['histogram']} (${cap + 1} means not cleared)',
        );

      case 'best':
        final beam = envInt('BEAM', 4);
        final maxDepth = envInt('DEPTH', 6);
        final shard = envInt('SHARD', 0);
        final shards = envInt('SHARDS', 1);
        final pitches = env(
          'PITCHES',
          '12;20;30',
        ).split(';').map(double.parse).toList();
        var evaluations = 0;

        List<SlingAim> candidates(List<vm.Vector3> state) {
          final seen = <String>{};
          final list = <SlingAim>[];
          for (final target in state) {
            for (final pitch in pitches) {
              final aim = Sling.aimAt(target, pitchDeg: pitch);
              if (aim == null || aim.yawDeg.abs() > Tuning.maxYawDeg) continue;
              final r = rounded(aim);
              if (seen.add(aimText(r))) list.add(r);
            }
          }
          return list;
        }

        int compare(Outcome a, Outcome b) {
          if (a.remaining != b.remaining) return a.remaining - b.remaining;
          return (b.displaced + 2 * b.broken) - (a.displaced + 2 * a.broken);
        }

        final start = await playAims(spec, const []);
        var frontier = <Outcome>[start];
        final wins = <Outcome>[];
        final depthBest = <String>[];
        final minDepth = envInt('MIN_DEPTH', 0);
        for (
          var depth = 1;
          depth <= maxDepth && (wins.isEmpty || depth <= minDepth);
          depth++
        ) {
          final next = <Outcome>[];
          for (final node in frontier) {
            var options = candidates(node.state);
            if (depth == 1 && shards > 1) {
              options = [
                for (var i = 0; i < options.length; i++)
                  if (i % shards == shard) options[i],
              ];
            }
            for (final aim in options) {
              final outcome = await playAims(spec, [...node.aims, aim]);
              evaluations++;
              if (outcome.won) {
                wins.add(outcome);
                say('WIN depth $depth: ${outcome.line}');
              } else {
                next.add(outcome);
              }
            }
          }
          next.sort(compare);
          // Keep the best few, skipping ones that did the same damage in the
          // same way (same kills per shot and displaced count).
          final kept = <Outcome>[];
          final seen = <String>{};
          for (final outcome in next) {
            final key =
                '${outcome.killsPerShot}/${outcome.displaced}/${outcome.broken}';
            if (!seen.add(key)) continue;
            kept.add(outcome);
            if (kept.length >= beam) break;
          }
          frontier = kept;
          for (final k in kept) {
            say('depth $depth keep: ${k.line}');
          }
          depthBest.add(kept.isEmpty ? 'win' : kept.first.line);
          say(
            'depth $depth done: ${next.length} tried, ${wins.length} wins, '
            '$evaluations evaluations, ${watch.elapsed.inSeconds}s',
          );
          if (frontier.isEmpty) break;
        }
        result['wins'] = [
          for (final w in wins)
            {
              'shots': w.aims.map(aimText).join(';'),
              'length': w.aims.length,
              'kills': w.killsPerShot,
              'displaced': w.displaced,
            },
        ];
        result['depthBest'] = depthBest;
        result['evaluations'] = evaluations;
        result['bestLength'] = wins.isEmpty ? null : wins.first.aims.length;

      default:
        fail('unknown MODE "$mode"');
    }
    result['seconds'] = watch.elapsedMilliseconds / 1000;
    save();
  });
}
