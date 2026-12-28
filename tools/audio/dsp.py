"""Procedural audio DSP primitives for the slingshot game sound set.

Standard library only (no numpy). A signal is a plain Python list of float samples, mono, at
SAMPLE_RATE samples per second. Unless a name says otherwise, times are in seconds and frequencies
in Hz, and t is the time in seconds since the start of the signal. A parameter documented as
"a function of time" is called with t and returns the value at that moment.
Everything that needs randomness takes an explicit random.Random so builds are deterministic.
"""
import math
import random
import zlib

SAMPLE_RATE = 44100
TAU = 2.0 * math.pi   # one full turn in radians
SEED = 20261227
BUTTERWORTH_Q = 0.7071   # filter Q with the flattest passband: no resonant bump at the cutoff

sin = math.sin
cos = math.cos
exp = math.exp
sqrt = math.sqrt


# ----------------------------------------------------------------------------- basics
def seconds_to_samples(seconds):
    return max(0, int(round(seconds * SAMPLE_RATE)))


def silence(sample_count):
    return [0.0] * sample_count


def seeded_rng_for(sound_name, salt=0):
    """Random generator that depends only on the sound's name (and SEED), so every build of a
    sound draws the same numbers. A different salt gives another independent stream."""
    return random.Random((zlib.crc32(sound_name.encode("utf-8")) ^ SEED) + 1000003 * salt)


def db_to_gain(decibels):
    return 10.0 ** (decibels / 20.0)


def gain_to_db(amplitude):
    """Amplitude ratio in decibels; silence reports -200 dB instead of minus infinity."""
    return -200.0 if amplitude <= 1e-10 else 20.0 * math.log10(amplitude)


def midi_to_hz(midi_note):
    """Frequency of a MIDI note number: 69 is the A of 440 Hz, and 12 notes make an octave."""
    return 440.0 * 2.0 ** ((midi_note - 69) / 12.0)


def linear_curve(points):
    """Piecewise-linear function of time through [(time, value), ...], flat before and after."""
    points = list(points)

    def value_at(t):
        if t <= points[0][0]:
            return points[0][1]
        for k in range(1, len(points)):
            end_time, end_value = points[k]
            if t <= end_time:
                start_time, start_value = points[k - 1]
                return start_value + (end_value - start_value) * (t - start_time) / (end_time - start_time)
        return points[-1][1]

    return value_at


def exponential_curve(points):
    """Piecewise-exponential (geometric) function of time, for frequencies: the pitch, not the
    number of Hz, moves evenly between the points."""
    log_curve = linear_curve([(time, math.log(value)) for time, value in points])
    return lambda t: exp(log_curve(t))


def smooth_exponential_curve(points):
    """Like exponential_curve, but easing in and out of every point (raised cosine), for pitch glides."""
    log_points = [(time, math.log(value)) for time, value in points]

    def value_at(t):
        if t <= log_points[0][0]:
            return exp(log_points[0][1])
        for k in range(1, len(log_points)):
            end_time, end_log = log_points[k]
            if t <= end_time:
                start_time, start_log = log_points[k - 1]
                progress = (t - start_time) / (end_time - start_time)
                eased_progress = 0.5 - 0.5 * cos(math.pi * progress)
                return exp(start_log + (end_log - start_log) * eased_progress)
        return exp(log_points[-1][1])

    return value_at


def attack_decay_envelope(attack_seconds, decay_seconds):
    """Loudness curve of a struck or plucked sound, as a function of time: a straight rise to 1
    during the attack, then an exponential decay with time constant decay_seconds."""
    def level_at(t):
        if t < 0:
            return 0.0
        attack_level = t / attack_seconds if t < attack_seconds else 1.0
        return attack_level * exp(-max(0.0, t - attack_seconds) / decay_seconds)
    return level_at


def sample_function(sample_count, function_of_time):
    return [function_of_time(i / SAMPLE_RATE) for i in range(sample_count)]


def apply_envelope(samples, envelope):
    """Scale every sample by envelope(t), a function of time."""
    return [samples[i] * envelope(i / SAMPLE_RATE) for i in range(len(samples))]


def apply_gain(samples, gain):
    return [sample * gain for sample in samples]


