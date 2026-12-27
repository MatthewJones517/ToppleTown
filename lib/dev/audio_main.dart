/// Audio bench: a tiny separate entry point for the game's sound.
///
///   flutter build windows --debug -t lib/dev/audio_main.dart
///   build/windows/x64/runner/Debug/slingshot.exe --scenario=auto \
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

String _db(double level) => level <= 1e-7
    ? '-inf dB'
    : '${(20 * math.log(level) / math.ln10).toStringAsFixed(1)} dB';

String _f(double value) => value.toStringAsFixed(4);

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
      'out peak ${_f(peak)} (${_db(peak)}) rms L ${_f(rmsLeft)} '
      'R ${_f(rmsRight)}, mix-bus peak ${_f(mixPeak)}, world-bus peak '
      '${_f(worldPeak)}, $frames frames';
}

/// Reads back what is really played: the final mixer output as float
/// samples (flutter_soloud's mixer output stream) and the raw waveform of
/// two buses (flutter_scene analyzers).
class OutputMeter {
  StreamSubscription<Uint8List>? _output;
  AudioAnalyzer? _mix;
  AudioAnalyzer? _world;
  int _mixRevision = -1;
  int _worldRevision = -1;

  int _frames = 0;
  double _peak = 0;
  double _squaresLeft = 0;
  double _squaresRight = 0;
  double _mixPeak = 0;
  double _worldPeak = 0;

  int totalFrames = 0;
  String? error;

  void start(SoloudBackend backend) {
    try {
      final soloud = backend.engine.system;
      _output = soloud
          ?.startMixerOutputStream(chunkPCMFrames: 2048)
          .listen(_onChunk, onError: (Object e) => error ??= '$e');
      _mix = backend.mixBus?.createAnalyzer(fft: false, release: Duration.zero);
      _world = backend
          .bus(AudioChannel.world)
          ?.createAnalyzer(fft: false, release: Duration.zero);
    } on Object catch (e) {
      error = '$e';
    }
  }

  // Interleaved stereo float32.
  void _onChunk(Uint8List chunk) {
    final aligned = chunk.offsetInBytes % 4 == 0
        ? chunk
        : Uint8List.fromList(chunk);
    final samples = Float32List.sublistView(
      aligned,
      0,
      aligned.lengthInBytes - aligned.lengthInBytes % 8,
    );
    for (var i = 0; i + 1 < samples.length; i += 2) {
      final left = samples[i];
      final right = samples[i + 1];
      final magnitude = math.max(left.abs(), right.abs());
      if (magnitude > _peak) _peak = magnitude;
      _squaresLeft += left * left;
      _squaresRight += right * right;
    }
    _frames += samples.length ~/ 2;
    totalFrames += samples.length ~/ 2;
  }

  static double _rawPeak(Float32List wave) {
    var peak = 0.0;
    for (final sample in wave) {
      final magnitude = sample.abs();
      if (magnitude > peak) peak = magnitude;
    }
    return peak;
  }

  /// Call often (every frame): keeps the largest sample of each new window.
  void poll() {
    final mix = _mix;
    if (mix != null && mix.revision != _mixRevision) {
      _mixRevision = mix.revision;
      _mixPeak = math.max(_mixPeak, _rawPeak(mix.wave));
    }
    final world = _world;
    if (world != null && world.revision != _worldRevision) {
      _worldRevision = world.revision;
      _worldPeak = math.max(_worldPeak, _rawPeak(world.wave));
    }
  }

  MeterReading take() {
    poll();
    final frames = _frames;
    final reading = MeterReading(
      frames: frames,
      peak: _peak,
      energy: _squaresLeft + _squaresRight,
      rmsLeft: frames == 0 ? 0 : math.sqrt(_squaresLeft / frames),
      rmsRight: frames == 0 ? 0 : math.sqrt(_squaresRight / frames),
      mixPeak: _mixPeak,
      worldPeak: _worldPeak,
    );
    _frames = 0;
    _peak = 0;
    _squaresLeft = 0;
    _squaresRight = 0;
    _mixPeak = 0;
    _worldPeak = 0;
    return reading;
  }

