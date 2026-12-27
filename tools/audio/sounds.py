"""Sound definitions for the slingshot game. Every sound is synthesised from scratch.

Each generator takes a seeded random.Random and returns a list of float samples (mono, SR Hz).
One-shots are post-processed (DC block, fades, loudness) by build.py. Loop generators return
a buffer that is already periodic; build.py only removes the mean and scales those.
"""
import math

from dsp import (SR, TAU, ar, bp, breath, brown, burst, chirp, cos, drive, eseg, exp, fade, gain, gen,
                 hp, lp, midi, mix_into, mix_wrap, modal, norm_peak, osc, peak, peakeq, pink, pluck,
                 reverb, reverb_loop, rms, secs, seg, shape, sin, sseg, svf, tone, voice,
                 vowel_path, white, xfade_loop, zeros)

SOUNDS = {}


def sound(name, category, desc, dur, loop=False, target=-16.0, fades=(0.001, 0.02), gen_args=None,
          squash=0.0):
    """Register a sound. squash = max dB of soft-limiter drive build.py may use to reach the
    loudness target when the sound is peak limited (0 keeps it perfectly clean)."""
    def deco(fn):
        SOUNDS[name] = dict(name=name, fn=fn, category=category, desc=desc, dur=dur, loop=loop,
                            target=target, fades=fades, args=gen_args or {}, squash=squash)
        return fn
    return deco


def nrms(x, level=0.1):
    r = rms(x)
    return gain(x, level / r) if r > 0 else list(x)


def layers(n, *parts):
    """Mix (signal, gain) pairs, each layer peak-normalised first, into n samples."""
    out = zeros(n)
    for sig, g in parts:
        p = peak(sig)
        if p <= 0:
            continue
        k = g / p
        m = min(n, len(sig))
        for i in range(m):
            out[i] += sig[i] * k
    return out


# ============================================================================= slingshot
@sound("sling_stretch", "sling", "Rubbery creaking stretch, pitch rises with tension", (1.1, 1.3),
       fades=(0.03, 0.08), squash=4.0)
def sling_stretch(rng):
    dur = 1.2
    n = secs(dur)

    def tens(t):
        return min(1.0, max(0.0, t / dur)) ** 0.85

    # stick-slip excitation: jittered ticks whose rate climbs with tension
    exc = zeros(n)
    t = 0.012
    while t < dur - 0.01:
        u = tens(t)
        rate = 36.0 + 92.0 * u
        i = int(t * SR)
        a = 0.5 + 0.5 * rng.random()
        e = a
        for j in range(70):
            if i + j >= n:
                break
            exc[i + j] += e * (2.0 * rng.random() - 1.0)
            e *= 0.93
        exc[i] += a
        step = (1.0 / rate) * (1.0 + 0.25 * (rng.random() - 0.5))
        if rng.random() < 0.07:
            step *= 1.6
        t += step
    r1 = svf(exc, lambda t: 400.0 + 480.0 * tens(t), 9.0, "bp")
    r2 = svf(exc, lambda t: 1050.0 + 1000.0 * tens(t), 8.0, "bp")
    r3 = svf(exc, lambda t: 2500.0 + 1300.0 * tens(t), 5.0, "bp")
    creak = [r1[i] + 0.8 * r2[i] + 0.3 * r3[i] for i in range(n)]
    # rubbery tension tone under the creak
    rub = tone(n, lambda t: (135.0 + 150.0 * tens(t)) * (1.0 + 0.012 * sin(TAU * 6.5 * t)),
               lambda t: 0.3 + 0.7 * tens(t), harmonics=((1, 1.0), (2, 0.5), (3, 0.25)))
    hiss = svf(pink(n, rng), lambda t: 1500.0 + 1700.0 * tens(t), 1.4, "bp")
    ph = [rng.uniform(0, TAU) for _ in range(3)]
    fr = [rng.uniform(3.0, 8.5) for _ in range(3)]

    def grain(t):
        g = sum(sin(TAU * fr[k] * t + ph[k]) for k in range(3)) / 3.0
        return (0.72 + 0.28 * g) * (0.45 + 0.55 * tens(t))

    out = layers(n, (creak, 1.0), (rub, 0.07), (hiss, 0.10))
    out = shape(out, grain)
    return lp(drive(out, 1.3), 7500.0)


@sound("sling_release", "sling", "Snappy twang and thwack with a short air whoosh tail", (0.45, 0.55),
       fades=(0.0005, 0.07))
