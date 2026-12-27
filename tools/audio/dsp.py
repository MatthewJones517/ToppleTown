"""Procedural audio DSP primitives for the slingshot game sound set.

Standard library only (no numpy). Signals are plain Python lists of floats at SR Hz, mono.
Everything that needs randomness takes an explicit random.Random so builds are deterministic.
"""
import math
import random
import zlib

SR = 44100
TAU = 2.0 * math.pi
SEED = 20261227

sin = math.sin
cos = math.cos
exp = math.exp
sqrt = math.sqrt


# ----------------------------------------------------------------------------- basics
def secs(t):
    return max(0, int(round(t * SR)))


def zeros(n):
    return [0.0] * n


def rng_for(name, salt=0):
    return random.Random((zlib.crc32(name.encode("utf-8")) ^ SEED) + 1000003 * salt)


def db(x):
    return 10.0 ** (x / 20.0)


def to_db(x):
    return -200.0 if x <= 1e-10 else 20.0 * math.log10(x)


def midi(m):
    return 440.0 * 2.0 ** ((m - 69) / 12.0)


def seg(points):
    """Piecewise-linear function of time from [(t, v), ...]."""
    pts = list(points)

    def f(t):
        if t <= pts[0][0]:
            return pts[0][1]
        for k in range(1, len(pts)):
            t1, v1 = pts[k]
            if t <= t1:
                t0, v0 = pts[k - 1]
                return v0 + (v1 - v0) * (t - t0) / (t1 - t0)
        return pts[-1][1]

    return f


def eseg(points):
    """Piecewise-exponential (geometric) function of time, for frequencies."""
    lin = seg([(t, math.log(v)) for t, v in points])
    return lambda t: exp(lin(t))


def sseg(points):
    """Piecewise smooth (raised cosine) interpolation in the log domain, for pitch glides."""
    pts = [(t, math.log(v)) for t, v in points]

    def f(t):
        if t <= pts[0][0]:
            return exp(pts[0][1])
        for k in range(1, len(pts)):
            t1, v1 = pts[k]
            if t <= t1:
                t0, v0 = pts[k - 1]
                u = (t - t0) / (t1 - t0)
                u = 0.5 - 0.5 * cos(math.pi * u)
                return exp(v0 + (v1 - v0) * u)
        return exp(pts[-1][1])

    return f


def ar(attack, decay):
    """Attack/exponential-decay envelope, peak normalised to ~1."""
    def f(t):
        if t < 0:
            return 0.0
        a = t / attack if t < attack else 1.0
        return a * exp(-max(0.0, t - attack) / decay)
    return f


def gen(n, fn):
    return [fn(i / SR) for i in range(n)]


def shape(x, fn):
    return [x[i] * fn(i / SR) for i in range(len(x))]


def gain(x, g):
    return [s * g for s in x]


def mix_into(dst, src, at=0.0, g=1.0):
    """Add src into dst starting at time 'at' seconds; grows dst if needed. Returns dst."""
    o = secs(at)
    need = o + len(src)
    if need > len(dst):
        dst.extend([0.0] * (need - len(dst)))
    for i, s in enumerate(src):
        dst[o + i] += s * g
    return dst


def mix_wrap(dst, src, at=0.0, g=1.0):
    """Add src into the loop buffer dst, wrapping around the end (periodic by construction)."""
    n = len(dst)
    o = secs(at) % n
    for i, s in enumerate(src):
        dst[(o + i) % n] += s * g
    return dst