  void stop(SoloudBackend backend) {
    try {
      _mix?.dispose();
      _world?.dispose();
      backend.engine.system?.stopMixerOutputStream();
    } on Object catch (e) {
      error ??= '$e';
    }
    _output?.cancel();
    _output = null;
  }
}

/// The result of one stress burst.
class StressResult {
  StressResult(this.name);
  final String name;
  int requested = 0;
  int started = 0;
  int gated = 0;
  int boosted = 0;
  int stolen = 0;
  int maxLive = 0;
  int maxBackendVoices = 0;
  final Map<SfxFamily, int> maxPerFamily = {};
  int playMicrosTotal = 0;
  int playMicrosWorst = 0;
  Duration took = Duration.zero;

  bool get withinCaps =>
      maxPerFamily.entries.every((entry) => entry.value <= entry.key.maxVoices);

  @override
  String toString() {
    final families = [
      for (final entry in maxPerFamily.entries)
        if (entry.value > 0)
          '${entry.key.name} ${entry.value}/${entry.key.maxVoices}',
    ].join(', ');
    final mean = requested == 0 ? 0 : playMicrosTotal / requested;
    return '$name: $requested requested in ${took.inMilliseconds} ms, started '
        '$started, gated $gated, raised $boosted, stolen $stolen; most '
        'voices at once per family: $families (within caps: $withinCaps); '
        'most one-shot voices $maxLive; most engine voices '
        '$maxBackendVoices; play() cost mean ${mean.toStringAsFixed(1)} us, '
        'worst $playMicrosWorst us';
  }
}

/// Drives a [SoloudGameAudio] the way the game will, plus the measurements.
class AudioBench {
  AudioBench() : audio = SoloudGameAudio();

  final SoloudGameAudio audio;
  final OutputMeter meter = OutputMeter();
  final math.Random _random = math.Random(42);
  Timer? _frames;

  final vm.Vector3 listenerPosition = vm.Vector3(0, 2, 8);
  final vm.Vector3 listenerForward = vm.Vector3(0, 0, -1);
  int listenerCalls = 0;
  int listenerMicros = 0;

  SoloudBackend? get soloud {
    final backend = audio.backend;
    return backend is SoloudBackend ? backend : null;
  }

