"""Sound definitions for the slingshot game. Every sound is synthesised from scratch.

Each generator takes a seeded random.Random and returns a list of float samples (mono,
SAMPLE_RATE Hz). One-shots are post-processed (DC block, fades, loudness) by build.py. Loop
generators return a buffer that is already periodic; build.py only removes the mean and scales
those.

How to read a generator: it builds a few layers (a click, a thump, a ring...), each from a dsp.py
primitive, and mixes them. The bare numbers are the tuning of the sound, found by ear. Unless a
name says otherwise, times are in seconds and frequencies in Hz; t is the time in seconds since
the start of the sound, and q is the sharpness of a filter (higher = narrower, more ringing).

The order of the calls that use rng is part of each sound: every call draws the next numbers of
one random sequence, so moving or removing one changes everything after it.
"""
import math

from dsp import (SAMPLE_RATE, TAU, add_loop_reverb, add_reverb, apply_envelope, apply_gain,
                 attack_decay_envelope, bandpass, breath_noise, chirp, cos, crossfade_into_loop, exp,
                 exponential_curve, fade_in_out, highpass, linear_curve, lowpass, midi_to_hz, mix_into,
                 mix_into_loop, noise_burst, normalize_peak, peak_level, pink_noise, plucked_string,
                 ring_modes, rms_level, saturate, seconds_to_samples, silence, sin,
                 smooth_exponential_curve, time_varying_filter, tone, voice, vowel_formant_path,
                 white_noise)

SOUNDS = {}


def sound(name, category, description, duration_range, loop=False, target_lufs=-16.0,
          fade_seconds=(0.001, 0.02), generator_args=None, max_squash_db=0.0):
    """Register the decorated generator as the game sound called name.

    duration_range: (shortest, longest) length in seconds verify.py accepts for the built sound
    target_lufs:    the loudness build.py brings the sound to
    fade_seconds:   (fade in, fade out) build.py puts on the ends of a one-shot
    generator_args: keyword arguments for the generator, so one generator can make variations
    max_squash_db:  max dB of soft-limiter drive build.py may use to reach the loudness target
                    when the sound is peak limited (0 keeps it perfectly clean)
    """
    def register(generator):
        SOUNDS[name] = dict(name=name, generator=generator, category=category, description=description,
                            duration_range=duration_range, loop=loop, target_lufs=target_lufs,
                            fade_seconds=fade_seconds, generator_args=generator_args or {},
                            max_squash_db=max_squash_db)
        return generator
    return register


def normalize_rms(samples, level=0.1):
    rms = rms_level(samples)
    return apply_gain(samples, level / rms) if rms > 0 else list(samples)


def mix_layers(sample_count, *layers):
    """Mix (signal, gain) pairs into sample_count samples. Each signal is peak-normalised first,
    so the gains alone set the balance between the layers."""
    mixed = silence(sample_count)
    for signal, gain in layers:
        peak = peak_level(signal)
        if peak <= 0:
            continue
        scale = gain / peak
        overlap = min(sample_count, len(signal))
        for i in range(overlap):
            mixed[i] += signal[i] * scale
    return mixed


def swell_envelope(start, length):
    """Envelope that rises smoothly from 0 at start to 1 halfway and back to 0 at start + length."""
    return lambda t: sin(math.pi * min(1.0, max(0.0, (t - start) / length))) ** 2


# ============================================================================= slingshot
@sound("sling_stretch", "sling", "Rubbery creaking stretch, pitch rises with tension", (1.1, 1.3),
       fade_seconds=(0.03, 0.08), max_squash_db=4.0)
def sling_stretch(rng):
    duration = 1.2
    sample_count = seconds_to_samples(duration)

    def tension(t):
        """0 when the pull starts, 1 at full stretch."""
        return min(1.0, max(0.0, t / duration)) ** 0.85

    ticks = _stick_slip_ticks(rng, duration, tension)
    low_creak = time_varying_filter(ticks, lambda t: 400.0 + 480.0 * tension(t), q=9.0, mode="bandpass")
    mid_creak = time_varying_filter(ticks, lambda t: 1050.0 + 1000.0 * tension(t), q=8.0, mode="bandpass")
    high_creak = time_varying_filter(ticks, lambda t: 2500.0 + 1300.0 * tension(t), q=5.0, mode="bandpass")
    creak = [low_creak[i] + 0.8 * mid_creak[i] + 0.3 * high_creak[i] for i in range(sample_count)]
    # rubbery tension tone under the creak
    rubber_tone = tone(sample_count,
                       lambda t: (135.0 + 150.0 * tension(t)) * (1.0 + 0.012 * sin(TAU * 6.5 * t)),
                       lambda t: 0.3 + 0.7 * tension(t), harmonics=((1, 1.0), (2, 0.5), (3, 0.25)))
    hiss = time_varying_filter(pink_noise(sample_count, rng), lambda t: 1500.0 + 1700.0 * tension(t),
                               q=1.4, mode="bandpass")
    flutter_phases = [rng.uniform(0, TAU) for _ in range(3)]
    flutter_rates_hz = [rng.uniform(3.0, 8.5) for _ in range(3)]

    def uneven_pull_level(t):
        """Loudness that grows with the tension and flutters a little, as a hand never pulls evenly."""
        flutter = sum(sin(TAU * flutter_rates_hz[k] * t + flutter_phases[k]) for k in range(3)) / 3.0
        return (0.72 + 0.28 * flutter) * (0.45 + 0.55 * tension(t))

    mixed = mix_layers(sample_count, (creak, 1.0), (rubber_tone, 0.07), (hiss, 0.10))
    mixed = apply_envelope(mixed, uneven_pull_level)
    return lowpass(saturate(mixed, 1.3), 7500.0)


def _stick_slip_ticks(rng, duration, tension):
    """What makes stretched rubber creak: it sticks and slips, in jittered ticks whose rate
    climbs with tension(t). Each tick is a spike followed by a few milliseconds of noise."""
    sample_count = seconds_to_samples(duration)
    ticks = silence(sample_count)
    tick_time = 0.012
    while tick_time < duration - 0.01:
        ticks_per_second = 36.0 + 92.0 * tension(tick_time)
        tick_start = int(tick_time * SAMPLE_RATE)
        tick_strength = 0.5 + 0.5 * rng.random()
        noise_level = tick_strength
        for j in range(70):
            if tick_start + j >= sample_count:
                break
            ticks[tick_start + j] += noise_level * (2.0 * rng.random() - 1.0)
            noise_level *= 0.93
        ticks[tick_start] += tick_strength
        seconds_to_next_tick = (1.0 / ticks_per_second) * (1.0 + 0.25 * (rng.random() - 0.5))
        if rng.random() < 0.07:
            seconds_to_next_tick *= 1.6   # now and then the rubber sticks for longer
        tick_time += seconds_to_next_tick
    return ticks


@sound("sling_release", "sling", "Snappy twang and thwack with a short air whoosh tail", (0.45, 0.55),
       fade_seconds=(0.0005, 0.07))
