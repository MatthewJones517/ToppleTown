/// Audio bench: a tiny separate entry point for the game's sound.
///
///   flutter build windows --debug -t lib/dev/audio_main.dart
///   build/windows/x64/runner/Debug/topple_town.exe --scenario=auto \
///       --log-file=C:/abs/path/audio.log
///
/// Without a scenario it shows a button for every sound and loop, the mix
/// controls and two stress bursts. With `--scenario=auto` it plays the whole
/// list by itself at a low master volume, measures what leaves the mixer,
/// logs every step as an `[audio-dev]` line, disposes the audio and exits.
library;

import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' show AppExitResponse;

import 'package:flutter_scene/audio.dart' show AudioAnalyzer;
import 'package:material_ui/material_ui.dart';
import 'package:vector_math/vector_math.dart' as vm;

import '../audio/audio_backend.dart';
import '../audio/audio_mix.dart';
import '../audio/soloud_backend.dart';
import '../audio/soloud_game_audio.dart';
import '../game/contract/audio.dart';
import 'capture.dart';

void main(List<String> arguments) {
  final args = DevArgs.parse(arguments);
  runWithDevHarness(args, () => runApp(AudioBenchApp(args: args)));
}

void _log(String line) => debugPrint('[audio-dev] $line');

/// Every file that Sfx and SfxLoop name.
const int _soundFileCount = 32;

/// A level at or under this prints as minus infinity.
const double _zeroLevel = 1e-7;

/// [level] (a sample value or a gain, where 1 is full scale) in decibels.
String _formatDecibels(double level) => level <= _zeroLevel
    ? '-inf dB'
    : '${(20 * math.log(level) / math.ln10).toStringAsFixed(1)} dB';

/// [level] with enough decimals to tell silence from a quiet sound.
String _formatLevel(double level) => level.toStringAsFixed(4);

Future<void> _wait(int milliseconds) =>
    Future<void>.delayed(Duration(milliseconds: milliseconds));

/// What left the mixer since the last [OutputMeter.take].
class MeterReading {
  const MeterReading({
    required this.frames,
    required this.peak,
    required this.energy,
    required this.rmsLeft,
    required this.rmsRight,
    required this.mixPeak,
    required this.worldPeak,
  });

  /// Stereo frames captured from the final mixer output.
  final int frames;

  /// The largest sample of the final output, after the master volume.
  final double peak;

  /// The sum of the squared samples of both channels: unlike the RMS it
  /// does not depend on how long the window was.
  final double energy;
  final double rmsLeft;
  final double rmsRight;

  /// The largest sample (channels averaged) of the mix bus: after the
  /// limiter, before the master volume.
  final double mixPeak;

  /// The largest sample (channels averaged) of the world bus: before the
  /// limiter.
  final double worldPeak;

  double get rms => math.sqrt((rmsLeft * rmsLeft + rmsRight * rmsRight) / 2);

  @override
  String toString() =>
      'out peak ${_formatLevel(peak)} (${_formatDecibels(peak)}) rms L '
      '${_formatLevel(rmsLeft)} R ${_formatLevel(rmsRight)}, mix-bus peak '
      '${_formatLevel(mixPeak)}, world-bus peak ${_formatLevel(worldPeak)}, '
      '$frames frames';
}

/// Reads back what is really played: the final mixer output as float
/// samples (flutter_soloud's mixer output stream) and the raw waveform of
/// two buses (flutter_scene analyzers).
class OutputMeter {
  // The mixer output is interleaved stereo float32.
  static const int _bytesPerSample = 4;
  static const int _bytesPerFrame = 8;

  StreamSubscription<Uint8List>? _outputSubscription;
  AudioAnalyzer? _mixAnalyzer;
  AudioAnalyzer? _worldAnalyzer;

  // The revision of each analyzer's waveform that was looked at last, so
  // that every window counts once.
  int _mixRevision = -1;
  int _worldRevision = -1;

  // Gathered since the last take().
  int _frames = 0;
  double _peak = 0;
  double _sumOfSquaresLeft = 0;
  double _sumOfSquaresRight = 0;
  double _mixPeak = 0;
  double _worldPeak = 0;

  /// Stereo frames captured since [start].
  int totalFrames = 0;

  /// What went wrong with the measuring, if anything did.
  String? error;

  void start(SoloudBackend backend) {
    try {
      final soloud = backend.engine.system;
      _outputSubscription = soloud
          ?.startMixerOutputStream(chunkPCMFrames: 2048)
          .listen(
            _addOutputChunk,
            onError: (Object streamError) => error ??= '$streamError',
          );
      _mixAnalyzer = backend.mixBus?.createAnalyzer(
        fft: false,
        release: Duration.zero,
      );
      _worldAnalyzer = backend
          .bus(AudioChannel.world)
          ?.createAnalyzer(fft: false, release: Duration.zero);
    } on Object catch (startError) {
      error = '$startError';
    }
  }

