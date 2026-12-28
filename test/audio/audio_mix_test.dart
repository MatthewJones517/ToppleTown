import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:topple_town/audio/audio_backend.dart';
import 'package:topple_town/audio/audio_mix.dart';
import 'package:topple_town/game/contract/audio.dart';

/// Integrated loudness of the source files in LUFS, as measured by the
/// audio tooling (tools/audio). Used to check the balance of what is heard.
double sourceLufs(Sfx sfx) => switch (sfx) {
  Sfx.villagerScared || Sfx.villagerOuch => -17,
  Sfx.star1 || Sfx.star2 || Sfx.star3 => -18,
  Sfx.uiClick || Sfx.uiHover || Sfx.uiBack || Sfx.scoreTick => -24,
  _ => -16,
};

/// The same measurement for the two loops that play all the time.
const int ambientMeadowSourceLufs = -26;
const int musicLoopSourceLufs = -21;

/// How loud [sfx] is heard: its source loudness, turned down by its gain in
/// the mixing table.
double heardLufs(Sfx sfx) => sourceLufs(sfx) + gainToDecibels(sfxMix(sfx).gain);

double gainToDecibels(double gain) => 20 * math.log(gain) / math.ln10;

void main() {
  group('mixing table', () {
    test('every sound has a sane entry', () {
      for (final sfx in Sfx.values) {
        final mix = sfxMix(sfx);
        expect(mix.gain, inInclusiveRange(0.3, 1.0), reason: '$sfx gain');
        expect(mix.minIntervalMs, inInclusiveRange(20, 500), reason: '$sfx');
        expect(mix.pitchJitter, inInclusiveRange(0, 0.1), reason: '$sfx');
        expect(mix.channel, isNot(AudioChannel.master), reason: '$sfx');
        expect(mix.channel, isNot(AudioChannel.music), reason: '$sfx');
      }
      for (final loop in SfxLoop.values) {
        final mix = loopMix(loop);
        expect(mix.gain, inInclusiveRange(0.1, 1.0), reason: '$loop gain');
        expect(mix.fadeIn, greaterThan(Duration.zero), reason: '$loop');
        expect(mix.fadeOut, greaterThan(Duration.zero), reason: '$loop');
        expect(mix.retuneFade, greaterThan(MixLimits.minRetuneInterval));
      }
    });

    test('interface blips are quiet, impacts medium, stings prominent', () {
      final impacts = [Sfx.impactWood, Sfx.impactStone, Sfx.impactGround];
      final blips = [Sfx.uiClick, Sfx.uiHover, Sfx.uiBack, Sfx.scoreTick];
      final loudestBlip = blips.map(heardLufs).reduce(math.max);
      final quietestImpact = impacts.map(heardLufs).reduce(math.min);
      final loudestImpact = impacts.map(heardLufs).reduce(math.max);

      expect(loudestBlip, lessThan(quietestImpact - 4));
      for (final prominent in [Sfx.explosion, Sfx.levelWin, Sfx.levelFail]) {
        expect(
          heardLufs(prominent),
          greaterThan(loudestImpact + 1.5),
          reason: '$prominent',
        );
      }
    });

    test('ambience is low and music lower still', () {
      final ambient =
          ambientMeadowSourceLufs +
          gainToDecibels(loopMix(SfxLoop.ambientMeadow).gain);
      final music =
          musicLoopSourceLufs + gainToDecibels(loopMix(SfxLoop.music).gain);
      final quietestImpact = [
        Sfx.impactWood,
        Sfx.impactStone,
        Sfx.impactGround,
      ].map(heardLufs).reduce(math.min);

      expect(ambient, lessThan(quietestImpact - 8));
      expect(music, lessThan(ambient));
    });

    test('impacts and voices get pitch jitter, musical sounds none', () {
      for (final sfx in [
        Sfx.impactWood,
        Sfx.impactStone,
        Sfx.impactGround,
        Sfx.glassBreak,
        Sfx.villagerOuch,
        Sfx.villagerScared,
      ]) {
        expect(sfxMix(sfx).pitchJitter, greaterThan(0.02), reason: '$sfx');
      }
      for (final sfx in [
        Sfx.uiClick,
        Sfx.uiHover,
        Sfx.uiBack,
        Sfx.star1,
        Sfx.star2,
        Sfx.star3,
        Sfx.scoreTick,
        Sfx.levelWin,
        Sfx.levelFail,
      ]) {
        expect(sfxMix(sfx).pitchJitter, 0, reason: '$sfx');
        expect(sfxMix(sfx).channel, AudioChannel.ui, reason: '$sfx');
        expect(sfxMix(sfx).isPositional, isFalse, reason: '$sfx');
      }
    });

    test('the three impact materials share one voice budget', () {
      expect(sfxMix(Sfx.impactWood).family, SfxFamily.impact);
      expect(sfxMix(Sfx.impactStone).family, SfxFamily.impact);
      expect(sfxMix(Sfx.impactGround).family, SfxFamily.impact);
      expect(SfxFamily.impact.maxVoices, inInclusiveRange(6, 12));
      // Room for every family at its cap plus the three loops, under the
      // limit the SoLoud backend sets (totalVoices + 12).
      expect(SfxFamily.totalVoices, lessThan(64));
    });
  });

  group('crowdGain', () {
    test('a lone voice plays at full gain', () {
      expect(crowdGain(0, 0.5), 1);
      expect(crowdGain(5, 0), 1);
    });

    test('each newcomer is quieter than the one before', () {
      var previous = 1.0;
      for (var liveCount = 1; liveCount <= 12; liveCount++) {
        final gain = crowdGain(liveCount, SfxFamily.impact.crowding);
        expect(gain, lessThan(previous));
        expect(gain, greaterThan(0.3));
        previous = gain;
      }
    });

    test('a full family of impacts sums to under twice one impact', () {
      // Voices of different sounds add in power.
      var power = 0.0;
      final cap = SfxFamily.impact.maxVoices;
      for (var liveCount = 0; liveCount < cap; liveCount++) {
        final gain = crowdGain(liveCount, SfxFamily.impact.crowding);
        power += gain * gain;
      }
      final sum = math.sqrt(power);
      // Without crowd scaling this would be sqrt(10) = 3.2 (+10 dB).
      expect(sum, lessThan(2.0));
      expect(sum, greaterThan(1.2));
    });
  });

  group('pickVariation', () {
    test('never repeats the last one and reaches every other', () {
      final random = math.Random(3);
      for (final count in [2, 3, 4]) {
        var last = noVariation;
        final seen = <int>{};
        for (var i = 0; i < 200; i++) {
          final pick = pickVariation(count, last, random);
          expect(pick, inInclusiveRange(0, count - 1));
          expect(pick, isNot(last));
          seen.add(pick);
          last = pick;
        }
        expect(seen.length, count);
      }
    });

    test('is even among the variations that are allowed', () {
      final random = math.Random(11);
      final pickCounts = List<int>.filled(4, 0);
      for (var i = 0; i < 3000; i++) {
        pickCounts[pickVariation(4, 1, random)]++;
      }
      expect(pickCounts[1], 0);
      for (final index in [0, 2, 3]) {
        expect(pickCounts[index], inInclusiveRange(900, 1100));
      }
    });

    test('a single variation is always picked', () {
      final random = math.Random(1);
      expect(pickVariation(1, noVariation, random), 0);
      expect(pickVariation(1, 0, random), 0);
    });
  });

  group('WorldFalloff', () {
    test('is full level up close and clearly audible at 40 m', () {
      expect(WorldFalloff.gainAt(0), 1);
      expect(WorldFalloff.gainAt(5), 1);
      expect(WorldFalloff.gainAt(20), greaterThan(0.8));
      // Within 4 dB of full level at the far end of the play field.
      expect(gainToDecibels(WorldFalloff.gainAt(40)), greaterThan(-4));
    });

    test('reaches silence, so far debris frees its voice', () {
      expect(WorldFalloff.gainAt(WorldFalloff.maxDistance), 0);
      expect(WorldFalloff.gainAt(500), 0);
    });
  });
}