def sling_release(rng):
    dur = 0.5
    n = secs(dur)
    click = bp(burst(n, rng, 0.0015), 2600.0, 0.8)
    thump = tone(n, lambda t: 85.0 + 150.0 * exp(-t / 0.018), ar(0.0012, 0.035),
                 harmonics=((1, 1.0), (2, 0.4)))
    snap = bp(burst(n, rng, 0.02), 1150.0, 3.0)
    det = [1.0 + rng.uniform(-0.01, 0.01) for _ in range(3)]
    twang = zeros(n)
    for k, (r, a) in enumerate(((1.0, 1.0), (2.01, 0.55), (3.03, 0.3))):
        part = tone(n,
                    lambda t, r=r, k=k: r * det[k] * (215.0 + 620.0 * exp(-t / 0.03))
                    * (1.0 + 0.05 * sin(TAU * 31.0 * t) * exp(-t / 0.12)),
                    lambda t, a=a: a * exp(-t / 0.10) * (0.75 + 0.25 * cos(TAU * 31.0 * t)))
        for i in range(n):
            twang[i] += part[i]
    whoosh = svf(pink(n, rng), eseg([(0, 600), (0.08, 2600), (dur, 900)]), 1.2, "bp")
    whoosh = shape(whoosh, lambda t: min(1.0, t / 0.03) * exp(-max(0.0, t - 0.03) / 0.13))
    out = layers(n, (thump, 0.6), (click, 0.45), (snap, 0.5), (twang, 0.8), (whoosh, 0.8))
    return drive(out, 1.2)


@sound("rock_whoosh", "sling", "Seamless loop of rushing air for the rock in flight", (1.45, 1.55),
       loop=True)
def rock_whoosh(rng):
    T = 1.5
    L = secs(T)
    X = secs(0.35)
    n = L + X
    p = [rng.uniform(0, TAU) for _ in range(7)]
    low = svf(hp(pink(n, rng), 160.0),
              lambda t: 620.0 + 200.0 * sin(TAU * t / T + p[0]) + 90.0 * sin(TAU * 2 * t / T + p[1]),
              0.9, "lp")
    mid = svf(white(n, rng),
              lambda t: 1150.0 * (1.0 + 0.22 * sin(TAU * 2 * t / T + p[2])
                                  + 0.10 * sin(TAU * 3 * t / T + p[3])), 1.6, "bp")
    air = svf(white(n, rng), lambda t: 3000.0 * (1.0 + 0.15 * sin(TAU * t / T + p[4])), 0.9, "bp")
    low, mid, air = nrms(low), nrms(mid), nrms(air)

    def am(t):
        return 1.0 + 0.22 * sin(TAU * 4 * t / T + p[5]) + 0.10 * sin(TAU * 7 * t / T + p[6])

    mixed = [(0.8 * low[i] + 0.85 * mid[i] * am(i / SR) + 0.3 * air[i]) for i in range(n)]
    mixed = hp(mixed, 110.0)
    return xfade_loop(mixed, L, X)


# ============================================================================= impacts
def _wood_hit(rng, f0, dur, hard=1.0):
    n = secs(dur)
    s = (380.0 / f0) ** 0.6
    spec = ((1.0, 1.0, 0.050), (2.76, 0.42 * hard, 0.030), (5.40, 0.20 * hard, 0.016),
            (8.93, 0.08 * hard, 0.009))
    modes = [(f0 * r * (1.0 + rng.uniform(-0.02, 0.02)), a, tau * s) for r, a, tau in spec]
    modes.append((f0 * 1.07 * (1.0 + rng.uniform(-0.01, 0.01)), 0.35, 0.035 * s))
    body = modal(n, modes, bend=0.06, bend_tau=0.005)
    nb = burst(n, rng, 0.004)
    cav = bp(nb, f0 * 1.55, 4.0)
    cav2 = bp(nb, f0 * 0.62, 3.0)
    click = bp(burst(n, rng, 0.0012), 3200.0, 0.8)
    thump = tone(n, lambda t: 95.0 + 70.0 * exp(-t / 0.012), ar(0.002, 0.025 * s))
    return layers(n, (body, 1.0), (cav, 0.5), (cav2, 0.3), (click, 0.25 * hard), (thump, 0.2))


def _wood(rng, f0=400.0, dur=0.25, hard=1.0, bounce=None):
    out = _wood_hit(rng, f0, dur, hard)
    if bounce:
        at, g, ratio = bounce
        second = _wood_hit(rng, f0 * ratio, dur - at, hard * 0.8)
        out = mix_into(out, second, at, g)[:secs(dur)]
    return drive(out, 1.2)


for _name, _args, _desc in (
        ("impact_wood_1", dict(f0=300.0, dur=0.34, hard=0.9, bounce=(0.085, 0.42, 1.13)),
         "Low hollow wooden clunk with a small second bounce"),
        ("impact_wood_2", dict(f0=435.0, dur=0.24, hard=1.0), "Mid hollow wooden knock"),
        ("impact_wood_3", dict(f0=610.0, dur=0.17, hard=1.2), "Short high wooden tock")):
    sound(_name, "impact", _desc, (0.15, 0.35), fades=(0.0003, 0.03), gen_args=_args, squash=5.0)(_wood)


