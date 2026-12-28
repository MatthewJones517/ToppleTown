/// The mix of Topple Town: how loud each sound is, how often it may retrigger,
/// how many copies may sound at once, and how sound falls off with distance.
///
/// This is plain data plus a few pure functions, so the balance can be read,
/// tuned and unit tested in one place. Loudness of the source files, measured
/// (integrated LUFS): one-shots about -16, villager voices -17, stars -18,
/// interface blips -22 to -26, ambient_meadow -26, music_loop -21. The
/// explosion peaks about 4 dB above the other one-shots.
library;

import 'dart:math' as math;

import '../game/contract/audio.dart';
import 'audio_backend.dart';

/// Sounds that share a voice budget. During a collapse dozens of impacts
/// arrive within a few frames; a family never sounds more than [maxVoices]
/// at once (the oldest is faded out to make room), and each new voice is
/// turned down by [crowdGain] for the voices already sounding.
enum SfxFamily {
  impact(maxVoices: 10, crowding: 0.6),
  glass(maxVoices: 3, crowding: 0.4),
  villager(maxVoices: 4, crowding: 0.35),
  poof(maxVoices: 3, crowding: 0.3),
  explosion(maxVoices: 2, crowding: 0.25),
  slingStretch(maxVoices: 1, crowding: 0),
  slingRelease(maxVoices: 2, crowding: 0),
  ui(maxVoices: 4, crowding: 0),
  scoreTick(maxVoices: 4, crowding: 0.25),
  star(maxVoices: 3, crowding: 0),
  sting(maxVoices: 1, crowding: 0);

  const SfxFamily({required this.maxVoices, required this.crowding});

  /// The most voices of this family that sound at once.
  final int maxVoices;

  /// How strongly voices already sounding turn a new one down (see
  /// [crowdGain]). 0 is not at all.
  final double crowding;

  /// The voices every family may hold together. The engine's own limit must
  /// be above this plus the three loops.
  static int get totalVoices =>
      values.fold(0, (sum, family) => sum + family.maxVoices);
}

/// How one [Sfx] sits in the mix.
class SfxMix {
  const SfxMix(
    this.family, {
    required this.gain,
    required this.minIntervalMs,
    this.pitchJitter = 0,
    this.channel = AudioChannel.world,
    this.chokes = const [],
  });

  final SfxFamily family;

  /// Linear gain at a play volume of 1.
  final double gain;

  /// The shortest time between two starts of this sound. A louder request
  /// inside it raises the voice that just started instead of adding one.
  final int minIntervalMs;

  /// Random playback-rate spread per play: 0.06 is within 6% either way.
  final double pitchJitter;

  /// The mix group. Only [AudioChannel.world] sounds are placed in 3D.
  final AudioChannel channel;

  /// Sounds this one cuts short (with a short fade) when it starts.
  final List<Sfx> chokes;

  bool get isPositional => channel == AudioChannel.world;
}

