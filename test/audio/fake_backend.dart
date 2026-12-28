import 'dart:math' as math;

import 'package:topple_town/audio/audio_backend.dart';
import 'package:topple_town/audio/soloud_game_audio.dart';
import 'package:vector_math/vector_math.dart' as vm;

/// One fade a [FakeVoice] was asked for: where to, and over how long.
typedef RecordedFade = ({double target, Duration duration});

/// The base name of an asset: `assets/audio/poof.ogg` gives `poof`.
String baseNameOfAsset(String assetKey) =>
    assetKey.split('/').last.replaceAll('.ogg', '');

/// A voice that records what was done to it.
class FakeVoice implements BackendVoice {
  FakeVoice({
    required this.asset,
    required this.channel,
    required this.volume,
    required this.pitch,
    this.position,
    this.looping = false,
    this.fadeIn = Duration.zero,
  });

  final String asset;
  final AudioChannel channel;
  double volume;
  double pitch;
  final vm.Vector3? position;
  final bool looping;
  final Duration fadeIn;

  bool playing = true;
  Duration? fadedOutOver;
  final List<RecordedFade> volumeFades = [];
  final List<RecordedFade> pitchFades = [];

  @override
  bool get isPlaying => playing;

  @override
  void fadeVolume(double to, Duration duration) {
    volume = to;
    volumeFades.add((target: to, duration: duration));
  }

  @override
  void fadePitch(double to, Duration duration) {
    pitch = to;
    pitchFades.add((target: to, duration: duration));
  }

  @override
  void fadeOut(Duration duration) {
    fadedOutOver = duration;
    playing = false;
  }

  /// The sound reached its end.
  void finish() => playing = false;
}

/// An [AudioBackend] with no audio device behind it.
class FakeBackend implements AudioBackend {
  FakeBackend({
    this.initError,
    this.initNeverCompletes = false,
    this.missing = const {},
  });

  /// Thrown by [init] when set.
  final Object? initError;
  final bool initNeverCompletes;

  /// Base names (without directory or extension) whose load throws.
  final Set<String> missing;

  /// Makes every play, loop, listener, volume and pause call throw.
  bool throwOnUse = false;

  bool initialized = false;
  bool disposed = false;
  final List<String> loaded = [];
  final List<FakeVoice> oneShots = [];
  final List<FakeVoice> loops = [];
  final Map<AudioChannel, double> volumes = {};
  final Map<AudioChannel, bool> paused = {};
  int listenerCalls = 0;
  vm.Vector3? listenerPosition;
  vm.Vector3? listenerForward;

  /// Voice-level calls of every kind, to count what a frame costs.
  int get voiceCalls => [...oneShots, ...loops].fold(
    0,
    (sum, voice) => sum + voice.volumeFades.length + voice.pitchFades.length,
  );

  void _throwIfBroken() {
    if (throwOnUse) throw StateError('backend broke');
  }

  /// Lets every one-shot voice reach its end.
  void finishAllOneShots() {
    for (final voice in oneShots) {
      voice.finish();
    }
  }

  @override
  Future<void> init() async {
    if (initNeverCompletes) await Future<void>.delayed(const Duration(days: 1));
    if (initError != null) throw initError!;
    initialized = true;
  }

  @override
  Future<Object> loadClip(String assetKey) async {
    final isMissing = missing.contains(baseNameOfAsset(assetKey));
    if (isMissing) throw StateError('no asset $assetKey');
    loaded.add(assetKey);
    return assetKey;
  }

  @override
  BackendVoice? playOneShot(
    Object clip, {
    required AudioChannel channel,
    required double volume,
    required double pitch,
    vm.Vector3? position,
  }) {
    _throwIfBroken();
    final voice = FakeVoice(
      asset: clip as String,
      channel: channel,
      volume: volume,
      pitch: pitch,
      position: position,
    );
    oneShots.add(voice);
    return voice;
  }

  @override
  BackendVoice? playLoop(
    Object clip, {
    required AudioChannel channel,
    required double volume,
    required double pitch,
    required Duration fadeIn,
  }) {
    _throwIfBroken();
    final voice = FakeVoice(
      asset: clip as String,
      channel: channel,
      volume: volume,
      pitch: pitch,
      looping: true,
      fadeIn: fadeIn,
    );
    loops.add(voice);
    return voice;
  }

  @override
  void setListener(vm.Vector3 position, vm.Vector3 forward) {
    _throwIfBroken();
    listenerCalls++;
    listenerPosition = position;
    listenerForward = forward;
  }

  @override
  void setVolume(AudioChannel channel, double volume, Duration fade) {
    _throwIfBroken();
    volumes[channel] = volume;
  }

  @override
  void setPaused(AudioChannel channel, bool paused) {
    _throwIfBroken();
    this.paused[channel] = paused;
  }

  @override
  int get activeVoiceCount =>
      [...oneShots, ...loops].where((voice) => voice.playing).length;

  @override
  void dispose() => disposed = true;
}

/// A [SoloudGameAudio] over a [FakeBackend], with a clock the test moves.
class AudioRig {
  AudioRig({FakeBackend? backend, int seed = 7, Duration? initTimeout})
    : backend = backend ?? FakeBackend() {
    audio = SoloudGameAudio(
      backend: this.backend,
      random: math.Random(seed),
      clock: () => now,
      log: logs.add,
      initTimeout: initTimeout ?? const Duration(seconds: 10),
    );
  }

  final FakeBackend backend;
  late final SoloudGameAudio audio;
  final List<String> logs = [];
  Duration now = const Duration(seconds: 1);

  void advance(int milliseconds) => now += Duration(milliseconds: milliseconds);

  static Future<AudioRig> loaded({FakeBackend? backend, int seed = 7}) async {
    final rig = AudioRig(backend: backend, seed: seed);
    await rig.audio.load();
    return rig;
  }

  /// The file name (no directory or extension) each one-shot voice played.
  List<String> get playedFiles => [
    for (final voice in backend.oneShots) baseNameOfAsset(voice.asset),
  ];
}
