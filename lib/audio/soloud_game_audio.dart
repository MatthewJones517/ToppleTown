/// The game's sound, played with SoLoud through flutter_scene_soloud.
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:vector_math/vector_math.dart' as vm;

import '../game/contract/audio.dart';
import 'audio_backend.dart';
import 'audio_mix.dart';
import 'soloud_backend.dart';

/// Where [SoloudGameAudio] is in its life.
enum AudioState {
  /// [SoloudGameAudio.load] has not finished. Every call is silent.
  unloaded,

  /// Loaded and playing.
  ready,

  /// The backend did not start. Every call is silent, forever.
  silent,

  /// [SoloudGameAudio.dispose] was called.
  disposed,
}

/// What happened so far, for the dev harness and for tuning the limits.
class AudioStats {
  /// One-shot voices started.
  int played = 0;

  /// Plays dropped because the same sound started less than its retrigger
  /// interval ago.
  int gated = 0;

  /// Plays inside the retrigger interval that raised the voice that had just
  /// started, because they were louder.
  int boosted = 0;

  /// Voices faded out early to keep a family at its cap.
  int stolen = 0;

  /// Voices cut short by a sound that chokes them (the sling release ends
  /// the stretch).
  int choked = 0;

  /// Plays and loops asked for a sound whose file did not load, or that the
  /// engine could not start.
  int unavailable = 0;

  /// Backend calls that threw. Each kind is logged once.
  int errors = 0;

  int loopStarts = 0;
  int loopStops = 0;

  /// Volume or pitch changes sent to a playing loop.
  int loopRetunes = 0;

  /// setLoop calls that changed nothing audible and cost no engine call.
  int loopSkips = 0;

  /// setLoop calls held back by the retune interval; the latest values are
  /// sent when it has passed.
  int loopDeferred = 0;

  /// The most voices each family held at once, by [SfxFamily.index].
  final List<int> peakVoices = List<int>.filled(SfxFamily.values.length, 0);

  @override
  String toString() =>
      'played $played, gated $gated, boosted $boosted, stolen $stolen, '
      'choked $choked, unavailable $unavailable, errors $errors, loops '
      'started $loopStarts retuned $loopRetunes skipped $loopSkips deferred '
      '$loopDeferred stopped $loopStops';
}

class _LiveVoice {
  _LiveVoice(this.voice, this.sfx);
  final BackendVoice voice;
  final Sfx sfx;
}

class _LoopState {
  BackendVoice? voice;
  double sentVolume = 0;
  double sentPitch = 1;
  double wantVolume = 0;
  double wantPitch = 1;
  Duration sentAt = Duration.zero;
  bool pending = false;
}

/// [GameAudio] over SoLoud.
///
/// [load] starts the engine and decodes every sound into memory, so [play]
/// never touches the disk. [play] and [setLoop] apply the mix in
/// `audio_mix.dart`: a gain per sound, a random variation that is never the
/// one before, pitch jitter, and the limits that keep a collapse from
/// clipping or turning to mush (a retrigger interval per sound, a voice cap
/// per family, and crowd scaling).
///
/// Nothing here throws into the game. When the engine does not start, or a
/// file is missing, that is logged once and the affected sounds are silent.
///
/// Wiring, in the app's entry point:
///
/// ```dart
/// final audio = SoloudGameAudio();      // after the binding is initialized
/// await audio.load();                   // before the first level; ~1 s
/// // hand `audio` to the game as its GameAudio; the game calls
/// // setListener once per frame, play and setLoop as things happen
/// audio.dispose();                      // once, when the app closes
/// ```
///
/// It does not need a Scene: the audio engine lives on a private node, so
/// music carries over menus and level changes. Minimizing the window already
/// pauses the engine; call [pauseAll] and [resumeAll] for a focus loss.
class SoloudGameAudio implements GameAudio {
  /// The defaults are what the game wants: `SoloudGameAudio()`. The
  /// parameters exist for tests: [backend] replaces SoLoud, [random] and
  /// [clock] make the choices repeatable, [log] receives the messages
  /// (debugPrint with an `[audio]` prefix by default).
  SoloudGameAudio({
    AudioBackend? backend,
    math.Random? random,
    Duration Function()? clock,
    void Function(String message)? log,
    this.initTimeout = const Duration(seconds: 10),
  }) : backend = backend ?? SoloudBackend(),
       _random = random ?? math.Random(),
       _log = log ?? _printLog {
    if (clock != null) {
      _clock = clock;
    } else {
      final watch = Stopwatch()..start();
      _clock = () => watch.elapsed;
    }
  }

