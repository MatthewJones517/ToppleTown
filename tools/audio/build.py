#!/usr/bin/env python3
"""Rebuild every game sound deterministically.

    python tools/audio/build.py            # render all, encode OGG, write manifest, verify
    python tools/audio/build.py --only poof,explosion --no-verify
    python tools/audio/build.py --install  # as the first line, then copy the OGGs into assets/audio
    python tools/audio/build.py --check    # build nothing: does assets/audio still match out/ogg?

Outputs: out/wav/*.wav (16 bit masters), out/ogg/*.ogg (Vorbis q5 mono 44.1 kHz),
out/manifest.json, and via verify.py out/report.json, out/report.md, out/spectrograms/*.png
Standard library + ffmpeg only.

The game does not load out/ (git ignores it): it loads the copies in assets/audio, and those are
what gets committed. --install makes that copy, and only after the verification has passed; with
--only it copies just the sounds named, because only those were rebuilt and verified. It never
deletes anything from assets/audio. --check rebuilds and copies nothing: it compares every sound
(or the --only ones) in out/ogg with assets/audio byte for byte, lists the ones that differ or
are missing, and exits 1 if there are any. Run it before committing a change to a sound.
"""
import argparse
import array
import concurrent.futures
import filecmp
import json
import math
import os
import shutil
import subprocess
import sys
import time
import wave

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)

from dsp import SEED, SR, db, dc_block, fade, gain, peak, rng_for, to_db  # noqa: E402
from loudness import integrated, momentary_max  # noqa: E402
from sounds import SOUNDS  # noqa: E402

OUT = os.path.join(HERE, "out")
WAV_DIR = os.path.join(OUT, "wav")
OGG_DIR = os.path.join(OUT, "ogg")
INSTALL_DIR = os.path.join(os.path.dirname(os.path.dirname(HERE)), "assets", "audio")   # what the game loads
WAV_CEILING_DB = -1.5   # sample peak ceiling of the masters
OGG_CEILING_DB = -1.0   # decoded peak ceiling of the lossy files
OGG_QUALITY = "5"


def write_wav(path, x):
    pcm = array.array("h", (int(round(max(-1.0, min(1.0, s)) * 32767.0)) for s in x))
    if sys.byteorder != "little":
        pcm.byteswap()
    with wave.open(path, "wb") as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(SR)
        w.writeframes(pcm.tobytes())


def encode_ogg(wav, ogg, dur):
    # Short files get small Ogg pages: when all audio sits in one page the end-trim position is
    # ambiguous and decoders disagree on the sample count (ffmpeg drops or adds ~128 samples).
    page_us = "10000" if dur < 0.5 else "50000" if dur < 3.0 else "250000"
    subprocess.run(["ffmpeg", "-y", "-hide_banner", "-loglevel", "error", "-i", wav,
                    "-map_metadata", "-1", "-fflags", "+bitexact", "-flags:a", "+bitexact",
                    "-ac", "1", "-ar", str(SR), "-c:a", "libvorbis", "-q:a", OGG_QUALITY,
                    "-page_duration", page_us, ogg],
                   check=True)


def decode_float(path):
    raw = subprocess.run(["ffmpeg", "-hide_banner", "-loglevel", "error", "-i", path,
                          "-f", "f32le", "-c:a", "pcm_f32le", "-ac", "1", "-"],
                         check=True, stdout=subprocess.PIPE).stdout
    a = array.array("f")
    a.frombytes(raw)
    if sys.byteorder != "little":
        a.byteswap()
    return a


def remove_mean_windowed(x, fin, fout):
    """Make the one-shot exactly zero mean without disturbing its zero end points."""
    w = fade([1.0] * len(x), fin, fout)
    sw = sum(w)
    if sw <= 0:
        return x
    m = sum(x) / sw
    return [x[i] - m * w[i] for i in range(len(x))]


def soft_limit(x, ceiling, knee=0.5):
    """Transparent below knee*ceiling, tanh shaped above, never exceeds ceiling."""
    t = ceiling * knee
    r = ceiling - t
    th = math.tanh
    out = [0.0] * len(x)
    for i, v in enumerate(x):
        a = v if v >= 0 else -v
        if a > t:
            a = t + r * th((a - t) / r)
            v = a if v >= 0 else -a
        out[i] = v
    return out