def _stone_hit(rng, fc, dur, weight=1.0, grit=6):
    n = secs(dur)
    click = hp(burst(n, rng, 0.0007), 2500.0)
    modes = []
    for _ in range(14):
        ratio = 2.0 ** rng.uniform(-1.3, 1.6)
        modes.append((fc * ratio, rng.uniform(0.4, 1.0) / ratio ** 0.6,
                      rng.uniform(0.010, 0.032) / ratio ** 0.4))
    clack = modal(n, modes, bend=0.03, bend_tau=0.003)
    thud = tone(n, lambda t: 88.0 + 110.0 * exp(-t / 0.012), ar(0.0015, 0.04 * weight),
                harmonics=((1, 1.0), (2, 0.35), (3, 0.12)))
    crunch = bp(burst(n, rng, 0.022 * weight), 520.0, 0.7)
    gr = zeros(n)
    for _ in range(grit):
        t0 = rng.uniform(0.03, dur * 0.7)
        g = bp(burst(secs(0.012), rng, 0.0015), rng.uniform(1800.0, 4500.0), 1.5)
        mix_into(gr, g, t0, rng.uniform(0.3, 1.0) * exp(-t0 / 0.1))
    return layers(n, (click, 0.5), (clack, 1.0), (thud, 0.4 * weight), (crunch, 0.55), (gr[:n], 0.16))


def _stone(rng, fc=1400.0, dur=0.3, weight=1.0, grit=6, second=None):
    out = _stone_hit(rng, fc, dur, weight, grit)
    if second:
        at, g, ratio = second
        hit2 = _stone_hit(rng, fc * ratio, dur - at, weight * 0.5, 2)
        out = mix_into(out, hit2, at, g)[:secs(dur)]
    return drive(out, 1.4)


for _name, _args, _desc in (
        ("impact_stone_1", dict(fc=800.0, dur=0.38, weight=1.4, grit=8), "Heavy stone thud with grit"),
        ("impact_stone_2", dict(fc=1250.0, dur=0.20, weight=0.7, grit=4), "Sharp dense stone clack"),
        ("impact_stone_3", dict(fc=1000.0, dur=0.30, weight=1.0, grit=5, second=(0.06, 0.45, 1.22)),
         "Stone clack with a small clatter")):
    sound(_name, "impact", _desc, (0.15, 0.40), fades=(0.0002, 0.03), gen_args=_args, squash=5.0)(_stone)


def _ground(rng, dur=0.34, f_lo=52.0, weight=1.0, grains=10):
    n = secs(dur)
    thump = tone(n, lambda t: f_lo + 65.0 * exp(-t / 0.022), ar(0.004, 0.075 * weight),
                 harmonics=((1, 1.0), (2, 0.6), (3, 0.25)))
    knock = tone(n, lambda t: 160.0 + 90.0 * exp(-t / 0.015), ar(0.003, 0.04))
    dirt = svf(shape(pink(n, rng), ar(0.005, 0.055 * weight)),
               eseg([(0, 1200), (0.08, 500), (dur, 250)]), 0.7, "lp")
    sc = zeros(n)
    for _ in range(grains):
        t0 = rng.uniform(0.03, dur * 0.7)
        g = lp(burst(secs(0.02), rng, 0.003), rng.uniform(900.0, 2600.0))
        mix_into(sc, g, t0, rng.uniform(0.3, 1.0) * exp(-t0 / 0.12))
    out = layers(n, (thump, 1.0), (knock, 0.6), (dirt, 0.85), (sc[:n], 0.11))
    return drive(out, 1.3)


for _name, _args, _desc in (
        ("impact_ground_1", dict(dur=0.34, f_lo=72.0, weight=1.0, grains=9), "Soft earthy thump"),
        ("impact_ground_2", dict(dur=0.42, f_lo=60.0, weight=1.3, grains=13),
         "Heavier soft earthy thump with dirt scatter")):
    sound(_name, "impact", _desc, (0.25, 0.5), fades=(0.001, 0.05), gen_args=_args, squash=4.0)(_ground)


def _glass(rng, dur=0.75, shards=34, base=1.0):
    n = secs(dur)
    crack = hp(burst(n, rng, 0.004), 2200.0)
    crash = shape(bp(white(n, rng), 4800.0 * base, 0.6), ar(0.002, 0.055))
    sh = zeros(n)
    for k in range(shards):
        t0 = rng.uniform(0.0, 0.02) if k < 5 else min(dur - 0.09, rng.expovariate(1.0 / 0.15))
        f = 2300.0 * base * 2.0 ** rng.uniform(0.0, 1.9)
        tau = rng.uniform(0.008, 0.028) + 0.05 * (t0 / dur) * rng.random()
        parts = [(f, 1.0, tau), (f * rng.uniform(1.45, 1.9), 0.5, tau * 0.7),
                 (f * rng.uniform(2.5, 3.3), 0.22, tau * 0.5)]
        m = modal(min(n - secs(t0), secs(tau * 8.0)), parts)
        mix_into(sh, m, t0, rng.uniform(0.3, 1.0) * exp(-t0 / 0.4))
    ring = modal(n, [(base * f * (1.0 + rng.uniform(-0.02, 0.02)), a, 0.09)
                     for f, a in ((3100.0, 0.5), (4350.0, 0.4), (5900.0, 0.3), (7400.0, 0.2))])
    out = layers(n, (crack, 0.55), (crash, 0.6), (sh[:n], 1.0), (ring, 0.22))
    return lp(out, 12500.0)