def sling_release(rng):
    duration = 0.5
    sample_count = seconds_to_samples(duration)
    click = bandpass(noise_burst(sample_count, rng, decay_seconds=0.0015), 2600.0, q=0.8)
    thump = tone(sample_count, lambda t: 85.0 + 150.0 * exp(-t / 0.018), attack_decay_envelope(0.0012, 0.035),
                 harmonics=((1, 1.0), (2, 0.4)))
    snap = bandpass(noise_burst(sample_count, rng, decay_seconds=0.02), 1150.0, q=3.0)
    detunes = [1.0 + rng.uniform(-0.01, 0.01) for _ in range(3)]
    twang = silence(sample_count)
    for k, (pitch_multiple, amplitude) in enumerate(((1.0, 1.0), (2.01, 0.55), (3.03, 0.3))):
        partial = _twang_partial(sample_count, pitch_multiple * detunes[k], amplitude)
        for i in range(sample_count):
            twang[i] += partial[i]
    whoosh = time_varying_filter(pink_noise(sample_count, rng),
                                 exponential_curve([(0, 600), (0.08, 2600), (duration, 900)]),
                                 q=1.2, mode="bandpass")
    whoosh = apply_envelope(whoosh, attack_decay_envelope(0.03, 0.13))
    mixed = mix_layers(sample_count, (thump, 0.6), (click, 0.45), (snap, 0.5), (twang, 0.8), (whoosh, 0.8))
    return saturate(mixed, 1.2)


def _twang_partial(sample_count, pitch_multiple, amplitude):
    """One overtone of the band snapping back: its pitch drops fast, and it buzzes at 31 Hz
    while it dies away."""
    def pitch(t):
        return (pitch_multiple * (215.0 + 620.0 * exp(-t / 0.03))
                * (1.0 + 0.05 * sin(TAU * 31.0 * t) * exp(-t / 0.12)))

    def level(t):
        return amplitude * exp(-t / 0.10) * (0.75 + 0.25 * cos(TAU * 31.0 * t))

    return tone(sample_count, pitch, level)


@sound("rock_whoosh", "sling", "Seamless loop of rushing air for the rock in flight", (1.45, 1.55),
       loop=True)
def rock_whoosh(rng):
    loop_seconds = 1.5
    loop_length = seconds_to_samples(loop_seconds)
    crossfade_length = seconds_to_samples(0.35)
    sample_count = loop_length + crossfade_length
    phases = [rng.uniform(0, TAU) for _ in range(7)]

    def sway(t, cycles_per_loop, phase):
        """Slow sine that fits a whole number of cycles in the loop, so what it moves repeats seamlessly."""
        return sin(TAU * cycles_per_loop * t / loop_seconds + phase)

    low = time_varying_filter(highpass(pink_noise(sample_count, rng), 160.0),
                              lambda t: 620.0 + 200.0 * sway(t, 1, phases[0]) + 90.0 * sway(t, 2, phases[1]),
                              q=0.9, mode="lowpass")
    mid = time_varying_filter(white_noise(sample_count, rng),
                              lambda t: 1150.0 * (1.0 + 0.22 * sway(t, 2, phases[2])
                                                  + 0.10 * sway(t, 3, phases[3])), q=1.6, mode="bandpass")
    air = time_varying_filter(white_noise(sample_count, rng),
                              lambda t: 3000.0 * (1.0 + 0.15 * sway(t, 1, phases[4])), q=0.9, mode="bandpass")
    low, mid, air = normalize_rms(low), normalize_rms(mid), normalize_rms(air)

    def gust_level(t):
        return 1.0 + 0.22 * sway(t, 4, phases[5]) + 0.10 * sway(t, 7, phases[6])

    mixed = [(0.8 * low[i] + 0.85 * mid[i] * gust_level(i / SAMPLE_RATE) + 0.3 * air[i])
             for i in range(sample_count)]
    mixed = highpass(mixed, 110.0)
    return crossfade_into_loop(mixed, loop_length, crossfade_length)


# ============================================================================= impacts
# The impact generators below take the settings of one variation as keyword arguments; the table
# after each generator registers its variations. A second, smaller hit (a bounce or a clatter) is
# given as (seconds after the first hit, gain, pitch as a multiple of the first hit's).
def _wood_hit(rng, pitch_hz, duration, hardness=1.0):
    sample_count = seconds_to_samples(duration)
    decay_scale = (380.0 / pitch_hz) ** 0.6   # a lower, so bigger, block rings longer
    # (multiple of the pitch, amplitude, decay seconds): the overtones of a struck wooden bar
    bar_modes = ((1.0, 1.0, 0.050), (2.76, 0.42 * hardness, 0.030), (5.40, 0.20 * hardness, 0.016),
                 (8.93, 0.08 * hardness, 0.009))
    modes = [(pitch_hz * multiple * (1.0 + rng.uniform(-0.02, 0.02)), amplitude, decay_seconds * decay_scale)
             for multiple, amplitude, decay_seconds in bar_modes]
    modes.append((pitch_hz * 1.07 * (1.0 + rng.uniform(-0.01, 0.01)), 0.35, 0.035 * decay_scale))
    body = ring_modes(sample_count, modes, pitch_bend=0.06, pitch_bend_decay_seconds=0.005)
    impact_noise = noise_burst(sample_count, rng, decay_seconds=0.004)
    high_hollow = bandpass(impact_noise, pitch_hz * 1.55, q=4.0)
    low_hollow = bandpass(impact_noise, pitch_hz * 0.62, q=3.0)
    click = bandpass(noise_burst(sample_count, rng, decay_seconds=0.0012), 3200.0, q=0.8)
    thump = tone(sample_count, lambda t: 95.0 + 70.0 * exp(-t / 0.012),
                 attack_decay_envelope(0.002, 0.025 * decay_scale))
    return mix_layers(sample_count, (body, 1.0), (high_hollow, 0.5), (low_hollow, 0.3),
                      (click, 0.25 * hardness), (thump, 0.2))


def _wood_impact(rng, pitch_hz=400.0, duration=0.25, hardness=1.0, bounce=None):
    mixed = _wood_hit(rng, pitch_hz, duration, hardness)
    if bounce:
        bounce_delay, bounce_gain, bounce_pitch_multiple = bounce
        bounce_hit = _wood_hit(rng, pitch_hz * bounce_pitch_multiple, duration - bounce_delay, hardness * 0.8)
        mixed = mix_into(mixed, bounce_hit, bounce_delay, bounce_gain)[:seconds_to_samples(duration)]
    return saturate(mixed, 1.2)


for _name, _args, _description in (
        ("impact_wood_1", dict(pitch_hz=300.0, duration=0.34, hardness=0.9, bounce=(0.085, 0.42, 1.13)),
         "Low hollow wooden clunk with a small second bounce"),
        ("impact_wood_2", dict(pitch_hz=435.0, duration=0.24, hardness=1.0), "Mid hollow wooden knock"),
        ("impact_wood_3", dict(pitch_hz=610.0, duration=0.17, hardness=1.2), "Short high wooden tock")):
    sound(_name, "impact", _description, (0.15, 0.35), fade_seconds=(0.0003, 0.03), generator_args=_args,
          max_squash_db=5.0)(_wood_impact)