/// The mixing table of the one-shots.
SfxMix sfxMix(Sfx sfx) => switch (sfx) {
  Sfx.slingStretch => const SfxMix(
    SfxFamily.slingStretch,
    gain: 0.55,
    minIntervalMs: 150,
  ),
  Sfx.slingRelease => const SfxMix(
    SfxFamily.slingRelease,
    gain: 0.85,
    minIntervalMs: 100,
    chokes: [Sfx.slingStretch],
  ),
  Sfx.impactWood => const SfxMix(
    SfxFamily.impact,
    gain: 0.70,
    minIntervalMs: 45,
    pitchJitter: 0.07,
  ),
  Sfx.impactStone => const SfxMix(
    SfxFamily.impact,
    gain: 0.75,
    minIntervalMs: 45,
    pitchJitter: 0.06,
  ),
  Sfx.impactGround => const SfxMix(
    SfxFamily.impact,
    gain: 0.65,
    minIntervalMs: 60,
    pitchJitter: 0.07,
  ),
  Sfx.glassBreak => const SfxMix(
    SfxFamily.glass,
    gain: 0.75,
    minIntervalMs: 80,
    pitchJitter: 0.04,
  ),
  Sfx.villagerScared => const SfxMix(
    SfxFamily.villager,
    gain: 0.60,
    minIntervalMs: 150,
    pitchJitter: 0.05,
  ),
  Sfx.villagerOuch => const SfxMix(
    SfxFamily.villager,
    gain: 0.80,
    minIntervalMs: 90,
    pitchJitter: 0.05,
  ),
  Sfx.poof => const SfxMix(
    SfxFamily.poof,
    gain: 0.60,
    minIntervalMs: 60,
    pitchJitter: 0.05,
  ),
  Sfx.explosion => const SfxMix(
    SfxFamily.explosion,
    gain: 0.95,
    minIntervalMs: 120,
    pitchJitter: 0.03,
  ),
  Sfx.uiClick => const SfxMix(
    SfxFamily.ui,
    gain: 0.80,
    minIntervalMs: 30,
    channel: AudioChannel.ui,
  ),
  Sfx.uiHover => const SfxMix(
    SfxFamily.ui,
    gain: 0.50,
    minIntervalMs: 40,
    channel: AudioChannel.ui,
  ),
  Sfx.uiBack => const SfxMix(
    SfxFamily.ui,
    gain: 0.80,
    minIntervalMs: 60,
    channel: AudioChannel.ui,
  ),
  Sfx.star1 || Sfx.star2 || Sfx.star3 => const SfxMix(
    SfxFamily.star,
    gain: 0.85,
    minIntervalMs: 100,
    channel: AudioChannel.ui,
  ),
  Sfx.scoreTick => const SfxMix(
    SfxFamily.scoreTick,
    gain: 0.55,
    minIntervalMs: 25,
    channel: AudioChannel.ui,
  ),
  Sfx.levelWin => const SfxMix(
    SfxFamily.sting,
    gain: 1.0,
    minIntervalMs: 500,
    channel: AudioChannel.ui,
  ),
  Sfx.levelFail => const SfxMix(
    SfxFamily.sting,
    gain: 0.90,
    minIntervalMs: 500,
    channel: AudioChannel.ui,
  ),
};

/// How one [SfxLoop] sits in the mix.
class LoopMix {
  const LoopMix({
    required this.gain,
    required this.channel,
    required this.fadeIn,
    required this.fadeOut,
    required this.retuneFade,
  });

  /// Linear gain at a loop volume of 1.
  final double gain;
  final AudioChannel channel;

  /// The rise from silence when the loop starts.
  final Duration fadeIn;

  /// The fall to silence when the loop is stopped (a volume of 0).
  final Duration fadeOut;

  /// The glide to a new volume or pitch while the loop plays.
  final Duration retuneFade;
}

/// The mixing table of the loops.
LoopMix loopMix(SfxLoop loop) => switch (loop) {
  SfxLoop.rockWhoosh => const LoopMix(
    gain: 0.60,
    channel: AudioChannel.world,
    fadeIn: Duration(milliseconds: 40),
    fadeOut: Duration(milliseconds: 90),
    retuneFade: Duration(milliseconds: 60),
  ),
  SfxLoop.ambientMeadow => const LoopMix(
    gain: 0.55,
    channel: AudioChannel.world,
    fadeIn: Duration(milliseconds: 800),
    fadeOut: Duration(milliseconds: 600),
    retuneFade: Duration(milliseconds: 250),
  ),
  SfxLoop.music => const LoopMix(
    gain: 0.25,
    channel: AudioChannel.music,
    fadeIn: Duration(milliseconds: 1000),
    fadeOut: Duration(milliseconds: 800),
    retuneFade: Duration(milliseconds: 250),
  ),
};

