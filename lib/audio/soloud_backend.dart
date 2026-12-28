/// SoLoud behind the [AudioBackend] seam, through flutter_scene_soloud.
//
// The engine is a scene component, and flutter_scene only loads and syncs
// components of a node that is mounted in a scene. The game's sound must not
// depend on which Scene is alive (menus, level changes), so the engine lives
// on a private node tree mounted into an empty RenderScene and is synced from
// here, which is how flutter_scene_soloud tests itself. That takes one src/
// import and two members flutter_scene marks internal or test-only
// (Node.debugMountInto and AudioEngine.frameSync). Everything else is the
// public audio API.
//
// ignore_for_file: implementation_imports, depend_on_referenced_packages
// ignore_for_file: invalid_use_of_internal_member
// ignore_for_file: invalid_use_of_visible_for_testing_member
library;

import 'dart:async';

import 'package:flutter_scene/audio.dart';
import 'package:flutter_scene/scene.dart' show Node;
import 'package:flutter_scene_soloud/flutter_scene_soloud.dart';
import 'package:scene3d/src/render/render_scene.dart' show RenderScene;
import 'package:vector_math/vector_math.dart' as vm;

import 'audio_backend.dart';
import 'audio_mix.dart';

class _SoloudVoice implements BackendVoice {
  _SoloudVoice(this._voice);

  final AudioVoice _voice;

  // No native call: flutter_soloud keeps the playing handles of each sound.
  @override
  bool get isPlaying => _voice.isPlaying;

  @override
  void fadeVolume(double to, Duration duration) =>
      _voice.fadeVolume(to, duration);

  @override
  void fadePitch(double to, Duration duration) =>
      _voice.fadePitch(to, duration);

  @override
  void fadeOut(Duration duration) => _voice.fadeOut(duration);
}

/// The real audio backend.
///
/// Bus layout: master (master volume, mute, pause-all) carries one bus,
/// `mix`, whose limiter is the safety net of the whole game; `world`, `ui`
/// and `music` play into `mix`. The limiter therefore works on the sum of
/// everything at full level, whatever the master volume is.
class SoloudBackend implements AudioBackend {
  /// [maxActiveVoices] must exceed every family cap plus the loops, so the
  /// engine never has to drop a voice by itself.
  SoloudBackend({int? maxActiveVoices})
    : _engine = SoloudAudioEngine(
        maxActiveVoices:
            maxActiveVoices ?? SfxFamily.totalVoices + _voicesBeyondFamilyCaps,
      );

  /// Engine voices on top of the family caps: the three loops, and spare.
  static const int _voicesBeyondFamilyCaps = 12;

  /// How often [init] looks whether the engine has started.
  static const Duration _startPollInterval = Duration(milliseconds: 5);

  static const Duration _housekeepingInterval = Duration(milliseconds: 250);

  /// While the listener stands still the engine is synced only this often.
  static const int _idleSyncIntervalMicros = 100000;

  static const double _microsPerSecond = 1e6;

  /// A forward vector shorter than this points nowhere.
  static const double _minForwardLength = 1e-6;

  /// A forward vector whose horizontal part is shorter than this (for a
  /// length of 1) looks straight up or down.
  static const double _minHorizontalLength = 1e-4;

  final SoloudAudioEngine _engine;

  /// The flutter_scene audio engine, for diagnostics (analyzers, the SoLoud
  /// instance behind `system`). Do not play through it directly.
  SoloudAudioEngine get engine => _engine;

  final Node _rootNode = Node(name: 'audio-root');
  final Node _engineNode = Node(name: 'audio-engine');
  final Node _listenerNode = Node(name: 'audio-listener');

  AudioBus? _mixBus;
  final Map<AudioChannel, AudioBus> _buses = {};

  /// The bus of [channel], or null before [init] finished.
  AudioBus? bus(AudioChannel channel) => _buses[channel];

  /// The bus with the limiter, which sums the world, interface and music
  /// buses before the master volume. Null before [init] finished.
  AudioBus? get mixBus => _mixBus;

  final AudioAttenuation _worldFalloff = AudioAttenuation(
    minDistance: WorldFalloff.minDistance,
    maxDistance: WorldFalloff.maxDistance,
    rolloff: AudioRolloff.linear,
    // The camera races after the rock: a Doppler shift on every impact it
    // passes would be wrong for sounds that stand still.
    dopplerFactor: 0,
  );

