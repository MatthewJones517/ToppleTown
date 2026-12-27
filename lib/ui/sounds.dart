/// Interface sounds and the mute switch.
library;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:vector_math/vector_math.dart' as vm;

import '../game/contract/audio.dart';

/// Wraps any [GameAudio] with a mute switch, because the audio contract has
/// none. Give the same gate to the game and to the interface and the menu's
/// mute button silences both.
class MuteGate implements GameAudio {
  MuteGate(this.inner, {bool muted = false}) : muted = ValueNotifier(muted) {
    this.muted.addListener(_applyLoops);
  }

  final GameAudio inner;
  final ValueNotifier<bool> muted;
  final Map<SfxLoop, ({double volume, double pitch})> _loops = {};

  void _applyLoops() {
    for (final entry in _loops.entries) {
      inner.setLoop(
        entry.key,
        volume: muted.value ? 0 : entry.value.volume,
        pitch: entry.value.pitch,
      );
    }
  }

  @override
  Future<void> load() => inner.load();

  @override
  void play(
    Sfx sfx, {
    double volume = 1,
    double pitch = 1,
    vm.Vector3? position,
  }) {
    if (muted.value) return;
    inner.play(sfx, volume: volume, pitch: pitch, position: position);
  }

  @override
  void setLoop(SfxLoop loop, {required double volume, double pitch = 1}) {
    _loops[loop] = (volume: volume, pitch: pitch);
    inner.setLoop(loop, volume: muted.value ? 0 : volume, pitch: pitch);
  }

  @override
  void setListener(vm.Vector3 position, vm.Vector3 forward) =>
      inner.setListener(position, forward);

  @override
  void dispose() {
    muted.removeListener(_applyLoops);
    muted.dispose();
    inner.dispose();
  }
}

/// What interface widgets use to make noise.
class UiSounds {
  UiSounds(this._audio, this.muted);

  final GameAudio _audio;

  /// True when the player has switched sound off.
  final ValueListenable<bool> muted;

  void play(Sfx sfx, {double volume = 1, double pitch = 1}) {
    if (muted.value) return;
    _audio.play(sfx, volume: volume, pitch: pitch);
  }

  void click() => play(Sfx.uiClick);
  void back() => play(Sfx.uiBack);
  void hover() => play(Sfx.uiHover, volume: 0.5);
}

class UiSoundScope extends InheritedWidget {
  const UiSoundScope({super.key, required this.sounds, required super.child});

  final UiSounds sounds;

  static final UiSounds _silent = UiSounds(
    const SilentAudio(),
    ValueNotifier(false),
  );

  /// The sounds for this subtree, or a silent stand-in when there is no
  /// scope (isolated widget tests).
  static UiSounds of(BuildContext context) {
    final scope = context.getInheritedWidgetOfExactType<UiSoundScope>();
    return scope?.sounds ?? _silent;
  }

  @override
  bool updateShouldNotify(UiSoundScope oldWidget) => sounds != oldWidget.sounds;
}
