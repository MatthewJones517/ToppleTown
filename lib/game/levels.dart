/// The level registry.
///
/// The four launch levels live in lib/game/levels, one file each, written
/// with the small [LevelBuilder] kit. Every block starts exactly in contact
/// with what it rests on (no gaps, no overlaps), which is what keeps a
/// level still; test/levels proves it for each of them, together with
/// recorded solutions, and tools/levels holds the search that the star
/// thresholds come from.
library;

import 'contract/level_spec.dart';
import 'levels/first_fling.dart' as first_fling;
import 'levels/glasshouse.dart' as glasshouse;
import 'levels/keep.dart' as keep;
import 'levels/test_levels.dart' as test_levels;
import 'levels/tipsy_towers.dart' as tipsy_towers;

export 'levels/level_builder.dart';

abstract final class Levels {
  /// All levels in play order.
  static List<LevelSpec> all() => [
    firstFling(),
    tipsyTowers(),
    theGlasshouse(),
    keepOfTheVeryTallKing(),
  ];

  /// Looks a level up by [LevelSpec.id] in [levels] (default [all]).
  static LevelSpec? byId(String id, [List<LevelSpec>? levels]) {
    for (final level in levels ?? all()) {
      if (level.id == id) return level;
    }
    return null;
  }

  /// Level 1. A wide-shouldered wooden house: almost any hit topples it.
  static LevelSpec firstFling() => first_fling.firstFling();

  /// Level 2. Two towers that lean on each other: fell one and the other
  /// follows.
  static LevelSpec tipsyTowers() => tipsy_towers.tipsyTowers();

  /// Level 3. A glass hall between two stone-cornered wings, with two
  /// crates of fireworks.
  static LevelSpec theGlasshouse() => glasshouse.glasshouse();

  /// Level 4. A castle on a rock with an outwork on either side.
  static LevelSpec keepOfTheVeryTallKing() => keep.keepOfTheVeryTallKing();

  // ---------------------------------------------------------- test levels

  /// Three small structures on the ground: a two-storey wooden frame, a
  /// stone stack behind a glass pane, and a slab on glass legs. Not in
  /// [all].
  static LevelSpec testMeadow() => test_levels.testMeadow();

  /// A stone-and-wood tower on a cliff, a lookout on a crate near the edge
  /// and a glass screen. Not in [all].
  static LevelSpec testCliff() => test_levels.testCliff();

  /// A TNT test: two crates under a small wooden deck. Not in [all].
  static LevelSpec testTnt() => test_levels.testTnt();

  /// A stress level of about [blockCount] blocks for frame-rate checks.
  /// Not in [all].
  static LevelSpec stress({int blockCount = 150}) =>
      test_levels.stress(blockCount: blockCount);
}
