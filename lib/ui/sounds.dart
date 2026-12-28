/// Interface sounds and the mute switch.
library;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:vector_math/vector_math.dart' as vm;

import '../game/contract/audio.dart';

/// Wraps any [GameAudio] with a mute switch, because the audio contract has
/// none. Give the same gate to the game and to the interface and the menu's
/// mute button silences both.
///
/// When the player behind [inner] can silence its own output, pass that as
/// [silence]: the music and the other loops then play on unheard and come
/// back exactly where they are. Without it the gate can only turn each loop
/// down to nothing, which stops it, and turning the sound back on starts
/// the music again from its first bar.
class MuteGate implements GameAudio {
  MuteGate(this.inner, {bool muted = false, this.silence})
    : muted = ValueNotifier(muted) {
    this.muted.addListener(_onMutedChanged);
    if (muted) silence?.call(true);
  }

  final GameAudio inner;
  final ValueNotifier<bool> muted;

  /// Silences (true) or restores (false) everything [inner] plays.
  final void Function(bool muted)? silence;

  /// What the game last asked of each loop. Only kept when there is no
  /// [silence], so the loops can be turned back up to it after a mute.
  final Map<SfxLoop, ({double volume, double pitch})> _requestedLoops = {};

  void _onMutedChanged() {
    final silence = this.silence;
    if (silence != null) {
      silence(muted.value);
      return;
    }
    for (final MapEntry(key: loop, value: requested)
        in _requestedLoops.entries) {
      inner.setLoop(
        loop,
        volume: muted.value ? 0 : requested.volume,
        pitch: requested.pitch,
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
    final mutesAtTheOutput = silence != null;
    if (mutesAtTheOutput) {
      inner.setLoop(loop, volume: volume, pitch: pitch);
      return;
    }
    _requestedLoops[loop] = (volume: volume, pitch: pitch);
    inner.setLoop(loop, volume: muted.value ? 0 : volume, pitch: pitch);
  }

  @override
  void setListener(vm.Vector3 position, vm.Vector3 forward) =>
      inner.setListener(position, forward);

  @override
  void dispose() {
    muted.removeListener(_onMutedChanged);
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

/// Hands [UiSounds] down the widget tree.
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