  void _addOutputChunk(Uint8List chunk) {
    // A view of floats can only start on a sample boundary of the buffer
    // behind the chunk; a chunk that does not is copied.
    final isAligned = chunk.offsetInBytes % _bytesPerSample == 0;
    final aligned = isAligned ? chunk : Uint8List.fromList(chunk);
    final wholeFramesLengthInBytes =
        aligned.lengthInBytes - aligned.lengthInBytes % _bytesPerFrame;
    final samples = Float32List.sublistView(
      aligned,
      0,
      wholeFramesLengthInBytes,
    );
    for (var i = 0; i + 1 < samples.length; i += 2) {
      final left = samples[i];
      final right = samples[i + 1];
      final magnitude = math.max(left.abs(), right.abs());
      if (magnitude > _peak) _peak = magnitude;
      _sumOfSquaresLeft += left * left;
      _sumOfSquaresRight += right * right;
    }
    final frameCount = samples.length ~/ 2;
    _frames += frameCount;
    totalFrames += frameCount;
  }

  static double _largestMagnitude(Float32List wave) {
    var largest = 0.0;
    for (final sample in wave) {
      final magnitude = sample.abs();
      if (magnitude > largest) largest = magnitude;
    }
    return largest;
  }

  /// Call often (every frame): keeps the largest sample of each new window.
  void poll() {
    final mix = _mixAnalyzer;
    if (mix != null && mix.revision != _mixRevision) {
      _mixRevision = mix.revision;
      _mixPeak = math.max(_mixPeak, _largestMagnitude(mix.wave));
    }
    final world = _worldAnalyzer;
    if (world != null && world.revision != _worldRevision) {
      _worldRevision = world.revision;
      _worldPeak = math.max(_worldPeak, _largestMagnitude(world.wave));
    }
  }

  /// Returns what was measured since the last call, and starts over.
  MeterReading take() {
    poll();
    final frames = _frames;
    final reading = MeterReading(
      frames: frames,
      peak: _peak,
      energy: _sumOfSquaresLeft + _sumOfSquaresRight,
      rmsLeft: frames == 0 ? 0 : math.sqrt(_sumOfSquaresLeft / frames),
      rmsRight: frames == 0 ? 0 : math.sqrt(_sumOfSquaresRight / frames),
      mixPeak: _mixPeak,
      worldPeak: _worldPeak,
    );
    _frames = 0;
    _peak = 0;
    _sumOfSquaresLeft = 0;
    _sumOfSquaresRight = 0;
    _mixPeak = 0;
    _worldPeak = 0;
    return reading;
  }

  void stop(SoloudBackend backend) {
    try {
      _mixAnalyzer?.dispose();
      _worldAnalyzer?.dispose();
      backend.engine.system?.stopMixerOutputStream();
    } on Object catch (stopError) {
      error ??= '$stopError';
    }
    _outputSubscription?.cancel();
    _outputSubscription = null;
  }
}

/// The result of one stress burst.
class StressResult {
  StressResult(this.name);
  final String name;

  // How the mix answered the play calls: see AudioStats.
  int requested = 0;
  int started = 0;
  int gated = 0;
  int boosted = 0;
  int stolen = 0;

  /// The most one-shot voices that sounded at once, over every family.
  int maxLiveVoices = 0;

  /// The most voices the engine itself reported at once.
  int maxBackendVoices = 0;
  final Map<SfxFamily, int> maxPerFamily = {};

  // The time spent inside play().
  int playMicrosTotal = 0;
  int playMicrosWorst = 0;

  /// How long the whole burst took.
  Duration elapsed = Duration.zero;

  bool get withinCaps =>
      maxPerFamily.entries.every((entry) => entry.value <= entry.key.maxVoices);

  @override
  String toString() {
    final families = [
      for (final entry in maxPerFamily.entries)
        if (entry.value > 0)
          '${entry.key.name} ${entry.value}/${entry.key.maxVoices}',
    ].join(', ');
    final meanPlayMicros = requested == 0 ? 0 : playMicrosTotal / requested;
    return '$name: $requested requested in ${elapsed.inMilliseconds} ms, '
        'started $started, gated $gated, raised $boosted, stolen $stolen; most '
        'voices at once per family: $families (within caps: $withinCaps); '
        'most one-shot voices $maxLiveVoices; most engine voices '
        '$maxBackendVoices; play() cost mean '
        '${meanPlayMicros.toStringAsFixed(1)} us, worst $playMicrosWorst us';
  }
}

/// Drives a [SoloudGameAudio] the way the game will, plus the measurements.
class AudioBench {
  AudioBench() : audio = SoloudGameAudio();

  /// One frame of the game at 144 frames per second.
  static const Duration _framePeriod = Duration(milliseconds: 7);

  static const Duration _sixtiethOfASecond = Duration(microseconds: 16667);

  /// The master volume of the automatic run, low so that it can run on a
  /// desk without being a nuisance.
  static const double _autoMasterVolume = 0.3;

  /// An output peak under this counts as silence.
  static const double _silentPeak = 1e-4;