def _stone_hit(rng, center_hz, duration, weight=1.0, grit_count=6):
    sample_count = seconds_to_samples(duration)
    click = highpass(noise_burst(sample_count, rng, decay_seconds=0.0007), 2500.0)
    # stone has no clear pitch: many short modes scattered around center_hz, the higher the weaker and shorter
    modes = []
    for _ in range(14):
        multiple = 2.0 ** rng.uniform(-1.3, 1.6)
        modes.append((center_hz * multiple, rng.uniform(0.4, 1.0) / multiple ** 0.6,
                      rng.uniform(0.010, 0.032) / multiple ** 0.4))
    clack = ring_modes(sample_count, modes, pitch_bend=0.03, pitch_bend_decay_seconds=0.003)
    thud = tone(sample_count, lambda t: 88.0 + 110.0 * exp(-t / 0.012),
                attack_decay_envelope(0.0015, 0.04 * weight), harmonics=((1, 1.0), (2, 0.35), (3, 0.12)))
    crunch = bandpass(noise_burst(sample_count, rng, decay_seconds=0.022 * weight), 520.0, q=0.7)
    grit = silence(sample_count)
    for _ in range(grit_count):
        grain_time = rng.uniform(0.03, duration * 0.7)
        grain = bandpass(noise_burst(seconds_to_samples(0.012), rng, decay_seconds=0.0015),
                         rng.uniform(1800.0, 4500.0), q=1.5)
        mix_into(grit, grain, grain_time, rng.uniform(0.3, 1.0) * exp(-grain_time / 0.1))
    return mix_layers(sample_count, (click, 0.5), (clack, 1.0), (thud, 0.4 * weight), (crunch, 0.55),
                      (grit[:sample_count], 0.16))


def _stone_impact(rng, center_hz=1400.0, duration=0.3, weight=1.0, grit_count=6, clatter=None):
    mixed = _stone_hit(rng, center_hz, duration, weight, grit_count)
    if clatter:
        clatter_delay, clatter_gain, clatter_pitch_multiple = clatter
        clatter_hit = _stone_hit(rng, center_hz * clatter_pitch_multiple, duration - clatter_delay,
                                 weight * 0.5, 2)
        mixed = mix_into(mixed, clatter_hit, clatter_delay, clatter_gain)[:seconds_to_samples(duration)]
    return saturate(mixed, 1.4)


for _name, _args, _description in (
        ("impact_stone_1", dict(center_hz=800.0, duration=0.38, weight=1.4, grit_count=8),
         "Heavy stone thud with grit"),
        ("impact_stone_2", dict(center_hz=1250.0, duration=0.20, weight=0.7, grit_count=4),
         "Sharp dense stone clack"),
        ("impact_stone_3", dict(center_hz=1000.0, duration=0.30, weight=1.0, grit_count=5,
                                clatter=(0.06, 0.45, 1.22)),
         "Stone clack with a small clatter")):
    sound(_name, "impact", _description, (0.15, 0.40), fade_seconds=(0.0002, 0.03), generator_args=_args,
          max_squash_db=5.0)(_stone_impact)


def _ground_impact(rng, duration=0.34, thump_hz=52.0, weight=1.0, grain_count=10):
    sample_count = seconds_to_samples(duration)
    thump = tone(sample_count, lambda t: thump_hz + 65.0 * exp(-t / 0.022),
                 attack_decay_envelope(0.004, 0.075 * weight), harmonics=((1, 1.0), (2, 0.6), (3, 0.25)))
    knock = tone(sample_count, lambda t: 160.0 + 90.0 * exp(-t / 0.015), attack_decay_envelope(0.003, 0.04))
    dirt = time_varying_filter(
        apply_envelope(pink_noise(sample_count, rng), attack_decay_envelope(0.005, 0.055 * weight)),
        exponential_curve([(0, 1200), (0.08, 500), (duration, 250)]), q=0.7, mode="lowpass")
    scatter = silence(sample_count)
    for _ in range(grain_count):
        grain_time = rng.uniform(0.03, duration * 0.7)
        grain = lowpass(noise_burst(seconds_to_samples(0.02), rng, decay_seconds=0.003),
                        rng.uniform(900.0, 2600.0))
        mix_into(scatter, grain, grain_time, rng.uniform(0.3, 1.0) * exp(-grain_time / 0.12))
    mixed = mix_layers(sample_count, (thump, 1.0), (knock, 0.6), (dirt, 0.85), (scatter[:sample_count], 0.11))
    return saturate(mixed, 1.3)


for _name, _args, _description in (
        ("impact_ground_1", dict(duration=0.34, thump_hz=72.0, weight=1.0, grain_count=9),
         "Soft earthy thump"),
        ("impact_ground_2", dict(duration=0.42, thump_hz=60.0, weight=1.3, grain_count=13),
         "Heavier soft earthy thump with dirt scatter")):
    sound(_name, "impact", _description, (0.25, 0.5), fade_seconds=(0.001, 0.05), generator_args=_args,
          max_squash_db=4.0)(_ground_impact)


def _glass_break(rng, duration=0.75, shard_count=34, pitch_scale=1.0):
    sample_count = seconds_to_samples(duration)
    crack = highpass(noise_burst(sample_count, rng, decay_seconds=0.004), 2200.0)
    crash = apply_envelope(bandpass(white_noise(sample_count, rng), 4800.0 * pitch_scale, q=0.6),
                           attack_decay_envelope(0.002, 0.055))
    shards = silence(sample_count)
    for k in range(shard_count):
        # the first five shards ring at once; the others tinkle down after, most of them early
        shard_time = rng.uniform(0.0, 0.02) if k < 5 else min(duration - 0.09, rng.expovariate(1.0 / 0.15))
        shard_hz = 2300.0 * pitch_scale * 2.0 ** rng.uniform(0.0, 1.9)
        decay_seconds = rng.uniform(0.008, 0.028) + 0.05 * (shard_time / duration) * rng.random()
        shard_modes = [(shard_hz, 1.0, decay_seconds),
                       (shard_hz * rng.uniform(1.45, 1.9), 0.5, decay_seconds * 0.7),
                       (shard_hz * rng.uniform(2.5, 3.3), 0.22, decay_seconds * 0.5)]
        shard_length = min(sample_count - seconds_to_samples(shard_time),
                           seconds_to_samples(decay_seconds * 8.0))
        shard = ring_modes(shard_length, shard_modes)
        mix_into(shards, shard, shard_time, rng.uniform(0.3, 1.0) * exp(-shard_time / 0.4))
    ring = ring_modes(sample_count,
                      [(pitch_scale * mode_hz * (1.0 + rng.uniform(-0.02, 0.02)), amplitude, 0.09)
                       for mode_hz, amplitude in ((3100.0, 0.5), (4350.0, 0.4), (5900.0, 0.3), (7400.0, 0.2))])
    mixed = mix_layers(sample_count, (crack, 0.55), (crash, 0.6), (shards[:sample_count], 1.0), (ring, 0.22))
    return lowpass(mixed, 12500.0)


for _name, _args, _description in (
        ("glass_break_1", dict(duration=0.72, shard_count=34, pitch_scale=1.0),
         "Bright glass shatter with tinkling tail"),
        ("glass_break_2", dict(duration=0.88, shard_count=46, pitch_scale=1.12),
         "Brighter, longer glass shatter with more tinkles")):
    sound(_name, "impact", _description, (0.6, 0.9), fade_seconds=(0.0002, 0.09), generator_args=_args,
          max_squash_db=2.0)(_glass_break)