  static void _printLog(String message) => debugPrint('[audio] $message');

  /// The engine behind the mix. The dev harness reads levels from it.
  final AudioBackend backend;

  /// How long [load] waits for the audio engine before giving up on sound.
  final Duration initTimeout;

  final math.Random _random;
  final void Function(String message) _log;
  late final Duration Function() _clock;

  final AudioStats stats = AudioStats();

  AudioState _state = AudioState.unloaded;
  AudioState get state => _state;

  /// Whether sound can be heard: [load] finished and the engine started.
  bool get isReady => _state == AudioState.ready;

  /// Why there is no sound, when [state] is [AudioState.silent].
  String? get failure => _failure;
  String? _failure;

  /// Files that did not load, as base names. Their sounds are silent.
  List<String> get missingFiles => List.unmodifiable(_missing);
  final List<String> _missing = [];

  /// How many sound files are loaded.
  int get loadedFileCount => _loadedFiles;
  int _loadedFiles = 0;

  /// How long [load] took, engine start included.
  Duration get loadTime => _loadTime;
  Duration _loadTime = Duration.zero;

  // By Sfx.index: the variations that loaded.
  final List<List<({String file, Object clip})>> _sfxClips = [
    for (final _ in Sfx.values) const [],
  ];
  // By SfxLoop.index.
  final List<Object?> _loopClips = List<Object?>.filled(
    SfxLoop.values.length,
    null,
  );

  // By Sfx.index.
  final List<int> _lastVariation = List<int>.filled(Sfx.values.length, -1);
  final List<Duration?> _lastStart = List<Duration?>.filled(
    Sfx.values.length,
    null,
  );
  final List<BackendVoice?> _lastVoice = List<BackendVoice?>.filled(
    Sfx.values.length,
    null,
  );
  // The gain the last voice of each sound was asked for, before and after
  // crowd scaling: a louder request inside the retrigger interval raises it.
  final List<double> _lastGain = List<double>.filled(Sfx.values.length, 0);
  final List<double> _lastCrowd = List<double>.filled(Sfx.values.length, 1);
  final List<String?> _lastFile = List<String?>.filled(Sfx.values.length, null);

  // By SfxFamily.index: the voices that sound, oldest first.
  final List<List<_LiveVoice>> _live = [
    for (final _ in SfxFamily.values) <_LiveVoice>[],
  ];

  final List<_LoopState> _loops = [
    for (final _ in SfxLoop.values) _LoopState(),
  ];
  bool _loopsPending = false;

  Future<void>? _loading;

  /// Starts the audio engine and decodes every sound. Safe to call twice.
  /// Never throws: when the engine does not start within [initTimeout] the
  /// reason is logged and the game goes on without sound.
  @override
  Future<void> load() => _loading ??= _load();

  Future<void> _load() async {
    final watch = Stopwatch()..start();
    try {
      await backend.init().timeout(initTimeout);
    } on Object catch (error) {
      _failure = '$error';
      _loadTime = watch.elapsed;
      _disposeBackend();
      if (_state == AudioState.disposed) return;
      _state = AudioState.silent;
      _log('no sound: the audio engine did not start ($error)');
      return;
    }
    if (_state == AudioState.disposed) {
      _disposeBackend();
      return;
    }

    final names = <String>{
      for (final sfx in Sfx.values) ...sfx.files,
      for (final loop in SfxLoop.values) loop.file,
    };
    final clips = <String, Object>{};
    await Future.wait([
      for (final name in names)
        () async {
          try {
            clips[name] = await backend.loadClip('assets/audio/$name.ogg');
          } on Object catch (error) {
            _missing.add(name);
            _lastLoadError = '$error';
          }
        }(),
    ]);
    if (_state == AudioState.disposed) {
      _disposeBackend();
      return;
    }

    for (final sfx in Sfx.values) {
      _sfxClips[sfx.index] = [
        for (final file in sfx.files)
          if (clips[file] case final clip?) (file: file, clip: clip),
      ];
    }
    for (final loop in SfxLoop.values) {
      _loopClips[loop.index] = clips[loop.file];
    }
    _loadedFiles = clips.length;
    _state = AudioState.ready;
    _applyVolumes(Duration.zero);
    if (_pausedAll) _setPaused(AudioChannel.master, true);
    if (_worldPaused) _setPaused(AudioChannel.world, true);
    _loadTime = watch.elapsed;
    if (_missing.isNotEmpty) {
      _missing.sort();
      _log(
        '${_missing.length} of ${names.length} sound files did not load and '
        'stay silent: ${_missing.join(', ')} ($_lastLoadError)',
      );
    }
    _log(
      'ready: ${clips.length} of ${names.length} files in '
      '${_loadTime.inMilliseconds} ms',
    );
  }