  bool _isMounted = false;
  bool _isStarted = false;
  Timer? _housekeepingTimer;
  bool _hasSyncedSinceHousekeeping = false;
  final Stopwatch _frameClock = Stopwatch();
  int _lastSyncMicros = 0;

  @override
  Future<void> init({Duration timeout = const Duration(seconds: 8)}) async {
    if (_isStarted) return;
    await _startEngine(timeout);
    _createBuses();
    _frameClock.start();
    _sync();
    _startHousekeeping();
    _isStarted = true;
  }

  /// Mounts the engine, which starts SoLoud, and waits until it runs.
  /// Throws when it fails to start or takes longer than [timeout].
  Future<void> _startEngine(Duration timeout) async {
    Object? startFailure;
    // The engine starts SoLoud in its onLoad, whose future nobody awaits: an
    // error there (no output device) would surface as an uncaught error of
    // the app. Mounting inside a guarded zone brings it here instead.
    runZonedGuarded(_mountEngine, (error, stack) => startFailure ??= error);
    final waited = Stopwatch()..start();
    while (!_engine.isLoaded) {
      if (startFailure != null) {
        throw StateError('SoLoud did not start: $startFailure');
      }
      if (waited.elapsed > timeout) {
        throw TimeoutException('SoLoud did not start', timeout);
      }
      await Future<void>.delayed(_startPollInterval);
    }
  }

  void _mountEngine() {
    _engineNode.addComponent(_engine);
    _listenerNode.addComponent(AudioListener());
    _engineNode.add(_listenerNode);
    _rootNode
      ..debugMountInto(RenderScene())
      ..add(_engineNode);
    _isMounted = true;
  }

  void _createBuses() {
    final mixBus = _engine.createBus('mix');
    mixBus.addEffect(
      LimiterEffect(
        threshold: -MixLimits.limiterDriveDb,
        ceiling: MixLimits.limiterCeilingDb,
      ),
    );
    _mixBus = mixBus;
    _buses[AudioChannel.master] = _engine.masterBus;
    _buses[AudioChannel.world] = _engine.createBus('world', parent: mixBus);
    _buses[AudioChannel.ui] = _engine.createBus('ui', parent: mixBus);
    _buses[AudioChannel.music] = _engine.createBus('music', parent: mixBus);
  }

  // The game syncs the engine with setListener every frame. Where it does
  // not (a menu without a scene), this keeps the engine's bookkeeping of
  // finished voices from growing.
  void _startHousekeeping() {
    _housekeepingTimer = Timer.periodic(_housekeepingInterval, (_) {
      try {
        if (!_hasSyncedSinceHousekeeping) _sync();
      } on Object {
        // Bookkeeping only; the next tick tries again.
      }
      _hasSyncedSinceHousekeeping = false;
    });
  }

  @override
  Future<Object> loadClip(String assetKey) => _engine.loadClip(assetKey);

  @override
  BackendVoice? playOneShot(
    Object clip, {
    required AudioChannel channel,
    required double volume,
    required double pitch,
    vm.Vector3? position,
  }) {
    if (!_isStarted) return null;
    return _SoloudVoice(
      _engine.playOneShot(
        clip as AudioClip,
        position: position,
        volume: volume,
        pitch: pitch,
        bus: _buses[channel],
        attenuation: _worldFalloff,
      ),
    );
  }

  @override
  BackendVoice? playLoop(
    Object clip, {
    required AudioChannel channel,
    required double volume,
    required double pitch,
    required Duration fadeIn,
  }) {
    if (!_isStarted) return null;
    final hasFadeIn = fadeIn > Duration.zero;
    // AudioEngine.playMusic with a pitch: flat, looping, never dropped.
    final voice = _engine.createVoice(clip as AudioClip)
      ..volume = hasFadeIn ? 0.0 : volume
      ..pitch = pitch
      ..looping = true
      ..priority = AudioPriority.high
      ..setBus(_buses[channel])
      ..setPositional(false)
      ..start();
    if (hasFadeIn) voice.fadeVolume(volume, fadeIn);
    return _SoloudVoice(voice);
  }