# ============================================================================= villagers
def _villager_squeak(rng, duration=0.3, pitch_points=(), vowel_points=(), level_points=(), breathiness=0.06,
                     wobble=0.0, wobble_hz=15.0, air_puff=None):
    """A tiny voice following pitch_points [(time, Hz)], vowel_points [(time, vowel)] and
    level_points [(time, loudness 0..1)].

    wobble is the depth of a tremble in pitch and loudness, wobble_hz its rate. air_puff adds a
    puff of breath as (start time, end time, gain).
    """
    detune = 1.0 + rng.uniform(-0.03, 0.03)
    pitch_curve = smooth_exponential_curve(pitch_points)
    wobble_phase = rng.uniform(0, TAU)

    def pitch(t):
        return pitch_curve(t) * detune * (1.0 + wobble * sin(TAU * wobble_hz * t + wobble_phase))

    vowel_formants = vowel_formant_path(vowel_points, 1.45)

    def formants(t):
        # like a soprano, keep the first formant at or above the pitch so high squeaks stay full
        resonances = vowel_formants(t)
        first_hz, first_q = resonances[0]
        resonances[0] = (max(first_hz, 1.02 * pitch(t)), first_q)
        return resonances

    level = linear_curve(level_points)

    def wobbling_level(t):
        return level(t) * (1.0 - 0.6 * wobble * (1.0 + cos(TAU * wobble_hz * t + wobble_phase)))

    sung = normalize_peak(voice(duration, pitch, formants, wobbling_level, spectral_tilt=0.9,
                                max_frequency_hz=9500.0))
    breath = breath_noise(duration, formants, level, rng)
    breath_peak = peak_level(breath) or 1.0
    sample_count = len(sung)
    mixed = [sung[i] + breath[i] * breathiness / breath_peak for i in range(sample_count)]
    if air_puff:
        puff_start, puff_end, puff_gain = air_puff
        puff = bandpass(white_noise(sample_count, rng), 3800.0, q=1.2)
        puff = apply_envelope(puff, linear_curve([(puff_start, 0.0), ((puff_start + puff_end) / 2, 1.0),
                                                  (puff_end, 0.0)]))
        mixed = mix_layers(sample_count, (mixed, 1.0), (puff, puff_gain))
    return mixed


_VILLAGERS = (
    ("villager_scared_1", "Tiny startled 'eep!'", dict(
        duration=0.24, pitch_points=((0, 640), (0.055, 1080), (0.17, 1150), (0.24, 1000)),
        vowel_points=((0, "e"), (0.05, "i"), (0.24, "i")),
        level_points=((0, 0), (0.012, 1), (0.15, 0.9), (0.24, 0)), breathiness=0.08)),
    ("villager_scared_2", "Small breathy rising gasp", dict(
        duration=0.36, pitch_points=((0, 420), (0.22, 700), (0.36, 860)),
        vowel_points=((0, "uh"), (0.2, "a"), (0.36, "ae")),
        level_points=((0, 0), (0.09, 0.55), (0.27, 1.0), (0.33, 0.8), (0.36, 0)), breathiness=1.3)),
    ("villager_ouch_1", "Squeaky 'ow!' with a bounce up then down", dict(
        duration=0.30, pitch_points=((0, 500), (0.045, 920), (0.12, 780), (0.30, 400)),
        vowel_points=((0, "a"), (0.11, "a"), (0.27, "u"), (0.30, "u")),
        level_points=((0, 0), (0.008, 1), (0.14, 0.9), (0.30, 0)))),
    ("villager_ouch_2", "Quick high 'yip!'", dict(
        duration=0.19, pitch_points=((0, 680), (0.075, 1280), (0.19, 1080)),
        vowel_points=((0, "i"), (0.05, "ae"), (0.12, "i"), (0.19, "i")),
        level_points=((0, 0), (0.006, 1), (0.10, 0.9), (0.19, 0)))),
    ("villager_ouch_3", "Falling 'oof' with a puff of air", dict(
        duration=0.30, pitch_points=((0, 540), (0.03, 620), (0.30, 300)),
        vowel_points=((0, "o"), (0.30, "u")),
        level_points=((0, 0), (0.01, 1), (0.12, 0.8), (0.25, 0.0), (0.30, 0)), breathiness=0.1,
        air_puff=(0.13, 0.30, 0.3))),
    ("villager_ouch_4", "Wobbly tumbling 'wa-a-ah'", dict(
        duration=0.44, pitch_points=((0, 580), (0.06, 980), (0.44, 430)),
        vowel_points=((0, "ae"), (0.2, "a"), (0.44, "o")),
        level_points=((0, 0), (0.01, 1), (0.30, 0.85), (0.44, 0)), wobble=0.08, wobble_hz=15.0)),
)
for _name, _description, _args in _VILLAGERS:
    sound(_name, "villager", _description, (0.12, 0.5), target_lufs=-17.0, fade_seconds=(0.003, 0.03),
          generator_args=_args)(_villager_squeak)


@sound("poof", "villager", "Soft cartoon pop and puff when a little person vanishes", (0.3, 0.6),
       fade_seconds=(0.001, 0.12), max_squash_db=3.0)
def poof(rng):
    duration = 0.46
    sample_count = seconds_to_samples(duration)
    pop = tone(sample_count, exponential_curve([(0, 540), (0.035, 150), (duration, 120)]),
               attack_decay_envelope(0.0012, 0.022), harmonics=((1, 1.0), (2, 0.3)))
    bloop = tone(sample_count, exponential_curve([(0.015, 300), (0.11, 950)]), swell_envelope(0.015, 0.1))
    puff = time_varying_filter(white_noise(sample_count, rng),
                               exponential_curve([(0, 4500), (0.1, 1800), (duration, 500)]),
                               q=0.7, mode="lowpass")
    puff = apply_envelope(puff, attack_decay_envelope(0.012, 0.085))
    airy = apply_envelope(bandpass(pink_noise(sample_count, rng), 2500.0, q=0.9),
                          attack_decay_envelope(0.03, 0.11))
    return mix_layers(sample_count, (pop, 0.9), (bloop, 0.22), (puff, 0.7), (airy, 0.25))


@sound("explosion", "impact", "Punchy cartoon boom with rumble tail", (1.1, 1.35), fade_seconds=(0.0005, 0.3),
       max_squash_db=3.0)
def explosion(rng):
    duration = 1.25
    sample_count = seconds_to_samples(duration)
    punch = saturate(tone(sample_count, lambda t: 64.0 + 160.0 * exp(-t / 0.05), lambda t: exp(-t / 0.14)),
                     3.0)
    boom = apply_envelope(bandpass(pink_noise(sample_count, rng), 260.0, q=0.8),
                          attack_decay_envelope(0.004, 0.28))
    sub = tone(sample_count, exponential_curve([(0, 50), (duration, 36)]),
               lambda t: min(1.0, t / 0.02) * exp(-t / 0.35))
    crack = time_varying_filter(white_noise(sample_count, rng),
                                exponential_curve([(0, 7000), (0.12, 1800), (0.5, 400), (duration, 300)]),
                                q=0.7, mode="lowpass")
    crack = apply_envelope(crack, lambda t: exp(-t / 0.09))
    body = apply_envelope(bandpass(pink_noise(sample_count, rng), 480.0, q=0.8),
                          attack_decay_envelope(0.005, 0.25))
    # Only two of the three phases are used; the third draw stays because every draw is part of
    # the sound's random sequence.
    rumble_phases = [rng.uniform(0, TAU) for _ in range(3)]
    rumble = bandpass(pink_noise(sample_count, rng), 160.0, q=0.7)
    rumble = apply_envelope(rumble, lambda t: min(1.0, t / 0.03) * exp(-t / 0.38)
                            * (1.0 + 0.3 * sin(TAU * 9.0 * t + rumble_phases[0])
                               + 0.25 * sin(TAU * 13.7 * t + rumble_phases[1])))
    debris = silence(sample_count)
    for _ in range(26):
        grain_time = rng.uniform(0.08, 0.95)
        grain = lowpass(noise_burst(seconds_to_samples(0.015), rng, decay_seconds=0.002),
                        rng.uniform(1200.0, 3500.0))
        mix_into(debris, grain, grain_time, rng.uniform(0.3, 1.0) * exp(-grain_time / 0.3))
    mixed = mix_layers(sample_count, (punch, 0.8), (sub, 0.08), (crack, 0.75), (body, 1.2), (boom, 1.0),
                       (rumble, 0.65), (debris[:sample_count], 0.10))
    return highpass(lowpass(saturate(mixed, 1.6), 9000.0), 45.0)


