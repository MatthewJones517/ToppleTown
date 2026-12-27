/// The seam between the simulation (lib/game) and the Flutter interface
/// (lib/ui). The UI reads [GameController.hud], listens to
/// [GameController.events] and calls the command methods; it never touches
/// the scene.
library;

import 'dart:ui' show Offset;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show Widget;

import 'catalog.dart';

enum GamePhase {
  /// Assets and scene are loading; see [HudState.loadingProgress].
  loading,

  /// No level is being played; the scene is a live backdrop for menus.
  menu,

  /// A level was just started and the camera is flying over the structure.
  /// Input is ignored until it lands behind the slingshot.
  intro,

  /// A rock is in the pouch and the player may pull and release.
  aiming,

  /// A rock is in the air or still doing damage.
  flying,

  /// The rock is spent; waiting for the structure to come to rest before
  /// the next rock is loaded or the level is decided.
  settling,

  /// Every little person is out. [HudState.result] is set.
  won,

  /// Out of rocks with survivors. [HudState.result] is set.
  lost,
}

/// One line of the end-of-level score breakdown.
@immutable
class ScoreLine {
  const ScoreLine(this.label, this.points);
  final String label;
  final int points;
}

@immutable
class LevelResult {
  const LevelResult({
    required this.levelIndex,
    required this.cleared,
    required this.shotsUsed,
    required this.shotsAllowed,
    required this.villagersDown,
    required this.villagersTotal,
    required this.score,
    required this.stars,
    required this.breakdown,
  });

  final int levelIndex;
  final bool cleared;
  final int shotsUsed;
  final int shotsAllowed;
  final int villagersDown;
  final int villagersTotal;

  /// Final score including the clear bonus.
  final int score;

  /// 0 when not cleared, otherwise 1 to 3.
  final int stars;

  /// Sums to [score].
  final List<ScoreLine> breakdown;
}

/// Static facts about a level for menus and the HUD.
@immutable
class LevelInfo {
  const LevelInfo({
    required this.index,
    required this.id,
    required this.name,
    required this.tagline,
    required this.maxShots,
    required this.threeStarShots,
    required this.twoStarShots,
    required this.villagerCount,
  });

  final int index;
  final String id;
  final String name;
  final String tagline;
  final int maxShots;
  final int threeStarShots;
  final int twoStarShots;
  final int villagerCount;
}

/// Immutable snapshot of everything the HUD shows. The game publishes a new
/// one whenever any field changes.
@immutable
class HudState {
  const HudState({
    this.phase = GamePhase.loading,
    this.loadingProgress = 0,
    this.levelIndex = 0,
    this.levelName = '',
    this.shotsUsed = 0,
    this.shotsAllowed = 0,
    this.villagersRemaining = 0,
    this.villagersTotal = 0,
    this.score = 0,
    this.pull = 0,
    this.paused = false,
    this.result,
    this.loadError,
  });

  final GamePhase phase;

  /// 0 to 1 while [phase] is [GamePhase.loading].
  final double loadingProgress;

  final int levelIndex;
  final String levelName;
  final int shotsUsed;
  final int shotsAllowed;
  final int villagersRemaining;
  final int villagersTotal;

  /// Running score for the current level, before the clear bonus.
  final int score;

  /// How far the sling is drawn, 0 to 1. 0 when not pulling.
  final double pull;

  final bool paused;

  /// Set when [phase] is [GamePhase.won] or [GamePhase.lost].
  final LevelResult? result;

  /// Set when loading failed, to what went wrong. [phase] stays
  /// [GamePhase.loading]: there is no game to go on to.
  final String? loadError;

  int get shotsRemaining => shotsAllowed - shotsUsed;

  HudState copyWith({
    GamePhase? phase,
    double? loadingProgress,
    int? levelIndex,
    String? levelName,
    int? shotsUsed,
    int? shotsAllowed,
    int? villagersRemaining,
    int? villagersTotal,
    int? score,
    double? pull,
    bool? paused,
    LevelResult? result,
    bool clearResult = false,
    String? loadError,
  }) {
    return HudState(
      phase: phase ?? this.phase,
      loadingProgress: loadingProgress ?? this.loadingProgress,
      levelIndex: levelIndex ?? this.levelIndex,
      levelName: levelName ?? this.levelName,
      shotsUsed: shotsUsed ?? this.shotsUsed,
      shotsAllowed: shotsAllowed ?? this.shotsAllowed,
      villagersRemaining: villagersRemaining ?? this.villagersRemaining,
      villagersTotal: villagersTotal ?? this.villagersTotal,
      score: score ?? this.score,
      pull: pull ?? this.pull,
      paused: paused ?? this.paused,
      result: clearResult ? null : (result ?? this.result),
      loadError: loadError ?? this.loadError,
    );
  }
}

/// Momentary happenings the UI may want to decorate (floating score text,
/// a banner, a flash). [screenPosition] is in logical pixels in the
/// coordinate space of the widget returned by [GameController.buildView],
/// or null when the spot is off screen.
sealed class GameEvent {
  const GameEvent();
}

class ShotFired extends GameEvent {
  const ShotFired({required this.shotNumber, required this.power});

  /// 1 for the first rock of the level.
  final int shotNumber;

  /// Launch strength, 0 to 1.
  final double power;
}

class VillagerKnockedOut extends GameEvent {
  const VillagerKnockedOut({
    required this.kind,
    required this.points,
    required this.remaining,
    this.screenPosition,
  });

  final VillagerKind kind;
  final int points;
  final int remaining;
  final Offset? screenPosition;
}

class BlockDestroyed extends GameEvent {
  const BlockDestroyed({
    required this.material,
    required this.points,
    this.screenPosition,
  });

  final BlockMaterial material;
  final int points;
  final Offset? screenPosition;
}

/// The interface the UI programs against. Implemented by the game; the UI
/// keeps a fake implementation for previews and widget tests.
abstract interface class GameController {
  ValueListenable<HudState> get hud;

  /// Broadcast stream.
  Stream<GameEvent> get events;

  /// All levels in play order. Available once [GamePhase.loading] is over.
  List<LevelInfo> get levels;

  /// The 3D view with its own pointer handling for aiming. The UI stacks
  /// its HUD above this and lets pointer events it does not consume fall
  /// through.
  Widget buildView();

  /// Loads and starts [index] from scratch (intro, then aiming).
  void startLevel(int index);

  /// Restarts the level being played.
  void restartLevel();

  /// Leaves the current level and returns to [GamePhase.menu].
  void showMenu();

  void setPaused(bool paused);

  void dispose();
}