def mix_into(destination, source, at_seconds=0.0, gain=1.0):
    """Add source into destination starting at_seconds in; grows destination if needed.
    Returns destination."""
    offset = seconds_to_samples(at_seconds)
    needed_length = offset + len(source)
    if needed_length > len(destination):
        destination.extend([0.0] * (needed_length - len(destination)))
    for i, sample in enumerate(source):
        destination[offset + i] += sample * gain
    return destination


def mix_into_loop(loop, source, at_seconds=0.0, gain=1.0):
    """Add source into the loop buffer, wrapping around its end (periodic by construction)."""
    loop_length = len(loop)
    offset = seconds_to_samples(at_seconds) % loop_length
    for i, sample in enumerate(source):
        loop[(offset + i) % loop_length] += sample * gain
    return loop


def fade_in_out(samples, fade_in_seconds=0.001, fade_out_seconds=0.01):
    """Copy of samples with a smooth (raised cosine) fade at each end, each at most half its length."""
    sample_count = len(samples)
    fade_in_length = min(seconds_to_samples(fade_in_seconds), sample_count // 2)
    fade_out_length = min(seconds_to_samples(fade_out_seconds), sample_count // 2)
    faded = list(samples)
    for i in range(fade_in_length):
        faded[i] *= 0.5 - 0.5 * cos(math.pi * i / fade_in_length)
    for i in range(fade_out_length):
        faded[sample_count - 1 - i] *= 0.5 - 0.5 * cos(math.pi * i / fade_out_length)
    return faded


def peak_level(samples):
    """Largest absolute sample value."""
    return max(max(samples), -min(samples)) if samples else 0.0


def rms_level(samples):
    """Root mean square: the average level of the signal."""
    return sqrt(sum(sample * sample for sample in samples) / len(samples)) if samples else 0.0


def normalize_peak(samples, level=1.0):
    peak = peak_level(samples)
    return apply_gain(samples, level / peak) if peak > 0 else list(samples)


def saturate(samples, drive):
    """Soft saturation (tanh), unity small-signal gain: more drive rounds the peaks off harder."""
    tanh = math.tanh
    return [tanh(sample * drive) / drive for sample in samples]


# ----------------------------------------------------------------------------- noise
def white_noise(sample_count, rng):
    next_random = rng.random
    return [2.0 * next_random() - 1.0 for _ in range(sample_count)]


def pink_noise(sample_count, rng):
    """Noise with equal energy per octave (softer and deeper than white noise).

    Paul Kellet's economy filter: white noise through three one-pole lowpasses, summed. b0, b1
    and b2 are their states, named as in his published coefficients.
    """
    next_random = rng.random
    b0 = b1 = b2 = 0.0
    noise = [0.0] * sample_count
    for i in range(sample_count):
        white = 2.0 * next_random() - 1.0
        b0 = 0.99765 * b0 + white * 0.0990460
        b1 = 0.96300 * b1 + white * 0.2965164
        b2 = 0.57000 * b2 + white * 1.0526913
        noise[i] = (b0 + b1 + b2 + white * 0.1848) * 0.22
    return noise


def brown_noise(sample_count, rng):
    """Rumbling noise: a running sum of white noise that slowly leaks back to zero."""
    next_random = rng.random
    running_sum = 0.0
    noise = [0.0] * sample_count
    for i in range(sample_count):
        running_sum = 0.995 * running_sum + 0.06 * (2.0 * next_random() - 1.0)
        noise[i] = running_sum
    return noise


def noise_burst(sample_count, rng, decay_seconds):
    """White noise with exponential decay (time constant decay_seconds)."""
    next_random = rng.random
    decay_per_sample = exp(-1.0 / (decay_seconds * SAMPLE_RATE))
    level = 1.0
    burst = [0.0] * sample_count
    for i in range(sample_count):
        burst[i] = (2.0 * next_random() - 1.0) * level
        level *= decay_per_sample
        # Inaudible from here on (-100 dB). The rest stays silent and draws no more random
        # numbers, so this cut-off is part of every sound's random sequence.
        if level < 1e-5:
            break
    return burst


# ----------------------------------------------------------------------------- filters
def biquad(samples, coefficients):
    """Second-order filter, the building block of the fixed filters below.

    coefficients is (b0, b1, b2, a1, a2) as in the textbook difference equation
    y[n] = b0*x[n] + b1*x[n-1] + b2*x[n-2] - a1*y[n-1] - a2*y[n-2], where x is the input and y
    the output; x1, x2, y1 and y2 are the two previous inputs and outputs.
    """
    b0, b1, b2, a1, a2 = coefficients
    x1 = x2 = y1 = y2 = 0.0
    filtered = [0.0] * len(samples)
    for i, x0 in enumerate(samples):
        y0 = b0 * x0 + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2
        x2 = x1
        x1 = x0
        y2 = y1
        y1 = y0
        filtered[i] = y0
    return filtered


def _cookbook_cos_and_alpha(cutoff_hz, q):
    """The two terms every formula of Robert Bristow-Johnson's "Audio EQ Cookbook" starts from:
    cos(w0) and alpha. The *_coefficients functions below are that cookbook's formulas, divided
    through by a0 so biquad() does not need it."""
    radians_per_sample = TAU * min(cutoff_hz, SAMPLE_RATE * 0.49) / SAMPLE_RATE
    return cos(radians_per_sample), sin(radians_per_sample) / (2.0 * q)


def lowpass_coefficients(cutoff_hz, q=BUTTERWORTH_Q):
    cos_w0, alpha = _cookbook_cos_and_alpha(cutoff_hz, q)
    a0 = 1.0 + alpha
    return ((1 - cos_w0) / 2 / a0, (1 - cos_w0) / a0, (1 - cos_w0) / 2 / a0, -2 * cos_w0 / a0,
            (1 - alpha) / a0)


def highpass_coefficients(cutoff_hz, q=BUTTERWORTH_Q):
    cos_w0, alpha = _cookbook_cos_and_alpha(cutoff_hz, q)
    a0 = 1.0 + alpha
    return ((1 + cos_w0) / 2 / a0, -(1 + cos_w0) / a0, (1 + cos_w0) / 2 / a0, -2 * cos_w0 / a0,
            (1 - alpha) / a0)


def bandpass_coefficients(center_hz, q=1.0):
    """Band-pass, 0 dB peak gain."""
    cos_w0, alpha = _cookbook_cos_and_alpha(center_hz, q)
    a0 = 1.0 + alpha
    return (alpha / a0, 0.0, -alpha / a0, -2 * cos_w0 / a0, (1 - alpha) / a0)


def peaking_coefficients(center_hz, q, gain_db):
    """Boost (or cut, for a negative gain_db) around center_hz, leaving the rest untouched."""
    root_gain = 10.0 ** (gain_db / 40.0)
    cos_w0, alpha = _cookbook_cos_and_alpha(center_hz, q)
    a0 = 1.0 + alpha / root_gain
    return ((1 + alpha * root_gain) / a0, -2 * cos_w0 / a0, (1 - alpha * root_gain) / a0,
            -2 * cos_w0 / a0, (1 - alpha / root_gain) / a0)


def lowpass(samples, cutoff_hz, q=BUTTERWORTH_Q):
    return biquad(samples, lowpass_coefficients(cutoff_hz, q))


def highpass(samples, cutoff_hz, q=BUTTERWORTH_Q):
    return biquad(samples, highpass_coefficients(cutoff_hz, q))


def bandpass(samples, center_hz, q=1.0):
    return biquad(samples, bandpass_coefficients(center_hz, q))


def peaking_eq(samples, center_hz, q, gain_db):
    return biquad(samples, peaking_coefficients(center_hz, q, gain_db))


def block_dc(samples, cutoff_hz=22.0):
    """Remove any constant offset (DC) with a highpass below the audible range."""
    return biquad(samples, highpass_coefficients(cutoff_hz, BUTTERWORTH_Q))


def time_varying_filter(samples, cutoff_hz, q=BUTTERWORTH_Q, mode="lowpass", block_samples=32):
    """Filter whose cutoff may move while it runs: cutoff_hz is a number or a function of time,
    read once every block_samples samples. mode is "lowpass", "bandpass" or "highpass".

    A zero-delay-feedback state variable filter, which behaves well while its cutoff sweeps
    (a biquad can click or blow up). The short names (g, k, a1..a3, v0..v3, ic1, ic2) are those
    of Andrew Simper's technical paper for Cytomic on the linear trapezoidal state variable
    filter ("SvfLinearTrapOptimised2"), which the loop follows line for line.
    """
    if mode not in ("lowpass", "bandpass", "highpass"):
        raise KeyError(mode)
    sample_count = len(samples)
    filtered = [0.0] * sample_count
    ic1 = ic2 = 0.0
    k = 1.0 / q
    cutoff_at = cutoff_hz if callable(cutoff_hz) else (lambda t: cutoff_hz)
    highest_cutoff_hz = SAMPLE_RATE * 0.45
    for block_start in range(0, sample_count, block_samples):
        block_cutoff_hz = cutoff_at(block_start / SAMPLE_RATE)
        g = math.tan(math.pi * min(max(block_cutoff_hz, 10.0), highest_cutoff_hz) / SAMPLE_RATE)
        a1 = 1.0 / (1.0 + g * (g + k))
        a2 = g * a1
        a3 = g * a2
        block_end = min(sample_count, block_start + block_samples)
        # One copy of the inner loop per mode keeps the mode test out of the per-sample work.
        if mode == "lowpass":
            for i in range(block_start, block_end):
                v3 = samples[i] - ic2
                v1 = a1 * ic1 + a2 * v3
                v2 = ic2 + a2 * ic1 + a3 * v3
                ic1 = 2.0 * v1 - ic1
                ic2 = 2.0 * v2 - ic2
                filtered[i] = v2
        elif mode == "bandpass":
            for i in range(block_start, block_end):
                v3 = samples[i] - ic2
                v1 = a1 * ic1 + a2 * v3
                v2 = ic2 + a2 * ic1 + a3 * v3
                ic1 = 2.0 * v1 - ic1
                ic2 = 2.0 * v2 - ic2
                filtered[i] = v1 * k
        else:
            for i in range(block_start, block_end):
                v0 = samples[i]
                v3 = v0 - ic2
                v1 = a1 * ic1 + a2 * v3
                v2 = ic2 + a2 * ic1 + a3 * v3
                ic1 = 2.0 * v1 - ic1
                ic2 = 2.0 * v2 - ic2
                filtered[i] = v0 - k * v1 - v2
    return filtered


# ----------------------------------------------------------------------------- oscillators
def sine(sample_count, frequency_hz, phase=0.0):
    """Sine with phase accumulation; frequency_hz is a number or a function of time."""
    wave = [0.0] * sample_count
    if callable(frequency_hz):
        current_phase = phase
        phase_step_per_hz = TAU / SAMPLE_RATE
        for i in range(sample_count):
            wave[i] = sin(current_phase)
            current_phase += phase_step_per_hz * frequency_hz(i / SAMPLE_RATE)
    else:
        phase_step = TAU * frequency_hz / SAMPLE_RATE
        for i in range(sample_count):
            wave[i] = sin(phase + phase_step * i)
    return wave


def tone(sample_count, frequency_hz, envelope, phase=0.0, harmonics=((1.0, 1.0),)):
    """Sum of harmonically related sines sharing one pitch curve, times an envelope.

    frequency_hz is a number or a function of time, envelope a function of time, and harmonics
    is ((multiple of the frequency, amplitude), ...).
    """
    wave = [0.0] * sample_count
    frequency_at = frequency_hz if callable(frequency_hz) else (lambda t: frequency_hz)
    current_phase = phase
    phase_step_per_hz = TAU / SAMPLE_RATE
    for i in range(sample_count):
        t = i / SAMPLE_RATE
        harmonic_sum = 0.0
        for multiple, amplitude in harmonics:
            harmonic_sum += amplitude * sin(current_phase * multiple)
        wave[i] = harmonic_sum * envelope(t)
        current_phase += phase_step_per_hz * frequency_at(t)
    return wave


def ring_modes(sample_count, modes, pitch_bend=0.0, pitch_bend_decay_seconds=0.008, start_at_peak=False):
    """Modal synthesis: the ring of a struck object as a sum of exponentially decaying sines.
    modes is [(frequency_hz, amplitude, decay_seconds), ...].

    pitch_bend adds a small downward pitch glide at the onset (struck objects ring slightly sharp
    for the first few milliseconds): every mode starts (1 + pitch_bend) times too high.
    start_at_peak starts partials at their peak (harder click).
    """
    ringing = [0.0] * sample_count
    for frequency_hz, amplitude, decay_seconds in modes:
        if frequency_hz >= SAMPLE_RATE * 0.47:
            continue   # too close to half the sample rate to be rendered cleanly
        # after 8 time constants (-69 dB) the mode is inaudible
        mode_length = min(sample_count, int(decay_seconds * SAMPLE_RATE * 8.0) + 1)
        decay_per_sample = exp(-1.0 / (decay_seconds * SAMPLE_RATE))
        phase_step = TAU * frequency_hz / SAMPLE_RATE
        if pitch_bend == 0.0 and not start_at_peak:
            _add_decaying_sine(ringing, mode_length, phase_step, amplitude, decay_per_sample)
        else:
            _add_bent_decaying_sine(ringing, mode_length, phase_step, amplitude, decay_per_sample,
                                    pitch_bend, pitch_bend_decay_seconds, start_at_peak)
    return ringing


def _add_decaying_sine(ringing, mode_length, phase_step, amplitude, decay_per_sample):
    """Add amplitude * decay_per_sample**i * sin(phase_step * i) to ringing.

    Each sample is computed from the two before it (a two-pole resonator), which costs two
    multiplications where calling sin and exp would cost far more.
    """
    one_back_weight = 2.0 * decay_per_sample * cos(phase_step)
    two_back_weight = decay_per_sample * decay_per_sample
    two_back = 0.0
    one_back = 0.0
    for i in range(mode_length):
        if i == 0:
            value = 0.0
        elif i == 1:
            value = amplitude * decay_per_sample * sin(phase_step)
        else:
            value = one_back_weight * one_back - two_back_weight * two_back
        two_back = one_back
        one_back = value
        ringing[i] += value


def _add_bent_decaying_sine(ringing, mode_length, phase_step, amplitude, decay_per_sample,
                            pitch_bend, pitch_bend_decay_seconds, start_at_peak):
    """Add a decaying sine whose pitch starts (1 + pitch_bend) times too high and settles."""
    phase = math.pi / 2 if start_at_peak else 0.0
    level = amplitude
    bend_decay_per_sample = exp(-1.0 / (pitch_bend_decay_seconds * SAMPLE_RATE))
    bend = pitch_bend
    for i in range(mode_length):
        ringing[i] += level * sin(phase)
        phase += phase_step * (1.0 + bend)
        bend *= bend_decay_per_sample
        level *= decay_per_sample


def chirp(duration_seconds, frequency_hz, amplitude=1.0, second_harmonic=0.0):
    """Sine chirp that swells and fades (sin^2 window); frequency_hz is a function of time.
    second_harmonic is the amplitude of an added overtone at twice the frequency."""
    sample_count = seconds_to_samples(duration_seconds)
    wave = [0.0] * sample_count
    phase = 0.0
    phase_step_per_hz = TAU / SAMPLE_RATE
    for i in range(sample_count):
        t = i / SAMPLE_RATE
        window = sin(math.pi * i / sample_count)
        value = sin(phase)
        if second_harmonic:
            value += second_harmonic * sin(2.0 * phase)
        wave[i] = amplitude * window * window * value
        phase += phase_step_per_hz * frequency_hz(t)
    return wave


# ----------------------------------------------------------------------------- voice / brass
def voice(duration_seconds, pitch_hz, formants, amplitude, spectral_tilt=1.0, max_frequency_hz=9000.0,
          block_samples=32):
    """Additive source-filter voice: the harmonics of the pitch, each as loud as the resonances
    of the mouth (the formants) let it be. Band limited by construction (no aliasing).

    pitch_hz, formants and amplitude are functions of time; formants(t) returns the resonances
    as [(frequency_hz, q), ...]. Harmonic number h starts out at 1 / h**spectral_tilt, and the
    harmonics fade out towards max_frequency_hz. Pitch and harmonic weights are worked out once
    per block of block_samples samples and interpolated linearly inside it.
    """
    sample_count = seconds_to_samples(duration_seconds)
    wave = [0.0] * sample_count
    # The lowest pitch (looked for at 201 moments) fits the most harmonics under the limit.
    lowest_pitch_hz = min(pitch_hz(duration_seconds * k / 200.0) for k in range(201))
    harmonic_count = max(1, int(max_frequency_hz / lowest_pitch_hz))
    tilt_weights = [1.0 / ((k + 1) ** spectral_tilt) for k in range(harmonic_count)]
    fade_out_width_hz = 0.15 * max_frequency_hz

    def harmonic_weights_at(t):
        pitch = pitch_hz(t)
        resonances = formants(t)
        weights = [0.0] * harmonic_count
        for k in range(harmonic_count):
            harmonic_hz = (k + 1) * pitch
            if harmonic_hz >= max_frequency_hz:
                break
            weight = tilt_weights[k] * min(1.0, (max_frequency_hz - harmonic_hz) / fade_out_width_hz)
            for formant_hz, formant_q in resonances:
                ratio = harmonic_hz / formant_hz
                weight /= sqrt((1.0 - ratio * ratio) ** 2 + (ratio / formant_q) ** 2)
            weights[k] = weight
        return weights

    phase = 0.0
    block_start = 0
    start_pitch = pitch_hz(0.0)
    start_weights = harmonic_weights_at(0.0)
    phase_step_per_hz = TAU / SAMPLE_RATE
    while block_start < sample_count:
        block_length = min(block_samples, sample_count - block_start)
        block_end_time = (block_start + block_length) / SAMPLE_RATE
        end_pitch = pitch_hz(block_end_time)
        end_weights = harmonic_weights_at(block_end_time)
        pitch_step = (end_pitch - start_pitch) / block_length
        weight_steps = [(end_weights[k] - start_weights[k]) / block_length for k in range(harmonic_count)]
        sounding = [k for k in range(harmonic_count) if start_weights[k] != 0.0 or end_weights[k] != 0.0]
        sounding_count = (sounding[-1] + 1) if sounding else 0
        for j in range(block_length):
            phase += phase_step_per_hz * (start_pitch + pitch_step * j)
            # sin(h * phase) for h = 1, 2, 3... without calling sin per harmonic: each follows
            # from the two before it, sin((h+1)p) = 2 cos(p) sin(h p) - sin((h-1)p).
            sin_fundamental = sin(phase)
            two_cos_phase = 2.0 * cos(phase)
            sin_two_back = 0.0
            sin_one_back = sin_fundamental
            value = (start_weights[0] + weight_steps[0] * j) * sin_fundamental if sounding_count else 0.0
            for k in range(1, sounding_count):
                sin_harmonic = two_cos_phase * sin_one_back - sin_two_back
                sin_two_back = sin_one_back
                sin_one_back = sin_harmonic
                value += (start_weights[k] + weight_steps[k] * j) * sin_harmonic
            wave[block_start + j] = value * amplitude((block_start + j) / SAMPLE_RATE)
        phase = math.fmod(phase, TAU)   # keeps the phase small, so it stays precise in a long note
        start_pitch = end_pitch
        start_weights = end_weights
        block_start += block_length
    return wave


# The first three formants of each vowel (Hz): the resonances of an adult's mouth saying it.
VOWEL_FORMANTS_HZ = {
    "a": (730, 1090, 2440),
    "i": (270, 2290, 3010),
    "u": (300, 870, 2240),
    "o": (570, 840, 2410),
    "e": (530, 1840, 2480),
    "ae": (660, 1720, 2410),
    "uh": (520, 1190, 2390),
}


def vowel_formant_path(points, formant_scale=1.4, formant_qs=(5.0, 8.0, 9.0)):
    """Formant trajectory through vowels: [(time, 'a'), (time, 'u'), ...] -> formants(t), in the
    form voice() takes.

    formant_scale raises every formant: a shorter mouth and throat, so a smaller creature.
    formant_qs are the Qs of the three vowel formants; a fixed fourth formant is added above them.
    """
    tracks = [exponential_curve([(time, VOWEL_FORMANTS_HZ[vowel][formant] * formant_scale)
                                 for time, vowel in points])
              for formant in range(3)]
    fourth_formant_hz = 3500.0 * formant_scale

    def formants_at(t):
        return [(tracks[0](t), formant_qs[0]), (tracks[1](t), formant_qs[1]), (tracks[2](t), formant_qs[2]),
                (fourth_formant_hz, 8.0)]

    return formants_at


def breath_noise(duration_seconds, formants, amplitude, rng, hiss=0.15):
    """Aspiration noise shaped by the first two formants (adds air to the voice).
    formants and amplitude are functions of time, as for voice()."""
    sample_count = seconds_to_samples(duration_seconds)
    noise = white_noise(sample_count, rng)
    first_formant_band = time_varying_filter(noise, lambda t: formants(t)[0][0], q=4.0, mode="bandpass")
    second_formant_band = time_varying_filter(noise, lambda t: formants(t)[1][0], q=5.0, mode="bandpass")
    hiss_band = highpass(noise, 4500.0)
    return [(first_formant_band[i] + 0.7 * second_formant_band[i] + hiss * hiss_band[i])
            * amplitude(i / SAMPLE_RATE) for i in range(sample_count)]


# ----------------------------------------------------------------------------- plucked string
def plucked_string(frequency_hz, duration_seconds, rng, ring_seconds=1.6, damping=0.5, pick_softness=0.35,
                   pick_position=0.23):
    """Karplus-Strong string with allpass fractional-delay tuning (Jaffe/Smith).

    A burst of noise goes round and round a delay line one period of the note long. On every
    trip a gentle lowpass (a weighted average of two neighbouring samples) wears the overtones
    down, the way a real string loses its brightness as it rings.

    ring_seconds:  time the note takes to decay by 60 dB
    damping:       weight of the older sample in that average (0.5 = classic, lower = brighter
                   and longer ring)
    pick_softness: one-pole smoothing of the noise excitation (0 = hard pick, towards 1 = thumb)
    pick_position: where along the string it is plucked, as a fraction of its length
    """
    sample_count = seconds_to_samples(duration_seconds)
    period_samples = SAMPLE_RATE / frequency_hz
    # A delay line holds a whole number of samples, and the averaging adds "damping" samples of
    # delay. The allpass filter delays by the fraction still missing, which puts the note in tune.
    delay_length = int(period_samples - damping - 0.1)
    fractional_delay = period_samples - damping - delay_length
    allpass_coefficient = (1.0 - fractional_delay) / (1.0 + fractional_delay)
    gain_per_period = 10.0 ** (-3.0 / (frequency_hz * ring_seconds))
    delay_line = _plucked_string_excitation(rng, delay_length, pick_softness, pick_position)
    wave = [0.0] * sample_count
    position = 0
    previous_sample = 0.0
    allpass_previous_input = allpass_previous_output = 0.0
    newer_sample_weight = 1.0 - damping
    for i in range(sample_count):
        sample = delay_line[position]
        averaged = gain_per_period * (newer_sample_weight * sample + damping * previous_sample)
        previous_sample = sample
        allpass_output = (allpass_coefficient * averaged + allpass_previous_input
                          - allpass_coefficient * allpass_previous_output)
        allpass_previous_input = averaged
        allpass_previous_output = allpass_output
        delay_line[position] = allpass_output
        position += 1
        if position == delay_length:
            position = 0
        wave[i] = sample
    return wave


def _plucked_string_excitation(rng, delay_length, pick_softness, pick_position):
    """What the delay line of a plucked string holds at the moment of the pluck: one period of
    noise, smoothed twice, without DC, shaped for the pick position and scaled to a peak of 1."""
    next_random = rng.random
    noise = [2.0 * next_random() - 1.0 for _ in range(delay_length)]
    smoothed = 0.0
    for _ in range(2):
        for i in range(delay_length):
            smoothed = pick_softness * smoothed + (1.0 - pick_softness) * noise[i]
            noise[i] = smoothed
    mean = sum(noise) / delay_length
    noise = [sample - mean for sample in noise]
    # A string plucked at some point lacks the overtones that would stand still at that point.
    # Subtracting a copy of the noise, delayed by that fraction of the period, removes the same ones.
    pick_delay = max(1, int(pick_position * delay_length))
    excitation = [noise[i] - noise[(i - pick_delay) % delay_length] for i in range(delay_length)]
    peak = peak_level(excitation) or 1.0
    return [sample / peak for sample in excitation]


# ----------------------------------------------------------------------------- reverb
# Delay lengths in samples of the echo (comb) and smearing (allpass) filters, as tuned in Freeverb.
_COMB_DELAYS = (1116, 1188, 1277, 1356, 1422, 1491, 1557, 1617)
_ALLPASS_DELAYS = (556, 441, 341, 225)


def _reverb_wet_signal(samples, room_size, damping, comb_delays):
    """The reverberation alone, without the dry signal: echoes from parallel comb filters, then
    smeared into a smooth tail by a chain of allpass filters."""
    wet = _sum_of_damped_echoes(samples, 0.70 + 0.28 * room_size, damping, comb_delays)
    _smear_echoes(wet)
    return wet


def _sum_of_damped_echoes(samples, feedback, damping, comb_delays):
    """One feedback comb filter per delay, summed: each repeats the input every "delay" samples,
    feedback times as loud and a little duller (damping) each time round."""
    sample_count = len(samples)
    echoes = [0.0] * sample_count
    fresh_weight = 1.0 - damping
    for delay in comb_delays:
        delay_line = [0.0] * delay
        position = 0
        damped = 0.0
        for i in range(sample_count):
            delayed = delay_line[position]
            damped = delayed * fresh_weight + damped * damping
            delay_line[position] = samples[i] + damped * feedback
            position += 1
            if position == delay:
                position = 0
            echoes[i] += delayed
    return echoes


def _smear_echoes(echoes):
    """Run echoes, in place, through the allpass filters one after another: they blur the
    separate echoes into each other without changing the tone."""
    for delay in _ALLPASS_DELAYS:
        delay_line = [0.0] * delay
        position = 0
        for i in range(len(echoes)):
            delayed = delay_line[position]
            incoming = echoes[i]
            echoes[i] = delayed - incoming
            delay_line[position] = incoming + delayed * 0.5
            position += 1
            if position == delay:
                position = 0


def _wet_gain(wet, dry, wet_signal):
    """Gain for wet_signal that makes its energy "wet" squared times the energy of dry."""
    dry_energy = sum(sample * sample for sample in dry)
    wet_energy = sum(sample * sample for sample in wet_signal)
    return wet * sqrt(dry_energy / wet_energy) if wet_energy > 0 else 0.0


def add_reverb(samples, wet=0.25, room_size=0.6, damping=0.35, tail_seconds=0.8, comb_count=8):
    """Schroeder/Freeverb style mono reverb; the result is tail_seconds longer than samples.
    'wet' is the wet/dry energy ratio (amplitude)."""
    dry = list(samples) + [0.0] * seconds_to_samples(tail_seconds)
    wet_signal = _reverb_wet_signal(dry, room_size, damping, _COMB_DELAYS[:comb_count])
    wet_gain = _wet_gain(wet, dry, wet_signal)
    return [dry[i] + wet_gain * wet_signal[i] for i in range(len(dry))]


def add_loop_reverb(loop, wet=0.25, room_size=0.6, damping=0.35, warm_up_seconds=4.0, comb_count=8):
    """Reverb for a periodic buffer: pre-rolls the end of the loop (warm_up_seconds of it) so the
    tail wraps seamlessly."""
    loop_length = len(loop)
    warm_up_length = min(loop_length, seconds_to_samples(warm_up_seconds))
    warmed_up_input = loop[loop_length - warm_up_length:] + list(loop)
    wet_signal = _reverb_wet_signal(warmed_up_input, room_size, damping, _COMB_DELAYS[:comb_count])
    wet_signal = wet_signal[warm_up_length:]
    wet_gain = _wet_gain(wet, loop, wet_signal)
    return [loop[i] + wet_gain * wet_signal[i] for i in range(loop_length)]


# ----------------------------------------------------------------------------- loops
def crossfade_into_loop(samples, loop_length, fade_length, equal_power=True):
    """Make a seamless loop of loop_length samples out of a signal fade_length samples longer.

    The extra tail, samples[loop_length:loop_length + fade_length], is folded into the head: it
    fades out there while the head fades in. The loop then starts on exactly samples[loop_length],
    the sample that originally followed samples[loop_length - 1], so the step from the loop's last
    sample back to its first is sample continuous.
    """
    assert len(samples) >= loop_length + fade_length
    loop = samples[:loop_length]
    for i in range(fade_length):
        progress = i / fade_length
        if equal_power:
            head_weight = sin(0.5 * math.pi * progress)
            tail_weight = cos(0.5 * math.pi * progress)
        else:
            head_weight = progress
            tail_weight = 1.0 - progress
        loop[i] = samples[i] * head_weight + samples[loop_length + i] * tail_weight
    return loop
