/// The level registry.
///
/// The four launch levels live in lib/game/levels, one file each, written
/// with the small [LevelBuilder] kit. Every block starts exactly in contact
/// with what it rests on (no gaps, no overlaps), which is what keeps a
/// level still; test/levels proves it for each of them, together with a
/// recorded solution.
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
  static List<LevelSpec> all() => [firstFling(), tipsyTowers()];

  /// Levels still being designed: loadable by the search tool, not played.
  static List<LevelSpec> drafts() => [
    tipsy_towers.tipsyTowers(variant: 1),
    tipsy_towers.tipsyTowers(variant: 2),
    tipsy_towers.tipsyTowers(variant: 3),
    tipsy_towers.tipsyTowers(variant: 4),
    glasshouse.glasshouse(),
    keep.keepOfTheVeryTallKing(),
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

  /// Level 2. Two tall towers joined by a plank.
  static LevelSpec tipsyTowers() => tipsy_towers.tipsyTowers();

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
