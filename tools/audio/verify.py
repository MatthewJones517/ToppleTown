#!/usr/bin/env python3
"""Measure and sanity check the built sounds with ffmpeg (independent of the synth code).

    python tools/audio/verify.py [--only a,b] [--no-spectrograms]

Checks per file: container/codec/rate/channels, duration within spec, peak <= -1 dBFS, no samples
at full scale, DC offset, loudness (ffmpeg ebur128) against the Python normaliser, WAV/OGG sample
count equality, and for loops value/slope continuity across the loop point (WAV and decoded OGG).
Writes out/report.json, out/report.md and spectrogram PNGs. Exit code 1 if any check fails.
"""
import argparse
import array
import concurrent.futures
import json
import math
import os
import re
import subprocess
import sys
import wave

HERE = os.path.dirname(os.path.abspath(__file__))
OUT = os.path.join(HERE, "out")
SPEC_DIR = os.path.join(OUT, "spectrograms")


def run(cmd, binary=False):
    p = subprocess.run(cmd, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    if p.returncode != 0:
        raise RuntimeError("command failed: %s\n%s" % (" ".join(cmd), p.stderr.decode("utf-8", "replace")))
    return (p.stdout if binary else p.stdout.decode("utf-8", "replace")), p.stderr.decode("utf-8", "replace")


def probe(path):
    out, _ = run(["ffprobe", "-v", "error", "-select_streams", "a:0", "-show_entries",
                  "stream=codec_name,sample_rate,channels,sample_fmt:format=duration,format_name",
                  "-of", "json", path])
    j = json.loads(out)
    s = j["streams"][0]
    return dict(codec=s["codec_name"], sample_rate=int(s["sample_rate"]), channels=int(s["channels"]),
                container=j["format"]["format_name"], duration=float(j["format"]["duration"]))


def astats(path):
    _, err = run(["ffmpeg", "-hide_banner", "-nostats", "-i", path, "-af", "astats=measure_perchannel=none",
                  "-f", "null", "-"])
    res = {}
    for key, pat in (("dc", r"DC offset:\s*(-?[\d.eE+-]+)"), ("peak_db", r"Peak level dB:\s*(-?[\d.]+|-inf)"),
                     ("rms_db", r"RMS level dB:\s*(-?[\d.]+|-inf)"), ("samples", r"Number of samples:\s*(\d+)")):
        m = re.findall(pat, err)
        res[key] = float(m[-1]) if m else None
    return res


def ebur(path, pad):
    af = "ebur128"
    if pad:
        af = "adelay=400:all=1,apad=pad_dur=0.5," + af
    _, err = run(["ffmpeg", "-hide_banner", "-nostats", "-i", path, "-af", af, "-f", "null", "-"])
    ms = [float(v) for v in re.findall(r"\bM:\s*(-?[\d.]+)", err)]
    summary = err[err.rfind("Summary:"):] if "Summary:" in err else ""
    m = re.search(r"I:\s*(-?[\d.]+)\s*LUFS", summary)
    return (float(m.group(1)) if m else None), (max(ms) if ms else None)


# one-shots that swell to their end by design (they finish on a short fade, not a decay)
CRESCENDO = ("sling_stretch", "villager_scared_2")
BANDS = (("sub", 0, 120), ("low", 120, 500), ("mid", 500, 2000), ("himid", 2000, 6000), ("high", 6000, 0))


def band_shares(path):
    """Fraction of signal energy per band (4th order crossovers via ffmpeg), for timbre sanity checks."""
    energy = []
    for _, lo, hi in BANDS:
        chain = []
        if lo:
            chain += ["highpass=f=%d:poles=2" % lo] * 2
        if hi:
            chain += ["lowpass=f=%d:poles=2" % hi] * 2
        chain.append("astats=measure_perchannel=none")
        _, err = run(["ffmpeg", "-hide_banner", "-nostats", "-i", path, "-af", ",".join(chain), "-f", "null", "-"])
        m = re.findall(r"RMS level dB:\s*(-?[\d.]+|-inf)", err)
        v = m[-1] if m else "-inf"
        energy.append(0.0 if v == "-inf" else 10.0 ** (float(v) / 10.0))
    total = sum(energy) or 1.0
    return {b[0]: round(e / total, 4) for b, e in zip(BANDS, energy)}


def envelope_stats(x):
    """Attack time (ms until half of peak is first reached) and how far the last tenth of the
    file sits below its loudest tenth."""
    pk = max(max(x), -min(x)) or 1
    attack = next(i for i, v in enumerate(x) if abs(v) >= 0.5 * pk) / 44.1
    k = max(1, len(x) // 10)

    def rms_db(seg):
        ms = sum(v * v for v in seg) / len(seg)
        return -120.0 if ms <= 0 else 10.0 * math.log10(ms)

    tenths = [rms_db(x[i * k:(i + 1) * k]) for i in range(10)]
    return round(attack, 2), round(max(tenths) - tenths[-1], 1)


def read_wav(path):
    with wave.open(path, "rb") as w:
        assert w.getsampwidth() == 2
        a = array.array("h")
        a.frombytes(w.readframes(w.getnframes()))
    if sys.byteorder != "little":
        a.byteswap()
    return a


def decode_float(path):
    raw, _ = run(["ffmpeg", "-hide_banner", "-loglevel", "error", "-i", path, "-f", "f32le",
                  "-c:a", "pcm_f32le", "-ac", "1", "-"], binary=True)
    a = array.array("f")
    a.frombytes(raw)
    if sys.byteorder != "little":
        a.byteswap()
    return a


def seam(x):
    """Loop point continuity: the wrap-around step and curvature against the file's own statistics."""
    n = len(x)
    scale = max(max(x), -min(x)) or 1.0
    d1 = sorted(abs(x[i + 1] - x[i]) for i in range(n - 1))
    d2 = sorted(abs(x[i + 1] - 2 * x[i] + x[i - 1]) for i in range(1, n - 1))
    jump = abs(x[0] - x[-1])
    curve = max(abs(x[1] - 2 * x[0] + x[-1]), abs(x[0] - 2 * x[-1] + x[-2]))

    def pct(sorted_vals, v):
        lo, hi = 0, len(sorted_vals)
        while lo < hi:
            mid = (lo + hi) // 2
            if sorted_vals[mid] < v:
                lo = mid + 1
            else:
                hi = mid
        return 100.0 * lo / len(sorted_vals)

    return dict(jump=jump / scale, jump_percentile=round(pct(d1, jump), 2), max_step=d1[-1] / scale,
                median_step=d1[len(d1) // 2] / scale,
                curve=curve / scale, curve_percentile=round(pct(d2, curve), 2), max_curve=d2[-1] / scale)


def spectrograms(s, dur):
    name = s["name"]
    wav = os.path.join(OUT, s["wav"])
    pre = []
    if dur < 0.2:
        pre = ["apad=pad_dur=%.3f" % (0.2 - dur)]
    chain = ",".join(pre + ["showspectrumpic=s=900x420:legend=1:fscale=log:drange=96:win_func=hann"])
    run(["ffmpeg", "-y", "-hide_banner", "-loglevel", "error", "-i", wav, "-lavfi", chain,
         os.path.join(SPEC_DIR, name + ".png")])
    run(["ffmpeg", "-y", "-hide_banner", "-loglevel", "error", "-i", wav, "-lavfi",
         "showwavespic=s=900x160:colors=0x30c0ff:scale=lin", "-frames:v", "1",
         os.path.join(SPEC_DIR, name + "_wave.png")])
    if s["loop"]:
        half = min(0.6, dur / 2)
        for kind, src in (("wav", wav), ("ogg", os.path.join(OUT, s["ogg"]))):
            chain = "atrim=start=%.4f:end=%.4f,asetpts=PTS-STARTPTS,showspectrumpic=s=900x420:legend=1:drange=96:win_func=hann" % (
                dur - half, dur + half)
            run(["ffmpeg", "-y", "-hide_banner", "-loglevel", "error", "-stream_loop", "1", "-i", src,
                 "-lavfi", chain, os.path.join(SPEC_DIR, "%s_seam_%s.png" % (name, kind))])


def check(s, do_spec):
    fails = []
    warns = []
    row = dict(name=s["name"], loop=s["loop"])
    wav = os.path.join(OUT, s["wav"])
    ogg = os.path.join(OUT, s["ogg"])
    pw, po = probe(wav), probe(ogg)
    if (pw["codec"], pw["sample_rate"], pw["channels"]) != ("pcm_s16le", 44100, 1):
        fails.append("wav format %s" % pw)
    if (po["codec"], po["sample_rate"], po["channels"], po["container"]) != ("vorbis", 44100, 1, "ogg"):
        fails.append("ogg format %s" % po)
    x = read_wav(wav)
    dur = len(x) / 44100.0
    lo, hi = s["spec_duration_s"]
    if not (lo <= dur <= hi):
        fails.append("duration %.3f outside %s" % (dur, s["spec_duration_s"]))
    aw, ao = astats(wav), astats(ogg)
    dec = decode_float(ogg)
    ogg_peak = max(max(dec), -min(dec))
    ogg_peak_db = 20 * math.log10(ogg_peak) if ogg_peak > 0 else -200.0
    if aw["peak_db"] is None or aw["peak_db"] > -1.0:
        fails.append("wav peak %s dBFS" % aw["peak_db"])
    if ogg_peak_db > -0.95:
        fails.append("ogg decoded peak %.2f dBFS" % ogg_peak_db)
    full = sum(1 for v in x if v >= 32767 or v <= -32768)
    if full:
        fails.append("%d full-scale samples" % full)
    if abs(aw["dc"]) > 0.001:
        fails.append("wav DC offset %g" % aw["dc"])
    if abs(ao["dc"]) > 0.002:
        fails.append("ogg DC offset %g" % ao["dc"])
    if len(dec) != len(x):
        fails.append("ogg has %d samples, wav %d" % (len(dec), len(x)))
    if not s["loop"]:
        if abs(x[0]) > 40 or abs(x[-1]) > 40:
            fails.append("one-shot does not start/end at silence (%d, %d)" % (x[0], x[-1]))
    long_enough = dur >= 1.0
    # integrated loudness is measured on the bare file (what "ffmpeg -af ebur128" reports);
    # momentary max is measured with silence around the one-shot so short sounds fill a window
    i_w, _ = ebur(wav, pad=False)
    i_o, _ = ebur(ogg, pad=False)
    _, m_w = ebur(wav, pad=not s["loop"])
    _, m_o = ebur(ogg, pad=not s["loop"])
    if dur < 0.4:
        i_w = i_o = None
    ff = i_w if long_enough else m_w
    ff_o = i_o if long_enough else m_o
    tol = 0.6 if long_enough else 1.6
    if ff is None or abs(ff - s["loudness_lufs"]) > tol:
        fails.append("ffmpeg loudness %s vs build %s" % (ff, s["loudness_lufs"]))
    if ff_o is not None and ff is not None and abs(ff_o - ff) > 1.0:
        warns.append("ogg loudness differs from wav by %.1f LU" % (ff_o - ff))
    if not s["peak_limited"] and abs(s["loudness_lufs"] - s["target_lufs"]) > 0.3:
        fails.append("missed loudness target")
    row.update(duration=round(dur, 3), peak_db=aw["peak_db"], ogg_peak_db=round(ogg_peak_db, 2),
               rms_db=aw["rms_db"], dc=aw["dc"], ogg_dc=ao["dc"],
               build_lufs=s["loudness_lufs"], metric=s["loudness_metric"], target=s["target_lufs"],
               ffmpeg_I=i_w, ffmpeg_Mmax=m_w, ffmpeg_ogg_I=i_o, ffmpeg_ogg_Mmax=m_o,
               peak_limited=s["peak_limited"], ogg_bytes=os.path.getsize(ogg), samples=len(x))
    bands = band_shares(wav)
    attack_ms, tail_drop = envelope_stats(x)
    row.update(bands=bands, attack_ms=attack_ms, tail_drop_db=tail_drop)
    name = s["name"]
    if not s["loop"] and tail_drop < 10.0 and name not in CRESCENDO:
        fails.append("tail does not decay (%.1f dB)" % tail_drop)
    if name.startswith(("impact_", "glass_", "explosion", "sling_release", "ui_click", "score_tick")) and attack_ms > 10.0:
        fails.append("no sharp transient (attack %.1f ms)" % attack_ms)
    if name.startswith("glass_") and bands["himid"] + bands["high"] < 0.6:
        fails.append("glass is not bright: %s" % bands)
    if name.startswith("impact_wood") and bands["low"] + bands["mid"] < 0.5:
        fails.append("wood is not mid/hollow: %s" % bands)
    if name.startswith("impact_stone") and bands["sub"] + bands["low"] + bands["mid"] < 0.7:
        fails.append("stone is not low/dense: %s" % bands)
    if name.startswith("impact_ground") and bands["sub"] + bands["low"] < 0.7:
        fails.append("ground thump is not low: %s" % bands)
    if name.startswith(("ambient", "music")) and bands["high"] > 0.05:
        fails.append("bed too bright: %s" % bands)
    if s["loop"]:
        sw = seam(x)
        so = seam(dec)
        row["seam_wav"] = sw
        row["seam_ogg"] = so
        if sw["jump"] > sw["max_step"] or sw["curve"] > sw["max_curve"]:
            fails.append("wav loop point discontinuity %s" % sw)
        if sw["jump_percentile"] > 99.9 or sw["curve_percentile"] > 99.9:
            fails.append("wav loop point is an outlier step %s" % sw)
        if so["jump"] > so["max_step"] or so["curve"] > so["max_curve"]:
            fails.append("ogg loop point discontinuity %s" % so)
        elif so["jump_percentile"] > 99.9 or so["curve_percentile"] > 99.9:
            warns.append("ogg loop point step is in the top 0.1%% (%s / %s)" % (so["jump_percentile"], so["curve_percentile"]))
    if do_spec:
        spectrograms(s, dur)
    row["fails"] = fails
    row["warnings"] = warns
    return row


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--only")
    ap.add_argument("--no-spectrograms", action="store_true")
    args = ap.parse_args()
    with open(os.path.join(OUT, "manifest.json"), encoding="utf-8") as f:
        manifest = json.load(f)
    sounds = manifest["sounds"]
    if args.only:
        want = set(args.only.split(","))
        sounds = [s for s in sounds if s["name"] in want]
    os.makedirs(SPEC_DIR, exist_ok=True)
    with concurrent.futures.ThreadPoolExecutor(max_workers=max(2, (os.cpu_count() or 4) - 1)) as pool:
        rows = list(pool.map(lambda s: check(s, not args.no_spectrograms), sounds))
    lines = ["| file | dur s | peak dBFS | ogg peak | loudness LUFS | metric | ffmpeg I | ffmpeg Mmax | RMS dB | DC | ogg KB | status |",
             "|---|---|---|---|---|---|---|---|---|---|---|---|"]
    bad = 0
    for r in rows:
        status = "ok" if not r["fails"] else "FAIL: " + "; ".join(r["fails"])
        if r["warnings"]:
            status += " (warn: %s)" % "; ".join(r["warnings"])
        bad += bool(r["fails"])
        lines.append("| %s | %.3f | %.2f | %.2f | %.1f | %s | %s | %s | %.1f | %.5f | %.1f | %s |" % (
            r["name"], r["duration"], r["peak_db"], r["ogg_peak_db"], r["build_lufs"],
            "I" if r["metric"] == "integrated" else "Mmax", r["ffmpeg_I"], r["ffmpeg_Mmax"],
            r["rms_db"], r["dc"], r["ogg_bytes"] / 1024.0, status))
    total = sum(r["ogg_bytes"] for r in rows)
    lines.append("")
    lines.append("Total OGG size: %.1f KB in %d files. Failures: %d" % (total / 1024.0, len(rows), bad))
    for r in rows:
        if r["loop"]:
            lines.append("")
            lines.append("Loop %s seam (fractions of peak): wav jump %.5f (percentile %.1f, max step %.5f), curvature %.5f (percentile %.1f, max %.5f); "
                         "ogg jump %.5f (percentile %.1f, max step %.5f), curvature %.5f (percentile %.1f, max %.5f)" % (
                             r["name"], r["seam_wav"]["jump"], r["seam_wav"]["jump_percentile"], r["seam_wav"]["max_step"],
                             r["seam_wav"]["curve"], r["seam_wav"]["curve_percentile"], r["seam_wav"]["max_curve"],
                             r["seam_ogg"]["jump"], r["seam_ogg"]["jump_percentile"], r["seam_ogg"]["max_step"],
                             r["seam_ogg"]["curve"], r["seam_ogg"]["curve_percentile"], r["seam_ogg"]["max_curve"]))
    lines.append("")
    lines.append("| file | attack ms | tail drop dB | sub <120 | low 120-500 | mid 500-2k | himid 2-6k | high >6k |")
    lines.append("|---|---|---|---|---|---|---|---|")
    for r in rows:
        b = r["bands"]
        lines.append("| %s | %.1f | %.1f | %.0f%% | %.0f%% | %.0f%% | %.0f%% | %.0f%% |" % (
            r["name"], r["attack_ms"], r["tail_drop_db"], 100 * b["sub"], 100 * b["low"], 100 * b["mid"],
            100 * b["himid"], 100 * b["high"]))
    text = "\n".join(lines)
    print(text)
    if not args.only:
        with open(os.path.join(OUT, "report.json"), "w", encoding="utf-8", newline="\n") as f:
            json.dump(dict(total_ogg_bytes=total, failures=bad, rows=rows), f, indent=2)
            f.write("\n")
        with open(os.path.join(OUT, "report.md"), "w", encoding="utf-8", newline="\n") as f:
            f.write(text + "\n")
    sys.exit(1 if bad else 0)


if __name__ == "__main__":
    main()