  String _lastLoadError = '';

  /// Plays a one-shot. [volume] 0 to 1, [pitch] a playback-rate multiplier.
  /// A world sound with a [position] is placed in 3D; interface sounds
  /// always play flat.
  @override
  void play(
    Sfx sfx, {
    double volume = 1,
    double pitch = 1,
    vm.Vector3? position,
  }) {
    if (_state != AudioState.ready) return;
    try {
      _play(sfx, volume, pitch, position);
    } on Object catch (error) {
      _failed('play', error);
    }
  }

  void _play(Sfx sfx, double volume, double pitch, vm.Vector3? position) {
    // Also false for NaN.
    if (!(volume > MixLimits.silence)) return;
    final mix = sfxMix(sfx);
    final index = sfx.index;
    final gain = (volume > 1 ? 1.0 : volume) * mix.gain;
    final now = _clock();
    if (_loopsPending) _flushLoops(now);

    final last = _lastStart[index];
    if (last != null &&
        (now - last).inMicroseconds < mix.minIntervalMs * 1000) {
      // Too soon for another copy. When several hits land together the
      // loudest one should be heard, whichever came first.
      final voice = _lastVoice[index];
      if (voice != null &&
          gain > _lastGain[index] * MixLimits.louderRatio &&
          voice.isPlaying) {
        _lastGain[index] = gain;
        voice.fadeVolume(gain * _lastCrowd[index], MixLimits.boostFade);
        stats.boosted++;
      } else {
        stats.gated++;
      }
      return;
    }

    final variations = _sfxClips[index];
    if (variations.isEmpty) {
      stats.unavailable++;
      return;
    }

    final family = mix.family;
    final live = _live[family.index];
    _prune(live);
    while (live.length >= family.maxVoices) {
      live.removeAt(0).voice.fadeOut(MixLimits.stealFade);
      stats.stolen++;
    }
    final crowd = crowdGain(live.length, family.crowding);

    final pick = pickVariation(
      variations.length,
      _lastVariation[index],
      _random,
    );
    var rate = pitch.isFinite ? pitch : 1.0;
    if (mix.pitchJitter > 0) {
      rate *= 1 + mix.pitchJitter * (_random.nextDouble() * 2 - 1);
    }
    rate = rate.clamp(MixLimits.minPitch, MixLimits.maxPitch);

    _lastStart[index] = now;
    _lastVariation[index] = pick;
    _lastFile[index] = variations[pick].file;
    _lastGain[index] = gain;
    _lastCrowd[index] = crowd;
    final voice = backend.playOneShot(
      variations[pick].clip,
      channel: mix.channel,
      volume: gain * crowd,
      pitch: rate,
      position: mix.positional ? position : null,
    );
    _lastVoice[index] = voice;
    if (voice == null) {
      stats.unavailable++;
    } else {
      live.add(_LiveVoice(voice, sfx));
      stats.played++;
      final peaks = stats.peakVoices;
      if (live.length > peaks[family.index]) peaks[family.index] = live.length;
    }

    for (final other in mix.chokes) {
      final others = _live[sfxMix(other).family.index];
      for (var i = others.length - 1; i >= 0; i--) {
        if (others[i].sfx != other) continue;
        others.removeAt(i).voice.fadeOut(MixLimits.chokeFade);
        stats.choked++;
      }
    }
  }

  static void _prune(List<_LiveVoice> live) {
    var kept = 0;
    for (var i = 0; i < live.length; i++) {
      final entry = live[i];
      if (entry.voice.isPlaying) live[kept++] = entry;
    }
    live.length = kept;
  }

  /// Starts or retunes a loop; a [volume] of 0 fades it out and stops it.
  ///
  /// Cheap enough to call every frame: a change too small to hear costs no
  /// engine call, and a playing loop is retuned at most once per
  /// [MixLimits.minRetuneInterval], gliding to the newest values.
  @override
  void setLoop(SfxLoop loop, {required double volume, double pitch = 1}) {
    if (_state != AudioState.ready) return;
    try {
      _setLoop(loop, volume, pitch);
    } on Object catch (error) {
      _failed('setLoop', error);
    }
  }

