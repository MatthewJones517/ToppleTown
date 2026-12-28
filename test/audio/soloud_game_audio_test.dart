import 'package:flutter_test/flutter_test.dart';
import 'package:topple_town/audio/audio_backend.dart';
import 'package:topple_town/audio/audio_mix.dart';
import 'package:topple_town/audio/soloud_game_audio.dart';
import 'package:topple_town/game/contract/audio.dart';
import 'package:vector_math/vector_math.dart' as vm;

import 'fake_backend.dart';

/// The three sounds that share the impact family's voice budget.
const impactSounds = [Sfx.impactWood, Sfx.impactStone, Sfx.impactGround];

void main() {
  group('load', () {
    test('starts the backend and preloads all 32 files, each once', () async {
      final rig = await AudioRig.loaded();

      expect(rig.backend.initialized, isTrue);
      expect(rig.backend.loaded.length, 32);
      expect(rig.backend.loaded.toSet().length, 32);
      expect(rig.backend.loaded, contains('assets/audio/impact_wood_2.ogg'));
      expect(rig.backend.loaded, contains('assets/audio/music_loop.ogg'));
      expect(rig.audio.state, AudioState.ready);
      expect(rig.audio.loadedFileCount, 32);
      expect(rig.audio.missingFiles, isEmpty);
    });

    test('a second load does nothing more', () async {
      final rig = await AudioRig.loaded();
      await rig.audio.load();
      expect(rig.backend.loaded.length, 32);
    });

    test('before load every call is silent and harmless', () {
      final rig = AudioRig();
      rig.audio
        ..play(Sfx.explosion)
        ..setLoop(SfxLoop.music, volume: 1)
        ..setListener(vm.Vector3.zero(), vm.Vector3(0, 0, -1))
        ..masterVolume = 0.5
        ..pauseAll();

      expect(rig.backend.oneShots, isEmpty);
      expect(rig.backend.loops, isEmpty);
      expect(rig.backend.listenerCalls, 0);
      expect(rig.audio.state, AudioState.unloaded);
    });

    test('controls set before load are applied when it finishes', () async {
      final rig = AudioRig();
      rig.audio
        ..masterVolume = 0.3
        ..musicVolume = 0.5
        ..effectsVolume = 0.8
        ..worldPaused = true;
      await rig.audio.load();

      expect(rig.backend.volumes[AudioChannel.master], 0.3);
      expect(rig.backend.volumes[AudioChannel.music], 0.5);
      expect(rig.backend.volumes[AudioChannel.world], 0.8);
      expect(rig.backend.volumes[AudioChannel.ui], 0.8);
      expect(rig.backend.paused[AudioChannel.world], isTrue);
    });
  });

  group('degrading to silence', () {
    test(
      'a backend that fails to start is logged once, then silence',
      () async {
        final rig = AudioRig(
          backend: FakeBackend(initError: StateError('no output device')),
        );
        await rig.audio.load();

        expect(rig.audio.state, AudioState.silent);
        expect(rig.audio.failure, contains('no output device'));
        expect(rig.logs, hasLength(1));
        expect(rig.logs.single, contains('no output device'));

        rig.audio
          ..play(Sfx.explosion, position: vm.Vector3(1, 2, 3))
          ..setLoop(SfxLoop.rockWhoosh, volume: 1, pitch: 1.2)
          ..setListener(vm.Vector3.zero(), vm.Vector3(0, 0, -1))
          ..muted = true
          ..resumeAll()
          ..dispose();
        await rig.audio.load();
        expect(rig.backend.oneShots, isEmpty);
        expect(rig.backend.loops, isEmpty);
        expect(rig.backend.loaded, isEmpty);
        expect(rig.logs, hasLength(1));
      },
    );

    test('a backend that never starts times out into silence', () async {
      final rig = AudioRig(
        backend: FakeBackend(initNeverCompletes: true),
        initTimeout: const Duration(milliseconds: 20),
      );
      await rig.audio.load();

      expect(rig.audio.state, AudioState.silent);
      expect(rig.logs, hasLength(1));
      rig.audio.play(Sfx.uiClick);
      expect(rig.backend.oneShots, isEmpty);
    });

    test('a missing variation is skipped, the others still play', () async {
      final rig = await AudioRig.loaded(
        backend: FakeBackend(missing: {'impact_wood_2'}),
      );

      expect(rig.audio.state, AudioState.ready);
      expect(rig.audio.missingFiles, ['impact_wood_2']);
      expect(rig.audio.loadedFileCount, 31);
      expect(
        rig.logs.where((line) => line.contains('impact_wood_2')),
        hasLength(1),
      );

      for (var i = 0; i < 40; i++) {
        rig.audio.play(Sfx.impactWood);
        rig.advance(100);
        rig.backend.finishAllOneShots();
      }
      expect(rig.playedFiles.toSet(), {'impact_wood_1', 'impact_wood_3'});
      expect(rig.playedFiles.length, 40);
    });

    test(
      'a sound with no file at all is silent, without logging per play',
      () async {
        final rig = await AudioRig.loaded(
          backend: FakeBackend(missing: {'explosion', 'music_loop'}),
        );
        final logged = rig.logs.length;

        for (var i = 0; i < 5; i++) {
          rig.audio
            ..play(Sfx.explosion)
            ..setLoop(SfxLoop.music, volume: 1);
          rig.advance(500);
        }
        expect(rig.backend.oneShots, isEmpty);
        expect(rig.backend.loops, isEmpty);
        expect(rig.logs.length, logged);
        expect(rig.audio.stats.unavailable, 10);

        rig.audio.play(Sfx.poof);
        expect(rig.backend.oneShots, hasLength(1));
      },
    );

    test(
      'a backend that throws while playing never reaches the game',
      () async {
        final rig = await AudioRig.loaded();
        final logged = rig.logs.length;
        rig.backend.throwOnUse = true;

        const rounds = 3;
        const callsPerRound = 6;
        // pauseAll and resumeAll fail as the same kind, setPaused.
        const kindsOfFailure = 5;
        for (var i = 0; i < rounds; i++) {
          rig.audio
            ..play(Sfx.impactStone)
            ..setLoop(SfxLoop.ambientMeadow, volume: 0.5)
            ..setListener(vm.Vector3.zero(), vm.Vector3(0, 0, -1))
            ..masterVolume = 0.2
            ..pauseAll()
            ..resumeAll();
          rig.advance(200);
        }
        // One line per kind of failure, not one per call.
        expect(rig.logs.length - logged, kindsOfFailure);
        expect(rig.audio.stats.errors, rounds * callsPerRound);
      },
    );
  });

  group('play', () {
    test('applies the base gain, the volume and the pitch', () async {
      final rig = await AudioRig.loaded();
      rig.audio.play(Sfx.uiClick, volume: 0.5, pitch: 1.5);

      final voice = rig.backend.oneShots.single;
      expect(voice.asset, 'assets/audio/ui_click.ogg');
      expect(voice.volume, closeTo(0.5 * sfxMix(Sfx.uiClick).gain, 1e-9));
      expect(voice.pitch, 1.5);
      expect(voice.channel, AudioChannel.ui);
    });

    test('clamps the volume to 1 and skips silent plays', () async {
      final rig = await AudioRig.loaded();
      rig.audio
        ..play(Sfx.levelWin, volume: 3)
        ..play(Sfx.uiBack, volume: 0)
        ..play(Sfx.uiHover, volume: -1)
        ..play(Sfx.poof, volume: double.nan);

      expect(rig.backend.oneShots, hasLength(1));
      expect(rig.backend.oneShots.single.volume, sfxMix(Sfx.levelWin).gain);
    });

    test('never plays the same variation twice in a row', () async {
      final rig = await AudioRig.loaded();
      for (var i = 0; i < 120; i++) {
        rig.audio.play(Sfx.villagerOuch);
        rig.advance(200);
        rig.backend.oneShots.last.finish();
      }
      final files = rig.playedFiles;
      expect(files.length, 120);
      for (var i = 1; i < files.length; i++) {
        expect(files[i], isNot(files[i - 1]));
      }
      expect(files.toSet().length, 4);
      expect(rig.audio.lastFile(Sfx.villagerOuch), files.last);
    });

    test('jitters the pitch of impacts within the table range', () async {
      final rig = await AudioRig.loaded();
      final jitter = sfxMix(Sfx.impactStone).pitchJitter;
      for (var i = 0; i < 60; i++) {
        rig.audio.play(Sfx.impactStone, pitch: 1.2);
        rig.advance(100);
        rig.backend.oneShots.last.finish();
      }
      final pitches = [for (final voice in rig.backend.oneShots) voice.pitch];
      for (final pitch in pitches) {
        expect(pitch, inInclusiveRange(1.2 * (1 - jitter), 1.2 * (1 + jitter)));
      }
      expect(pitches.toSet().length, greaterThan(50));
      final highest = pitches.reduce((a, b) => a > b ? a : b);
      final lowest = pitches.reduce((a, b) => a < b ? a : b);
      expect(highest - lowest, greaterThan(1.2 * jitter));
    });

    test('leaves the pitch of interface sounds and stars alone', () async {
      final rig = await AudioRig.loaded();
      for (final sfx in [Sfx.uiClick, Sfx.star1, Sfx.star2, Sfx.levelFail]) {
        rig.audio.play(sfx);
        rig.advance(600);
      }
      expect(rig.backend.oneShots.map((voice) => voice.pitch), everyElement(1));
    });

    test(
      'places world sounds, and plays them flat without a position',
      () async {
        final rig = await AudioRig.loaded();
        final position = vm.Vector3(3, 1, -25);
        rig.audio.play(Sfx.impactWood, position: position);
        rig.advance(100);
        rig.audio.play(Sfx.impactWood);

        expect(rig.backend.oneShots[0].position, position);
        expect(rig.backend.oneShots[0].channel, AudioChannel.world);
        expect(rig.backend.oneShots[1].position, isNull);
      },
    );

    test('interface sounds are flat even when given a position', () async {
      final rig = await AudioRig.loaded();
      rig.audio.play(Sfx.star1, position: vm.Vector3(3, 1, -25));
      expect(rig.backend.oneShots.single.position, isNull);
      expect(rig.backend.oneShots.single.channel, AudioChannel.ui);
    });

    test('the sling release cuts the stretch short', () async {
      final rig = await AudioRig.loaded();
      rig.audio.play(Sfx.slingStretch);
      rig.advance(300);
      rig.audio.play(Sfx.slingRelease);

      final stretch = rig.backend.oneShots[0];
      expect(stretch.playing, isFalse);
      expect(stretch.fadedOutOver, MixLimits.chokeFade);
      expect(rig.backend.oneShots[1].playing, isTrue);
      expect(rig.audio.stats.choked, 1);
    });
  });

  group('retrigger limiting', () {
    test(
      'drops a repeat inside the interval and lets it through after',
      () async {
        final rig = await AudioRig.loaded();
        final interval = sfxMix(Sfx.impactWood).minIntervalMs;

        rig.audio.play(Sfx.impactWood);
        rig.advance(interval - 5);
        rig.audio.play(Sfx.impactWood);
        expect(rig.backend.oneShots, hasLength(1));
        expect(rig.audio.stats.gated, 1);

        rig.advance(5);
        rig.audio.play(Sfx.impactWood);
        expect(rig.backend.oneShots, hasLength(2));
      },
    );

    test(
      'the interval is per sound: other materials are not held back',
      () async {
        final rig = await AudioRig.loaded();
        rig.audio
          ..play(Sfx.impactWood)
          ..play(Sfx.impactStone)
          ..play(Sfx.impactGround)
          ..play(Sfx.impactWood)
          ..play(Sfx.impactStone);
        expect(rig.backend.oneShots, hasLength(3));
        expect(rig.audio.stats.gated, 2);
      },
    );

    test(
      'a louder hit inside the interval raises the voice that started',
      () async {
        final rig = await AudioRig.loaded();
        final gain = sfxMix(Sfx.impactStone).gain;

        rig.audio.play(Sfx.impactStone, volume: 0.2);
        rig.advance(4);
        rig.audio.play(Sfx.impactStone, volume: 1.0);
        rig.advance(4);
        rig.audio.play(Sfx.impactStone, volume: 0.6);

        final voice = rig.backend.oneShots.single;
        expect(voice.volume, closeTo(gain, 1e-9));
        expect(voice.volumeFades, hasLength(1));
        expect(voice.volumeFades.single.duration, MixLimits.boostFade);
        expect(rig.audio.stats.boosted, 1);
        expect(rig.audio.stats.gated, 1);
      },
    );

    test('a burst in one frame starts each sound once', () async {
      final rig = await AudioRig.loaded();
      for (var i = 0; i < 40; i++) {
        rig.audio.play(impactSounds[i % 3], volume: 0.3 + (i % 7) / 10);
      }
      expect(rig.backend.oneShots, hasLength(3));
      expect(rig.audio.stats.gated + rig.audio.stats.boosted, 37);
    });
  });

  group('voice caps', () {
    test(
      'a family never holds more than its cap; the oldest gives way',
      () async {
        final rig = await AudioRig.loaded();
        final cap = SfxFamily.impact.maxVoices;

        // Sixty impacts, 20 ms apart, none of which ends by itself.
        for (var i = 0; i < 60; i++) {
          rig.audio.play(impactSounds[i % 3]);
          rig.advance(20);
          expect(
            rig.audio.liveVoices(SfxFamily.impact),
            lessThanOrEqualTo(cap),
          );
          expect(
            rig.backend.oneShots.where((voice) => voice.playing).length,
            lessThanOrEqualTo(cap),
          );
        }
        expect(rig.backend.oneShots.length, greaterThan(cap));
        expect(rig.audio.liveVoices(SfxFamily.impact), cap);
        expect(rig.audio.stats.peakVoices[SfxFamily.impact.index], cap);
        expect(rig.audio.stats.stolen, rig.backend.oneShots.length - cap);

        // The stolen ones are the oldest, and they are faded, not cut.
        final stolen = rig.backend.oneShots.where((voice) => !voice.playing);
        expect(
          stolen.map((voice) => voice.fadedOutOver),
          everyElement(MixLimits.stealFade),
        );
        final firstLive = rig.backend.oneShots.indexWhere(
          (voice) => voice.playing,
        );
        expect(
          rig.backend.oneShots.skip(firstLive).every((voice) => voice.playing),
          isTrue,
        );
      },
    );

    test('voices that ended make room again', () async {
      final rig = await AudioRig.loaded();
      for (var i = 0; i < 3; i++) {
        rig.audio.play(Sfx.glassBreak);
        rig.advance(100);
      }
      expect(rig.audio.liveVoices(SfxFamily.glass), 3);
      rig.backend.finishAllOneShots();
      expect(rig.audio.liveVoices(SfxFamily.glass), 0);

      rig.audio.play(Sfx.glassBreak);
      expect(rig.audio.stats.stolen, 0);
      expect(rig.audio.liveVoiceCount, 1);
    });

    test('families do not take each other\'s voices', () async {
      final rig = await AudioRig.loaded();
      for (var i = 0; i < 12; i++) {
        rig.audio.play(Sfx.villagerOuch);
        rig.advance(100);
      }
      rig.audio
        ..play(Sfx.explosion)
        ..play(Sfx.uiClick);

      expect(rig.audio.liveVoices(SfxFamily.villager), 4);
      expect(rig.audio.liveVoices(SfxFamily.explosion), 1);
      expect(rig.audio.liveVoices(SfxFamily.ui), 1);
    });

    test('a new sting replaces the one that plays', () async {
      final rig = await AudioRig.loaded();
      rig.audio.play(Sfx.levelFail);
      rig.advance(700);
      rig.audio.play(Sfx.levelWin);

      expect(rig.backend.oneShots[0].playing, isFalse);
      expect(rig.backend.oneShots[1].playing, isTrue);
    });
  });

  group('crowd scaling', () {
    test('each overlapping impact is quieter than the one before', () async {
      final rig = await AudioRig.loaded();
      final gain = sfxMix(Sfx.impactWood).gain;
      for (var i = 0; i < 6; i++) {
        rig.audio.play(Sfx.impactWood);
        rig.advance(50);
      }
      final volumes = [for (final voice in rig.backend.oneShots) voice.volume];
      expect(volumes.first, closeTo(gain, 1e-9));
      for (var i = 1; i < volumes.length; i++) {
        expect(volumes[i], lessThan(volumes[i - 1]));
        expect(
          volumes[i],
          closeTo(gain * crowdGain(i, SfxFamily.impact.crowding), 1e-9),
        );
      }
    });

    test(
      'a lone impact after the crowd has gone is back at full gain',
      () async {
        final rig = await AudioRig.loaded();
        for (var i = 0; i < 6; i++) {
          rig.audio.play(Sfx.impactWood);
          rig.advance(50);
        }
        rig.backend.finishAllOneShots();
        rig.audio.play(Sfx.impactWood);
        expect(
          rig.backend.oneShots.last.volume,
          closeTo(sfxMix(Sfx.impactWood).gain, 1e-9),
        );
      },
    );

    test('the sum of a sixty-impact collapse stays bounded', () async {
      final rig = await AudioRig.loaded();
      var worstPower = 0.0;
      for (var i = 0; i < 60; i++) {
        rig.audio.play(impactSounds[i % 3], volume: 1);
        rig.advance(16);
        var power = 0.0;
        for (final voice in rig.backend.oneShots) {
          if (voice.playing) power += voice.volume * voice.volume;
        }
        if (power > worstPower) worstPower = power;
      }
      // Ten full-level impacts without scaling: 10 * 0.7^2 = 4.9.
      expect(worstPower, lessThan(2.2));
    });
  });

  group('loops', () {
    test('start with a fade-in at the table gain', () async {
      final rig = await AudioRig.loaded();
      rig.audio.setLoop(SfxLoop.music, volume: 0.8);

      final voice = rig.backend.loops.single;
      final mix = loopMix(SfxLoop.music);
      expect(voice.asset, 'assets/audio/music_loop.ogg');
      expect(voice.channel, AudioChannel.music);
      expect(voice.volume, closeTo(0.8 * mix.gain, 1e-9));
      expect(voice.fadeIn, mix.fadeIn);
      expect(rig.audio.isLoopPlaying(SfxLoop.music), isTrue);
    });

    test(
      'a volume of 0 fades out and stops; the next call starts again',
      () async {
        final rig = await AudioRig.loaded();
        rig.audio.setLoop(SfxLoop.ambientMeadow, volume: 1);
        rig.advance(500);
        rig.audio.setLoop(SfxLoop.ambientMeadow, volume: 0);

        final first = rig.backend.loops.single;
        expect(first.playing, isFalse);
        expect(first.fadedOutOver, loopMix(SfxLoop.ambientMeadow).fadeOut);
        expect(rig.audio.isLoopPlaying(SfxLoop.ambientMeadow), isFalse);

        rig.audio.setLoop(SfxLoop.ambientMeadow, volume: 0);
        expect(rig.audio.stats.loopStops, 1);

        rig.audio.setLoop(SfxLoop.ambientMeadow, volume: 0.5);
        expect(rig.backend.loops, hasLength(2));
      },
    );

    test('retunes with a glide instead of restarting', () async {
      final rig = await AudioRig.loaded();
      final mix = loopMix(SfxLoop.rockWhoosh);
      rig.audio.setLoop(SfxLoop.rockWhoosh, volume: 0.2, pitch: 0.8);
      rig.advance(100);
      rig.audio.setLoop(SfxLoop.rockWhoosh, volume: 0.9, pitch: 1.4);

      final voice = rig.backend.loops.single;
      expect(voice.volumeFades.single.target, closeTo(0.9 * mix.gain, 1e-9));
      expect(voice.volumeFades.single.duration, mix.retuneFade);
      expect(voice.pitchFades.single, (target: 1.4, duration: mix.retuneFade));
    });

    test('an unchanged loop driven every frame costs no engine call', () async {
      final rig = await AudioRig.loaded();
      rig.audio.setLoop(SfxLoop.rockWhoosh, volume: 0.5, pitch: 1.1);
      for (var frame = 0; frame < 300; frame++) {
        rig.advance(7);
        rig.audio.setLoop(
          SfxLoop.rockWhoosh,
          volume: 0.5 + (frame.isEven ? 0.002 : -0.002),
          pitch: 1.1,
        );
      }
      expect(rig.backend.loops, hasLength(1));
      expect(rig.backend.voiceCalls, 0);
      expect(rig.audio.stats.loopSkips, 300);
    });

    test(
      'a sweep at 144 fps is sent at most once per retune interval',
      () async {
        final rig = await AudioRig.loaded();
        rig.audio.setLoop(SfxLoop.rockWhoosh, volume: 0.1, pitch: 0.7);
        const frames = 144; // one second
        const frameMilliseconds = 7;
        for (var frame = 1; frame <= frames; frame++) {
          rig.advance(frameMilliseconds);
          final progress = frame / frames;
          rig.audio.setLoop(
            SfxLoop.rockWhoosh,
            volume: 0.1 + 0.9 * progress,
            pitch: 0.7 + 0.8 * progress,
          );
        }
        final voice = rig.backend.loops.single;
        const sweepMilliseconds = frames * frameMilliseconds;
        final budget =
            sweepMilliseconds ~/ MixLimits.minRetuneInterval.inMilliseconds + 1;
        expect(voice.volumeFades.length, lessThanOrEqualTo(budget));
        expect(voice.pitchFades.length, lessThanOrEqualTo(budget));
        expect(voice.volumeFades.length, greaterThan(20));
        // It ends where the game asked, within the inaudible epsilon.
        final gain = loopMix(SfxLoop.rockWhoosh).gain;
        expect(voice.volume, closeTo(1.0 * gain, 0.03));
        expect(voice.pitch, closeTo(1.5, 0.03));
      },
    );

    test(
      'a change held back by the interval is sent by the next frame',
      () async {
        final rig = await AudioRig.loaded();
        final gain = loopMix(SfxLoop.music).gain;
        rig.audio.setLoop(SfxLoop.music, volume: 1);
        rig.advance(5);
        rig.audio.setLoop(SfxLoop.music, volume: 0.4);
        final voice = rig.backend.loops.single;
        expect(voice.volumeFades, isEmpty);
        expect(rig.audio.stats.loopDeferred, 1);

        rig.advance(10);
        rig.audio.setListener(vm.Vector3.zero(), vm.Vector3(0, 0, -1));
        expect(voice.volumeFades, isEmpty);

        rig.advance(30);
        rig.audio.setListener(vm.Vector3.zero(), vm.Vector3(0, 0, -1));
        expect(voice.volumeFades.single.target, closeTo(0.4 * gain, 1e-9));
      },
    );

    test('a loop whose voice died is started again', () async {
      final rig = await AudioRig.loaded();
      rig.audio.setLoop(SfxLoop.rockWhoosh, volume: 0.5);
      rig.backend.loops.single.finish();
      rig.advance(50);
      rig.audio.setLoop(SfxLoop.rockWhoosh, volume: 0.5);
      expect(rig.backend.loops, hasLength(2));
    });
  });

  group('listener', () {
    test('is forwarded every frame', () async {
      final rig = await AudioRig.loaded();
      final position = vm.Vector3(0, 3, 8);
      final forward = vm.Vector3(0, -0.2, -1);
      for (var i = 0; i < 3; i++) {
        rig.audio.setListener(position, forward);
      }
      expect(rig.backend.listenerCalls, 3);
      expect(rig.backend.listenerPosition, position);
      expect(rig.backend.listenerForward, forward);
    });
  });

  group('master controls', () {
    test('mute silences the master and keeps the volume', () async {
      final rig = await AudioRig.loaded();
      rig.audio.masterVolume = 0.6;
      expect(rig.backend.volumes[AudioChannel.master], 0.6);

      rig.audio.muted = true;
      expect(rig.backend.volumes[AudioChannel.master], 0);
      rig.audio.masterVolume = 0.4;
      expect(rig.backend.volumes[AudioChannel.master], 0);
      expect(rig.audio.masterVolume, 0.4);

      rig.audio.muted = false;
      expect(rig.backend.volumes[AudioChannel.master], 0.4);
    });

    test('music and effects volumes reach their own channels', () async {
      final rig = await AudioRig.loaded();
      rig.audio
        ..musicVolume = 0.25
        ..effectsVolume = 0.75;

      expect(rig.backend.volumes[AudioChannel.music], 0.25);
      expect(rig.backend.volumes[AudioChannel.world], 0.75);
      expect(rig.backend.volumes[AudioChannel.ui], 0.75);
      expect(rig.backend.volumes[AudioChannel.master], 1);
    });

    test('volumes are clamped to 0..1', () async {
      final rig = await AudioRig.loaded();
      rig.audio
        ..masterVolume = 4
        ..musicVolume = -2
        ..effectsVolume = double.nan;
      expect(rig.audio.masterVolume, 1);
      expect(rig.audio.musicVolume, 0);
      expect(rig.audio.effectsVolume, 0);
    });

    test('pauseAll pauses the master, worldPaused only the world', () async {
      final rig = await AudioRig.loaded();
      rig.audio.worldPaused = true;
      expect(rig.backend.paused, {AudioChannel.world: true});

      rig.audio.pauseAll();
      expect(rig.audio.isPaused, isTrue);
      expect(rig.backend.paused[AudioChannel.master], isTrue);

      rig.audio
        ..resumeAll()
        ..worldPaused = false;
      expect(rig.audio.isPaused, isFalse);
      expect(rig.backend.paused, {
        AudioChannel.world: false,
        AudioChannel.master: false,
      });
    });
  });

  group('dispose', () {
    test('releases the backend once and silences later calls', () async {
      final rig = await AudioRig.loaded();
      rig.audio
        ..play(Sfx.poof)
        ..dispose()
        ..dispose()
        ..play(Sfx.poof)
        ..setLoop(SfxLoop.music, volume: 1)
        ..setListener(vm.Vector3.zero(), vm.Vector3(0, 0, -1));

      expect(rig.backend.disposed, isTrue);
      expect(rig.backend.oneShots, hasLength(1));
      expect(rig.backend.loops, isEmpty);
      expect(rig.audio.state, AudioState.disposed);
    });

    test('during load releases the backend when the load ends', () async {
      final rig = AudioRig();
      final loading = rig.audio.load();
      rig.audio.dispose();
      await loading;

      expect(rig.backend.disposed, isTrue);
      expect(rig.audio.state, AudioState.disposed);
    });
  });

  test('SilentAudio and SoloudGameAudio are interchangeable', () {
    final GameAudio silent = const SilentAudio();
    final GameAudio real = AudioRig().audio;
    expect([silent, real], hasLength(2));
  });
}
