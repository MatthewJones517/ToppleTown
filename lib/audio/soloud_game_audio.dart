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

/// One variation of a sound that loaded: its base file name, and the clip
/// handle the backend plays.
typedef _Variation = ({String file, Object clip});

/// A one-shot voice that sounds, and the sound it plays.
class _LiveVoice {
  _LiveVoice(this.voice, this.sfx);
  final BackendVoice voice;
  final Sfx sfx;
}

/// The latest start of one [Sfx], which its next play is measured against.
class _LastPlay {
  int variationIndex = noVariation;

  /// Base name of the file that played. Null before the first play.
  String? file;

  /// Null before the first play.
  Duration? startedAt;

  /// Null before the first play, and when the engine could not start one.
  BackendVoice? voice;

  // The gain the voice was asked for before crowd scaling, and the crowd
  // scaling it got: a louder request inside the retrigger interval raises
  // the voice to its own gain under the same scaling.
  double gain = 0;
  double crowdScale = 1;
}

/// One [SfxLoop]: its voice, what the engine was last told, and what the
/// game has asked for since.
class _LoopState {
  /// Null while the loop is stopped.
  BackendVoice? voice;

  // What the engine was last told, and when.
  double sentVolume = 0;
  double sentPitch = 1;
  Duration sentAt = Duration.zero;

  // The newest values the game asked for.
  double wantedVolume = 0;
  double wantedPitch = 1;

  /// Whether the wanted values are held back until the retune interval has
  /// passed.
  bool isRetuneDeferred = false;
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

  /// The time since some fixed moment; only differences are used.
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
  List<String> get missingFiles => List.unmodifiable(_missingFiles);
  final List<String> _missingFiles = [];

  /// The error of the file that failed last; one stands for all in the log.
  String _lastLoadError = '';

  /// How many sound files are loaded.
  int get loadedFileCount => _loadedFileCount;
  int _loadedFileCount = 0;

  /// How long [load] took, engine start included.
  Duration get loadTime => _loadTime;
  Duration _loadTime = Duration.zero;

  // By Sfx.index: the variations that loaded.
  final List<List<_Variation>> _variationsBySfx = [
    for (final _ in Sfx.values) const [],
  ];
  // By SfxLoop.index: null for a loop whose file did not load.
  final List<Object?> _loopClips = List<Object?>.filled(
    SfxLoop.values.length,
    null,
  );

  // By Sfx.index.
  final List<_LastPlay> _lastPlays = [for (final _ in Sfx.values) _LastPlay()];

  // By SfxFamily.index: the voices that sound, oldest first.
  final List<List<_LiveVoice>> _liveVoicesByFamily = [
    for (final _ in SfxFamily.values) <_LiveVoice>[],
  ];

  // By SfxLoop.index.
  final List<_LoopState> _loops = [
    for (final _ in SfxLoop.values) _LoopState(),
  ];

  /// Whether any loop has a deferred retune, so the per-frame calls need
  /// not look at every loop to find out.
  bool _hasDeferredRetunes = false;

  Future<void>? _loading;

  /// Starts the audio engine and decodes every sound. Safe to call twice.
  /// Never throws: when the engine does not start within [initTimeout] the
  /// reason is logged and the game goes on without sound.
  @override
  Future<void> load() => _loading ??= _load();

  // [dispose] may be called while this awaits. It then leaves the backend
  // alone, and this releases it at the next step.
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

    final fileNames = <String>{
      for (final sfx in Sfx.values) ...sfx.files,
      for (final loop in SfxLoop.values) loop.file,
    };
    final clipsByFile = await _decodeClips(fileNames);
    if (_state == AudioState.disposed) {
      _disposeBackend();
      return;
    }