def fade(x, fin=0.001, fout=0.01):
    n = len(x)
    a = min(secs(fin), n // 2)
    b = min(secs(fout), n // 2)
    out = list(x)
    for i in range(a):
        out[i] *= 0.5 - 0.5 * cos(math.pi * i / a)
    for i in range(b):
        out[n - 1 - i] *= 0.5 - 0.5 * cos(math.pi * i / b)
    return out


def peak(x):
    return max(max(x), -min(x)) if x else 0.0


def rms(x):
    return sqrt(sum(s * s for s in x) / len(x)) if x else 0.0


def norm_peak(x, level=1.0):
    p = peak(x)
    return gain(x, level / p) if p > 0 else list(x)


def drive(x, amount):
    """Soft saturation (tanh), unity small-signal gain."""
    th = math.tanh
    return [th(s * amount) / amount for s in x]


# ----------------------------------------------------------------------------- noise
def white(n, rng):
    r = rng.random
    return [2.0 * r() - 1.0 for _ in range(n)]


def pink(n, rng):
    r = rng.random
    b0 = b1 = b2 = 0.0
    out = [0.0] * n
    for i in range(n):
        w = 2.0 * r() - 1.0
        b0 = 0.99765 * b0 + w * 0.0990460
        b1 = 0.96300 * b1 + w * 0.2965164
        b2 = 0.57000 * b2 + w * 1.0526913
        out[i] = (b0 + b1 + b2 + w * 0.1848) * 0.22
    return out


def brown(n, rng):
    r = rng.random
    y = 0.0
    out = [0.0] * n
    for i in range(n):
        y = 0.995 * y + 0.06 * (2.0 * r() - 1.0)
        out[i] = y
    return out


def burst(n, rng, tau):
    """White noise with exponential decay (time constant tau seconds)."""
    r = rng.random
    k = exp(-1.0 / (tau * SR))
    e = 1.0
    out = [0.0] * n
    for i in range(n):
        out[i] = (2.0 * r() - 1.0) * e
        e *= k
        if e < 1e-5:
            break
    return out


# ----------------------------------------------------------------------------- filters
def biquad(x, c):
    b0, b1, b2, a1, a2 = c
    x1 = x2 = y1 = y2 = 0.0
    out = [0.0] * len(x)
    for i, s in enumerate(x):
        y = b0 * s + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2
        x2 = x1
        x1 = s
        y2 = y1
        y1 = y
        out[i] = y
    return out


def _rbj(fc, q):
    w = TAU * min(fc, SR * 0.49) / SR
    return cos(w), sin(w) / (2.0 * q)


def c_lp(fc, q=0.7071):
    cs, al = _rbj(fc, q)
    a0 = 1.0 + al
    return ((1 - cs) / 2 / a0, (1 - cs) / a0, (1 - cs) / 2 / a0, -2 * cs / a0, (1 - al) / a0)


def c_hp(fc, q=0.7071):
    cs, al = _rbj(fc, q)
    a0 = 1.0 + al
    return ((1 + cs) / 2 / a0, -(1 + cs) / a0, (1 + cs) / 2 / a0, -2 * cs / a0, (1 - al) / a0)


def c_bp(fc, q=1.0):
    """Band-pass, 0 dB peak gain."""
    cs, al = _rbj(fc, q)
    a0 = 1.0 + al
    return (al / a0, 0.0, -al / a0, -2 * cs / a0, (1 - al) / a0)


def c_peak(fc, q, gain_db):
    A = 10.0 ** (gain_db / 40.0)
    cs, al = _rbj(fc, q)
    a0 = 1.0 + al / A
    return ((1 + al * A) / a0, -2 * cs / a0, (1 - al * A) / a0, -2 * cs / a0, (1 - al / A) / a0)


def lp(x, fc, q=0.7071):
    return biquad(x, c_lp(fc, q))


def hp(x, fc, q=0.7071):
    return biquad(x, c_hp(fc, q))


def bp(x, fc, q=1.0):
    return biquad(x, c_bp(fc, q))


def peakeq(x, fc, q, gain_db):
    return biquad(x, c_peak(fc, q, gain_db))


def dc_block(x, fc=22.0):
    return biquad(x, c_hp(fc, 0.7071))


def svf(x, fc, q=0.7071, mode="lp", block=32):
    """Zero-delay-feedback state variable filter; fc may be a number or a function of time."""
    n = len(x)
    out = [0.0] * n
    ic1 = ic2 = 0.0
    k = 1.0 / q
    fn = fc if callable(fc) else (lambda t: fc)
    lim = SR * 0.45
    sel = {"lp": 0, "bp": 1, "hp": 2}[mode]
    for start in range(0, n, block):
        f = fn(start / SR)
        g = math.tan(math.pi * min(max(f, 10.0), lim) / SR)
        a1 = 1.0 / (1.0 + g * (g + k))
        a2 = g * a1
        a3 = g * a2
        end = min(n, start + block)
        if sel == 0:
            for i in range(start, end):
                v3 = x[i] - ic2
                v1 = a1 * ic1 + a2 * v3
                v2 = ic2 + a2 * ic1 + a3 * v3
                ic1 = 2.0 * v1 - ic1
                ic2 = 2.0 * v2 - ic2
                out[i] = v2
        elif sel == 1:
            for i in range(start, end):
                v3 = x[i] - ic2
                v1 = a1 * ic1 + a2 * v3
                v2 = ic2 + a2 * ic1 + a3 * v3
                ic1 = 2.0 * v1 - ic1
                ic2 = 2.0 * v2 - ic2
                out[i] = v1 * k
        else:
            for i in range(start, end):
                s = x[i]
                v3 = s - ic2
                v1 = a1 * ic1 + a2 * v3
                v2 = ic2 + a2 * ic1 + a3 * v3
                ic1 = 2.0 * v1 - ic1
                ic2 = 2.0 * v2 - ic2
                out[i] = s - k * v1 - v2
    return out


# ----------------------------------------------------------------------------- oscillators
def osc(n, freq, phase=0.0):
    """Sine with phase accumulation; freq is a number or a function of time (Hz)."""
    out = [0.0] * n
    if callable(freq):
        ph = phase
        k = TAU / SR
        for i in range(n):
            out[i] = sin(ph)
            ph += k * freq(i / SR)
    else:
        w = TAU * freq / SR
        for i in range(n):
            out[i] = sin(phase + w * i)
    return out


def tone(n, freq, env, phase=0.0, harmonics=((1.0, 1.0),)):
    """Sum of harmonically related sines sharing one pitch curve, times an envelope."""
    out = [0.0] * n
    fn = freq if callable(freq) else (lambda t: freq)
    ph = phase
    k = TAU / SR
    for i in range(n):
        t = i / SR
        s = 0.0
        for r, a in harmonics:
            s += a * sin(ph * r)
        out[i] = s * env(t)
        ph += k * fn(t)
    return out


def modal(n, modes, bend=0.0, bend_tau=0.008, cosine=False):
    """Sum of exponentially decaying sines. modes: (freq, amp, tau).

    bend adds a small downward pitch glide at the onset (struck objects ring slightly sharp
    for the first few milliseconds), cosine starts partials at their peak (harder click).
    """
    out = [0.0] * n
    for f, a, tau in modes:
        if f >= SR * 0.47:
            continue
        m = min(n, int(tau * SR * 8.0) + 1)
        r = exp(-1.0 / (tau * SR))
        if bend == 0.0 and not cosine:
            w = TAU * f / SR
            c = 2.0 * r * cos(w)
            r2 = r * r
            y2 = 0.0
            y1 = 0.0
            for i in range(m):
                if i == 0:
                    y = 0.0
                elif i == 1:
                    y = a * r * sin(w)
                else:
                    y = c * y1 - r2 * y2
                y2 = y1
                y1 = y
                out[i] += y
        else:
            ph = math.pi / 2 if cosine else 0.0
            e = a
            kb = exp(-1.0 / (bend_tau * SR))
            b = bend
            w = TAU * f / SR
            for i in range(m):
                out[i] += e * sin(ph)
                ph += w * (1.0 + b)
                b *= kb
                e *= r
    return out


def chirp(dur, freq, amp=1.0, h2=0.0):
    """Sine chirp with a sin^2 window; freq is a function of time."""
    n = secs(dur)
    out = [0.0] * n
    ph = 0.0
    k = TAU / SR
    for i in range(n):
        t = i / SR
        w = sin(math.pi * i / n)
        s = sin(ph)
        if h2:
            s += h2 * sin(2.0 * ph)
        out[i] = amp * w * w * s
        ph += k * freq(t)
    return out


# ----------------------------------------------------------------------------- voice / brass
def voice(dur, f0, formants, amp, tilt=1.0, maxf=9000.0, block=32):
    """Additive source-filter voice: harmonics of f0(t) weighted by a cascade of formant
    resonances formants(t) -> [(F, Q), ...]. Band limited by construction (no aliasing)."""
    n = secs(dur)
    out = [0.0] * n
    fmin = min(f0(dur * k / 200.0) for k in range(201))
    K = max(1, int(maxf / fmin))
    kt = [1.0 / ((k + 1) ** tilt) for k in range(K)]
    roll = 0.15 * maxf

    def weights(t):
        f = f0(t)
        forms = formants(t)
        w = [0.0] * K
        for k in range(K):
            fk = (k + 1) * f
            if fk >= maxf:
                break
            g = kt[k] * min(1.0, (maxf - fk) / roll)
            for F, Q in forms:
                r = fk / F
                g /= sqrt((1.0 - r * r) ** 2 + (r / Q) ** 2)
            w[k] = g
        return w

    phase = 0.0
    i = 0
    f_prev = f0(0.0)
    w_prev = weights(0.0)
    k_w = TAU / SR
    while i < n:
        m = min(block, n - i)
        t1 = (i + m) / SR
        f_next = f0(t1)
        w_next = weights(t1)
        df = (f_next - f_prev) / m
        dw = [(w_next[k] - w_prev[k]) / m for k in range(K)]
        active = [k for k in range(K) if w_prev[k] != 0.0 or w_next[k] != 0.0]
        kmax = (active[-1] + 1) if active else 0
        for j in range(m):
            phase += k_w * (f_prev + df * j)
            s1 = sin(phase)
            c2 = 2.0 * cos(phase)
            sa = 0.0
            sb = s1
            acc = (w_prev[0] + dw[0] * j) * s1 if kmax else 0.0
            for k in range(1, kmax):
                sc = c2 * sb - sa
                sa = sb
                sb = sc
                acc += (w_prev[k] + dw[k] * j) * sc
            out[i + j] = acc * amp((i + j) / SR)
        phase = math.fmod(phase, TAU)
        f_prev = f_next
        w_prev = w_next
        i += m
    return out


VOWELS = {
    "a": (730, 1090, 2440),
    "i": (270, 2290, 3010),
    "u": (300, 870, 2240),
    "o": (570, 840, 2410),
    "e": (530, 1840, 2480),
    "ae": (660, 1720, 2410),
    "uh": (520, 1190, 2390),
}


def vowel_path(points, scale=1.4, qs=(5.0, 8.0, 9.0)):
    """Formant trajectory through vowels: [(t, 'a'), (t, 'u'), ...] -> formants(t)."""
    tracks = [eseg([(t, VOWELS[v][k] * scale) for t, v in points]) for k in range(3)]
    f4 = 3500.0 * scale

    def f(t):
        return [(tracks[0](t), qs[0]), (tracks[1](t), qs[1]), (tracks[2](t), qs[2]), (f4, 8.0)]

    return f


def breath(dur, formants, amp, rng, hiss=0.15):
    """Aspiration noise shaped by the first two formants (adds air to the voice)."""
    n = secs(dur)
    w = white(n, rng)
    a = svf(w, lambda t: formants(t)[0][0], 4.0, "bp")
    b = svf(w, lambda t: formants(t)[1][0], 5.0, "bp")
    c = hp(w, 4500.0)
    return [(a[i] + 0.7 * b[i] + hiss * c[i]) * amp(i / SR) for i in range(n)]


# ----------------------------------------------------------------------------- plucked string
def pluck(freq, dur, rng, t60=1.6, bright=0.5, soft=0.35, pick=0.23):
    """Karplus-Strong string with allpass fractional-delay tuning (Jaffe/Smith).

    bright: blend of the loop averaging filter (0.5 = classic, lower = brighter and longer ring)
    soft:   one-pole smoothing of the noise excitation (0 = hard pick, towards 1 = thumb)
    """
    n = secs(dur)
    period = SR / freq
    N = int(period - bright - 0.1)
    d = period - bright - N
    C = (1.0 - d) / (1.0 + d)
    rho = 10.0 ** (-3.0 / (freq * t60))
    r = rng.random
    exc = [2.0 * r() - 1.0 for _ in range(N)]
    y = 0.0
    for _ in range(2):
        for i in range(N):
            y = soft * y + (1.0 - soft) * exc[i]
            exc[i] = y
    mean = sum(exc) / N
    exc = [e - mean for e in exc]
    pk = max(1, int(pick * N))
    buf = [exc[i] - exc[(i - pk) % N] for i in range(N)]
    p = peak(buf) or 1.0
    buf = [b / p for b in buf]
    out = [0.0] * n
    idx = 0
    prev = 0.0
    ax1 = ay1 = 0.0
    s0 = 1.0 - bright
    for i in range(n):
        y = buf[idx]
        v = rho * (s0 * y + bright * prev)
        prev = y
        ap = C * v + ax1 - C * ay1
        ax1 = v
        ay1 = ap
        buf[idx] = ap
        idx += 1
        if idx == N:
            idx = 0
        out[i] = y
    return out


# ----------------------------------------------------------------------------- reverb
_COMBS = (1116, 1188, 1277, 1356, 1422, 1491, 1557, 1617)
_ALLPASS = (556, 441, 341, 225)


def _reverb_wet(x, room, damp, combs):
    n = len(x)
    acc = [0.0] * n
    fb = 0.70 + 0.28 * room
    d1 = damp
    d0 = 1.0 - damp
    for L in combs:
        buf = [0.0] * L
        idx = 0
        store = 0.0
        for i in range(n):
            y = buf[idx]
            store = y * d0 + store * d1
            buf[idx] = x[i] + store * fb
            idx += 1
            if idx == L:
                idx = 0
            acc[i] += y
    for L in _ALLPASS:
        buf = [0.0] * L
        idx = 0
        for i in range(n):
            b = buf[idx]
            v = acc[i]
            acc[i] = b - v
            buf[idx] = v + b * 0.5
            idx += 1
            if idx == L:
                idx = 0
    return acc


def reverb(x, wet=0.25, room=0.6, damp=0.35, tail=0.8, ncombs=8):
    """Schroeder/Freeverb style mono reverb. 'wet' is the wet/dry energy ratio (amplitude)."""
    inp = list(x) + [0.0] * secs(tail)
    w = _reverb_wet(inp, room, damp, _COMBS[:ncombs])
    ed = sum(s * s for s in inp)
    ew = sum(s * s for s in w)
    g = wet * sqrt(ed / ew) if ew > 0 else 0.0
    return [inp[i] + g * w[i] for i in range(len(inp))]


def reverb_loop(x, wet=0.25, room=0.6, damp=0.35, warm=4.0, ncombs=8):
    """Reverb for a periodic buffer: pre-rolls the end of the loop so the tail wraps seamlessly."""
    n = len(x)
    pre = min(n, secs(warm))
    inp = x[n - pre:] + list(x)
    w = _reverb_wet(inp, room, damp, _COMBS[:ncombs])[pre:]
    ed = sum(s * s for s in x)
    ew = sum(s * s for s in w)
    g = wet * sqrt(ed / ew) if ew > 0 else 0.0
    return [x[i] + g * w[i] for i in range(n)]


# ----------------------------------------------------------------------------- loops
def xfade_loop(x, loop_len, fade_len, equal_power=True):
    """Fold the tail x[L:L+X] into the head so that out[L-1] -> out[0] is sample continuous.

    out[0] is exactly x[L], the sample that originally followed x[L-1].
    """
    L, X = loop_len, fade_len
    assert len(x) >= L + X
    out = x[:L]
    for i in range(X):
        u = i / X
        if equal_power:
            wh = sin(0.5 * math.pi * u)
            wt = cos(0.5 * math.pi * u)
        else:
            wh = u
            wt = 1.0 - u
        out[i] = x[i] * wh + x[L + i] * wt
    return out