  final SoloudGameAudio audio;
  final OutputMeter meter = OutputMeter();
  final math.Random _random = math.Random(42);
  Timer? _frameTimer;

  final vm.Vector3 listenerPosition = vm.Vector3(0, 2, 8);
  final vm.Vector3 listenerForward = vm.Vector3(0, 0, -1);

  // The number of setListener calls and the time spent in them, for the
  // mean cost the automatic run logs.
  int listenerCalls = 0;
  int listenerMicros = 0;

  String get _meanListenerMicros =>
      (listenerMicros / math.max(1, listenerCalls)).toStringAsFixed(1);

  SoloudBackend? get soloudBackend {
    final backend = audio.backend;
    return backend is SoloudBackend ? backend : null;
  }

  String get _meterErrorSuffix =>
      meter.error == null ? '' : ', meter error ${meter.error}';

  Future<void> load() async {
    await audio.load();
    _log(
      'init: state ${audio.state.name}'
      '${audio.failure == null ? '' : ' (${audio.failure})'}, '
      'load time ${audio.loadTime.inMilliseconds} ms, files loaded '
      '${audio.loadedFileCount}/$_soundFileCount, missing '
      '${audio.missingFiles}',
    );
    final backend = soloudBackend;
    if (audio.isReady && backend != null) {
      meter.start(backend);
      final system = backend.engine.system;
      _log(
        'engine: backend ${backend.engine.backendName}, sample rate '
        '${system?.sampleRate}, render-ahead ring '
        '${system?.isRenderAheadEnabled}, output latency '
        '${backend.engine.outputLatency.inMilliseconds} ms, voice limit '
        '${backend.engine.maxActiveVoices} + buses, idle engine voices '
        '${audio.backendVoiceCount}$_meterErrorSuffix',
      );
    }
    // What the game does every frame.
    _frameTimer = Timer.periodic(_framePeriod, (_) => frame());
  }

  void frame() {
    final watch = Stopwatch()..start();
    audio.setListener(listenerPosition, listenerForward);
    listenerMicros += watch.elapsedMicroseconds;
    listenerCalls++;
    meter.poll();
  }

  void dispose() {
    _frameTimer?.cancel();
    final backend = soloudBackend;
    if (backend != null) meter.stop(backend);
    audio.dispose();
  }

  /// A place [meters] straight ahead of where the listener rests, which is
  /// at (0, 2, 8) looking down -Z.
  static vm.Vector3 positionAhead(double meters) =>
      vm.Vector3(0, 2, 8 - meters);

  /// Where the automatic run plays each world sound to hear it clearly.
  static final vm.Vector3 _nearby = positionAhead(6);

  /// A random place where a tower could stand: up to 8 m to either side, up
  /// to 6 m high, 26 to 42 m ahead of the resting listener.
  vm.Vector3 randomTargetPosition() => vm.Vector3(
    _random.nextDouble() * 16 - 8,
    _random.nextDouble() * 6,
    -18 - _random.nextDouble() * 16,
  );

  /// What a stress burst draws from. A sound that is listed more often is
  /// played more often.
  static const List<Sfx> _burstSounds = [
    Sfx.impactWood,
    Sfx.impactWood,
    Sfx.impactWood,
    Sfx.impactWood,
    Sfx.impactStone,
    Sfx.impactStone,
    Sfx.impactStone,
    Sfx.impactGround,
    Sfx.impactGround,
    Sfx.glassBreak,
    Sfx.villagerOuch,
    Sfx.poof,
  ];

  /// 60 mixed impacts in a second, one per sixtieth.
  Future<StressResult> stressBurst() =>
      stress('burst', count: 60, batches: 60, gap: _sixtiethOfASecond);

  /// An explosion, then 40 mixed impacts within three frames.
  Future<StressResult> stressCollapse() {
    audio.play(Sfx.explosion, position: randomTargetPosition());
    return stress('collapse', count: 40, batches: 3, gap: _framePeriod);
  }

  /// Fires [count] mixed impacts in [batches] equal groups, [gap] apart.
  Future<StressResult> stress(
    String name, {
    required int count,
    required int batches,
    required Duration gap,
  }) async {
    final result = StressResult(name);
    final statsBefore = (
      gated: audio.stats.gated,
      boosted: audio.stats.boosted,
      stolen: audio.stats.stolen,
      played: audio.stats.played,
    );
    final sinceStart = Stopwatch()..start();
    final playCall = Stopwatch();
    final countPerBatch = (count / batches).ceil();
    var fired = 0;
    for (var batch = 0; batch < batches && fired < count; batch++) {
      for (var i = 0; i < countPerBatch && fired < count; i++, fired++) {
        final sfx = _burstSounds[_random.nextInt(_burstSounds.length)];
        final volume = 0.35 + 0.65 * _random.nextDouble();
        final position = randomTargetPosition();
        playCall
          ..reset()
          ..start();
        audio.play(sfx, volume: volume, position: position);
        playCall.stop();
        result.playMicrosTotal += playCall.elapsedMicroseconds;
        result.playMicrosWorst = math.max(
          result.playMicrosWorst,
          playCall.elapsedMicroseconds,
        );
        result.requested++;
      }
      _recordVoicePeaks(result);
      // Wait for the wall clock, not for a count of timer ticks: Windows
      // timers are coarse.
      final nextBatchAt = gap * (batch + 1);
      final untilNextBatch = nextBatchAt - sinceStart.elapsed;
      if (untilNextBatch > Duration.zero) {
        await Future<void>.delayed(untilNextBatch);
      }
      _recordVoicePeaks(result);
    }
    result
      ..elapsed = sinceStart.elapsed
      ..started = audio.stats.played - statsBefore.played
      ..gated = audio.stats.gated - statsBefore.gated
      ..boosted = audio.stats.boosted - statsBefore.boosted
      ..stolen = audio.stats.stolen - statsBefore.stolen;
    return result;
  }