    _assignClips(clipsByFile);
    _loadedFileCount = clipsByFile.length;
    _state = AudioState.ready;
    _applyControlsSetBeforeLoad();
    _loadTime = watch.elapsed;
    _missingFiles.sort();
    _logLoadResult(
      loadedCount: clipsByFile.length,
      wantedCount: fileNames.length,
    );
  }

  /// Decodes the files side by side and returns the clips by file name. A
  /// file that fails is noted in [_missingFiles] and left out.
  Future<Map<String, Object>> _decodeClips(Set<String> fileNames) async {
    final clipsByFile = <String, Object>{};
    Future<void> decode(String name) async {
      try {
        clipsByFile[name] = await backend.loadClip('assets/audio/$name.ogg');
      } on Object catch (error) {
        _missingFiles.add(name);
        _lastLoadError = '$error';
      }
    }

    await Future.wait([for (final name in fileNames) decode(name)]);
    return clipsByFile;
  }

  void _assignClips(Map<String, Object> clipsByFile) {
    for (final sfx in Sfx.values) {
      _variationsBySfx[sfx.index] = [
        for (final file in sfx.files)
          if (clipsByFile[file] case final clip?) (file: file, clip: clip),
      ];
    }
    for (final loop in SfxLoop.values) {
      _loopClips[loop.index] = clipsByFile[loop.file];
    }
  }

  void _applyControlsSetBeforeLoad() {
    _applyAllVolumes(Duration.zero);
    if (_isPausedAll) _setPaused(AudioChannel.master, true);
    if (_isWorldPaused) _setPaused(AudioChannel.world, true);
  }

  void _logLoadResult({required int loadedCount, required int wantedCount}) {
    if (_missingFiles.isNotEmpty) {
      _log(
        '${_missingFiles.length} of $wantedCount sound files did not load and '
        'stay silent: ${_missingFiles.join(', ')} ($_lastLoadError)',
      );
    }
    _log(
      'ready: $loadedCount of $wantedCount files in '
      '${_loadTime.inMilliseconds} ms',
    );
  }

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
      _reportFailure('play', error);
    }
  }

  void _play(Sfx sfx, double volume, double pitch, vm.Vector3? position) {
    // Also false for NaN.
    if (!(volume > MixLimits.silenceThreshold)) return;
    final mix = sfxMix(sfx);
    final lastPlay = _lastPlays[sfx.index];
    final gain = (volume > 1 ? 1.0 : volume) * mix.gain;
    final now = _clock();
    if (_hasDeferredRetunes) _sendDeferredRetunes(now);

    if (_isInsideRetriggerInterval(lastPlay, mix, now)) {
      _boostOrDropRepeat(lastPlay, gain);
      return;
    }

    final variations = _variationsBySfx[sfx.index];
    if (variations.isEmpty) {
      stats.unavailable++;
      return;
    }

    final family = mix.family;
    final familyVoices = _liveVoicesByFamily[family.index];
    _makeRoomForOneVoice(familyVoices, family);
    final crowdScale = crowdGain(familyVoices.length, family.crowding);

    final variationIndex = pickVariation(
      variations.length,
      lastPlay.variationIndex,
      _random,
    );
    final variation = variations[variationIndex];
    final rate = _jitteredRate(pitch, mix.pitchJitter);

    lastPlay
      ..startedAt = now
      ..variationIndex = variationIndex
      ..file = variation.file
      ..gain = gain
      ..crowdScale = crowdScale;
    final voice = backend.playOneShot(
      variation.clip,
      channel: mix.channel,
      volume: gain * crowdScale,
      pitch: rate,
      position: mix.isPositional ? position : null,
    );
    lastPlay.voice = voice;
    if (voice == null) {
      stats.unavailable++;
    } else {
      familyVoices.add(_LiveVoice(voice, sfx));
      stats.played++;
      final peaks = stats.peakVoices;
      if (familyVoices.length > peaks[family.index]) {
        peaks[family.index] = familyVoices.length;
      }
    }

    _chokeLiveVoicesOf(mix.chokes);
  }

  static bool _isInsideRetriggerInterval(
    _LastPlay lastPlay,
    SfxMix mix,
    Duration now,
  ) {
    final startedAt = lastPlay.startedAt;
    if (startedAt == null) return false;
    final microsSinceStart = (now - startedAt).inMicroseconds;
    final intervalMicros =
        mix.minIntervalMs * Duration.microsecondsPerMillisecond;
    return microsSinceStart < intervalMicros;
  }

  /// Handles a play that comes too soon for another copy of its sound. When
  /// several hits land together the loudest one should be heard, whichever
  /// came first: a clearly louder request raises the voice that just
  /// started, and any other is dropped.
  void _boostOrDropRepeat(_LastPlay lastPlay, double gain) {
    final voice = lastPlay.voice;
    final isClearlyLouder = gain > lastPlay.gain * MixLimits.louderRatio;
    if (voice != null && isClearlyLouder && voice.isPlaying) {
      lastPlay.gain = gain;
      voice.fadeVolume(gain * lastPlay.crowdScale, MixLimits.boostFade);
      stats.boosted++;
    } else {
      stats.gated++;
    }
  }

  /// Forgets the voices of [family] that ended, then fades out its oldest
  /// ones until one more fits under the cap.
  void _makeRoomForOneVoice(List<_LiveVoice> familyVoices, SfxFamily family) {
    _removeEndedVoices(familyVoices);
    while (familyVoices.length >= family.maxVoices) {
      final oldest = familyVoices.removeAt(0);
      oldest.voice.fadeOut(MixLimits.stealFade);
      stats.stolen++;
    }
  }

  /// The playback rate of one play: [pitch], moved at random by up to
  /// [pitchJitter] either way, kept inside the allowed range.
  double _jitteredRate(double pitch, double pitchJitter) {
    var rate = pitch.isFinite ? pitch : 1.0;
    if (pitchJitter > 0) {
      final randomFromMinusOneToOne = _random.nextDouble() * 2 - 1;
      rate *= 1 + pitchJitter * randomFromMinusOneToOne;
    }
    return rate.clamp(MixLimits.minPitch, MixLimits.maxPitch);
  }

  void _chokeLiveVoicesOf(List<Sfx> chokedSounds) {
    for (final chokedSfx in chokedSounds) {
      final familyVoices = _liveVoicesByFamily[sfxMix(chokedSfx).family.index];
      // Backwards, so that removing one does not shift those still to visit.
      for (var i = familyVoices.length - 1; i >= 0; i--) {
        if (familyVoices[i].sfx != chokedSfx) continue;
        familyVoices.removeAt(i).voice.fadeOut(MixLimits.chokeFade);
        stats.choked++;
      }
    }
  }

  static void _removeEndedVoices(List<_LiveVoice> voices) {
    var keptCount = 0;
    for (var i = 0; i < voices.length; i++) {
      final entry = voices[i];
      if (entry.voice.isPlaying) voices[keptCount++] = entry;
    }
    voices.length = keptCount;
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
      _reportFailure('setLoop', error);
    }
  }

  void _setLoop(SfxLoop loop, double volume, double pitch) {
    final mix = loopMix(loop);
    final state = _loops[loop.index];
    final gain = volume.isFinite ? volume.clamp(0.0, 1.0) * mix.gain : 0.0;
    final rate = pitch.isFinite
        ? pitch.clamp(MixLimits.minPitch, MixLimits.maxPitch)
        : 1.0;

    if (gain <= MixLimits.silenceThreshold) {
      _stopLoop(state, mix);
      return;
    }
    final voice = state.voice;
    final isPlaying = voice != null && voice.isPlaying;
    if (!isPlaying) {
      _startLoop(loop, state, mix, gain, rate);
      return;
    }
    _retuneLoop(state, mix, gain, rate);
  }

  void _stopLoop(_LoopState state, LoopMix mix) {
    state.isRetuneDeferred = false;
    final voice = state.voice;
    if (voice == null) return;
    state.voice = null;
    stats.loopStops++;
    voice.fadeOut(mix.fadeOut);
  }

  void _startLoop(
    SfxLoop loop,
    _LoopState state,
    LoopMix mix,
    double gain,
    double rate,
  ) {
    final clip = _loopClips[loop.index];
    if (clip == null) {
      stats.unavailable++;
      return;
    }
    state
      ..isRetuneDeferred = false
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
  }

  /// Moves a playing loop to [gain] and [rate]: not at all when the change
  /// is too small to hear, and later when the engine was told less than the
  /// retune interval ago.
  void _retuneLoop(_LoopState state, LoopMix mix, double gain, double rate) {
    state
      ..wantedVolume = gain
      ..wantedPitch = rate;
    final isVolumeAsSent =
        (gain - state.sentVolume).abs() < MixLimits.volumeEpsilon;
    final isPitchAsSent =
        (rate - state.sentPitch).abs() < MixLimits.pitchEpsilon;
    if (isVolumeAsSent && isPitchAsSent) {
      state.isRetuneDeferred = false;
      stats.loopSkips++;
      return;
    }
    final now = _clock();
    if (now - state.sentAt < MixLimits.minRetuneInterval) {
      state.isRetuneDeferred = true;
      _hasDeferredRetunes = true;
      stats.loopDeferred++;
      return;
    }
    _sendRetune(state, mix, now);
  }

  /// Glides the loop's voice to the wanted volume and pitch.
  void _sendRetune(_LoopState state, LoopMix mix, Duration now) {
    final voice = state.voice;
    state.isRetuneDeferred = false;
    if (voice == null) return;
    if ((state.wantedVolume - state.sentVolume).abs() >=
        MixLimits.volumeEpsilon) {
      voice.fadeVolume(state.wantedVolume, mix.retuneFade);
      state.sentVolume = state.wantedVolume;
    }
    if ((state.wantedPitch - state.sentPitch).abs() >= MixLimits.pitchEpsilon) {
      voice.fadePitch(state.wantedPitch, mix.retuneFade);
      state.sentPitch = state.wantedPitch;
    }
    state.sentAt = now;
    stats.loopRetunes++;
  }

  /// Sends the retunes that were held back, once their interval has passed.
  void _sendDeferredRetunes(Duration now) {
    var isAnyStillDeferred = false;
    for (final loop in SfxLoop.values) {
      final state = _loops[loop.index];
      if (!state.isRetuneDeferred) continue;
      if (now - state.sentAt < MixLimits.minRetuneInterval) {
        isAnyStillDeferred = true;
      } else {
        _sendRetune(state, loopMix(loop), now);
      }
    }
    _hasDeferredRetunes = isAnyStillDeferred;
  }

  /// Where the listener (camera) is, once per frame.
  @override
  void setListener(vm.Vector3 position, vm.Vector3 forward) {
    if (_state != AudioState.ready) return;
    try {
      backend.setListener(position, forward);
      if (_hasDeferredRetunes) _sendDeferredRetunes(_clock());
    } on Object catch (error) {
      _reportFailure('setListener', error);
    }
  }

  // The controls below can be set at any time, also before load().

  /// The master volume, 0 to 1.
  double get masterVolume => _masterVolume;
  double _masterVolume = 1;
  set masterVolume(double value) {
    _masterVolume = _clampToUnit(value);
    _applyMasterVolume(MixLimits.controlFade);
  }

  /// Silences everything without touching [masterVolume] or stopping any
  /// sound: loops go on unheard.
  bool get muted => _isMuted;
  bool _isMuted = false;
  set muted(bool value) {
    if (_isMuted == value) return;
    _isMuted = value;
    _applyMasterVolume(MixLimits.controlFade);
  }

  /// The music volume, 0 to 1, on top of [masterVolume].
  double get musicVolume => _musicVolume;
  double _musicVolume = 1;
  set musicVolume(double value) {
    _musicVolume = _clampToUnit(value);
    _setVolume(AudioChannel.music, _musicVolume, MixLimits.controlFade);
  }

  /// The volume of everything that is not music (gameplay, ambience and
  /// interface sounds), 0 to 1, on top of [masterVolume].
  double get effectsVolume => _effectsVolume;
  double _effectsVolume = 1;
  set effectsVolume(double value) {
    _effectsVolume = _clampToUnit(value);
    _setVolume(AudioChannel.world, _effectsVolume, MixLimits.controlFade);
    _setVolume(AudioChannel.ui, _effectsVolume, MixLimits.controlFade);
  }

  /// Whether [pauseAll] is in force.
  bool get isPaused => _isPausedAll;
  bool _isPausedAll = false;

  /// Freezes every sound where it is, music and interface included, until
  /// [resumeAll]: for when the window loses focus. Sounds asked for while
  /// paused start when it ends.
  void pauseAll() {
    if (_isPausedAll) return;
    _isPausedAll = true;
    _setPaused(AudioChannel.master, true);
  }

  void resumeAll() {
    if (!_isPausedAll) return;
    _isPausedAll = false;
    _setPaused(AudioChannel.master, false);
  }

  /// Freezes gameplay sound only (impacts, voices, the rock, the ambience),
  /// while music and interface sounds play on: for a pause menu whose
  /// buttons should still click.
  bool get worldPaused => _isWorldPaused;
  bool _isWorldPaused = false;
  set worldPaused(bool value) {
    if (_isWorldPaused == value) return;
    _isWorldPaused = value;
    _setPaused(AudioChannel.world, value);
  }

  /// [value] kept inside 0 to 1; anything that is not a number counts as 0.
  static double _clampToUnit(double value) =>
      value.isFinite ? value.clamp(0.0, 1.0) : 0.0;

  void _applyMasterVolume(Duration fade) =>
      _setVolume(AudioChannel.master, _isMuted ? 0 : _masterVolume, fade);

  void _applyAllVolumes(Duration fade) {
    _applyMasterVolume(fade);
    _setVolume(AudioChannel.music, _musicVolume, fade);
    _setVolume(AudioChannel.world, _effectsVolume, fade);
    _setVolume(AudioChannel.ui, _effectsVolume, fade);
  }

  void _setVolume(AudioChannel channel, double volume, Duration fade) {
    if (_state != AudioState.ready) return;
    try {
      backend.setVolume(channel, volume, fade);
    } on Object catch (error) {
      _reportFailure('setVolume', error);
    }
  }

  void _setPaused(AudioChannel channel, bool paused) {
    if (_state != AudioState.ready) return;
    try {
      backend.setPaused(channel, paused);
    } on Object catch (error) {
      _reportFailure('setPaused', error);
    }
  }

  // Diagnostics.

  /// The voices of [family] that sound now.
  int liveVoices(SfxFamily family) {
    final familyVoices = _liveVoicesByFamily[family.index];
    try {
      _removeEndedVoices(familyVoices);
    } on Object catch (error) {
      _reportFailure('liveVoices', error);
    }
    return familyVoices.length;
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
      _reportFailure('isLoopPlaying', error);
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
      _reportFailure('activeVoiceCount', error);
      return 0;
    }
  }

  /// The file the last voice of [sfx] played, or null before the first.
  String? lastFile(Sfx sfx) => _lastPlays[sfx.index].file;

  /// Stops everything and releases the audio engine. Every later call is
  /// silent. Call it once, when the app closes.
  @override
  void dispose() {
    if (_state == AudioState.disposed) return;
    final wasReady = _state == AudioState.ready;
    _state = AudioState.disposed;
    for (final familyVoices in _liveVoicesByFamily) {
      familyVoices.clear();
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
      _reportFailure('dispose', error);
    }
  }

  /// The operations whose failure was logged already.
  final Set<String> _reportedOperations = {};

  /// Counts a backend call that threw, and logs the first of each kind.
  void _reportFailure(String operation, Object error) {
    stats.errors++;
    if (_reportedOperations.add(operation)) {
      _log('$operation failed, and will not be reported again: $error');
    }
  }
}
