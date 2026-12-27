"""ITU-R BS.1770 / EBU R128 loudness in pure Python (mono), used for normalisation.

verify.py cross-checks the results against ffmpeg's ebur128 filter.
"""
import math

from dsp import SR, biquad


def _k_coeffs(fs):
    f0 = 1681.974450955533
    G = 3.999843853973347
    Q = 0.7071752369554196
    K = math.tan(math.pi * f0 / fs)
    Vh = 10.0 ** (G / 20.0)
    Vb = Vh ** 0.4996667741545416
    a0 = 1.0 + K / Q + K * K
    shelf = ((Vh + Vb * K / Q + K * K) / a0, 2.0 * (K * K - Vh) / a0, (Vh - Vb * K / Q + K * K) / a0,
             2.0 * (K * K - 1.0) / a0, (1.0 - K / Q + K * K) / a0)
    f0 = 38.13547087602444
    Q = 0.5003270373238773
    K = math.tan(math.pi * f0 / fs)
    a0 = 1.0 + K / Q + K * K
    high = (1.0, -2.0, 1.0, 2.0 * (K * K - 1.0) / a0, (1.0 - K / Q + K * K) / a0)
    return shelf, high


def k_weight(x):
    shelf, high = _k_coeffs(SR)
    return biquad(biquad(x, shelf), high)


def _lufs(ms):
    return -70.0 if ms <= 1e-12 else -0.691 + 10.0 * math.log10(ms)


def _cumsq(x):
    c = [0.0] * (len(x) + 1)
    acc = 0.0
    for i, s in enumerate(x):
        acc += s * s
        c[i + 1] = acc
    return c


def integrated(x):
    """Gated integrated loudness (LUFS). Needs at least 0.4 s; shorter input returns -70."""
    k = k_weight(x)
    c = _cumsq(k)
    blk = int(0.4 * SR)
    hop = int(0.1 * SR)
    if len(k) < blk:
        return -70.0
    ms = [(c[s + blk] - c[s]) / blk for s in range(0, len(k) - blk + 1, hop)]
    ms = [m for m in ms if _lufs(m) > -70.0]
    if not ms:
        return -70.0
    rel = _lufs(sum(ms) / len(ms)) - 10.0
    ms = [m for m in ms if _lufs(m) > rel]
    return _lufs(sum(ms) / len(ms)) if ms else -70.0


def momentary_max(x):
    """Maximum momentary loudness (400 ms window, signal zero padded), LUFS.

    For sounds shorter than 400 ms this is the whole K-weighted energy averaged over 400 ms,
    which tracks perceived loudness of short events better than peak or RMS."""
    blk = int(0.4 * SR)
    k = k_weight(list(x) + [0.0] * blk)
    k = [0.0] * blk + k
    c = _cumsq(k)
    hop = int(0.01 * SR)
    best = 0.0
    for s in range(0, len(k) - blk + 1, hop):
        m = (c[s + blk] - c[s]) / blk
        if m > best:
            best = m
    return _lufs(best)