  void _recordVoicePeaks(StressResult result) {
    var liveVoices = 0;
    for (final family in SfxFamily.values) {
      final familyVoices = audio.liveVoices(family);
      liveVoices += familyVoices;
      result.maxPerFamily[family] = math.max(
        result.maxPerFamily[family] ?? 0,
        familyVoices,
      );
    }
    result.maxLiveVoices = math.max(result.maxLiveVoices, liveVoices);
    result.maxBackendVoices = math.max(
      result.maxBackendVoices,
      audio.backendVoiceCount,
    );
  }

  /// What leaves the mixer during the next [milliseconds].
  Future<MeterReading> measure(int milliseconds) async {
    meter.take();
    await _wait(milliseconds);
    return meter.take();
  }

  Future<void> waitForSilence({int maxMilliseconds = 3500}) async {
    final watch = Stopwatch()..start();
    while (audio.liveVoiceCount > 0 &&
        watch.elapsedMilliseconds < maxMilliseconds) {
      await _wait(20);
    }
    // What was mixed ahead still has to leave the device.
    await _wait(150);
  }

  bool _haveAllChecksPassed = true;

  /// Logs one check of the automatic run, and remembers a failure.
  void _check(String what, bool passed) {
    _log('${passed ? 'PASS' : 'FAIL'}: $what');
    if (!passed) _haveAllChecksPassed = false;
  }

  /// Plays everything, measures, logs. Returns false when a check failed.
  Future<bool> runAuto() async {
    _haveAllChecksPassed = true;
    audio.masterVolume = _autoMasterVolume;
    _log('master volume $_autoMasterVolume for this run');
    _check('backend initialized', audio.isReady);
    _check(
      'all $_soundFileCount files loaded',
      audio.loadedFileCount == _soundFileCount,
    );
    if (!audio.isReady) return false;
    final backend = soloudBackend!;
    final idleVoices = audio.backendVoiceCount;

    await _checkMissingFileIsReported(backend);
    await _checkSilenceThenClick();
    for (final sfx in Sfx.values) {
      await _checkEveryVariationOf(sfx);
    }
    await waitForSilence();
    _check('no play error so far', audio.stats.errors == 0);

    await _checkDistanceAndDirection();
    await waitForSilence();
    _log(
      'setListener (camera still) mean $_meanListenerMicros us '
      'over $listenerCalls calls',
    );

    final beds = await _checkLoopsStart();
    await _checkMuteAndPause(beds);
    await _checkMusicVolumeAndRetune();
    await _checkWhooshSweep();
    await _checkStress(backend, idleVoices);
    await _checkReturnToSilence(idleVoices);

    _log('totals: ${audio.stats}');
    _log('mixer frames captured: ${meter.totalFrames}$_meterErrorSuffix');
    return _haveAllChecksPassed;
  }

  // A missing file must be an error the loader can catch, not a crash.
  Future<void> _checkMissingFileIsReported(SoloudBackend backend) async {
    try {
      await backend.loadClip('assets/audio/does_not_exist.ogg');
      _check('a missing file is reported', false);
    } on Object catch (error) {
      final firstLine = '$error'.split('\n').first;
      _check('a missing file is reported ($firstLine)', true);
    }
  }

  // From silence: nothing, a click, nothing again.
  Future<void> _checkSilenceThenClick() async {
    await _wait(300);
    final silenceBefore = await measure(250);
    audio.play(Sfx.uiClick);
    final click = await measure(250);
    final silenceAfter = await measure(250);
    _log('silence before: $silenceBefore');
    _log('ui_click:       $click');
    _log('silence after:  $silenceAfter');
    _check('the mixer output is captured', silenceBefore.frames > 4000);
    _check(
      'silence reads zero',
      silenceBefore.peak < 1e-5 && silenceAfter.peak < 1e-5,
    );
    _check('a played sound reads non-zero', click.peak > 0.005);
  }

