/// Scoring rules. Fewer shots is the whole game: most of a good score is the
/// unused-shot bonus, and stars depend only on shots used.
library;

import 'level_spec.dart';

abstract final class Scoring {
  /// Each little person knocked out.
  static const int villagerKnockedOut = 500;

  /// Each glass block shattered.
  static const int glassBroken = 100;

  /// Each TNT crate set off.
  static const int tntDetonated = 150;

  /// Flat bonus for clearing the level.
  static const int levelClear = 1000;

  /// Bonus for each rock left over after a clear.
  static const int unusedShot = 2000;

  /// Extra bonus for clearing the level with the very first rock.
  static const int holeInOne = 3000;

  /// Stars for a cleared level: 3, 2 or 1. A level that was not cleared
  /// earns 0.
  static int stars(
    LevelSpec level, {
    required int shotsUsed,
    required bool cleared,
  }) {
    if (!cleared) return 0;
    if (shotsUsed <= level.threeStarShots) return 3;
    if (shotsUsed <= level.twoStarShots) return 2;
    return 1;
  }

  /// Bonus added when the level is cleared with [shotsUsed] rocks.
  static int clearBonus(LevelSpec level, {required int shotsUsed}) {
    final unused = (level.maxShots - shotsUsed).clamp(0, level.maxShots);
    return levelClear + unused * unusedShot + (shotsUsed == 1 ? holeInOne : 0);
  }
}