  Future<void> load() async {
    await audio.load();
    _log(
      'init: state ${audio.state.name}'
      '${audio.failure == null ? '' : ' (${audio.failure})'}, '
      'load time ${audio.loadTime.inMilliseconds} ms, files loaded '
      '${audio.loadedFileCount}/32, missing ${audio.missingFiles}',
    );
    final backend = soloud;
    if (audio.isReady && backend != null) {
      meter.start(backend);
      final system = backend.engine.system;
      _log(
        'engine: backend ${backend.engine.backendName}, sample rate '
        '${system?.sampleRate}, render-ahead ring '
        '${system?.isRenderAheadEnabled}, output latency '
        '${backend.engine.outputLatency.inMilliseconds} ms, voice limit '
        '${backend.engine.maxActiveVoices} + buses, idle engine voices '
        '${audio.backendVoiceCount}${meter.error == null ? '' : ', meter '
                  'error ${meter.error}'}',
      );
    }
    // What the game does every frame.
    _frames = Timer.periodic(const Duration(milliseconds: 7), (_) => frame());
  }

  void frame() {
    final watch = Stopwatch()..start();
    audio.setListener(listenerPosition, listenerForward);
    listenerMicros += watch.elapsedMicroseconds;
    listenerCalls++;
    meter.poll();
  }

  void dispose() {
    _frames?.cancel();
    final backend = soloud;
    if (backend != null) meter.stop(backend);
    audio.dispose();
  }

  vm.Vector3 randomTargetPosition() => vm.Vector3(
    _random.nextDouble() * 16 - 8,
    _random.nextDouble() * 6,
    -18 - _random.nextDouble() * 16,
  );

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

  /// Fires [count] mixed impacts in [batches] equal groups, [gap] apart.
  Future<StressResult> stress(
    String name, {
    required int count,
    required int batches,
    required Duration gap,
  }) async {
    final result = StressResult(name);
    final before = (
      gated: audio.stats.gated,
      boosted: audio.stats.boosted,
      stolen: audio.stats.stolen,
      played: audio.stats.played,
    );
    final watch = Stopwatch()..start();
    final call = Stopwatch();
    final perBatch = (count / batches).ceil();
    var fired = 0;
    for (var batch = 0; batch < batches && fired < count; batch++) {
      for (var i = 0; i < perBatch && fired < count; i++, fired++) {
        final sfx = _burstSounds[_random.nextInt(_burstSounds.length)];
        final volume = 0.35 + 0.65 * _random.nextDouble();
        final position = randomTargetPosition();
        call
          ..reset()
          ..start();
        audio.play(sfx, volume: volume, position: position);
        call.stop();
        result.playMicrosTotal += call.elapsedMicroseconds;
        result.playMicrosWorst = math.max(
          result.playMicrosWorst,
          call.elapsedMicroseconds,
        );
        result.requested++;
      }
      _sampleVoices(result);
      // Wait for the wall clock, not for a count of timer ticks: Windows
      // timers are coarse.
      final next = gap * (batch + 1);
      final wait = next - watch.elapsed;
      if (wait > Duration.zero) await Future<void>.delayed(wait);
      _sampleVoices(result);
    }
    result
      ..took = watch.elapsed
      ..started = audio.stats.played - before.played
      ..gated = audio.stats.gated - before.gated
      ..boosted = audio.stats.boosted - before.boosted
      ..stolen = audio.stats.stolen - before.stolen;
    return result;
  }

  void _sampleVoices(StressResult result) {
    var live = 0;
    for (final family in SfxFamily.values) {
      final count = audio.liveVoices(family);
      live += count;
      result.maxPerFamily[family] = math.max(
        result.maxPerFamily[family] ?? 0,
        count,
      );
    }
    result.maxLive = math.max(result.maxLive, live);
    result.maxBackendVoices = math.max(
      result.maxBackendVoices,
      audio.backendVoiceCount,
    );
  }

  Future<MeterReading> measure(int milliseconds) async {
    meter.take();
    await Future<void>.delayed(Duration(milliseconds: milliseconds));
    return meter.take();
  }

  Future<void> waitForSilence({int maxMilliseconds = 3500}) async {
    final watch = Stopwatch()..start();
    while (audio.liveVoiceCount > 0 &&
        watch.elapsedMilliseconds < maxMilliseconds) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    // What was mixed ahead still has to leave the device.
    await Future<void>.delayed(const Duration(milliseconds: 150));
  }

  /// Plays everything, measures, logs. Returns false when a check failed.
  Future<bool> runAuto() async {
    var ok = true;
    void check(String what, bool passed) {
      _log('${passed ? 'PASS' : 'FAIL'}: $what');
      if (!passed) ok = false;
    }

    const master = 0.3;
    audio.masterVolume = master;
    _log('master volume $master for this run');
    check('backend initialized', audio.isReady);
    check('all 32 files loaded', audio.loadedFileCount == 32);
    if (!audio.isReady) return false;
    final backend = soloud!;
    final idleVoices = audio.backendVoiceCount;

    // A missing file must be an error the loader can catch, not a crash.
    try {
      await backend.loadClip('assets/audio/does_not_exist.ogg');
      check('a missing file is reported', false);
    } on Object catch (error) {
      final text = '$error'.split('\n').first;
      check('a missing file is reported ($text)', true);
    }

    // From silence: nothing, a click, nothing again.
    await Future<void>.delayed(const Duration(milliseconds: 300));
    final silence = await measure(250);
    audio.play(Sfx.uiClick);
    final click = await measure(250);
    final after = await measure(250);
    _log('silence before: $silence');
    _log('ui_click:       $click');
    _log('silence after:  $after');
    check('the mixer output is captured', silence.frames > 4000);
    check('silence reads zero', silence.peak < 1e-5 && after.peak < 1e-5);
    check('a played sound reads non-zero', click.peak > 0.005);

    // Every one-shot, until every variation was heard.
    for (final sfx in Sfx.values) {
      final heard = <String>{};
      final order = <String>[];
      var tries = 0;
      var loudest = 0.0;
      var repeats = 0;
      while (heard.length < sfx.files.length && tries < 16) {
        tries++;
        final played = audio.stats.played;
        audio.play(sfx, position: sfxMix(sfx).positional ? _near : null);
        final reading = await measure(
          math.max(200, sfxMix(sfx).minIntervalMs + 20),
        );
        if (audio.stats.played == played + 1) {
          final file = audio.lastFile(sfx)!;
          if (order.isNotEmpty && order.last == file) repeats++;
          order.add(file);
          heard.add(file);
          loudest = math.max(loudest, reading.peak);
        }
      }
      _log(
        'play ${sfx.name}: ${order.join(' ')} | peak ${_f(loudest)} '
        '(${_db(loudest)}) | one-shot voices ${audio.liveVoiceCount}, engine '
        'voices ${audio.backendVoiceCount}',
      );
      check(
        '${sfx.name}: all ${sfx.files.length} variation(s) played, audible, '
        'no immediate repeat',
        heard.length == sfx.files.length &&
            loudest > 0.002 &&
            (sfx.files.length == 1 || repeats == 0),
      );
    }
    await waitForSilence();
    check('no play error so far', audio.stats.errors == 0);

    // Distance and direction, with a sound that has one variation.
    Future<MeterReading> poofAt(vm.Vector3 position) async {
      meter.take();
      audio.play(Sfx.poof, position: position);
      await Future<void>.delayed(const Duration(milliseconds: 620));
      return meter.take();
    }

    vm.Vector3 ahead(double meters) => vm.Vector3(0, 2, 8 - meters);
    final near = await poofAt(ahead(4));
    final far = await poofAt(ahead(40));
    final gone = await poofAt(ahead(130));
    final left = await poofAt(vm.Vector3(-20, 2, 8));
    final right = await poofAt(vm.Vector3(20, 2, 8));
    final ratio = near.energy == 0 ? 0.0 : math.sqrt(far.energy / near.energy);
    _log('poof 4 m ahead:   $near');
    _log('poof 40 m ahead:  $far');
    _log('poof 130 m ahead: $gone');
    _log('poof 20 m left:   $left');
    _log('poof 20 m right:  $right');
    final peakRatio = near.peak == 0 ? 0.0 : far.peak / near.peak;
    _log(
      'level at 40 m / level at 4 m: peak ${peakRatio.toStringAsFixed(3)}, '
      'energy ${ratio.toStringAsFixed(3)} (the table says '
      '${WorldFalloff.gainAt(40).toStringAsFixed(3)}; the pitch jitter of '
      'each play moves the energy figure a little)',
    );
    check(
      'a collapse 40 m away is clearly audible, as the table says',
      (peakRatio - WorldFalloff.gainAt(40)).abs() < 0.03 &&
          (ratio - WorldFalloff.gainAt(40)).abs() < 0.08,
    );
    check('beyond the maximum distance is silent', gone.peak < 1e-4);
    check(
      'left is left and right is right',
      left.rmsLeft > left.rmsRight * 1.5 &&
          right.rmsRight > right.rmsLeft * 1.5,
    );
    await waitForSilence();

    _log(
      'setListener (camera still) mean '
      '${(listenerMicros / math.max(1, listenerCalls)).toStringAsFixed(1)} us '
      'over $listenerCalls calls',
    );

    // Loops: start, retune, mix controls.
    audio
      ..setLoop(SfxLoop.ambientMeadow, volume: 1)
      ..setLoop(SfxLoop.music, volume: 1);
    await Future<void>.delayed(const Duration(milliseconds: 1250));
    final beds = await measure(400);
    _log(
      'loops started (ambient + music), engine voices '
      '${audio.backendVoiceCount}: $beds',
    );
    check(
      'ambient and music loops started',
      audio.isLoopPlaying(SfxLoop.ambientMeadow) &&
          audio.isLoopPlaying(SfxLoop.music) &&
          beds.rms > 0.0005,
    );

    audio.muted = true;
    await Future<void>.delayed(const Duration(milliseconds: 250));
    final muted = await measure(250);
    audio.muted = false;
    await Future<void>.delayed(const Duration(milliseconds: 250));
    audio.pauseAll();
    await Future<void>.delayed(const Duration(milliseconds: 250));
    final paused = await measure(250);
    audio.resumeAll();
    await Future<void>.delayed(const Duration(milliseconds: 250));
    final resumed = await measure(400);
    _log('muted:   $muted');
    _log('paused:  $paused');
    _log('resumed: $resumed');
    check('mute silences the output', muted.peak < 1e-4);
    check('pauseAll silences the output', paused.peak < 1e-4);
    check(
      'unmute and resumeAll bring the loops back',
      resumed.rms > beds.rms * 0.5 &&
          audio.isLoopPlaying(SfxLoop.music) &&
          audio.isLoopPlaying(SfxLoop.ambientMeadow),
    );

    audio.setLoop(SfxLoop.ambientMeadow, volume: 0);
    await Future<void>.delayed(const Duration(milliseconds: 900));
    final musicOnly = await measure(600);
    audio.musicVolume = 0.5;
    await Future<void>.delayed(const Duration(milliseconds: 200));
    final musicHalf = await measure(600);
    audio.musicVolume = 1;
    audio.setLoop(SfxLoop.music, volume: 0.5);
    await Future<void>.delayed(const Duration(milliseconds: 450));
    final musicRetuned = await measure(600);
    audio.setLoop(SfxLoop.music, volume: 1);
    _log('music alone:               $musicOnly');
    _log('music, musicVolume 0.5:    $musicHalf');
    _log('music, setLoop volume 0.5: $musicRetuned');
    check(
      'the ambient loop stopped after its fade-out',
      !audio.isLoopPlaying(SfxLoop.ambientMeadow),
    );
    check(
      'musicVolume 0.5 about halves the music',
      musicHalf.rms < musicOnly.rms * 0.75 &&
          musicHalf.rms > musicOnly.rms * 0.3,
    );
    check(
      'retuning the music loop to 0.5 about halves it',
      musicRetuned.rms < musicOnly.rms * 0.75 &&
          musicRetuned.rms > musicOnly.rms * 0.3,
    );
    audio.setLoop(SfxLoop.ambientMeadow, volume: 1);

    // The rock whoosh, driven every frame for a second while the camera
    // moves.
    final retunesBefore = audio.stats.loopRetunes;
    final skipsBefore = audio.stats.loopSkips;
    final deferredBefore = audio.stats.loopDeferred;
    listenerCalls = 0;
    listenerMicros = 0;
    var whooshCalls = 0;
    var whooshMicros = 0;
    var whooshWorst = 0;
    final sweep = Stopwatch()..start();
    final call = Stopwatch();
    meter.take();
    while (sweep.elapsedMilliseconds < 1000) {
      final t = sweep.elapsedMilliseconds / 1000;
      listenerPosition.setValues(0, 2 + 3 * t, 8 - 20 * t);
      call
        ..reset()
        ..start();
      audio.setLoop(
        SfxLoop.rockWhoosh,
        volume: 0.15 + 0.85 * math.sin(t * math.pi),
        pitch: 0.7 + 0.8 * t,
      );
      call.stop();
      whooshCalls++;
      whooshMicros += call.elapsedMicroseconds;
      whooshWorst = math.max(whooshWorst, call.elapsedMicroseconds);
      await Future<void>.delayed(const Duration(milliseconds: 7));
    }
    final whoosh = meter.take();
    final whooshPlaying = audio.isLoopPlaying(SfxLoop.rockWhoosh);
    audio.setLoop(SfxLoop.rockWhoosh, volume: 0);
    listenerPosition.setValues(0, 2, 8);
    _log(
      'rock_whoosh driven $whooshCalls times in 1 s: '
      '${audio.stats.loopRetunes - retunesBefore} retunes sent, '
      '${audio.stats.loopSkips - skipsBefore} skipped, '
      '${audio.stats.loopDeferred - deferredBefore} deferred; setLoop cost '
      'mean ${(whooshMicros / whooshCalls).toStringAsFixed(1)} us, worst '
      '$whooshWorst us; setListener (moving) mean '
      '${(listenerMicros / math.max(1, listenerCalls)).toStringAsFixed(1)} us '
      'over $listenerCalls calls',
    );
    _log('whoosh over the beds: $whoosh');
    check('the whoosh loop played while driven', whooshPlaying);
    check(
      'the whoosh was retuned, at most once per 30 ms',
      audio.stats.loopRetunes - retunesBefore > 10 &&
          audio.stats.loopRetunes - retunesBefore <= 36,
    );
    await Future<void>.delayed(const Duration(milliseconds: 400));
    check('the whoosh loop stopped', !audio.isLoopPlaying(SfxLoop.rockWhoosh));

    // Stress, over the ambience and the music, as in the game.
    meter.take();
    final burst = await stress(
      'burst',
      count: 60,
      batches: 60,
      gap: const Duration(microseconds: 16667),
    );
    await Future<void>.delayed(const Duration(milliseconds: 500));
    final burstLevel = meter.take();
    _log('$burst');
    _log('burst level: $burstLevel');
    await waitForSilence();

    meter.take();
    audio.play(Sfx.explosion, position: randomTargetPosition());
    final collapse = await stress(
      'collapse',
      count: 40,
      batches: 3,
      gap: const Duration(milliseconds: 7),
    );
    await Future<void>.delayed(const Duration(milliseconds: 700));
    final collapseLevel = meter.take();
    _log('$collapse (plus one explosion)');
    _log('collapse level: $collapseLevel');

    final ceiling = math.pow(10, MixLimits.limiterCeilingDb / 20).toDouble();
    for (final (result, level) in [
      (burst, burstLevel),
      (collapse, collapseLevel),
    ]) {
      check('${result.name}: voices stayed within the caps', result.withinCaps);
      check(
        '${result.name}: engine voices stayed under its limit of '
        '${backend.engine.maxActiveVoices} + $idleVoices buses',
        result.maxBackendVoices <= backend.engine.maxActiveVoices + idleVoices,
      );
      final preMaster = level.peak / master;
      _log(
        '${result.name}: output peak ${_f(level.peak)} at master $master, so '
        '${_f(preMaster)} (${_db(preMaster)}) at full volume; limiter ceiling '
        '${_f(ceiling)}; world bus before the limiter peaked at '
        '${_f(level.worldPeak)} (${_db(level.worldPeak)})',
      );
      check(
        '${result.name}: no clipping (peak at full volume under 1.0)',
        level.peak > 0.01 && preMaster < 1.0,
      );
    }
    check('no backend error during the run', audio.stats.errors == 0);

    // Stop the loops and come back to silence.
    await waitForSilence();
    audio
      ..setLoop(SfxLoop.ambientMeadow, volume: 0)
      ..setLoop(SfxLoop.music, volume: 0);
    await Future<void>.delayed(const Duration(milliseconds: 1300));
    final end = await measure(250);
    _log(
      'after stopping the loops, engine voices ${audio.backendVoiceCount}:'
      ' $end',
    );
    check(
      'loops stopped and the output is silent again',
      end.peak < 1e-4 &&
          !audio.isLoopPlaying(SfxLoop.music) &&
          !audio.isLoopPlaying(SfxLoop.ambientMeadow),
    );
    check(
      'every voice was released (engine voices back to $idleVoices)',
      audio.backendVoiceCount == idleVoices,
    );
    _log('totals: ${audio.stats}');
    _log(
      'mixer frames captured: ${meter.totalFrames}'
      '${meter.error == null ? '' : ', meter error ${meter.error}'}',
    );
    return ok;
  }

  static final vm.Vector3 _near = vm.Vector3(0, 2, 2);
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
  Timer? _refresh;
  String status = 'loading...';
  String meterLine = '';
  bool positional = true;
  double distance = 25;
  bool _disposed = false;
  final Map<SfxLoop, double> loopVolume = {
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
          '${audio.state.name}: ${audio.loadedFileCount}/32 files in '
          '${audio.loadTime.inMilliseconds} ms'
          '${audio.failure == null ? '' : ' (${audio.failure})'}';
    });
    CaptureHarness.markSceneReady();
    if (widget.args.scenario == 'auto') {
      var ok = false;
      try {
        ok = await bench.runAuto();
      } on Object catch (error, stack) {
        _log('FAIL: the scenario threw: $error\n$stack');
      }
      _log(ok ? 'RESULT: all checks passed' : 'RESULT: some checks FAILED');
      _shutDown('scenario finished');
      // Let the log reach the file, then leave.
      await Future<void>.delayed(const Duration(milliseconds: 300));
      _log('exiting');
      await stdout.flush();
      exit(ok ? 0 : 1);
    }
    _refresh = Timer.periodic(const Duration(milliseconds: 200), (_) {
      if (!mounted) return;
      final reading = bench.meter.take();
      setState(() {
        meterLine =
            'out peak ${_db(reading.peak)}  mix bus ${_db(reading.mixPeak)}  '
            'world bus ${_db(reading.worldPeak)}  |  one-shot voices '
            '${audio.liveVoiceCount}, engine voices '
            '${audio.backendVoiceCount}  |  ${audio.stats}';
      });
    });
  }

  void _shutDown(String why) {
    if (_disposed) return;
    _disposed = true;
    _refresh?.cancel();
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
      position: positional ? vm.Vector3(0, 2, 8 - distance) : null,
    );
    _log(
      'play ${sfx.name} -> ${audio.lastFile(sfx)} (one-shot voices '
      '${audio.liveVoiceCount})',
    );
  }

  void _setLoop(SfxLoop loop, double volume) {
    setState(() => loopVolume[loop] = volume);
    audio.setLoop(
      loop,
      volume: volume,
      pitch: loop == SfxLoop.rockWhoosh ? whooshPitch : 1,
    );
  }

  Future<void> _stress(
    String name,
    int count,
    int batches,
    int gapMicros,
  ) async {
    final result = await bench.stress(
      name,
      count: count,
      batches: batches,
      gap: Duration(microseconds: gapMicros),
    );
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
        Row(
          children: [
            const Text('In the world'),
            Switch(
              value: positional,
              onChanged: (value) => setState(() => positional = value),
            ),
            Expanded(
              child: _slider(
                'distance m',
                distance,
                (value) => setState(() => distance = value),
                min: 1,
                max: 130,
              ),
            ),
          ],
        ),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final sfx in Sfx.values)
              ElevatedButton(
                onPressed: () => _play(sfx),
                child: Text(sfx.name),
              ),
          ],
        ),
        const SizedBox(height: 12),
        for (final loop in SfxLoop.values)
          _slider(
            'loop ${loop.name}',
            loopVolume[loop]!,
            (value) => _setLoop(loop, value),
          ),
        _slider(
          'whoosh pitch',
          whooshPitch,
          (value) {
            setState(() => whooshPitch = value);
            _setLoop(SfxLoop.rockWhoosh, loopVolume[SfxLoop.rockWhoosh]!);
          },
          min: 0.5,
          max: 2,
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            ElevatedButton(
              onPressed: () => _stress('burst', 60, 60, 16667),
              child: const Text('stress: 60 impacts in 1 s'),
            ),
            ElevatedButton(
              onPressed: () {
                audio.play(
                  Sfx.explosion,
                  position: bench.randomTargetPosition(),
                );
                _stress('collapse', 40, 3, 7000);
              },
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
        ),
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
      ],
    );
  }
}