for _name, _args, _desc in (
        ("glass_break_1", dict(dur=0.72, shards=34, base=1.0), "Bright glass shatter with tinkling tail"),
        ("glass_break_2", dict(dur=0.88, shards=46, base=1.12),
         "Brighter, longer glass shatter with more tinkles")):
    sound(_name, "impact", _desc, (0.6, 0.9), fades=(0.0002, 0.09), gen_args=_args, squash=2.0)(_glass)


# ============================================================================= villagers
def _squeak(rng, dur=0.3, f0=(), vowels=(), amp=(), air=0.06, wobble=0.0, wob_hz=15.0, ff=None):
    det = 1.0 + rng.uniform(-0.03, 0.03)
    curve = sseg(f0)
    wph = rng.uniform(0, TAU)

    def pitch(t):
        return curve(t) * det * (1.0 + wobble * sin(TAU * wob_hz * t + wph))

    base_forms = vowel_path(vowels, 1.45)

    def forms(t):
        # like a soprano, keep the first formant at or above the pitch so high squeaks stay full
        f = base_forms(t)
        f[0] = (max(f[0][0], 1.02 * pitch(t)), f[0][1])
        return f

    env = seg(amp)

    def amp_fn(t):
        return env(t) * (1.0 - 0.6 * wobble * (1.0 + cos(TAU * wob_hz * t + wph)))

    v = norm_peak(voice(dur, pitch, forms, amp_fn, tilt=0.9, maxf=9500.0))
    b = breath(dur, forms, env, rng)
    pb = peak(b) or 1.0
    n = len(v)
    out = [v[i] + b[i] * air / pb for i in range(n)]
    if ff:
        t0, t1, g = ff
        f = bp(white(n, rng), 3800.0, 1.2)
        f = shape(f, seg([(t0, 0.0), ((t0 + t1) / 2, 1.0), (t1, 0.0)]))
        out = layers(n, (out, 1.0), (f, g))
    return out


_VILLAGERS = (
    ("villager_scared_1", "Tiny startled 'eep!'", dict(
        dur=0.24, f0=((0, 640), (0.055, 1080), (0.17, 1150), (0.24, 1000)),
        vowels=((0, "e"), (0.05, "i"), (0.24, "i")),
        amp=((0, 0), (0.012, 1), (0.15, 0.9), (0.24, 0)), air=0.08)),
    ("villager_scared_2", "Small breathy rising gasp", dict(
        dur=0.36, f0=((0, 420), (0.22, 700), (0.36, 860)),
        vowels=((0, "uh"), (0.2, "a"), (0.36, "ae")),
        amp=((0, 0), (0.09, 0.55), (0.27, 1.0), (0.33, 0.8), (0.36, 0)), air=1.3)),
    ("villager_ouch_1", "Squeaky 'ow!' with a bounce up then down", dict(
        dur=0.30, f0=((0, 500), (0.045, 920), (0.12, 780), (0.30, 400)),
        vowels=((0, "a"), (0.11, "a"), (0.27, "u"), (0.30, "u")),
        amp=((0, 0), (0.008, 1), (0.14, 0.9), (0.30, 0)))),
    ("villager_ouch_2", "Quick high 'yip!'", dict(
        dur=0.19, f0=((0, 680), (0.075, 1280), (0.19, 1080)),
        vowels=((0, "i"), (0.05, "ae"), (0.12, "i"), (0.19, "i")),
        amp=((0, 0), (0.006, 1), (0.10, 0.9), (0.19, 0)))),
    ("villager_ouch_3", "Falling 'oof' with a puff of air", dict(
        dur=0.30, f0=((0, 540), (0.03, 620), (0.30, 300)),
        vowels=((0, "o"), (0.30, "u")),
        amp=((0, 0), (0.01, 1), (0.12, 0.8), (0.25, 0.0), (0.30, 0)), air=0.1,
        ff=(0.13, 0.30, 0.3))),
    ("villager_ouch_4", "Wobbly tumbling 'wa-a-ah'", dict(
        dur=0.44, f0=((0, 580), (0.06, 980), (0.44, 430)),
        vowels=((0, "ae"), (0.2, "a"), (0.44, "o")),
        amp=((0, 0), (0.01, 1), (0.30, 0.85), (0.44, 0)), wobble=0.08, wob_hz=15.0)),
)
for _name, _desc, _args in _VILLAGERS:
    sound(_name, "villager", _desc, (0.12, 0.5), target=-17.0, fades=(0.003, 0.03),
          gen_args=_args)(_squeak)


@sound("poof", "villager", "Soft cartoon pop and puff when a little person vanishes", (0.3, 0.6),
       fades=(0.001, 0.12), squash=3.0)
