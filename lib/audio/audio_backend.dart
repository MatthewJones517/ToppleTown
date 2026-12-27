/// The seam between the game's sound rules and the engine that makes sound.
///
/// [SoloudGameAudio] decides what to play (variation, gain, limiting); an
/// [AudioBackend] only loads clips and moves voices. The real one is
/// `SoloudBackend`; tests use a fake, so they need no audio device.
library;

import 'package:vector_math/vector_math.dart' as vm;

/// The mix groups. Every sound plays on [world], [ui] or [music], and all
/// three run through [master].
enum AudioChannel {
  /// Everything. Master volume, mute and pause-all act here.
  master,

  /// Gameplay sound: impacts, voices, the rock, the ambience.
  world,

  /// Interface sound: blips, stars, score ticks, win and fail stings. Keeps
  /// playing while [world] is paused.
  ui,

  /// The music bed.
  music,
}

/// One playback. Every call on a voice that has ended is a safe no-op.
abstract interface class BackendVoice {
  /// False once the sound finished or was stopped. Must be cheap: it is read
  /// on the game loop.
  bool get isPlaying;

  /// Moves the gain to [to] over [duration] inside the audio engine.
  void fadeVolume(double to, Duration duration);

  /// Moves the playback rate to [to] over [duration] inside the audio engine.
  void fadePitch(double to, Duration duration);

  /// Fades to silence over [duration], then ends the voice.
  void fadeOut(Duration duration);
}

abstract interface class AudioBackend {
  /// Starts the audio engine. Throws when there is no usable audio output.
  Future<void> init();

  /// Decodes the asset [assetKey] into memory and returns a handle for the
  /// play calls. Throws when the asset is missing or cannot be decoded.
  Future<Object> loadClip(String assetKey);

  /// Plays [clip] once. With a [position] the sound is placed in the world,
  /// otherwise it plays flat. Returns null when no voice could be started.
  BackendVoice? playOneShot(
    Object clip, {
    required AudioChannel channel,
    required double volume,
    required double pitch,
    vm.Vector3? position,
  });

  /// Plays [clip] flat and looping until the voice is faded out, rising from
  /// silence to [volume] over [fadeIn].
  BackendVoice? playLoop(
    Object clip, {
    required AudioChannel channel,
    required double volume,
    required double pitch,
    required Duration fadeIn,
  });

  /// Where the ears are. Called once per frame; must be cheap.
  void setListener(vm.Vector3 position, vm.Vector3 forward);

  /// Moves the gain of [channel] to [volume] over [fade].
  void setVolume(AudioChannel channel, double volume, Duration fade);

  /// Pauses or resumes everything on [channel].
  void setPaused(AudioChannel channel, bool paused);

  /// Voices the engine is mixing right now, for diagnostics.
  int get activeVoiceCount;

  /// Stops everything and releases the engine.
  void dispose();
}