/// Limits that are the same for every sound.
abstract final class MixLimits {
  /// A playing loop is retuned at most this often, however often the game
  /// calls setLoop; the glide ([LoopMix.retuneFade]) covers the gap.
  static const Duration minRetuneInterval = Duration(milliseconds: 30);

  /// Loop changes smaller than these are not sent to the engine at all.
  static const double volumeEpsilon = 0.01;
  static const double pitchEpsilon = 0.005;

  /// A request inside a sound's retrigger interval must be this much louder
  /// than the voice that just started to raise it.
  static const double louderRatio = 1.15;

  /// The glide of a voice raised by a louder request.
  static const Duration boostFade = Duration(milliseconds: 8);

  /// The fade of a voice that gives way at its family's cap, or is choked.
  static const Duration stealFade = Duration(milliseconds: 15);
  static const Duration chokeFade = Duration(milliseconds: 40);

  /// A play quieter than this (as a linear gain) is not worth a voice.
  static const double silenceThreshold = 0.001;

  /// Every playback rate is kept inside this range.
  static const double minPitch = 0.25;
  static const double maxPitch = 4.0;

  /// The glide of the master, music and effects volumes, so a slider or a
  /// mute does not click.
  static const Duration controlFade = Duration(milliseconds: 40);

  /// The safety net on the sum of every channel, before the master volume: a
  /// look-ahead limiter that keeps the output under [limiterCeilingDb].
  ///
  /// [limiterDriveDb] is what LimiterEffect calls its threshold, negated.
  /// SoLoud's limiter does not leave the sound alone below the threshold: it
  /// first turns everything UP by that many dB, then limits to the ceiling
  /// (measured: a threshold of -6 doubled every level and pinned single
  /// clicks at the ceiling). 0 keeps the mix as the table sets it and only
  /// acts on peaks above the ceiling.
  static const double limiterDriveDb = 0;
  static const double limiterCeilingDb = -1;
}

/// How world sounds fall off with distance from the listener.
///
/// The camera sits 5 to 40 m from the action, so the curve is gentle: full
/// level within [minDistance], a straight line down to silence at
/// [maxDistance]. A collapse 40 m away still plays at about two thirds
/// (-3.7 dB), and a block that flew off beyond [maxDistance] frees its voice.
abstract final class WorldFalloff {
  static const double minDistance = 8;
  static const double maxDistance = 100;

  /// The gain of a world sound [distanceMeters] from the listener.
  static double gainAt(double distanceMeters) {
    final distanceOnSlope = distanceMeters.clamp(minDistance, maxDistance);
    return 1 - (distanceOnSlope - minDistance) / (maxDistance - minDistance);
  }
}

/// The gain of a new voice when [liveVoiceCount] voices of its family
/// already sound.
///
/// Uncorrelated voices add in power, so n equal voices are sqrt(n) times as
/// loud as one. This turns each newcomer down by about that much, scaled by
/// [crowding]: the sum of a crowd grows slowly instead of clipping.
double crowdGain(int liveVoiceCount, double crowding) =>
    liveVoiceCount <= 0 || crowding <= 0
    ? 1
    : 1 / math.sqrt(1 + crowding * liveVoiceCount);

/// What [pickVariation] takes as the index played before when a sound has
/// not played yet.
const int noVariation = -1;

/// Picks one of [variationCount] variations at random, never [lastIndex]
/// again (the index played before, or [noVariation]) while there is another
/// to choose.
int pickVariation(int variationCount, int lastIndex, math.Random random) {
  if (variationCount <= 1) return 0;
  final hasLast = lastIndex >= 0 && lastIndex < variationCount;
  if (!hasLast) return random.nextInt(variationCount);
  // Draw among the others: the indices from the last one on move up by one,
  // which leaves it out and keeps the rest equally likely.
  final indexAmongOthers = random.nextInt(variationCount - 1);
  return indexAmongOthers >= lastIndex
      ? indexAmongOthers + 1
      : indexAmongOthers;
}