  void _setLoop(SfxLoop loop, double volume, double pitch) {
    final mix = loopMix(loop);
    final state = _loops[loop.index];
    final gain = volume.isFinite ? volume.clamp(0.0, 1.0) * mix.gain : 0.0;
    final rate = pitch.isFinite
        ? pitch.clamp(MixLimits.minPitch, MixLimits.maxPitch)
        : 1.0;

    if (gain <= MixLimits.silence) {
      state.pending = false;
      final voice = state.voice;
      if (voice != null) {
        state.voice = null;
        stats.loopStops++;
        voice.fadeOut(mix.fadeOut);
      }
      return;
    }

    final voice = state.voice;
    if (voice == null || !voice.isPlaying) {
      final clip = _loopClips[loop.index];
      if (clip == null) {
        stats.unavailable++;
        return;
      }
      state
        ..pending = false
        ..sentVolume = gain
        ..sentPitch = rate
        ..sentAt = _clock()
        ..voice = backend.playLoop(
          clip,
          channel: mix.channel,
          volume: gain,
          pitch: rate,
          fadeIn: mix.fadeIn,
        );
      if (state.voice == null) {
        stats.unavailable++;
      } else {
        stats.loopStarts++;
      }
      return;
    }

    state
      ..wantVolume = gain
      ..wantPitch = rate;
    if ((gain - state.sentVolume).abs() < MixLimits.volumeEpsilon &&
        (rate - state.sentPitch).abs() < MixLimits.pitchEpsilon) {
      state.pending = false;
      stats.loopSkips++;
      return;
    }
    final now = _clock();
    if (now - state.sentAt < MixLimits.minRetuneInterval) {
      state.pending = true;
      _loopsPending = true;
      stats.loopDeferred++;
      return;
    }
    _retune(state, mix, now);
  }

  void _retune(_LoopState state, LoopMix mix, Duration now) {
    final voice = state.voice;
    state.pending = false;
    if (voice == null) return;
    if ((state.wantVolume - state.sentVolume).abs() >=
        MixLimits.volumeEpsilon) {
      voice.fadeVolume(state.wantVolume, mix.retuneFade);
      state.sentVolume = state.wantVolume;
    }
    if ((state.wantPitch - state.sentPitch).abs() >= MixLimits.pitchEpsilon) {
      voice.fadePitch(state.wantPitch, mix.retuneFade);
      state.sentPitch = state.wantPitch;
    }
    state.sentAt = now;
    stats.loopRetunes++;
  }

  // Sends the loop changes that were held back, once their interval passed.
  void _flushLoops(Duration now) {
    var stillPending = false;
    for (final loop in SfxLoop.values) {
      final state = _loops[loop.index];
      if (!state.pending) continue;
      if (now - state.sentAt < MixLimits.minRetuneInterval) {
        stillPending = true;
      } else {
        _retune(state, loopMix(loop), now);
      }
    }
    _loopsPending = stillPending;
  }

  /// Where the listener (camera) is, once per frame.
  @override
  void setListener(vm.Vector3 position, vm.Vector3 forward) {
    if (_state != AudioState.ready) return;
    try {
      backend.setListener(position, forward);
      if (_loopsPending) _flushLoops(_clock());
    } on Object catch (error) {
      _failed('setListener', error);
    }
  }

  // The controls below can be set at any time, also before load().

  /// The master volume, 0 to 1.
  double get masterVolume => _masterVolume;
  double _masterVolume = 1;
  set masterVolume(double value) {
    _masterVolume = _unit(value);
    _applyMaster(MixLimits.controlFade);
  }

  /// Silences everything without touching [masterVolume] or stopping any
  /// sound: loops go on unheard.
  bool get muted => _muted;
  bool _muted = false;
  set muted(bool value) {
    if (_muted == value) return;
    _muted = value;
    _applyMaster(MixLimits.controlFade);
  }

  /// The music volume, 0 to 1, on top of [masterVolume].
  double get musicVolume => _musicVolume;
  double _musicVolume = 1;
  set musicVolume(double value) {
    _musicVolume = _unit(value);
    _setVolume(AudioChannel.music, _musicVolume, MixLimits.controlFade);
  }

