// Level search: plays a level many times with the headless runner to find
// out how hard it is. Not a test (the name keeps it out of plain
// "flutter test"); run it on purpose:
//
//   LEVEL=first_fling MODE=careless N=60 SEED=1 OUT=out.json \
//       flutter test tools/levels/level_search.dart
//
// Environment:
//   LEVEL   level id (default: the first registry level)
//   MODE    stability  untouched for SECONDS (default 20): drift, sleep, hurt
//           careless   N games by a sloppy but on-target player: each rock
//                      is aimed at a random standing villager (sometimes a
//                      random block) with aiming error, mostly at the
//                      default elevation. Reports the rocks needed.
//           best       beam search for the shortest clearing sequence. Each
//                      step tries a rock at every villager and block at a
//                      few elevations. SHARD/SHARDS split the first rock.
//           play       fire SHOTS ("yaw/pitch/power;yaw/pitch/power") and
//                      print every report. REPEAT plays it again to check
//                      the simulation repeats itself.
//           robust     play SHOTS N times with small aiming error added and
//                      report how often it still clears within its length
//                      (+EXTRA rocks).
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

String env(String name, [String fallback = '']) =>
    Platform.environment[name] ?? fallback;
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
  final all = [...Levels.all(), ...Levels.drafts(), ...extras];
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

Future<Outcome> playAims(LevelSpec spec, List<SlingAim> aims) async {
  final runner = await LevelRunner.load(withShots(spec, 30));
  try {
    final shots = <ShotReport>[];
    for (final aim in aims) {
      if (runner.sim.phase != SimPhase.ready) break;
      shots.add(await runner.fireAim(aim));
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

void main() {
  final spec = findLevel(env('LEVEL'));
  final mode = env('MODE', 'careless');
  final out = env('OUT');
  final result = <String, Object?>{'level': spec.id, 'mode': mode};

  void say(Object line) {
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

      case 'robust':
        final aims = parseShots(env('SHOTS'));
        final n = envInt('N', 30);
        final extra = envInt('EXTRA', 0);
        final yawError = envDouble('YAW_ERR', 0.25);
        final powerError = envDouble('POWER_ERR', 0.004);
        final rng = math.Random(envInt('SEED', 1));
        var clears = 0;
        final used = <int>[];
        for (var i = 0; i < n; i++) {
          final tried = [
            for (final aim in aims)
              jitter(aim, rng, yaw: yawError, power: powerError),
          ];
          final outcome = await playAims(spec, tried);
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
        for (var depth = 1; depth <= maxDepth && wins.isEmpty; depth++) {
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