  // Plays [sfx] until every variation was heard.
  Future<void> _checkEveryVariationOf(Sfx sfx) async {
    const maxTries = 16;
    final heardFiles = <String>{};
    final filesInPlayOrder = <String>[];
    var tries = 0;
    var loudestPeak = 0.0;
    var immediateRepeats = 0;
    while (heardFiles.length < sfx.files.length && tries < maxTries) {
      tries++;
      final playedBefore = audio.stats.played;
      audio.play(sfx, position: sfxMix(sfx).isPositional ? _nearby : null);
      // Long enough to hear it, and past the retrigger interval, so that
      // the next try is not dropped.
      final reading = await measure(
        math.max(200, sfxMix(sfx).minIntervalMs + 20),
      );
      final hasStarted = audio.stats.played == playedBefore + 1;
      if (hasStarted) {
        final file = audio.lastFile(sfx)!;
        final isImmediateRepeat =
            filesInPlayOrder.isNotEmpty && filesInPlayOrder.last == file;
        if (isImmediateRepeat) immediateRepeats++;
        filesInPlayOrder.add(file);
        heardFiles.add(file);
        loudestPeak = math.max(loudestPeak, reading.peak);
      }
    }
    _log(
      'play ${sfx.name}: ${filesInPlayOrder.join(' ')} | peak '
      '${_formatLevel(loudestPeak)} (${_formatDecibels(loudestPeak)}) | '
      'one-shot voices ${audio.liveVoiceCount}, engine voices '
      '${audio.backendVoiceCount}',
    );
    _check(
      '${sfx.name}: all ${sfx.files.length} variation(s) played, audible, '
      'no immediate repeat',
      heardFiles.length == sfx.files.length &&
          loudestPeak > 0.002 &&
          (sfx.files.length == 1 || immediateRepeats == 0),
    );
  }

  // With the poof, as it has one variation: every play is the same sound.
  Future<MeterReading> _measurePoofAt(vm.Vector3 position) async {
    meter.take();
    audio.play(Sfx.poof, position: position);
    await _wait(620);
    return meter.take();
  }

  Future<void> _checkDistanceAndDirection() async {
    final near = await _measurePoofAt(positionAhead(4));
    final far = await _measurePoofAt(positionAhead(40));
    final gone = await _measurePoofAt(positionAhead(130));
    final left = await _measurePoofAt(vm.Vector3(-20, 2, 8));
    final right = await _measurePoofAt(vm.Vector3(20, 2, 8));
    final energyRatio = near.energy == 0
        ? 0.0
        : math.sqrt(far.energy / near.energy);
    _log('poof 4 m ahead:   $near');
    _log('poof 40 m ahead:  $far');
    _log('poof 130 m ahead: $gone');
    _log('poof 20 m left:   $left');
    _log('poof 20 m right:  $right');
    final peakRatio = near.peak == 0 ? 0.0 : far.peak / near.peak;
    final tableGain = WorldFalloff.gainAt(40);
    _log(
      'level at 40 m / level at 4 m: peak ${peakRatio.toStringAsFixed(3)}, '
      'energy ${energyRatio.toStringAsFixed(3)} (the table says '
      '${tableGain.toStringAsFixed(3)}; the pitch jitter of '
      'each play moves the energy figure a little)',
    );
    _check(
      'a collapse 40 m away is clearly audible, as the table says',
      (peakRatio - tableGain).abs() < 0.03 &&
          (energyRatio - tableGain).abs() < 0.08,
    );
    _check('beyond the maximum distance is silent', gone.peak < _silentPeak);
    _check(
      'left is left and right is right',
      left.rmsLeft > left.rmsRight * 1.5 &&
          right.rmsRight > right.rmsLeft * 1.5,
    );
  }

  /// Starts the ambience and the music, and returns what the two beds
  /// measure together.
  Future<MeterReading> _checkLoopsStart() async {
    audio
      ..setLoop(SfxLoop.ambientMeadow, volume: 1)
      ..setLoop(SfxLoop.music, volume: 1);
    await _wait(1250);
    final beds = await measure(400);
    _log(
      'loops started (ambient + music), engine voices '
      '${audio.backendVoiceCount}: $beds',
    );
    _check(
      'ambient and music loops started',
      audio.isLoopPlaying(SfxLoop.ambientMeadow) &&
          audio.isLoopPlaying(SfxLoop.music) &&
          beds.rms > 0.0005,
    );
    return beds;
  }

  Future<void> _checkMuteAndPause(MeterReading beds) async {
    audio.muted = true;
    await _wait(250);
    final muted = await measure(250);
    audio.muted = false;
    await _wait(250);
    audio.pauseAll();
    await _wait(250);
    final paused = await measure(250);
    audio.resumeAll();
    await _wait(250);
    final resumed = await measure(400);
    _log('muted:   $muted');
    _log('paused:  $paused');
    _log('resumed: $resumed');
    _check('mute silences the output', muted.peak < _silentPeak);
    _check('pauseAll silences the output', paused.peak < _silentPeak);
    _check(
      'unmute and resumeAll bring the loops back',
      resumed.rms > beds.rms * 0.5 &&
          audio.isLoopPlaying(SfxLoop.music) &&
          audio.isLoopPlaying(SfxLoop.ambientMeadow),
    );
  }