def render(name):
    t_start = time.time()
    spec = SOUNDS[name]
    x = spec["fn"](rng_for(name), **spec["args"])
    if spec["loop"]:
        m = sum(x) / len(x)
        x = [s - m for s in x]
    else:
        fin, fout = spec["fades"]
        x = fade(dc_block(x), fin, fout)
        x = remove_mean_windowed(x, max(fin, 0.002), fout)
    if len(x) >= SR:
        metric = "integrated"
        loud = integrated(x + x if spec["loop"] else x)
    else:
        metric = "momentary_max"
        loud = momentary_max(x)
    measure = (lambda s: integrated(s + s if spec["loop"] else s)) if metric == "integrated" else momentary_max
    g = db(spec["target"] - loud)
    pk = peak(x)
    limited = False
    squash_db = 0.0
    ceiling = db(WAV_CEILING_DB)
    if pk * g > ceiling:
        limited = True
        g_lim = ceiling / pk
        if spec["squash"] > 0:
            # Peak limited: recover loudness with a soft limiter, at most spec["squash"] dB of drive.
            lo, hi = g_lim, min(g, g_lim * db(spec["squash"]))
            if measure(soft_limit(gain(x, hi), ceiling)) > spec["target"]:
                for _ in range(12):
                    mid = math.sqrt(lo * hi)
                    if measure(soft_limit(gain(x, mid), ceiling)) > spec["target"]:
                        hi = mid
                    else:
                        lo = mid
            squash_db = to_db(hi / g_lim)
            x = soft_limit(gain(x, hi), ceiling)
            x = remove_mean_windowed(x, max(spec["fades"][0], 0.002), spec["fades"][1])
            limited = abs(measure(x) - spec["target"]) > 0.2
        else:
            x = gain(x, g_lim)
    else:
        x = gain(x, g)
    loud = measure(x)
    g = 1.0
    wav = os.path.join(WAV_DIR, name + ".wav")
    ogg = os.path.join(OGG_DIR, name + ".ogg")
    ogg_peak = 0.0
    for _ in range(5):
        write_wav(wav, x)
        encode_ogg(wav, ogg, len(x) / SR)
        dec = decode_float(ogg)
        ogg_peak = max(max(dec), -min(dec))
        if to_db(ogg_peak) <= OGG_CEILING_DB:
            break
        k = db(OGG_CEILING_DB - 0.1) / ogg_peak
        x = gain(x, k)
        g *= k
        limited = True
    return dict(
        name=name, category=spec["category"], description=spec["desc"], loop=spec["loop"],
        wav="wav/%s.wav" % name, ogg="ogg/%s.ogg" % name,
        sample_rate=SR, channels=1, samples=len(x), duration_s=round(len(x) / SR, 4),
        spec_duration_s=list(spec["dur"]),
        peak_dbfs=round(to_db(peak(x)), 2), ogg_peak_dbfs=round(to_db(ogg_peak), 2),
        loudness_lufs=round(loud + to_db(g), 2), loudness_metric=metric,
        target_lufs=spec["target"], peak_limited=limited, soft_limit_drive_db=round(squash_db, 2),
        ogg_bytes=os.path.getsize(ogg), render_s=round(time.time() - t_start, 2))


def differing_files(src_dir, dst_dir, names):
    """Compare the files called names in src_dir with their copies in dst_dir, byte for byte.

    Returns [(name, what is wrong)] for the ones that are not identical; empty when all match.
    """
    bad = []
    for n in names:
        src, dst = os.path.join(src_dir, n), os.path.join(dst_dir, n)
        if not os.path.isfile(src):
            bad.append((n, "not built: no such file in %s" % src_dir))
        elif not os.path.isfile(dst):
            bad.append((n, "missing from %s" % dst_dir))
        elif not filecmp.cmp(src, dst, shallow=False):
            bad.append((n, "differs"))
    return bad


def install_files(src_dir, dst_dir, names):
    """Make the files called names in dst_dir identical to those in src_dir.

    Every other file in dst_dir is left alone, and so is a copy that is already identical.
    Returns the names that had to be written.
    """
    os.makedirs(dst_dir, exist_ok=True)
    written = [n for n, _ in differing_files(src_dir, dst_dir, names)]
    for n in written:
        shutil.copyfile(os.path.join(src_dir, n), os.path.join(dst_dir, n))
    return written


