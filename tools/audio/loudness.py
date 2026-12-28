"""ITU-R BS.1770 / EBU R128 loudness in pure Python (mono), used for normalisation.

Loudness is measured in LUFS: decibels relative to full scale, after a filter (the K-weighting)
that makes the measurement follow what the ear finds loud. verify.py cross-checks the results
against ffmpeg's ebur128 filter.
"""
import math

from dsp import SAMPLE_RATE, biquad

MOMENTARY_WINDOW_SECONDS = 0.4   # BS.1770 measures loudness over windows of 400 ms
SILENCE_LUFS = -70.0   # the standard's absolute gate: anything quieter counts as silence
RELATIVE_GATE_LU = 10.0   # windows this far below the average do not count either


def _k_weighting_coefficients(sample_rate):
    """Biquad coefficients of the two K-weighting filters: a high shelf (the head makes highs
    louder) and a highpass (the ear hardly hears deep bass).

    BS.1770 only lists coefficients for 48 kHz. These are the filter parameters those were
    designed from, so the same filters can be built for any sample rate.
    """
    shelf_hz = 1681.974450955533
    shelf_gain_db = 3.999843853973347
    shelf_q = 0.7071752369554196
    k = math.tan(math.pi * shelf_hz / sample_rate)
    high_gain = 10.0 ** (shelf_gain_db / 20.0)
    band_gain = high_gain ** 0.4996667741545416
    a0 = 1.0 + k / shelf_q + k * k
    shelf = ((high_gain + band_gain * k / shelf_q + k * k) / a0, 2.0 * (k * k - high_gain) / a0,
             (high_gain - band_gain * k / shelf_q + k * k) / a0,
             2.0 * (k * k - 1.0) / a0, (1.0 - k / shelf_q + k * k) / a0)
    highpass_hz = 38.13547087602444
    highpass_q = 0.5003270373238773
    k = math.tan(math.pi * highpass_hz / sample_rate)
    a0 = 1.0 + k / highpass_q + k * k
    highpass = (1.0, -2.0, 1.0, 2.0 * (k * k - 1.0) / a0, (1.0 - k / highpass_q + k * k) / a0)
    return shelf, highpass


def apply_k_weighting(samples):
    shelf, highpass = _k_weighting_coefficients(SAMPLE_RATE)
    return biquad(biquad(samples, shelf), highpass)


def _mean_square_to_lufs(mean_square):
    """Loudness of K-weighted energy, by the formula of BS.1770."""
    return SILENCE_LUFS if mean_square <= 1e-12 else -0.691 + 10.0 * math.log10(mean_square)


def _cumulative_squares(samples):
    """Running sum of squares: sums[j] - sums[i] is the energy of samples[i:j], so the energy of
    any window costs one subtraction."""
    sums = [0.0] * (len(samples) + 1)
    running_sum = 0.0
    for i, sample in enumerate(samples):
        running_sum += sample * sample
        sums[i + 1] = running_sum
    return sums


def integrated_loudness(samples):
    """Gated integrated loudness (LUFS): the average over the 400 ms windows that are not silent
    and not far quieter than the rest. Needs at least 0.4 s; shorter input returns -70."""
    weighted = apply_k_weighting(samples)
    energy_sums = _cumulative_squares(weighted)
    window_length = int(MOMENTARY_WINDOW_SECONDS * SAMPLE_RATE)
    hop_length = int(0.1 * SAMPLE_RATE)
    if len(weighted) < window_length:
        return SILENCE_LUFS
    window_mean_squares = [(energy_sums[start + window_length] - energy_sums[start]) / window_length
                           for start in range(0, len(weighted) - window_length + 1, hop_length)]
    audible = [mean_square for mean_square in window_mean_squares
               if _mean_square_to_lufs(mean_square) > SILENCE_LUFS]
    if not audible:
        return SILENCE_LUFS
    relative_gate_lufs = _mean_square_to_lufs(sum(audible) / len(audible)) - RELATIVE_GATE_LU
    counted = [mean_square for mean_square in audible
               if _mean_square_to_lufs(mean_square) > relative_gate_lufs]
    return _mean_square_to_lufs(sum(counted) / len(counted)) if counted else SILENCE_LUFS


def max_momentary_loudness(samples):
    """Maximum momentary loudness (400 ms window, signal zero padded), LUFS.

    For sounds shorter than 400 ms this is the whole K-weighted energy averaged over 400 ms,
    which tracks perceived loudness of short events better than peak or RMS."""
    window_length = int(MOMENTARY_WINDOW_SECONDS * SAMPLE_RATE)
    weighted = apply_k_weighting(list(samples) + [0.0] * window_length)
    weighted = [0.0] * window_length + weighted
    energy_sums = _cumulative_squares(weighted)
    hop_length = int(0.01 * SAMPLE_RATE)
    loudest_mean_square = 0.0
    for start in range(0, len(weighted) - window_length + 1, hop_length):
        mean_square = (energy_sums[start + window_length] - energy_sums[start]) / window_length
        if mean_square > loudest_mean_square:
            loudest_mean_square = mean_square
    return _mean_square_to_lufs(loudest_mean_square)