  // Leaves both beds playing at full volume, as it found them.
  Future<void> _checkMusicVolumeAndRetune() async {
    audio.setLoop(SfxLoop.ambientMeadow, volume: 0);
    await _wait(900);
    final musicOnly = await measure(600);
    audio.musicVolume = 0.5;
    await _wait(200);
    final musicHalf = await measure(600);
    audio.musicVolume = 1;
    audio.setLoop(SfxLoop.music, volume: 0.5);
    await _wait(450);
    final musicRetuned = await measure(600);
    audio.setLoop(SfxLoop.music, volume: 1);
    _log('music alone:               $musicOnly');
    _log('music, musicVolume 0.5:    $musicHalf');
    _log('music, setLoop volume 0.5: $musicRetuned');
    _check(
      'the ambient loop stopped after its fade-out',
      !audio.isLoopPlaying(SfxLoop.ambientMeadow),
    );
    _check(
      'musicVolume 0.5 about halves the music',
      musicHalf.rms < musicOnly.rms * 0.75 &&
          musicHalf.rms > musicOnly.rms * 0.3,
    );
    _check(
      'retuning the music loop to 0.5 about halves it',
      musicRetuned.rms < musicOnly.rms * 0.75 &&
          musicRetuned.rms > musicOnly.rms * 0.3,
    );
    audio.setLoop(SfxLoop.ambientMeadow, volume: 1);
  }

  // The rock whoosh, driven every frame for a second while the camera
  // moves.
  Future<void> _checkWhooshSweep() async {
    const sweepMilliseconds = 1000;
    final retunesBefore = audio.stats.loopRetunes;
    final skipsBefore = audio.stats.loopSkips;
    final deferredBefore = audio.stats.loopDeferred;
    listenerCalls = 0;
    listenerMicros = 0;
    var setLoopCalls = 0;
    var setLoopMicrosTotal = 0;
    var setLoopMicrosWorst = 0;
    final sweep = Stopwatch()..start();
    final setLoopCall = Stopwatch();
    meter.take();
    while (sweep.elapsedMilliseconds < sweepMilliseconds) {
      // From 0 to 1 over the sweep.
      final progress = sweep.elapsedMilliseconds / sweepMilliseconds;
      listenerPosition.setValues(0, 2 + 3 * progress, 8 - 20 * progress);
      setLoopCall
        ..reset()
        ..start();
      audio.setLoop(
        SfxLoop.rockWhoosh,
        volume: 0.15 + 0.85 * math.sin(progress * math.pi),
        pitch: 0.7 + 0.8 * progress,
      );
      setLoopCall.stop();
      setLoopCalls++;
      setLoopMicrosTotal += setLoopCall.elapsedMicroseconds;
      setLoopMicrosWorst = math.max(
        setLoopMicrosWorst,
        setLoopCall.elapsedMicroseconds,
      );
      await Future<void>.delayed(_framePeriod);
    }
    final whoosh = meter.take();
    final wasWhooshPlaying = audio.isLoopPlaying(SfxLoop.rockWhoosh);
    audio.setLoop(SfxLoop.rockWhoosh, volume: 0);
    listenerPosition.setValues(0, 2, 8);
    final retunesSent = audio.stats.loopRetunes - retunesBefore;
    _log(
      'rock_whoosh driven $setLoopCalls times in 1 s: '
      '$retunesSent retunes sent, '
      '${audio.stats.loopSkips - skipsBefore} skipped, '
      '${audio.stats.loopDeferred - deferredBefore} deferred; setLoop cost '
      'mean ${(setLoopMicrosTotal / setLoopCalls).toStringAsFixed(1)} us, '
      'worst $setLoopMicrosWorst us; setListener (moving) mean '
      '$_meanListenerMicros us '
      'over $listenerCalls calls',
    );
    _log('whoosh over the beds: $whoosh');
    _check('the whoosh loop played while driven', wasWhooshPlaying);
    _check(
      'the whoosh was retuned, at most once per 30 ms',
      retunesSent > 10 && retunesSent <= 36,
    );
    await _wait(400);
    _check('the whoosh loop stopped', !audio.isLoopPlaying(SfxLoop.rockWhoosh));
  }

  // Over the ambience and the music, as in the game.
  Future<void> _checkStress(SoloudBackend backend, int idleVoices) async {
    meter.take();
    final burst = await stressBurst();
    await _wait(500);
    final burstLevel = meter.take();
    _log('$burst');
    _log('burst level: $burstLevel');
    await waitForSilence();

    meter.take();
    final collapse = await stressCollapse();
    await _wait(700);
    final collapseLevel = meter.take();
    _log('$collapse (plus one explosion)');
    _log('collapse level: $collapseLevel');

    _checkStressResult(burst, burstLevel, backend, idleVoices);
    _checkStressResult(collapse, collapseLevel, backend, idleVoices);
    _check('no backend error during the run', audio.stats.errors == 0);
  }