def check(names):
    """The --check run: 0 when assets/audio holds exactly what out/ogg holds for these sounds."""
    if not os.path.isdir(OGG_DIR):
        print("check: %s does not exist, so there is nothing to compare: build first "
              "(python tools/audio/build.py)" % OGG_DIR)
        return 1
    bad = differing_files(OGG_DIR, INSTALL_DIR, [n + ".ogg" for n in names])
    for n, why in bad:
        print("  %-24s %s" % (n, why))
    if bad:
        print("check: %d of %d sounds in %s do not match %s (python tools/audio/build.py --install "
              "rebuilds, verifies and copies them)" % (len(bad), len(names), INSTALL_DIR, OGG_DIR))
        return 1
    print("check: all %d sounds in %s match %s" % (len(names), INSTALL_DIR, OGG_DIR))
    return 0


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--only", help="comma separated sound names (their manifest entries are updated)")
    ap.add_argument("--jobs", type=int, default=max(1, (os.cpu_count() or 2) - 1))
    ap.add_argument("--no-verify", action="store_true")
    ap.add_argument("--install", action="store_true",
                    help="after the verification passes, copy the built OGGs into assets/audio")
    ap.add_argument("--check", action="store_true",
                    help="build nothing: compare out/ogg with assets/audio and exit 1 on any difference")
    args = ap.parse_args()
    if args.install and args.no_verify:
        ap.error("--install copies only verified sounds, so it cannot be used with --no-verify")
    if args.check and (args.install or args.no_verify):
        ap.error("--check builds and copies nothing: use it alone or with --only")
    names = list(SOUNDS)
    if args.only:
        names = [n for n in args.only.split(",") if n]
        missing = [n for n in names if n not in SOUNDS]
        if missing:
            sys.exit("unknown sounds: %s" % ", ".join(missing))
    if args.check:
        sys.exit(check(names))
    os.makedirs(WAV_DIR, exist_ok=True)
    os.makedirs(OGG_DIR, exist_ok=True)
    t0 = time.time()
    results = {}
    order = sorted(names, key=lambda n: -SOUNDS[n]["dur"][1])
    with concurrent.futures.ProcessPoolExecutor(max_workers=args.jobs) as pool:
        futs = {pool.submit(render, n): n for n in order}
        for f in concurrent.futures.as_completed(futs):
            r = f.result()
            results[r["name"]] = r
            print("  %-20s %6.2fs  peak %6.2f dBFS  %7.2f LUFS (%s)%s  [%.1fs]" % (
                r["name"], r["duration_s"], r["peak_dbfs"], r["loudness_lufs"],
                "I" if r["loudness_metric"] == "integrated" else "Mmax",
                "  peak-limited" if r["peak_limited"] else "", r["render_s"]), flush=True)
    print("rendered %d sounds in %.1fs" % (len(results), time.time() - t0))
    manifest_path = os.path.join(OUT, "manifest.json")
    previous = {}
    if args.only and os.path.exists(manifest_path):
        with open(manifest_path, encoding="utf-8") as f:
            previous = {s["name"]: s for s in json.load(f)["sounds"]}
    if not args.only or previous:
        sounds = []
        for n in SOUNDS:
            if n in results:
                r = dict(results[n])
                r.pop("render_s")
            elif n in previous:
                r = previous[n]
            else:
                continue
            sounds.append(r)
        groups = {}
        for n in (s["name"] for s in sounds):
            base, _, tail = n.rpartition("_")
            if tail.isdigit() and base != "star":   # star_1..3 are a sequence, not random variations
                groups.setdefault(base, []).append(n)
        manifest = dict(
            generator="tools/audio/build.py", seed=SEED, sample_rate=SR, channels=1,
            ogg_codec="vorbis q%s" % OGG_QUALITY,
            loudness_note="loudness_lufs is BS.1770 integrated loudness for sounds of 1 s or more, "
                          "and maximum momentary loudness (400 ms window) for shorter one-shots",
            variation_groups=groups, total_ogg_bytes=sum(s["ogg_bytes"] for s in sounds), sounds=sounds)
        with open(manifest_path, "w", encoding="utf-8", newline="\n") as f:
            json.dump(manifest, f, indent=2)
            f.write("\n")
        print("wrote manifest.json (%d sounds, %.1f KB of OGG)" % (len(sounds), manifest["total_ogg_bytes"] / 1024.0))
    if not args.no_verify:
        cmd = [sys.executable, os.path.join(HERE, "verify.py")]
        if args.only:
            cmd += ["--only", args.only]
        code = subprocess.call(cmd)
        if code:
            sys.exit(code)
    if args.install:
        written = install_files(OGG_DIR, INSTALL_DIR, [n + ".ogg" for n in names])
        print("installed %d sounds in %s (%d changed)" % (len(names), INSTALL_DIR, len(written)))


if __name__ == "__main__":
    main()
