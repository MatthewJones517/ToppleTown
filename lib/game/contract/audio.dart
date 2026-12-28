/// The seam between the simulation and whatever plays sound. The game calls
/// this; the default [SilentAudio] does nothing, so sound can never block
/// gameplay work.
library;

import 'package:vector_math/vector_math.dart' as vm;

/// One-shot sounds. [files] are base names under assets/audio (no
/// extension); when there are several, the player picks one at random.
enum Sfx {
  slingStretch(['sling_stretch']),
  slingRelease(['sling_release']),
  impactWood(['impact_wood_1', 'impact_wood_2', 'impact_wood_3']),
  impactStone(['impact_stone_1', 'impact_stone_2', 'impact_stone_3']),
  impactGround(['impact_ground_1', 'impact_ground_2']),
  glassBreak(['glass_break_1', 'glass_break_2']),
  villagerScared(['villager_scared_1', 'villager_scared_2']),
  villagerOuch([
    'villager_ouch_1',
    'villager_ouch_2',
    'villager_ouch_3',
    'villager_ouch_4',
  ]),
  poof(['poof']),
  explosion(['explosion']),
  uiClick(['ui_click']),
  uiHover(['ui_hover']),
  uiBack(['ui_back']),
  star1(['star_1']),
  star2(['star_2']),
  star3(['star_3']),
  scoreTick(['score_tick']),
  levelWin(['level_win']),
  levelFail(['level_fail']);

  const Sfx(this.files);
  final List<String> files;
}

/// Looping beds. Base names under assets/audio.
enum SfxLoop {
  rockWhoosh('rock_whoosh'),
  ambientMeadow('ambient_meadow'),
  music('music_loop');

  const SfxLoop(this.file);
  final String file;
}

abstract interface class GameAudio {
  Future<void> load();

  /// Plays a one-shot. [volume] 0 to 1, [pitch] is a playback-rate
  /// multiplier, [position] makes it positional when given.
  void play(
    Sfx sfx, {
    double volume = 1,
    double pitch = 1,
    vm.Vector3? position,
  });

  /// Starts or retunes a loop; a [volume] of 0 stops it.
  void setLoop(SfxLoop loop, {required double volume, double pitch = 1});

  /// Where the listener (camera) is, once per frame.
  void setListener(vm.Vector3 position, vm.Vector3 forward);

  void dispose();
}

class SilentAudio implements GameAudio {
  const SilentAudio();

  @override
  Future<void> load() async {}

  @override
  void play(
    Sfx sfx, {
    double volume = 1,
    double pitch = 1,
    vm.Vector3? position,
  }) {}

  @override
  void setLoop(SfxLoop loop, {required double volume, double pitch = 1}) {}

  @override
  void setListener(vm.Vector3 position, vm.Vector3 forward) {}

  @override
  void dispose() {}
}