  // The NaN equals nothing, itself included, so the first setListener always
  // counts as a move.
  final vm.Vector3 _lastListenerPosition = vm.Vector3(double.nan, 0, 0);
  final vm.Vector3 _lastListenerForward = vm.Vector3.zero();

  @override
  void setListener(vm.Vector3 position, vm.Vector3 forward) {
    if (!_isStarted) return;
    final hasMoved =
        position != _lastListenerPosition || forward != _lastListenerForward;
    if (hasMoved) {
      _lastListenerPosition.setFrom(position);
      _lastListenerForward.setFrom(forward);
      final pose = _listenerPose(position, forward);
      if (pose != null) _listenerNode.localTransform = pose;
      _sync();
      return;
    }
    // Nothing moved: sounds stand still and get their place when they
    // start, so the engine needs no pass over them this frame. It still
    // gets one now and then to forget the voices that ended.
    final microsSinceSync = _frameClock.elapsedMicroseconds - _lastSyncMicros;
    if (microsSinceSync > _idleSyncIntervalMicros) _sync();
  }

  // A transform at [position] whose local -Z is [forward] and whose up is as
  // close to world +Y as that allows, which is the listener convention of
  // the engine. Null when the pose is unusable, so the last good one stays.
  static vm.Matrix4? _listenerPose(vm.Vector3 position, vm.Vector3 forward) {
    final forwardLength = forward.length;
    final hasDirection =
        forwardLength > _minForwardLength && forwardLength.isFinite;
    final hasPlace =
        position.x.isFinite && position.y.isFinite && position.z.isFinite;
    if (!hasDirection || !hasPlace) return null;

    final forwardX = forward.x / forwardLength;
    final forwardY = forward.y / forwardLength;
    final forwardZ = forward.z / forwardLength;
    // right = forward x worldUp, which has no Y part.
    var rightX = -forwardZ;
    var rightZ = forwardX;
    final rightLength = vm.Vector2(rightX, rightZ).length;
    if (rightLength < _minHorizontalLength) {
      // Looking straight up or down: any horizontal right will do.
      rightX = 1;
      rightZ = 0;
    } else {
      rightX /= rightLength;
      rightZ /= rightLength;
    }
    // up = right x forward
    final upX = -rightZ * forwardY;
    final upY = rightZ * forwardX - rightX * forwardZ;
    final upZ = rightX * forwardY;
    // Column by column: right, up, back (the listener looks along its local
    // -Z) and the position.
    return vm.Matrix4(
      rightX,
      0,
      rightZ,
      0,
      upX,
      upY,
      upZ,
      0,
      -forwardX,
      -forwardY,
      -forwardZ,
      0,
      position.x,
      position.y,
      position.z,
      1,
    );
  }

  // One engine frame: the listener pose and every 3D voice are applied with
  // one native call, and finished voices are forgotten.
  void _sync() {
    final nowMicros = _frameClock.elapsedMicroseconds;
    final secondsSinceSync = (nowMicros - _lastSyncMicros) / _microsPerSecond;
    _lastSyncMicros = nowMicros;
    _hasSyncedSinceHousekeeping = true;
    _engine.frameSync(secondsSinceSync);
  }

  @override
  void setVolume(AudioChannel channel, double volume, Duration fade) =>
      _buses[channel]?.fadeVolume(volume, fade);

  @override
  void setPaused(AudioChannel channel, bool paused) {
    final bus = _buses[channel];
    if (bus == null) return;
    if (paused) {
      bus.pause();
    } else {
      bus.resume();
    }
  }

  @override
  int get activeVoiceCount => _engine.system?.getActiveVoiceCount() ?? 0;

  /// Stops every voice, unmounts the engine and shuts SoLoud down, which
  /// stops the output device and frees the decoded sounds.
  @override
  void dispose() {
    _housekeepingTimer?.cancel();
    _housekeepingTimer = null;
    _isStarted = false;
    final soloud = _engine.system;
    if (_isMounted) {
      _isMounted = false;
      _rootNode.remove(_engineNode);
      _engineNode.removeComponent(_engine);
    }
    _buses.clear();
    _mixBus = null;
    soloud?.deinit();
  }
}
