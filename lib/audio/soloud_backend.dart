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
        maxActiveVoices: maxActiveVoices ?? SfxFamily.totalVoices + 12,
      );

  final SoloudAudioEngine _engine;

  /// The flutter_scene audio engine, for diagnostics (analyzers, the SoLoud
  /// instance behind `system`). Do not play through it directly.
  SoloudAudioEngine get engine => _engine;

  final Node _root = Node(name: 'audio-root');
  final Node _holder = Node(name: 'audio-engine');
  final Node _ears = Node(name: 'audio-listener');

  AudioBus? _mix;
  final Map<AudioChannel, AudioBus> _buses = {};

  /// The bus of [channel], or null before [init] finished.
  AudioBus? bus(AudioChannel channel) => _buses[channel];

  /// The bus with the limiter, which sums the world, interface and music
  /// buses before the master volume. Null before [init] finished.
  AudioBus? get mixBus => _mix;

  final AudioAttenuation _falloff = AudioAttenuation(
    minDistance: WorldFalloff.minDistance,
    maxDistance: WorldFalloff.maxDistance,
    rolloff: AudioRolloff.linear,
    // The camera races after the rock: a Doppler shift on every impact it
    // passes would be wrong for sounds that stand still.
    dopplerFactor: 0,
  );

  bool _mounted = false;
  bool _started = false;
  Timer? _housekeeping;
  bool _syncedLately = false;
  final Stopwatch _frameClock = Stopwatch();
  int _lastSyncMicros = 0;

  @override
  Future<void> init({Duration timeout = const Duration(seconds: 8)}) async {
    if (_started) return;
    Object? failure;
    // The engine starts SoLoud in its onLoad, whose future nobody awaits: an
    // error there (no output device) would surface as an uncaught error of
    // the app. Mounting inside a guarded zone brings it here instead.
    runZonedGuarded(() {
      _holder.addComponent(_engine);
      _ears.addComponent(AudioListener());
      _holder.add(_ears);
      _root
        ..debugMountInto(RenderScene())
        ..add(_holder);
      _mounted = true;
    }, (error, stack) => failure ??= error);
    final waited = Stopwatch()..start();
    while (!_engine.isLoaded) {
      if (failure != null) {
        throw StateError('SoLoud did not start: $failure');
      }
      if (waited.elapsed > timeout) {
        throw TimeoutException('SoLoud did not start', timeout);
      }
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }

    final mix = _engine.createBus('mix');
    mix.addEffect(
      LimiterEffect(
        threshold: -MixLimits.limiterDriveDb,
        ceiling: MixLimits.limiterCeilingDb,
      ),
    );
    _mix = mix;
    _buses[AudioChannel.master] = _engine.masterBus;
    _buses[AudioChannel.world] = _engine.createBus('world', parent: mix);
    _buses[AudioChannel.ui] = _engine.createBus('ui', parent: mix);
    _buses[AudioChannel.music] = _engine.createBus('music', parent: mix);

    _frameClock.start();
    _sync();
    // The game syncs the engine with setListener every frame. Where it does
    // not (a menu without a scene), this keeps the engine's bookkeeping of
    // finished voices from growing.
    _housekeeping = Timer.periodic(const Duration(milliseconds: 250), (_) {
      try {
        if (!_syncedLately) _sync();
      } on Object {
        // Bookkeeping only; the next tick tries again.
      }
      _syncedLately = false;
    });
    _started = true;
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
    if (!_started) return null;
    return _SoloudVoice(
      _engine.playOneShot(
        clip as AudioClip,
        position: position,
        volume: volume,
        pitch: pitch,
        bus: _buses[channel],
        attenuation: _falloff,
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
    if (!_started) return null;
    final fades = fadeIn > Duration.zero;
    // AudioEngine.playMusic with a pitch: flat, looping, never dropped.
    final voice = _engine.createVoice(clip as AudioClip)
      ..volume = fades ? 0.0 : volume
      ..pitch = pitch
      ..looping = true
      ..priority = AudioPriority.high
      ..setBus(_buses[channel])
      ..setPositional(false)
      ..start();
    if (fades) voice.fadeVolume(volume, fadeIn);
    return _SoloudVoice(voice);
  }

  final vm.Vector3 _lastPosition = vm.Vector3(double.nan, 0, 0);
  final vm.Vector3 _lastForward = vm.Vector3.zero();

  @override
  void setListener(vm.Vector3 position, vm.Vector3 forward) {
    if (!_started) return;
    if (position != _lastPosition || forward != _lastForward) {
      _lastPosition.setFrom(position);
      _lastForward.setFrom(forward);
      final pose = _listenerPose(position, forward);
      if (pose != null) _ears.localTransform = pose;
      _sync();
    } else if (_frameClock.elapsedMicroseconds - _lastSyncMicros >
        _idleSyncMicros) {
      // Nothing moved: sounds stand still and get their place when they
      // start, so the engine needs no pass over them this frame. It still
      // gets one now and then to forget the voices that ended.
      _sync();
    }
  }

  static const int _idleSyncMicros = 100000;

  // A transform at [position] whose local -Z is [forward] and whose up is as
  // close to world +Y as that allows, which is the listener convention of
  // the engine. Null when the pose is unusable, so the last good one stays.
  static vm.Matrix4? _listenerPose(vm.Vector3 position, vm.Vector3 forward) {
    final length = forward.length;
    if (!(length > 1e-6) ||
        !length.isFinite ||
        !position.x.isFinite ||
        !position.y.isFinite ||
        !position.z.isFinite) {
      return null;
    }
    final fx = forward.x / length;
    final fy = forward.y / length;
    final fz = forward.z / length;
    // right = forward x worldUp
    var rx = -fz;
    var rz = fx;
    final rLength = vm.Vector2(rx, rz).length;
    if (rLength < 1e-4) {
      // Looking straight up or down: any horizontal right will do.
      rx = 1;
      rz = 0;
    } else {
      rx /= rLength;
      rz /= rLength;
    }
    // up = right x forward (right has no Y part)
    final ux = -rz * fy;
    final uy = rz * fx - rx * fz;
    final uz = rx * fy;
    return vm.Matrix4(
      rx,
      0,
      rz,
      0, //
      ux,
      uy,
      uz,
      0, //
      -fx,
      -fy,
      -fz,
      0, //
      position.x,
      position.y,
      position.z,
      1,
    );
  }

  // One engine frame: the listener pose and every 3D voice are applied with
  // one native call, and finished voices are forgotten.
  void _sync() {
    final now = _frameClock.elapsedMicroseconds;
    final delta = (now - _lastSyncMicros) / 1e6;
    _lastSyncMicros = now;
    _syncedLately = true;
    _engine.frameSync(delta);
  }

  @override
  void setVolume(AudioChannel channel, double volume, Duration fade) =>
      _buses[channel]?.fadeVolume(volume, fade);

  @override
  void setPaused(AudioChannel channel, bool paused) {
    final bus = _buses[channel];
    if (bus == null) return;
    paused ? bus.pause() : bus.resume();
  }

  @override
  int get activeVoiceCount => _engine.system?.getActiveVoiceCount() ?? 0;

  /// Stops every voice, unmounts the engine and shuts SoLoud down, which
  /// stops the output device and frees the decoded sounds.
  @override
  void dispose() {
    _housekeeping?.cancel();
    _housekeeping = null;
    _started = false;
    final soloud = _engine.system;
    if (_mounted) {
      _mounted = false;
      _root.remove(_holder);
      _holder.removeComponent(_engine);
    }
    _buses.clear();
    _mix = null;
    soloud?.deinit();
  }
}