# ============================================================================= interface
@sound("ui_click", "ui", "Tactile button press blip", (0.03, 0.12), target_lufs=-22.0,
       fade_seconds=(0.0003, 0.02))
def ui_click(rng):
    sample_count = seconds_to_samples(0.07)
    blip = tone(sample_count, exponential_curve([(0, 1500), (0.02, 900), (0.07, 880)]),
                attack_decay_envelope(0.0008, 0.012), harmonics=((1, 1.0), (2.4, 0.25)))
    tok = tone(sample_count, exponential_curve([(0, 520), (0.02, 380)]), attack_decay_envelope(0.0008, 0.010))
    click = bandpass(noise_burst(sample_count, rng, decay_seconds=0.0012), 3500.0, q=1.0)
    return mix_layers(sample_count, (blip, 1.0), (tok, 0.5), (click, 0.25))


@sound("ui_hover", "ui", "Soft high hover blip", (0.03, 0.1), target_lufs=-26.0, fade_seconds=(0.002, 0.02))
def ui_hover(rng):
    sample_count = seconds_to_samples(0.06)
    blip = tone(sample_count, exponential_curve([(0, 1850), (0.06, 2150)]), swell_envelope(0.0, 0.055),
                harmonics=((1, 1.0), (2, 0.18)))
    air = apply_envelope(bandpass(white_noise(sample_count, rng), 5000.0, q=1.5), swell_envelope(0.0, 0.05))
    return mix_layers(sample_count, (blip, 1.0), (air, 0.06))


@sound("ui_back", "ui", "Descending two-step back or cancel blip", (0.08, 0.2), target_lufs=-22.0,
       fade_seconds=(0.0005, 0.03))
def ui_back(rng):
    sample_count = seconds_to_samples(0.15)
    second_step_time = 0.055
    first_step = tone(sample_count, 880.0, attack_decay_envelope(0.001, 0.02), harmonics=((1, 1.0), (2, 0.2)))
    second_step = apply_envelope(
        tone(sample_count, exponential_curve([(second_step_time, 620), (0.15, 560)]), lambda t: 1.0,
             harmonics=((1, 1.0), (2, 0.25))),
        lambda t: attack_decay_envelope(0.0015, 0.03)(t - second_step_time))
    tok = tone(sample_count, exponential_curve([(0, 420), (0.02, 300)]), attack_decay_envelope(0.0008, 0.012))
    click = bandpass(noise_burst(sample_count, rng, decay_seconds=0.0012), 2800.0, q=1.0)
    return mix_layers(sample_count, (first_step, 0.9), (second_step, 1.0), (tok, 0.45), (click, 0.2))


@sound("score_tick", "ui", "Very short tick for a counting-up score", (0.015, 0.06), target_lufs=-25.0,
       fade_seconds=(0.0002, 0.01))
def score_tick(rng):
    sample_count = seconds_to_samples(0.035)
    tik = tone(sample_count, exponential_curve([(0, 2500), (0.01, 1900), (0.035, 1850)]),
               attack_decay_envelope(0.0004, 0.005), harmonics=((1, 1.0), (2.0, 0.2)))
    tok = tone(sample_count, 1150.0, attack_decay_envelope(0.0004, 0.006))
    click = bandpass(noise_burst(sample_count, rng, decay_seconds=0.0008), 4200.0, q=1.2)
    return mix_layers(sample_count, (tik, 1.0), (tok, 0.5), (click, 0.3))


def _chime(rng, pitch_hz, duration, brightness=1.0):
    """A small struck bell. brightness scales its overtones against the fundamental."""
    sample_count = seconds_to_samples(duration)
    decay_scale = (1046.5 / pitch_hz) ** 0.4   # higher chimes ring shorter
    modes = []
    for multiple, amplitude, decay_seconds in ((1.0, 1.0, 0.30), (2.0, 0.30, 0.18), (3.01, 0.14, 0.11),
                                               (4.17, 0.10, 0.07), (5.43, 0.05, 0.045), (6.8, 0.03, 0.03)):
        if pitch_hz * multiple > 15000.0:
            continue
        mode_amplitude = amplitude if multiple == 1.0 else amplitude * brightness
        modes.append((pitch_hz * multiple, mode_amplitude, decay_seconds * decay_scale))
        # a quieter twin, a hair sharp, beats against the mode and makes the chime shimmer
        modes.append((pitch_hz * multiple * (1.0 + rng.uniform(0.001, 0.003)), mode_amplitude * 0.6,
                      decay_seconds * decay_scale))
    tick = bandpass(noise_burst(sample_count, rng, decay_seconds=0.0015), min(9000.0, pitch_hz * 4.0), q=1.2)
    return mix_layers(sample_count, (ring_modes(sample_count, modes), 1.0), (tick, 0.06))


def _sparkle(pitch_hz, decay_seconds):
    """A tiny high glassy ping."""
    return ring_modes(seconds_to_samples(0.2),
                      [(pitch_hz, 1.0, decay_seconds), (pitch_hz * 2.76, 0.2, 0.015)])


def _star_chime(rng, grace_hz=784.0, main_hz=1046.5, extra_hz=(), sparkle_count=6):
    """A quick grace note leading into the main chime, any extra chimes after it, and a scatter
    of sparkles at octaves of those notes."""
    mixed = silence(seconds_to_samples(0.78))
    mix_into(mixed, _chime(rng, grace_hz, 0.45), 0.0, 0.5)
    mix_into(mixed, _chime(rng, main_hz, 0.70), 0.075, 1.0)
    for k, pitch_hz in enumerate(extra_hz):
        mix_into(mixed, _chime(rng, pitch_hz, 0.55), 0.15 + 0.07 * k, 0.8)
    sparkle_pitches = [main_hz * 2.0, main_hz * 3.0, main_hz * 4.0, grace_hz * 4.0]
    for _ in range(sparkle_count):
        sparkle_time = rng.uniform(0.10, 0.5)
        sparkle_hz = rng.choice(sparkle_pitches) * (1.0 + rng.uniform(-0.004, 0.004))
        while sparkle_hz > 9000.0:
            sparkle_hz /= 2.0
        mix_into(mixed, _sparkle(sparkle_hz, 0.035), sparkle_time, rng.uniform(0.06, 0.16))
    mixed = fade_in_out(mixed[:seconds_to_samples(0.78)], 0.0, 0.2)
    return add_reverb(mixed, wet=0.32, room_size=0.55, damping=0.25, tail_seconds=0.32)