  /// The volume of everything that is not music (gameplay, ambience and
  /// interface sounds), 0 to 1, on top of [masterVolume].
  double get effectsVolume => _effectsVolume;
  double _effectsVolume = 1;
  set effectsVolume(double value) {
    _effectsVolume = _unit(value);
    _setVolume(AudioChannel.world, _effectsVolume, MixLimits.controlFade);
    _setVolume(AudioChannel.ui, _effectsVolume, MixLimits.controlFade);
  }

  /// Whether [pauseAll] is in force.
  bool get isPaused => _pausedAll;
  bool _pausedAll = false;

  /// Freezes every sound where it is, music and interface included, until
  /// [resumeAll]: for when the window loses focus. Sounds asked for while
  /// paused start when it ends.
  void pauseAll() {
    if (_pausedAll) return;
    _pausedAll = true;
    _setPaused(AudioChannel.master, true);
  }

  void resumeAll() {
    if (!_pausedAll) return;
    _pausedAll = false;
    _setPaused(AudioChannel.master, false);
  }

  /// Freezes gameplay sound only (impacts, voices, the rock, the ambience),
  /// while music and interface sounds play on: for a pause menu whose
  /// buttons should still click.
  bool get worldPaused => _worldPaused;
  bool _worldPaused = false;
  set worldPaused(bool value) {
    if (_worldPaused == value) return;
    _worldPaused = value;
    _setPaused(AudioChannel.world, value);
  }

  static double _unit(double value) =>
      value.isFinite ? value.clamp(0.0, 1.0) : 0.0;

  void _applyMaster(Duration fade) =>
      _setVolume(AudioChannel.master, _muted ? 0 : _masterVolume, fade);

  void _applyVolumes(Duration fade) {
    _applyMaster(fade);
    _setVolume(AudioChannel.music, _musicVolume, fade);
    _setVolume(AudioChannel.world, _effectsVolume, fade);
    _setVolume(AudioChannel.ui, _effectsVolume, fade);
  }

  void _setVolume(AudioChannel channel, double volume, Duration fade) {
    if (_state != AudioState.ready) return;
    try {
      backend.setVolume(channel, volume, fade);
    } on Object catch (error) {
      _failed('setVolume', error);
    }
  }

  void _setPaused(AudioChannel channel, bool paused) {
    if (_state != AudioState.ready) return;
    try {
      backend.setPaused(channel, paused);
    } on Object catch (error) {
      _failed('setPaused', error);
    }
  }

  // Diagnostics.

  /// The voices of [family] that sound now.
  int liveVoices(SfxFamily family) {
    final live = _live[family.index];
    try {
      _prune(live);
    } on Object catch (error) {
      _failed('liveVoices', error);
    }
    return live.length;
  }

  /// The one-shot voices that sound now, over every family.
  int get liveVoiceCount {
    var count = 0;
    for (final family in SfxFamily.values) {
      count += liveVoices(family);
    }
    return count;
  }

  /// Whether [loop] has a voice (it may still be fading in).
  bool isLoopPlaying(SfxLoop loop) {
    try {
      return _loops[loop.index].voice?.isPlaying ?? false;
    } on Object catch (error) {
      _failed('isLoopPlaying', error);
      return false;
    }
  }

  /// The voices the engine itself reports, mix buses included; 0 without
  /// sound.
  int get backendVoiceCount {
    if (_state != AudioState.ready) return 0;
    try {
      return backend.activeVoiceCount;
    } on Object catch (error) {
      _failed('activeVoiceCount', error);
      return 0;
    }
  }

  /// The file the last voice of [sfx] played, or null before the first.
  String? lastFile(Sfx sfx) => _lastFile[sfx.index];

  /// Stops everything and releases the audio engine. Every later call is
  /// silent. Call it once, when the app closes.
  @override
  void dispose() {
    if (_state == AudioState.disposed) return;
    final wasReady = _state == AudioState.ready;
    _state = AudioState.disposed;
    for (final live in _live) {
      live.clear();
    }
    for (final loop in _loops) {
      loop.voice = null;
    }
    // While load() is still running it releases the backend itself.
    if (wasReady) _disposeBackend();
  }

  void _disposeBackend() {
    try {
      backend.dispose();
    } on Object catch (error) {
      _failed('dispose', error);
    }
  }

  final Set<String> _reported = {};

  void _failed(String what, Object error) {
    stats.errors++;
    if (_reported.add(what)) {
      _log('$what failed, and will not be reported again: $error');
    }
  }
}