def poof(rng):
    dur = 0.46
    n = secs(dur)
    pop = tone(n, eseg([(0, 540), (0.035, 150), (dur, 120)]), ar(0.0012, 0.022),
               harmonics=((1, 1.0), (2, 0.3)))
    bloop = tone(n, eseg([(0.015, 300), (0.11, 950)]),
                 lambda t: sin(math.pi * min(1.0, max(0.0, (t - 0.015) / 0.1))) ** 2)
    puff = svf(white(n, rng), eseg([(0, 4500), (0.1, 1800), (dur, 500)]), 0.7, "lp")
    puff = shape(puff, lambda t: min(1.0, t / 0.012) * exp(-max(0.0, t - 0.012) / 0.085))
    airy = shape(bp(pink(n, rng), 2500.0, 0.9), lambda t: min(1.0, t / 0.03) * exp(-max(0.0, t - 0.03) / 0.11))
    return layers(n, (pop, 0.9), (bloop, 0.22), (puff, 0.7), (airy, 0.25))


@sound("explosion", "impact", "Punchy cartoon boom with rumble tail", (1.1, 1.35), fades=(0.0005, 0.3), squash=3.0)
def explosion(rng):
    dur = 1.25
    n = secs(dur)
    punch = drive(tone(n, lambda t: 64.0 + 160.0 * exp(-t / 0.05), lambda t: exp(-t / 0.14)), 3.0)
    boom = shape(bp(pink(n, rng), 260.0, 0.8), ar(0.004, 0.28))
    sub = tone(n, eseg([(0, 50), (dur, 36)]), lambda t: min(1.0, t / 0.02) * exp(-t / 0.35))
    crack = svf(white(n, rng), eseg([(0, 7000), (0.12, 1800), (0.5, 400), (dur, 300)]), 0.7, "lp")
    crack = shape(crack, lambda t: exp(-t / 0.09))
    body = shape(bp(pink(n, rng), 480.0, 0.8), ar(0.005, 0.25))
    ph = [rng.uniform(0, TAU) for _ in range(3)]
    rum = bp(pink(n, rng), 160.0, 0.7)
    rum = shape(rum, lambda t: min(1.0, t / 0.03) * exp(-t / 0.38)
                * (1.0 + 0.3 * sin(TAU * 9.0 * t + ph[0]) + 0.25 * sin(TAU * 13.7 * t + ph[1])))
    deb = zeros(n)
    for _ in range(26):
        t0 = rng.uniform(0.08, 0.95)
        g = lp(burst(secs(0.015), rng, 0.002), rng.uniform(1200.0, 3500.0))
        mix_into(deb, g, t0, rng.uniform(0.3, 1.0) * exp(-t0 / 0.3))
    out = layers(n, (punch, 0.8), (sub, 0.08), (crack, 0.75), (body, 1.2), (boom, 1.0), (rum, 0.65),
                 (deb[:n], 0.10))
    return hp(lp(drive(out, 1.6), 9000.0), 45.0)


# ============================================================================= interface
@sound("ui_click", "ui", "Tactile button press blip", (0.03, 0.12), target=-22.0, fades=(0.0003, 0.02))
def ui_click(rng):
    n = secs(0.07)
    blip = tone(n, eseg([(0, 1500), (0.02, 900), (0.07, 880)]), ar(0.0008, 0.012),
                harmonics=((1, 1.0), (2.4, 0.25)))
    tok = tone(n, eseg([(0, 520), (0.02, 380)]), ar(0.0008, 0.010))
    click = bp(burst(n, rng, 0.0012), 3500.0, 1.0)
    return layers(n, (blip, 1.0), (tok, 0.5), (click, 0.25))


@sound("ui_hover", "ui", "Soft high hover blip", (0.03, 0.1), target=-26.0, fades=(0.002, 0.02))
def ui_hover(rng):
    n = secs(0.06)
    blip = tone(n, eseg([(0, 1850), (0.06, 2150)]),
                lambda t: sin(math.pi * min(1.0, t / 0.055)) ** 2, harmonics=((1, 1.0), (2, 0.18)))
    air = shape(bp(white(n, rng), 5000.0, 1.5), lambda t: sin(math.pi * min(1.0, t / 0.05)) ** 2)
    return layers(n, (blip, 1.0), (air, 0.06))


@sound("ui_back", "ui", "Descending two-step back or cancel blip", (0.08, 0.2), target=-22.0,
       fades=(0.0005, 0.03))
def ui_back(rng):
    n = secs(0.15)
    a = tone(n, 880.0, ar(0.001, 0.02), harmonics=((1, 1.0), (2, 0.2)))
    b = shape(tone(n, eseg([(0.055, 620), (0.15, 560)]), lambda t: 1.0, harmonics=((1, 1.0), (2, 0.25))),
              lambda t: ar(0.0015, 0.03)(t - 0.055))
    tok = tone(n, eseg([(0, 420), (0.02, 300)]), ar(0.0008, 0.012))
    click = bp(burst(n, rng, 0.0012), 2800.0, 1.0)
    return layers(n, (a, 0.9), (b, 1.0), (tok, 0.45), (click, 0.2))


@sound("score_tick", "ui", "Very short tick for a counting-up score", (0.015, 0.06), target=-25.0,
       fades=(0.0002, 0.01))
def score_tick(rng):
    n = secs(0.035)
    tik = tone(n, eseg([(0, 2500), (0.01, 1900), (0.035, 1850)]), ar(0.0004, 0.005),
               harmonics=((1, 1.0), (2.0, 0.2)))
    tok = tone(n, 1150.0, ar(0.0004, 0.006))
    click = bp(burst(n, rng, 0.0008), 4200.0, 1.2)
    return layers(n, (tik, 1.0), (tok, 0.5), (click, 0.3))