  void _checkStressResult(
    StressResult result,
    MeterReading level,
    SoloudBackend backend,
    int idleVoices,
  ) {
    final ceiling = math.pow(10, MixLimits.limiterCeilingDb / 20).toDouble();
    _check('${result.name}: voices stayed within the caps', result.withinCaps);
    _check(
      '${result.name}: engine voices stayed under its limit of '
      '${backend.engine.maxActiveVoices} + $idleVoices buses',
      result.maxBackendVoices <= backend.engine.maxActiveVoices + idleVoices,
    );
    // The master volume comes after the limiter, so this is what the
    // limiter let through.
    final peakAtFullVolume = level.peak / _autoMasterVolume;
    _log(
      '${result.name}: output peak ${_formatLevel(level.peak)} at master '
      '$_autoMasterVolume, so ${_formatLevel(peakAtFullVolume)} '
      '(${_formatDecibels(peakAtFullVolume)}) at full volume; limiter ceiling '
      '${_formatLevel(ceiling)}; world bus before the limiter peaked at '
      '${_formatLevel(level.worldPeak)} '
      '(${_formatDecibels(level.worldPeak)})',
    );
    _check(
      '${result.name}: no clipping (peak at full volume under 1.0)',
      level.peak > 0.01 && peakAtFullVolume < 1.0,
    );
  }

  // Stops the loops and comes back to silence.
  Future<void> _checkReturnToSilence(int idleVoices) async {
    await waitForSilence();
    audio
      ..setLoop(SfxLoop.ambientMeadow, volume: 0)
      ..setLoop(SfxLoop.music, volume: 0);
    await _wait(1300);
    final end = await measure(250);
    _log(
      'after stopping the loops, engine voices ${audio.backendVoiceCount}:'
      ' $end',
    );
    _check(
      'loops stopped and the output is silent again',
      end.peak < _silentPeak &&
          !audio.isLoopPlaying(SfxLoop.music) &&
          !audio.isLoopPlaying(SfxLoop.ambientMeadow),
    );
    _check(
      'every voice was released (engine voices back to $idleVoices)',
      audio.backendVoiceCount == idleVoices,
    );
  }
}

class AudioBenchApp extends StatelessWidget {
  const AudioBenchApp({super.key, required this.args});

  final DevArgs args;

  @override
  Widget build(BuildContext context) {
    return CaptureHarness(
      args: args,
      child: MaterialApp(
        title: 'Topple Town audio bench',
        debugShowCheckedModeBanner: false,
        theme: ThemeData.dark(),
        home: Scaffold(body: AudioBenchView(args: args)),
      ),
    );
  }
}

class AudioBenchView extends StatefulWidget {
  const AudioBenchView({super.key, required this.args});

  final DevArgs args;

  @override
  State<AudioBenchView> createState() => _AudioBenchViewState();
}

class _AudioBenchViewState extends State<AudioBenchView> {
  final AudioBench bench = AudioBench();
  late final AppLifecycleListener _lifecycle;
  Timer? _meterRefreshTimer;
  String status = 'loading...';
  String meterLine = '';

  /// Whether the sound buttons place their sound in the world,
  /// [distanceMeters] ahead of the listener, or play it flat.
  bool isPositional = true;
  double distanceMeters = 25;
  bool _isShutDown = false;
  final Map<SfxLoop, double> loopVolumes = {
    for (final loop in SfxLoop.values) loop: 0,
  };
  double whooshPitch = 1;

  SoloudGameAudio get audio => bench.audio;

  @override
  void initState() {
    super.initState();
    // Closing the window: stop the audio device before the process ends.
    _lifecycle = AppLifecycleListener(
      onExitRequested: () async {
        _shutDown('window closed');
        return AppExitResponse.exit;
      },
    );
    _start();
  }

  Future<void> _start() async {
    await bench.load();
    if (!mounted) return;
    setState(() {
      status =
          '${audio.state.name}: ${audio.loadedFileCount}/$_soundFileCount '
          'files in ${audio.loadTime.inMilliseconds} ms'
          '${audio.failure == null ? '' : ' (${audio.failure})'}';
    });
    CaptureHarness.markSceneReady();
    if (widget.args.scenario == 'auto') {
      await _runAutoScenarioAndExit();
      return;
    }
    _startMeterRefresh();
  }

  /// Does not return: the process ends with exit code 0 when every check
  /// passed, and 1 otherwise.
  Future<void> _runAutoScenarioAndExit() async {
    var ok = false;
    try {
      ok = await bench.runAuto();
    } on Object catch (error, stack) {
      _log('FAIL: the scenario threw: $error\n$stack');
    }
    _log(ok ? 'RESULT: all checks passed' : 'RESULT: some checks FAILED');
    _shutDown('scenario finished');
    // Let the log reach the file, then leave.
    await _wait(300);
    _log('exiting');
    await stdout.flush();
    exit(ok ? 0 : 1);
  }