for _name, _args, _description in (
        ("star_1", dict(grace_hz=midi_to_hz(79), main_hz=midi_to_hz(84), sparkle_count=5),
         "First star chime (G5 to C6)"),
        ("star_2", dict(grace_hz=midi_to_hz(84), main_hz=midi_to_hz(88), sparkle_count=7),
         "Second star chime (C6 to E6)"),
        ("star_3", dict(grace_hz=midi_to_hz(88), main_hz=midi_to_hz(91), extra_hz=(midi_to_hz(96),),
                        sparkle_count=10),
         "Third star chime (E6 to G6 to C7), most sparkle")):
    sound(_name, "ui", _description, (0.6, 1.3), target_lufs=-18.0, fade_seconds=(0.0005, 0.25),
          generator_args=_args)(_star_chime)


# ============================================================================= jingles
def _brass_note(pitch_hz, duration, blow_strength=1.0, vibrato_depth=0.0):
    """Three slightly detuned brass players on one note. The harder it is blown, the brighter."""
    mixed = silence(seconds_to_samples(duration))
    level = linear_curve([(0, 0), (0.018, 1.0), (max(0.02, duration - 0.06), 0.85), (duration, 0.0)])
    for detune in (1.0, 1.0032, 0.9976):
        player = _brass_player(pitch_hz * detune, duration, level, blow_strength, vibrato_depth)
        for i in range(len(mixed)):
            mixed[i] += player[i]
    return mixed


def _brass_player(pitch_hz, duration, level, blow_strength, vibrato_depth):
    def pitch(t):
        # a small scoop up into the note, and vibrato that sets in over the first 0.3 s
        return (pitch_hz * (1.0 - 0.025 * exp(-t / 0.02))
                * (1.0 + vibrato_depth * sin(TAU * 5.6 * t) * min(1.0, t / 0.3)))

    def formants(t):
        # one wide resonance that opens up fast as the note starts, then mellows a little
        resonance_hz = (800.0
                        + 3600.0 * blow_strength * (1.0 - exp(-t / 0.035)) * (0.72 + 0.28 * exp(-t / 0.4)))
        return [(resonance_hz, 1.4)]

    return voice(duration, pitch, formants, level, spectral_tilt=1.0, max_frequency_hz=7000.0)


# The fanfare is written in steps of this many seconds.
_FANFARE_STEP = 0.11
# (start, duration, midi note). Two notes are held: one starting at step 3, and the last.
_FANFARE_MELODY = (
    (0 * _FANFARE_STEP, 0.10, 67), (1 * _FANFARE_STEP, 0.10, 72), (2 * _FANFARE_STEP, 0.10, 76),
    (3 * _FANFARE_STEP, 0.30, 79), (6 * _FANFARE_STEP, 0.10, 76), (7 * _FANFARE_STEP, 0.10, 79),
    (8 * _FANFARE_STEP, 1.25, 84))
_FANFARE_HELD_NOTE_TIME = 3 * _FANFARE_STEP
_FANFARE_LAST_NOTE_TIME = 8 * _FANFARE_STEP


@sound("level_win", "jingle", "Short cheerful fanfare", (2.0, 3.0), fade_seconds=(0.002, 0.35))
def level_win(rng):
    mixed = silence(seconds_to_samples(2.2))
    _mix_fanfare_melody(mixed, rng)
    _mix_fanfare_harmony(mixed)
    _mix_fanfare_percussion(mixed, rng)
    _mix_fanfare_sparkles(mixed, rng)
    mixed = fade_in_out(mixed[:seconds_to_samples(2.2)], 0.0, 0.08)
    mixed = add_reverb(saturate(apply_gain(mixed, 0.5), 1.0), wet=0.28, room_size=0.6, damping=0.3,
                       tail_seconds=0.6)
    return mixed


def _mix_fanfare_melody(mixed, rng):
    """Brass melody, every note doubled by a chime an octave higher."""
    for start, duration, midi_note in _FANFARE_MELODY:
        is_last_note = duration > 1.0
        brass = _brass_note(midi_to_hz(midi_note), duration, 1.0, 0.006 if is_last_note else 0.0)
        mix_into(mixed, normalize_peak(brass), start, 1.0)
        mix_into(mixed, _chime(rng, midi_to_hz(midi_note + 12), min(0.6, duration + 0.25)), start, 0.28)


def _mix_fanfare_harmony(mixed):
    """Softer brass chords and a bass under the two held melody notes."""
    for start, duration, chord in ((_FANFARE_HELD_NOTE_TIME, 0.30, (60, 64, 67)),
                                   (_FANFARE_LAST_NOTE_TIME, 1.25, (60, 64, 67, 72, 76))):
        for midi_note in chord:
            brass = _brass_note(midi_to_hz(midi_note), duration, 0.6, 0.004 if duration > 1.0 else 0.0)
            mix_into(mixed, normalize_peak(brass), start, 0.30)
    for start, duration, midi_note in ((_FANFARE_HELD_NOTE_TIME, 0.30, 48),
                                       (_FANFARE_LAST_NOTE_TIME, 1.2, 48),
                                       (_FANFARE_LAST_NOTE_TIME, 1.2, 36)):
        bass = tone(seconds_to_samples(duration), midi_to_hz(midi_note),
                    linear_curve([(0, 0), (0.015, 1), (duration - 0.08, 0.8), (duration, 0)]),
                    harmonics=((1, 1.0), (2, 0.45), (3, 0.2), (4, 0.08)))
        is_low_octave = midi_note < 48
        mix_into(mixed, bass, start, 0.14 if is_low_octave else 0.24)


def _mix_fanfare_percussion(mixed, rng):
    """A timpani hit under each held note and a cymbal on the last."""
    for start, gain in ((_FANFARE_HELD_NOTE_TIME, 0.3), (_FANFARE_LAST_NOTE_TIME, 0.45)):
        timpani = tone(seconds_to_samples(0.5), lambda t: 65.4 * (1.0 + 0.5 * exp(-t / 0.02)),
                       attack_decay_envelope(0.003, 0.16), harmonics=((1, 1.0), (1.5, 0.3), (2.0, 0.2)))
        mix_into(mixed, timpani, start, gain)
    cymbal = apply_envelope(highpass(white_noise(seconds_to_samples(0.9), rng), 6000.0),
                            attack_decay_envelope(0.004, 0.22))
    mix_into(mixed, lowpass(cymbal, 11000.0), _FANFARE_LAST_NOTE_TIME, 0.10)


def _mix_fanfare_sparkles(mixed, rng):
    """High pings scattered over the last note."""
    for _ in range(12):
        sparkle_time = rng.uniform(_FANFARE_LAST_NOTE_TIME + 0.05, _FANFARE_LAST_NOTE_TIME + 0.9)
        sparkle_hz = midi_to_hz(rng.choice((96, 100, 103, 108)))
        mix_into(mixed, _sparkle(sparkle_hz, 0.04), sparkle_time, rng.uniform(0.03, 0.08))


@sound("level_fail", "jingle", "Short comedic descending wah-wah", (1.8, 2.4), fade_seconds=(0.002, 0.2))
def level_fail(rng):
    mixed = silence(seconds_to_samples(1.9))
    # (start, duration, pitch in Hz, is it the last note): four notes stepping down, D4 to B3
    notes = ((0.0, 0.31, 293.66, False), (0.36, 0.31, 277.18, False), (0.72, 0.31, 261.63, False),
             (1.08, 0.82, 246.94, True))
    for start, duration, pitch_hz, is_last_note in notes:
        mix_into(mixed, _wah_note(rng, pitch_hz, duration, is_last_note), start, 1.0)
    mixed = fade_in_out(mixed[:seconds_to_samples(1.9)], 0.0, 0.05)
    return add_reverb(saturate(apply_gain(mixed, 0.6), 1.2), wet=0.2, room_size=0.5, damping=0.4,
                      tail_seconds=0.3)