def _chime(rng, f, dur, bright=1.0):
    n = secs(dur)
    sc = (1046.5 / f) ** 0.4
    modes = []
    for r, a, tau in ((1.0, 1.0, 0.30), (2.0, 0.30, 0.18), (3.01, 0.14, 0.11), (4.17, 0.10, 0.07),
                      (5.43, 0.05, 0.045), (6.8, 0.03, 0.03)):
        if f * r > 15000.0:
            continue
        g = a if r == 1.0 else a * bright
        modes.append((f * r, g, tau * sc))
        modes.append((f * r * (1.0 + rng.uniform(0.001, 0.003)), g * 0.6, tau * sc))
    tick = bp(burst(n, rng, 0.0015), min(9000.0, f * 4.0), 1.2)
    return layers(n, (modal(n, modes), 1.0), (tick, 0.06))


def _star(rng, grace=784.0, main=1046.5, extra=(), sparks=6):
    out = zeros(secs(0.78))
    mix_into(out, _chime(rng, grace, 0.45), 0.0, 0.5)
    mix_into(out, _chime(rng, main, 0.70), 0.075, 1.0)
    for k, f in enumerate(extra):
        mix_into(out, _chime(rng, f, 0.55), 0.15 + 0.07 * k, 0.8)
    pool = [main * 2.0, main * 3.0, main * 4.0, grace * 4.0]
    for _ in range(sparks):
        t0 = rng.uniform(0.10, 0.5)
        f = rng.choice(pool) * (1.0 + rng.uniform(-0.004, 0.004))
        while f > 9000.0:
            f /= 2.0
        m = modal(secs(0.2), [(f, 1.0, 0.035), (f * 2.76, 0.2, 0.015)])
        mix_into(out, m, t0, rng.uniform(0.06, 0.16))
    out = fade(out[:secs(0.78)], 0.0, 0.2)
    return reverb(out, wet=0.32, room=0.55, damp=0.25, tail=0.32)


for _name, _args, _desc in (
        ("star_1", dict(grace=midi(79), main=midi(84), sparks=5), "First star chime (G5 to C6)"),
        ("star_2", dict(grace=midi(84), main=midi(88), sparks=7), "Second star chime (C6 to E6)"),
        ("star_3", dict(grace=midi(88), main=midi(91), extra=(midi(96),), sparks=10),
         "Third star chime (E6 to G6 to C7), most sparkle")):
    sound(_name, "ui", _desc, (0.6, 1.3), target=-18.0, fades=(0.0005, 0.25), gen_args=_args)(_star)


# ============================================================================= jingles
def _brass(f, dur, vel=1.0, vib=0.0):
    out = zeros(secs(dur))
    env = seg([(0, 0), (0.018, 1.0), (max(0.02, dur - 0.06), 0.85), (dur, 0.0)])
    for det in (1.0, 1.0032, 0.9976):
        def pitch(t, det=det):
            return f * det * (1.0 - 0.025 * exp(-t / 0.02)) * (1.0 + vib * sin(TAU * 5.6 * t) * min(1.0, t / 0.3))

        def forms(t):
            c = 800.0 + 3600.0 * vel * (1.0 - exp(-t / 0.035)) * (0.72 + 0.28 * exp(-t / 0.4))
            return [(c, 1.4)]

        v = voice(dur, pitch, forms, env, tilt=1.0, maxf=7000.0)
        for i in range(len(out)):
            out[i] += v[i]
    return out


@sound("level_win", "jingle", "Short cheerful fanfare", (2.0, 3.0), fades=(0.002, 0.35))
def level_win(rng):
    out = zeros(secs(2.2))
    s = 0.11
    melody = ((0 * s, 0.10, 67), (1 * s, 0.10, 72), (2 * s, 0.10, 76), (3 * s, 0.30, 79),
              (6 * s, 0.10, 76), (7 * s, 0.10, 79), (8 * s, 1.25, 84))
    for t0, d, m in melody:
        last = d > 1.0
        mix_into(out, norm_peak(_brass(midi(m), d, 1.0, 0.006 if last else 0.0)), t0, 1.0)
        mix_into(out, _chime(rng, midi(m + 12), min(0.6, d + 0.25)), t0, 0.28)
    for t0, d, chord in ((3 * s, 0.30, (60, 64, 67)), (8 * s, 1.25, (60, 64, 67, 72, 76))):
        for m in chord:
            mix_into(out, norm_peak(_brass(midi(m), d, 0.6, 0.004 if d > 1.0 else 0.0)), t0, 0.30)
    for t0, d, m in ((3 * s, 0.30, 48), (8 * s, 1.2, 48), (8 * s, 1.2, 36)):
        b = tone(secs(d), midi(m), seg([(0, 0), (0.015, 1), (d - 0.08, 0.8), (d, 0)]),
                 harmonics=((1, 1.0), (2, 0.45), (3, 0.2), (4, 0.08)))
        mix_into(out, b, t0, 0.24 if m >= 48 else 0.14)
    for t0, g in ((3 * s, 0.3), (8 * s, 0.45)):
        timp = tone(secs(0.5), lambda t: 65.4 * (1.0 + 0.5 * exp(-t / 0.02)), ar(0.003, 0.16),
                    harmonics=((1, 1.0), (1.5, 0.3), (2.0, 0.2)))
        mix_into(out, timp, t0, g)
    cym = shape(hp(white(secs(0.9), rng), 6000.0), ar(0.004, 0.22))
    mix_into(out, lp(cym, 11000.0), 8 * s, 0.10)
    for _ in range(12):
        t0 = rng.uniform(8 * s + 0.05, 8 * s + 0.9)
        f = midi(rng.choice((96, 100, 103, 108)))
        m = modal(secs(0.2), [(f, 1.0, 0.04), (f * 2.76, 0.2, 0.015)])
        mix_into(out, m, t0, rng.uniform(0.03, 0.08))
    out = fade(out[:secs(2.2)], 0.0, 0.08)
    out = reverb(drive(gain(out, 0.5), 1.0), wet=0.28, room=0.6, damp=0.3, tail=0.6)
    return out