  void _startMeterRefresh() {
    _meterRefreshTimer = Timer.periodic(const Duration(milliseconds: 200), (_) {
      if (!mounted) return;
      final reading = bench.meter.take();
      setState(() {
        meterLine =
            'out peak ${_formatDecibels(reading.peak)}  mix bus '
            '${_formatDecibels(reading.mixPeak)}  world bus '
            '${_formatDecibels(reading.worldPeak)}  |  one-shot voices '
            '${audio.liveVoiceCount}, engine voices '
            '${audio.backendVoiceCount}  |  ${audio.stats}';
      });
    });
  }

  void _shutDown(String why) {
    if (_isShutDown) return;
    _isShutDown = true;
    _meterRefreshTimer?.cancel();
    final watch = Stopwatch()..start();
    bench.dispose();
    _log(
      'disposed ($why) in ${watch.elapsedMilliseconds} ms, state '
      '${audio.state.name}, errors ${audio.stats.errors}',
    );
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _shutDown('widget disposed');
    super.dispose();
  }

  void _play(Sfx sfx) {
    audio.play(
      sfx,
      position: isPositional ? AudioBench.positionAhead(distanceMeters) : null,
    );
    _log(
      'play ${sfx.name} -> ${audio.lastFile(sfx)} (one-shot voices '
      '${audio.liveVoiceCount})',
    );
  }

  void _setLoop(SfxLoop loop, double volume) {
    setState(() => loopVolumes[loop] = volume);
    audio.setLoop(
      loop,
      volume: volume,
      pitch: loop == SfxLoop.rockWhoosh ? whooshPitch : 1,
    );
  }

  Future<void> _runStress(Future<StressResult> Function() stress) async {
    final result = await stress();
    _log('$result');
  }

  Widget _slider(
    String label,
    double value,
    ValueChanged<double> onChanged, {
    double min = 0,
    double max = 1,
  }) {
    return Row(
      children: [
        SizedBox(width: 190, child: Text('$label ${value.toStringAsFixed(2)}')),
        Expanded(
          child: Slider(value: value, min: min, max: max, onChanged: onChanged),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text('Audio bench: $status'),
        Text(meterLine, style: const TextStyle(fontSize: 12)),
        const SizedBox(height: 12),
        _buildPlacementRow(),
        _buildSoundButtons(),
        const SizedBox(height: 12),
        ..._buildLoopSliders(),
        const SizedBox(height: 12),
        _buildStressAndPauseControls(),
        ..._buildVolumeSliders(),
      ],
    );
  }

  Widget _buildPlacementRow() {
    return Row(
      children: [
        const Text('In the world'),
        Switch(
          value: isPositional,
          onChanged: (value) => setState(() => isPositional = value),
        ),
        Expanded(
          child: _slider(
            'distance m',
            distanceMeters,
            (value) => setState(() => distanceMeters = value),
            min: 1,
            max: 130,
          ),
        ),
      ],
    );
  }

  Widget _buildSoundButtons() {
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final sfx in Sfx.values)
          ElevatedButton(onPressed: () => _play(sfx), child: Text(sfx.name)),
      ],
    );
  }

  List<Widget> _buildLoopSliders() {
    return [
      for (final loop in SfxLoop.values)
        _slider(
          'loop ${loop.name}',
          loopVolumes[loop]!,
          (value) => _setLoop(loop, value),
        ),
      _slider(
        'whoosh pitch',
        whooshPitch,
        (value) {
          setState(() => whooshPitch = value);
          _setLoop(SfxLoop.rockWhoosh, loopVolumes[SfxLoop.rockWhoosh]!);
        },
        min: 0.5,
        max: 2,
      ),
    ];
  }

  Widget _buildStressAndPauseControls() {
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        ElevatedButton(
          onPressed: () => _runStress(bench.stressBurst),
          child: const Text('stress: 60 impacts in 1 s'),
        ),
        ElevatedButton(
          onPressed: () => _runStress(bench.stressCollapse),
          child: const Text('stress: explosion + 40 impacts in 3 frames'),
        ),
        FilterChip(
          label: const Text('mute'),
          selected: audio.muted,
          onSelected: (value) => setState(() => audio.muted = value),
        ),
        FilterChip(
          label: const Text('pause all'),
          selected: audio.isPaused,
          onSelected: (value) =>
              setState(() => value ? audio.pauseAll() : audio.resumeAll()),
        ),
        FilterChip(
          label: const Text('pause world'),
          selected: audio.worldPaused,
          onSelected: (value) => setState(() => audio.worldPaused = value),
        ),
      ],
    );
  }

  List<Widget> _buildVolumeSliders() {
    return [
      _slider(
        'master',
        audio.masterVolume,
        (value) => setState(() => audio.masterVolume = value),
      ),
      _slider(
        'music',
        audio.musicVolume,
        (value) => setState(() => audio.musicVolume = value),
      ),
      _slider(
        'effects',
        audio.effectsVolume,
        (value) => setState(() => audio.effectsVolume = value),
      ),
    ];
  }
}