def _wah_note(rng, pitch_hz, duration, is_last_note):
    """One "wah" of a muted trombone: the mute is a resonance that opens and closes again.
    The last note is longer, sags in pitch and wobbles as it gives up."""
    if is_last_note:
        sag = smooth_exponential_curve([(0, 1.0), (0.28, 1.0), (duration, 0.82)])

        def pitch(t):
            return (pitch_hz * sag(t)
                    * (1.0 + 0.03 * sin(TAU * (5.6 - 1.2 * t / duration) * t) * min(1.0, t / 0.25)))

        mute_hz = exponential_curve([(0, 380), (0.16, 2100), (0.45, 1000), (duration, 330)])
    else:
        def pitch(t):
            return pitch_hz * (1.0 - 0.025 * (t / duration) ** 2) * (1.0 - 0.03 * exp(-t / 0.015))

        mute_hz = exponential_curve([(0, 380), (0.35 * duration, 2000), (duration, 380)])
    level = linear_curve([(0, 0), (0.03, 1.0), (0.6 * duration, 0.8), (duration, 0.0)])
    horn = voice(duration, pitch, lambda t: [(mute_hz(t), 3.2)], level, spectral_tilt=1.0,
                 max_frequency_hz=6000.0)
    octave_below = voice(duration, lambda t: 0.5 * pitch(t), lambda t: [(0.45 * mute_hz(t) + 150.0, 1.5)],
                         level, spectral_tilt=1.1, max_frequency_hz=3000.0)
    air = apply_envelope(time_varying_filter(white_noise(seconds_to_samples(duration), rng), mute_hz,
                                             q=2.0, mode="bandpass"), level)
    return mix_layers(seconds_to_samples(duration), (horn, 1.0), (octave_below, 0.25), (air, 0.035))


# ============================================================================= ambience
def _bird_warble(rng, pitch_hz, chirp_count=5):
    """A run of quick chirps that each swoop up and settle, no two quite alike."""
    call = silence(seconds_to_samples(chirp_count * 0.115 + 0.1))
    for k in range(chirp_count):
        start_multiple, top_multiple, end_multiple = (rng.uniform(0.85, 1.0), rng.uniform(1.15, 1.4),
                                                      rng.uniform(0.95, 1.15))
        one_chirp = chirp(rng.uniform(0.06, 0.085),
                          smooth_exponential_curve([(0, pitch_hz * start_multiple),
                                                    (0.03, pitch_hz * top_multiple),
                                                    (0.075, pitch_hz * end_multiple)]),
                          amplitude=1.0, second_harmonic=0.12)
        mix_into(call, one_chirp, k * 0.115 + rng.uniform(-0.008, 0.008) + 0.01, rng.uniform(0.6, 1.0))
    return call


def _bird_teeoo(pitch_hz):
    """Two notes: a short falling "tee", then a lower, slightly trilled "oo"."""
    call = silence(seconds_to_samples(0.5))
    tee = chirp(0.14, exponential_curve([(0, pitch_hz * 1.02), (0.14, pitch_hz * 0.94)]),
                amplitude=1.0, second_harmonic=0.1)
    oo = chirp(0.22, lambda t: pitch_hz * 0.76 * (1.0 + 0.012 * sin(TAU * 27.0 * t)),
               amplitude=0.9, second_harmonic=0.1)
    mix_into(call, tee, 0.0)
    mix_into(call, oo, 0.19)
    return call


def _bird_trill(pitch_hz, chirp_count=9):
    """A fast run of identical rising chirps that dies away."""
    call = silence(seconds_to_samples(chirp_count * 0.05 + 0.1))
    for k in range(chirp_count):
        one_chirp = chirp(0.032, exponential_curve([(0, pitch_hz * 0.92), (0.032, pitch_hz * 1.07)]),
                          amplitude=1.0, second_harmonic=0.08)
        mix_into(call, one_chirp, k * 0.048, 1.0 - 0.07 * k)
    return call


@sound("ambient_meadow", "ambience", "Gentle outdoor bed: soft wind and occasional bird chirps",
       (12.0, 16.0), loop=True, target_lufs=-26.0)
def ambient_meadow(rng):
    loop_seconds = 14.0
    loop_length = seconds_to_samples(loop_seconds)
    crossfade_length = seconds_to_samples(2.0)
    sample_count = loop_length + crossfade_length
    phases = [rng.uniform(0, TAU) for _ in range(8)]

    def sway(t, cycles_per_loop, phase):
        """Slow sine that fits a whole number of cycles in the loop, so what it moves repeats seamlessly."""
        return sin(TAU * cycles_per_loop * t / loop_seconds + phase)

    wind = time_varying_filter(
        highpass(pink_noise(sample_count, rng), 170.0),
        lambda t: 640.0 + 230.0 * sway(t, 1, phases[0]) + 120.0 * sway(t, 3, phases[1]),
        q=0.8, mode="lowpass")
    wind = highpass(wind, 110.0)
    wind = apply_envelope(normalize_rms(wind),
                          lambda t: 0.75 + 0.2 * sway(t, 2, phases[2]) + 0.1 * sway(t, 5, phases[3]))
    grass = time_varying_filter(white_noise(sample_count, rng),
                                lambda t: 3400.0 * (1.0 + 0.2 * sway(t, 2, phases[4])),
                                q=0.7, mode="bandpass")
    grass = apply_envelope(normalize_rms(grass),
                           lambda t: 0.10 * (0.5 + 0.5 * sway(t, 1, phases[5])) ** 2
                           + 0.05 * (0.5 + 0.5 * sway(t, 4, phases[6])) ** 2)
    bed = crossfade_into_loop([wind[i] + grass[i] for i in range(sample_count)],
                              loop_length, crossfade_length)
    # bird calls: (call, seconds into the loop, gain). The reverb puts them at a distance.
    birds = silence(loop_length)
    mix_into_loop(birds, _bird_warble(rng, 4100.0, 5), 1.8, 0.065)
    mix_into_loop(birds, _bird_teeoo(3250.0), 4.9, 0.058)
    mix_into_loop(birds, _bird_warble(rng, 4700.0, 4), 7.6, 0.034)
    mix_into_loop(birds, _bird_teeoo(3400.0), 8.9, 0.028)
    mix_into_loop(birds, _bird_trill(5600.0, 9), 10.7, 0.038)
    mix_into_loop(birds, _bird_warble(rng, 3900.0, 3), 12.5, 0.044)
    birds = add_loop_reverb(birds, wet=0.7, room_size=0.75, damping=0.45, warm_up_seconds=3.0)
    return [bed[i] + birds[i] for i in range(loop_length)]