@sound("level_fail", "jingle", "Short comedic descending wah-wah", (1.8, 2.4), fades=(0.002, 0.2))
def level_fail(rng):
    out = zeros(secs(1.9))
    notes = ((0.0, 0.31, 293.66, False), (0.36, 0.31, 277.18, False), (0.72, 0.31, 261.63, False),
             (1.08, 0.82, 246.94, True))
    for t0, d, f, last in notes:
        if last:
            glide = sseg([(0, 1.0), (0.28, 1.0), (d, 0.82)])

            def pitch(t, f=f, d=d, glide=glide):
                return f * glide(t) * (1.0 + 0.03 * sin(TAU * (5.6 - 1.2 * t / d) * t) * min(1.0, t / 0.25))

            cut = eseg([(0, 380), (0.16, 2100), (0.45, 1000), (d, 330)])
        else:
            def pitch(t, f=f, d=d):
                return f * (1.0 - 0.025 * (t / d) ** 2) * (1.0 - 0.03 * exp(-t / 0.015))

            cut = eseg([(0, 380), (0.35 * d, 2000), (d, 380)])
        env = seg([(0, 0), (0.03, 1.0), (0.6 * d, 0.8), (d, 0.0)])
        v = voice(d, pitch, lambda t, cut=cut: [(cut(t), 3.2)], env, tilt=1.0, maxf=6000.0)
        low = voice(d, lambda t, pitch=pitch: 0.5 * pitch(t),
                    lambda t, cut=cut: [(0.45 * cut(t) + 150.0, 1.5)], env, tilt=1.1, maxf=3000.0)
        air = shape(svf(white(secs(d), rng), cut, 2.0, "bp"), env)
        note = layers(secs(d), (v, 1.0), (low, 0.25), (air, 0.035))
        mix_into(out, note, t0, 1.0)
    out = fade(out[:secs(1.9)], 0.0, 0.05)
    return reverb(drive(gain(out, 0.6), 1.2), wet=0.2, room=0.5, damp=0.4, tail=0.3)


# ============================================================================= ambience
def _bird_warble(rng, base, count=5):
    out = zeros(secs(count * 0.115 + 0.1))
    for k in range(count):
        r1, r2, r3 = rng.uniform(0.85, 1.0), rng.uniform(1.15, 1.4), rng.uniform(0.95, 1.15)
        c = chirp(rng.uniform(0.06, 0.085), sseg([(0, base * r1), (0.03, base * r2), (0.075, base * r3)]),
                  1.0, 0.12)
        mix_into(out, c, k * 0.115 + rng.uniform(-0.008, 0.008) + 0.01, rng.uniform(0.6, 1.0))
    return out


def _bird_teeoo(rng, base):
    out = zeros(secs(0.5))
    mix_into(out, chirp(0.14, eseg([(0, base * 1.02), (0.14, base * 0.94)]), 1.0, 0.1), 0.0)
    mix_into(out, chirp(0.22, lambda t: base * 0.76 * (1.0 + 0.012 * sin(TAU * 27.0 * t)), 0.9, 0.1), 0.19)
    return out


def _bird_trill(rng, base, count=9):
    out = zeros(secs(count * 0.05 + 0.1))
    for k in range(count):
        c = chirp(0.032, eseg([(0, base * 0.92), (0.032, base * 1.07)]), 1.0, 0.08)
        mix_into(out, c, k * 0.048, 1.0 - 0.07 * k)
    return out


@sound("ambient_meadow", "ambience", "Gentle outdoor bed: soft wind and occasional bird chirps",
       (12.0, 16.0), loop=True, target=-26.0)
