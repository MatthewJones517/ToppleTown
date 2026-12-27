// Recorded ways through each launch level, found with
// tools/levels/level_search.dart and replayed by levels_test.dart.
//
// The headless simulation repeats itself exactly, so these are not flaky.
// They do depend on the level layouts and on lib/game/tuning.dart; when
// either changes, find new ones ("next" builds a sequence rock by rock that
// survives small aiming error, "best" looks for the shortest):
//
//   LEVEL=keep MODE=next SHOTS= flutter test tools/levels/level_search.dart
//   LEVEL=keep MODE=best flutter test tools/levels/level_search.dart

import '../support/level_runner.dart';

class LevelSolutions {
  const LevelSolutions({required this.threeStar, this.reliable, this.best});

  /// Clears the level within its three-star threshold, at the default
  /// elevation, whether the player shoots at once or takes six seconds
  /// over every rock.
  final List<SlingAim> threeStar;

  /// Clears the level in every variant the search tried (24: small aiming
  /// error, pauses of any length). Left out when [threeStar] already does.
  final List<SlingAim>? reliable;

  /// The shortest clearance the search found, when it is shorter than
  /// [threeStar]. It works as recorded and is not expected to survive
  /// aiming error.
  final List<SlingAim>? best;
}

SlingAim _aim(double yaw, double pitch, double power) =>
    SlingAim(yawDeg: yaw, pitchDeg: pitch, power: power);

final Map<String, LevelSolutions> solutions = {
  // The left-hand floor plank: it is knocked off its posts and the upper
  // room comes down, taking all three with it. Clears in 22 of 24 variants.
  'first_fling': LevelSolutions(threeStar: [_aim(-3.38, 20, 0.380)]),

  // The outer pillar of the left tower's second storey: the left tower
  // folds and the right one, with the keystone on its inner end, follows it
  // down. Clears in 24 of 24 variants.
  'tipsy_towers': LevelSolutions(threeStar: [_aim(-5.20, 20, 0.506)]),

  // The fireworks on the right-hand roof, then the ones in the kiosk.
  // Clears in 24 of 24 variants.
  'glasshouse': LevelSolutions(
    threeStar: [_aim(9.64, 20, 0.519), _aim(-7.43, 20, 0.432)],
  ),

  'keep': LevelSolutions(
    // The lookout, the king's tower, the jester on his diving board, the
    // farmer in the hut, the knight in the gate, and one more for the guard
    // tower at the back. The three-star threshold is six rocks: the first
    // five alone cleared in under half the variants, and stopped clearing
    // once the slingshot was handed back sooner between rocks.
    threeStar: [
      _aim(18.02, 20, 0.429),
      _aim(-1.42, 20, 0.848),
      _aim(9.18, 20, 0.751),
      _aim(-15.67, 20, 0.415),
      _aim(0, 20, 0.639),
      _aim(-3.85, 20, 0.782),
    ],
    // The same six. Cleared in 24 of 24 variants when recorded.
    reliable: [
      _aim(18.02, 20, 0.429),
      _aim(-1.42, 20, 0.848),
      _aim(9.18, 20, 0.751),
      _aim(-15.67, 20, 0.415),
      _aim(0, 20, 0.639),
      _aim(-3.85, 20, 0.782),
    ],
    // Four rocks: the lookout, a lob through the guard tower into the
    // king's spire that takes three at once, the guard hut, the jester.
    // Clears in 2 of 24 variants: the exact ones.
    best: [
      _aim(18.02, 20, 0.429),
      _aim(-2.31, 30, 0.581),
      _aim(-13.45, 20, 0.429),
      _aim(7.28, 20, 0.704),
    ],
  ),
};