# ============================================================================= music (stretch goal)
# Notes are MIDI note numbers. A bar has eight eighth notes, numbered 0 to 7.
_CHORDS = {
    # name: (arpeggio notes for eight eighths, bass root, bass fifth)
    "C": ((48, 55, 64, 55, 60, 55, 64, 55), 48, 43),
    "Am": ((45, 52, 60, 52, 57, 52, 60, 52), 45, 40),
    "F": ((41, 48, 57, 48, 53, 48, 57, 48), 41, 48),
    "G": ((43, 50, 59, 50, 55, 50, 59, 50), 43, 50),
}
_PROGRESSION = ("C", "Am", "F", "G", "C", "Am", "F", "G", "F", "C", "F", "G")
# per bar: (start eighth, length in eighths, midi note)
_MELODY = (
    ((0, 2, 76), (2, 1, 79), (3, 1, 76), (4, 2, 72), (6, 1, 74), (7, 1, 76)),
    ((0, 2, 72), (2, 2, 69), (4, 1, 72), (5, 1, 76), (6, 2, 74)),
    ((0, 2, 77), (2, 1, 81), (3, 1, 77), (4, 2, 72), (6, 1, 74), (7, 1, 77)),
    ((0, 2, 74), (2, 2, 71), (4, 1, 74), (5, 1, 79), (6, 2, 74)),
    ((0, 1, 76), (1, 1, 79), (2, 2, 84), (4, 1, 79), (5, 1, 76), (6, 2, 79)),
    ((0, 2, 81), (2, 1, 76), (3, 1, 72), (4, 2, 69), (6, 1, 72), (7, 1, 76)),
    ((0, 1, 77), (1, 1, 81), (2, 2, 84), (4, 1, 81), (5, 1, 77), (6, 2, 81)),
    ((0, 2, 79), (2, 1, 74), (3, 1, 71), (4, 2, 74), (6, 2, 79)),
    ((0, 3, 81), (3, 1, 77), (4, 2, 72), (6, 2, 77)),
    ((0, 3, 79), (3, 1, 76), (4, 2, 72), (6, 2, 76)),
    ((0, 1, 81), (1, 1, 84), (2, 1, 81), (3, 1, 77), (4, 2, 81), (6, 2, 84)),
    ((0, 2, 83), (2, 2, 79), (4, 1, 74), (5, 1, 77), (6, 1, 79), (7, 1, 74)),
)
_BEAT_SECONDS = 60.0 / 110.0   # 110 beats per minute
_EIGHTH_SECONDS = _BEAT_SECONDS / 2.0
_BAR_SECONDS = 4.0 * _BEAT_SECONDS
_SWING_SECONDS = 0.06 * _BEAT_SECONDS   # how late the off-beat eighths are played, for a lilt
_LEAD_IN_SECONDS = 0.03   # the loop starts just before the downbeat so the seam is not on a note attack


def _eighth_time(bar_index, eighth):
    """Seconds into the loop at which this eighth note of this bar is played."""
    is_off_beat = eighth % 2 == 1
    return (_LEAD_IN_SECONDS + bar_index * _BAR_SECONDS + eighth * _EIGHTH_SECONDS
            + (_SWING_SECONDS if is_off_beat else 0.0))


@sound("music_loop", "music", "Cheerful plucked-string loop, C major, 110 bpm, 12 bars",
       (20.0, 30.0), loop=True, target_lufs=-21.0)
def music_loop(rng):
    loop = silence(seconds_to_samples(len(_PROGRESSION) * _BAR_SECONDS))
    for bar_index, chord_name in enumerate(_PROGRESSION):
        arpeggio_notes, bass_root, bass_fifth = _CHORDS[chord_name]
        _mix_lead_pluck(loop, rng, bar_index)
        _mix_soft_arpeggio(loop, rng, bar_index, arpeggio_notes)
        _mix_bass(loop, bar_index, bass_root, bass_fifth)
        _mix_percussion(loop, rng, bar_index)
    return add_loop_reverb(loop, wet=0.2, room_size=0.5, damping=0.4, warm_up_seconds=3.0)


def _mix_lead_pluck(loop, rng, bar_index):
    """The melody of one bar on a plucked string; bars 4 to 7 add a quiet chime an octave up."""
    has_chime = 4 <= bar_index < 8
    for start_eighth, length_eighths, midi_note in _MELODY[bar_index]:
        if start_eighth % 4 == 0:
            accent = 1.0
        elif start_eighth % 2 == 0:
            accent = 0.86
        else:
            accent = 0.76
        velocity = accent + rng.uniform(-0.05, 0.05)
        duration = min(length_eighths * _EIGHTH_SECONDS + 0.7, 1.7)
        note = plucked_string(midi_to_hz(midi_note), duration, rng, ring_seconds=2.0, damping=0.45,
                              pick_softness=0.34 + 0.25 * (1.0 - velocity), pick_position=0.21)
        mix_into_loop(loop, fade_in_out(note, 0.0004, 0.12),
                      _eighth_time(bar_index, start_eighth) + rng.uniform(-0.003, 0.003), 0.62 * velocity)
        if has_chime:
            chime = _chime(rng, midi_to_hz(midi_note + 12), 0.5, 0.6)
            mix_into_loop(loop, fade_in_out(chime, 0.0, 0.1), _eighth_time(bar_index, start_eighth),
                          0.05 * velocity)


def _mix_soft_arpeggio(loop, rng, bar_index, arpeggio_notes):
    for eighth, midi_note in enumerate(arpeggio_notes):
        velocity = (0.9 if eighth % 4 == 0 else 0.7) + rng.uniform(-0.06, 0.06)
        note = plucked_string(midi_to_hz(midi_note), 1.0, rng, ring_seconds=1.3, damping=0.5,
                              pick_softness=0.6, pick_position=0.3)
        mix_into_loop(loop, fade_in_out(note, 0.0004, 0.15),
                      _eighth_time(bar_index, eighth) + rng.uniform(-0.004, 0.004), 0.20 * velocity)


def _mix_bass(loop, bar_index, bass_root, bass_fifth):
    for eighth, midi_note, gain, duration in ((0, bass_root, 1.0, 0.55), (4, bass_fifth, 0.85, 0.5),
                                              (7, bass_root, 0.6, 0.3)):
        note = tone(seconds_to_samples(duration), midi_to_hz(midi_note), attack_decay_envelope(0.008, 0.26),
                    harmonics=((1, 1.0), (2, 0.5), (3, 0.2)))
        mix_into_loop(loop, fade_in_out(note, 0.0, 0.06), _eighth_time(bar_index, eighth), 0.19 * gain)


def _mix_percussion(loop, rng, bar_index):
    """Soft kick on beats 1 and 3, rim click on 2 and 4, shaker on every eighth."""
    for eighth in (0, 4):
        kick = tone(seconds_to_samples(0.25), lambda t: 50.0 + 90.0 * exp(-t / 0.02),
                    attack_decay_envelope(0.002, 0.07))
        mix_into_loop(loop, fade_in_out(kick, 0.0, 0.05), _eighth_time(bar_index, eighth), 0.12)
    for eighth in (2, 6):
        rim = _wood_hit(rng, 950.0, 0.09, 1.0)
        mix_into_loop(loop, fade_in_out(rim, 0.0, 0.02), _eighth_time(bar_index, eighth), 0.07)
    for eighth in range(8):
        hiss = lowpass(highpass(white_noise(seconds_to_samples(0.09), rng), 6500.0), 12000.0)
        shaker = apply_envelope(hiss, attack_decay_envelope(0.004, 0.018))
        is_off_beat = eighth % 2
        mix_into_loop(loop, shaker, _eighth_time(bar_index, eighth),
                      (0.05 if is_off_beat else 0.028) * rng.uniform(0.8, 1.2))