def ambient_meadow(rng):
    T = 14.0
    L = secs(T)
    X = secs(2.0)
    n = L + X
    p = [rng.uniform(0, TAU) for _ in range(8)]
    wind = svf(hp(pink(n, rng), 170.0),
               lambda t: 640.0 + 230.0 * sin(TAU * t / T + p[0]) + 120.0 * sin(TAU * 3 * t / T + p[1]),
               0.8, "lp")
    wind = hp(wind, 110.0)
    wind = shape(nrms(wind), lambda t: 0.75 + 0.2 * sin(TAU * 2 * t / T + p[2]) + 0.1 * sin(TAU * 5 * t / T + p[3]))
    grass = svf(white(n, rng), lambda t: 3400.0 * (1.0 + 0.2 * sin(TAU * 2 * t / T + p[4])), 0.7, "bp")
    grass = shape(nrms(grass),
                  lambda t: 0.10 * (0.5 + 0.5 * sin(TAU * t / T + p[5])) ** 2
                  + 0.05 * (0.5 + 0.5 * sin(TAU * 4 * t / T + p[6])) ** 2)
    bed = xfade_loop([wind[i] + grass[i] for i in range(n)], L, X)
    birds = zeros(L)
    mix_wrap(birds, _bird_warble(rng, 4100.0, 5), 1.8, 0.065)
    mix_wrap(birds, _bird_teeoo(rng, 3250.0), 4.9, 0.058)
    mix_wrap(birds, _bird_warble(rng, 4700.0, 4), 7.6, 0.034)
    mix_wrap(birds, _bird_teeoo(rng, 3400.0), 8.9, 0.028)
    mix_wrap(birds, _bird_trill(rng, 5600.0, 9), 10.7, 0.038)
    mix_wrap(birds, _bird_warble(rng, 3900.0, 3), 12.5, 0.044)
    birds = reverb_loop(birds, wet=0.7, room=0.75, damp=0.45, warm=3.0)
    return [bed[i] + birds[i] for i in range(L)]


# ============================================================================= music (stretch goal)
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


@sound("music_loop", "music", "Cheerful plucked-string loop, C major, 110 bpm, 12 bars",
       (20.0, 30.0), loop=True, target=-21.0)
def music_loop(rng):
    beat = 60.0 / 110.0
    e = beat / 2.0
    bar = 4.0 * beat
    L = secs(len(_PROGRESSION) * bar)
    swing = 0.06 * beat
    pre = 0.03   # the loop starts just before the downbeat so the seam is not on a note attack
    buf = zeros(L)

    def at(b, eighth):
        return pre + b * bar + eighth * e + (swing if eighth % 2 == 1 else 0.0)

    for b, chord in enumerate(_PROGRESSION):
        arp, root, fifth = _CHORDS[chord]
        # lead pluck
        for start, length, m in _MELODY[b]:
            vel = (1.0 if start % 4 == 0 else 0.86 if start % 2 == 0 else 0.76) + rng.uniform(-0.05, 0.05)
            d = min(length * e + 0.7, 1.7)
            p = pluck(midi(m), d, rng, t60=2.0, bright=0.45, soft=0.34 + 0.25 * (1.0 - vel), pick=0.21)
            mix_wrap(buf, fade(p, 0.0004, 0.12), at(b, start) + rng.uniform(-0.003, 0.003), 0.62 * vel)
            if 4 <= b < 8:
                mix_wrap(buf, fade(_chime(rng, midi(m + 12), 0.5, 0.6), 0.0, 0.1), at(b, start), 0.05 * vel)
        # soft arpeggio
        for k, m in enumerate(arp):
            vel = (0.9 if k % 4 == 0 else 0.7) + rng.uniform(-0.06, 0.06)
            p = pluck(midi(m), 1.0, rng, t60=1.3, bright=0.5, soft=0.6, pick=0.3)
            mix_wrap(buf, fade(p, 0.0004, 0.15), at(b, k) + rng.uniform(-0.004, 0.004), 0.20 * vel)
        # bass
        for k, m, g, d in ((0, root, 1.0, 0.55), (4, fifth, 0.85, 0.5), (7, root, 0.6, 0.3)):
            t_b = tone(secs(d), midi(m), ar(0.008, 0.26), harmonics=((1, 1.0), (2, 0.5), (3, 0.2)))
            mix_wrap(buf, fade(t_b, 0.0, 0.06), at(b, k), 0.19 * g)
        # percussion: soft kick, rim, shaker
        for k in (0, 4):
            kick = tone(secs(0.25), lambda t: 50.0 + 90.0 * exp(-t / 0.02), ar(0.002, 0.07))
            mix_wrap(buf, fade(kick, 0.0, 0.05), at(b, k), 0.12)
        for k in (2, 6):
            rim = _wood_hit(rng, 950.0, 0.09, 1.0)
            mix_wrap(buf, fade(rim, 0.0, 0.02), at(b, k), 0.07)
        for k in range(8):
            sh = shape(lp(hp(white(secs(0.09), rng), 6500.0), 12000.0), ar(0.004, 0.018))
            mix_wrap(buf, sh, at(b, k), (0.05 if k % 2 else 0.028) * rng.uniform(0.8, 1.2))
    return reverb_loop(buf, wet=0.2, room=0.5, damp=0.4, warm=3.0)
