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
import bisect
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
SPECTROGRAM_DIR = os.path.join(OUT, "spectrograms")

# What every built file must be. Stated here, not imported from the synth code, so that this
# check stays independent of it.
SAMPLE_RATE = 44100
SAMPLES_PER_MILLISECOND = 44.1

MAX_WAV_PEAK_DBFS = -1.0
MAX_OGG_PEAK_DBFS = -0.95
MAX_WAV_DC_OFFSET = 0.001
MAX_OGG_DC_OFFSET = 0.002
# A one-shot must start and end this close to zero, in 16 bit sample values (of 32767).
MAX_ONE_SHOT_END_VALUE = 40
# From this length on the build normalises a sound by integrated loudness, below it by maximum
# momentary loudness: each is compared with the same measurement by ffmpeg, within a tolerance.
INTEGRATED_MIN_SECONDS = 1.0
INTEGRATED_TOLERANCE_LU = 0.6
MOMENTARY_TOLERANCE_LU = 1.6
# ffmpeg reports no meaningful integrated loudness for a file shorter than one 400 ms window.
FFMPEG_INTEGRATED_MIN_SECONDS = 0.4
MAX_OGG_VS_WAV_LOUDNESS_LU = 1.0
MAX_TARGET_MISS_LU = 0.3
# A loop point is suspect when its step is larger than this percentage of all steps in the file.
SEAM_OUTLIER_PERCENTILE = 99.9

# one-shots that swell to their end by design (they finish on a short fade, not a decay)
CRESCENDO_SOUNDS = ("sling_stretch", "villager_scared_2")
MIN_TAIL_DROP_DB = 10.0
# sounds of something being hit or pressed: they must start with a sharp transient
SHARP_ATTACK_PREFIXES = ("impact_", "glass_", "explosion", "sling_release", "ui_click", "score_tick")
MAX_SHARP_ATTACK_MS = 10.0
# (name, from Hz, up to Hz); 0 means no limit on that side
FREQUENCY_BANDS = (("sub", 0, 120), ("low", 120, 500), ("mid", 500, 2000), ("himid", 2000, 6000),
                   ("high", 6000, 0))


def run_command(command, binary=False):
    """Run a command; returns (stdout, stderr), stdout as bytes if binary. Raises if it fails."""
    process = subprocess.run(command, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    stderr = process.stderr.decode("utf-8", "replace")
    if process.returncode != 0:
        raise RuntimeError("command failed: %s\n%s" % (" ".join(command), stderr))
    return (process.stdout if binary else process.stdout.decode("utf-8", "replace")), stderr


def probe_format(path):
    """Codec, sample rate, channel count, container and duration of an audio file, per ffprobe."""
    output, _ = run_command(["ffprobe", "-v", "error", "-select_streams", "a:0", "-show_entries",
                             "stream=codec_name,sample_rate,channels,sample_fmt:format=duration,format_name",
                             "-of", "json", path])
    probed = json.loads(output)
    stream = probed["streams"][0]
    return dict(codec=stream["codec_name"], sample_rate=int(stream["sample_rate"]),
                channels=int(stream["channels"]), container=probed["format"]["format_name"],
                duration=float(probed["format"]["duration"]))


def measure_levels(path):
    """DC offset, peak and RMS level (dB) and sample count of a file, per ffmpeg's astats filter.
    A value ffmpeg did not report is None."""
    _, ffmpeg_log = run_command(["ffmpeg", "-hide_banner", "-nostats", "-i", path,
                                 "-af", "astats=measure_perchannel=none", "-f", "null", "-"])
    levels = {}
    for key, pattern in (("dc", r"DC offset:\s*(-?[\d.eE+-]+)"),
                         ("peak_db", r"Peak level dB:\s*(-?[\d.]+|-inf)"),
                         ("rms_db", r"RMS level dB:\s*(-?[\d.]+|-inf)"),
                         ("samples", r"Number of samples:\s*(\d+)")):
        matches = re.findall(pattern, ffmpeg_log)
        levels[key] = float(matches[-1]) if matches else None
    return levels


def measure_loudness(path, pad_with_silence):
    """(integrated loudness, maximum momentary loudness) in LUFS per ffmpeg's ebur128 filter;
    None for one it did not report. pad_with_silence puts 400 ms of silence before the sound and
    500 ms after it."""
    filters = "ebur128"
    if pad_with_silence:
        filters = "adelay=400:all=1,apad=pad_dur=0.5," + filters
    _, ffmpeg_log = run_command(["ffmpeg", "-hide_banner", "-nostats", "-i", path, "-af", filters,
                                 "-f", "null", "-"])
    momentary_values = [float(value) for value in re.findall(r"\bM:\s*(-?[\d.]+)", ffmpeg_log)]
    summary = ffmpeg_log[ffmpeg_log.rfind("Summary:"):] if "Summary:" in ffmpeg_log else ""
    integrated = re.search(r"I:\s*(-?[\d.]+)\s*LUFS", summary)
    return ((float(integrated.group(1)) if integrated else None),
            (max(momentary_values) if momentary_values else None))


def band_energy_shares(path):
    """Fraction of signal energy per band (4th order crossovers via ffmpeg), for timbre sanity checks."""
    band_energies = []
    for _, low_hz, high_hz in FREQUENCY_BANDS:
        filters = []
        if low_hz:
            filters += ["highpass=f=%d:poles=2" % low_hz] * 2
        if high_hz:
            filters += ["lowpass=f=%d:poles=2" % high_hz] * 2
        filters.append("astats=measure_perchannel=none")
        _, ffmpeg_log = run_command(["ffmpeg", "-hide_banner", "-nostats", "-i", path,
                                     "-af", ",".join(filters), "-f", "null", "-"])
        matches = re.findall(r"RMS level dB:\s*(-?[\d.]+|-inf)", ffmpeg_log)
        rms_db = matches[-1] if matches else "-inf"
        band_energies.append(0.0 if rms_db == "-inf" else 10.0 ** (float(rms_db) / 10.0))
    total_energy = sum(band_energies) or 1.0
    return {band[0]: round(energy / total_energy, 4) for band, energy in zip(FREQUENCY_BANDS, band_energies)}


def attack_and_tail_drop(samples):
    """Attack time (ms until half of peak is first reached) and how far the last tenth of the
    file sits below its loudest tenth (dB)."""
    peak = max(max(samples), -min(samples)) or 1
    first_loud_index = next(i for i, value in enumerate(samples) if abs(value) >= 0.5 * peak)
    attack_ms = first_loud_index / SAMPLES_PER_MILLISECOND
    tenth_length = max(1, len(samples) // 10)

    def rms_db(chunk):
        mean_square = sum(value * value for value in chunk) / len(chunk)
        return -120.0 if mean_square <= 0 else 10.0 * math.log10(mean_square)

    tenths_db = [rms_db(samples[i * tenth_length:(i + 1) * tenth_length]) for i in range(10)]
    return round(attack_ms, 2), round(max(tenths_db) - tenths_db[-1], 1)


def read_wav(path):
    """The samples of a 16 bit WAV file as integers (-32768..32767)."""
    with wave.open(path, "rb") as wav_file:
        assert wav_file.getsampwidth() == 2
        samples = array.array("h")
        samples.frombytes(wav_file.readframes(wav_file.getnframes()))
    if sys.byteorder != "little":
        samples.byteswap()
    return samples


def decode_float(path):
    """The samples of an audio file as ffmpeg decodes them (32 bit floats, mono)."""
    raw, _ = run_command(["ffmpeg", "-hide_banner", "-loglevel", "error", "-i", path, "-f", "f32le",
                          "-c:a", "pcm_f32le", "-ac", "1", "-"], binary=True)
    samples = array.array("f")
    samples.frombytes(raw)
    if sys.byteorder != "little":
        samples.byteswap()
    return samples


def measure_loop_seam(samples):
    """Loop point continuity: the wrap-around step and curvature against the file's own statistics.

    The step is the jump from the last sample back to the first; the curvature is how sharply the
    waveform bends there. Each is given as a fraction of the peak and as the percentage of
    steps (or bends) inside the file that are smaller.
    """
    sample_count = len(samples)
    peak = max(max(samples), -min(samples)) or 1.0
    sorted_steps = sorted(abs(samples[i + 1] - samples[i]) for i in range(sample_count - 1))
    sorted_curvatures = sorted(abs(samples[i + 1] - 2 * samples[i] + samples[i - 1])
                               for i in range(1, sample_count - 1))
    seam_step = abs(samples[0] - samples[-1])
    seam_curvature = max(abs(samples[1] - 2 * samples[0] + samples[-1]),
                         abs(samples[0] - 2 * samples[-1] + samples[-2]))

    def percent_smaller(sorted_values, value):
        return 100.0 * bisect.bisect_left(sorted_values, value) / len(sorted_values)

    return dict(jump=seam_step / peak, jump_percentile=round(percent_smaller(sorted_steps, seam_step), 2),
                max_step=sorted_steps[-1] / peak, median_step=sorted_steps[len(sorted_steps) // 2] / peak,
                curve=seam_curvature / peak,
                curve_percentile=round(percent_smaller(sorted_curvatures, seam_curvature), 2),
                max_curve=sorted_curvatures[-1] / peak)


def write_spectrograms(sound, duration_seconds):
    """Write a spectrogram and a waveform picture of the sound, and for a loop a spectrogram of
    the loop point (the file played twice, cut around the join) for both WAV and OGG."""
    name = sound["name"]
    wav_path = os.path.join(OUT, sound["wav"])
    padding = []
    if duration_seconds < 0.2:
        padding = ["apad=pad_dur=%.3f" % (0.2 - duration_seconds)]
    filters = ",".join(padding + ["showspectrumpic=s=900x420:legend=1:fscale=log:drange=96:win_func=hann"])
    run_command(["ffmpeg", "-y", "-hide_banner", "-loglevel", "error", "-i", wav_path, "-lavfi", filters,
                 os.path.join(SPECTROGRAM_DIR, name + ".png")])
    run_command(["ffmpeg", "-y", "-hide_banner", "-loglevel", "error", "-i", wav_path, "-lavfi",
                 "showwavespic=s=900x160:colors=0x30c0ff:scale=lin", "-frames:v", "1",
                 os.path.join(SPECTROGRAM_DIR, name + "_wave.png")])
    if sound["loop"]:
        seconds_each_side = min(0.6, duration_seconds / 2)
        for kind, path in (("wav", wav_path), ("ogg", os.path.join(OUT, sound["ogg"]))):
            filters = ("atrim=start=%.4f:end=%.4f,asetpts=PTS-STARTPTS,"
                       "showspectrumpic=s=900x420:legend=1:drange=96:win_func=hann" % (
                           duration_seconds - seconds_each_side, duration_seconds + seconds_each_side))
            run_command(["ffmpeg", "-y", "-hide_banner", "-loglevel", "error", "-stream_loop", "1",
                         "-i", path, "-lavfi", filters,
                         os.path.join(SPECTROGRAM_DIR, "%s_seam_%s.png" % (name, kind))])


def check_sound(sound, should_write_spectrograms):
    """Run every check on one sound of the manifest. Returns its row of the report: the
    measurements, plus "fails" and "warnings" (lists of messages, empty when all is well)."""
    failures = []
    warnings = []
    row = dict(name=sound["name"], loop=sound["loop"])
    wav_path = os.path.join(OUT, sound["wav"])
    ogg_path = os.path.join(OUT, sound["ogg"])
    _check_formats(wav_path, ogg_path, failures)
    wav_samples = read_wav(wav_path)
    duration_seconds = len(wav_samples) / SAMPLE_RATE
    shortest, longest = sound["spec_duration_s"]
    if not (shortest <= duration_seconds <= longest):
        failures.append("duration %.3f outside %s" % (duration_seconds, sound["spec_duration_s"]))
    wav_levels, ogg_levels = measure_levels(wav_path), measure_levels(ogg_path)
    ogg_samples = decode_float(ogg_path)
    ogg_peak = max(max(ogg_samples), -min(ogg_samples))
    ogg_peak_db = 20 * math.log10(ogg_peak) if ogg_peak > 0 else -200.0
    _check_levels(sound, wav_samples, ogg_samples, wav_levels, ogg_levels, ogg_peak_db, failures)
    ffmpeg_loudness = _check_loudness(sound, wav_path, ogg_path, duration_seconds, failures, warnings)
    row.update(duration=round(duration_seconds, 3), peak_db=wav_levels["peak_db"],
               ogg_peak_db=round(ogg_peak_db, 2), rms_db=wav_levels["rms_db"], dc=wav_levels["dc"],
               ogg_dc=ogg_levels["dc"], build_lufs=sound["loudness_lufs"], metric=sound["loudness_metric"],
               target=sound["target_lufs"], **ffmpeg_loudness, peak_limited=sound["peak_limited"],
               ogg_bytes=os.path.getsize(ogg_path), samples=len(wav_samples))
    bands = band_energy_shares(wav_path)
    attack_ms, tail_drop_db = attack_and_tail_drop(wav_samples)
    row.update(bands=bands, attack_ms=attack_ms, tail_drop_db=tail_drop_db)
    _check_character(sound, bands, attack_ms, tail_drop_db, failures)
    if sound["loop"]:
        row["seam_wav"] = measure_loop_seam(wav_samples)
        row["seam_ogg"] = measure_loop_seam(ogg_samples)
        _check_loop_seams(row["seam_wav"], row["seam_ogg"], failures, warnings)
    if should_write_spectrograms:
        write_spectrograms(sound, duration_seconds)
    row["fails"] = failures
    row["warnings"] = warnings
    return row


def _check_formats(wav_path, ogg_path, failures):
    wav_format, ogg_format = probe_format(wav_path), probe_format(ogg_path)
    if ((wav_format["codec"], wav_format["sample_rate"], wav_format["channels"])
            != ("pcm_s16le", SAMPLE_RATE, 1)):
        failures.append("wav format %s" % wav_format)
    if ((ogg_format["codec"], ogg_format["sample_rate"], ogg_format["channels"], ogg_format["container"])
            != ("vorbis", SAMPLE_RATE, 1, "ogg")):
        failures.append("ogg format %s" % ogg_format)


def _check_levels(sound, wav_samples, ogg_samples, wav_levels, ogg_levels, ogg_peak_db, failures):
    """Peaks under their ceilings, nothing clipped, no DC offset, WAV and OGG equally long, and
    a one-shot starting and ending at silence."""
    if wav_levels["peak_db"] is None or wav_levels["peak_db"] > MAX_WAV_PEAK_DBFS:
        failures.append("wav peak %s dBFS" % wav_levels["peak_db"])
    if ogg_peak_db > MAX_OGG_PEAK_DBFS:
        failures.append("ogg decoded peak %.2f dBFS" % ogg_peak_db)
    full_scale_count = sum(1 for value in wav_samples if value >= 32767 or value <= -32768)
    if full_scale_count:
        failures.append("%d full-scale samples" % full_scale_count)
    if abs(wav_levels["dc"]) > MAX_WAV_DC_OFFSET:
        failures.append("wav DC offset %g" % wav_levels["dc"])
    if abs(ogg_levels["dc"]) > MAX_OGG_DC_OFFSET:
        failures.append("ogg DC offset %g" % ogg_levels["dc"])
    if len(ogg_samples) != len(wav_samples):
        failures.append("ogg has %d samples, wav %d" % (len(ogg_samples), len(wav_samples)))
    if not sound["loop"]:
        first, last = wav_samples[0], wav_samples[-1]
        if abs(first) > MAX_ONE_SHOT_END_VALUE or abs(last) > MAX_ONE_SHOT_END_VALUE:
            failures.append("one-shot does not start/end at silence (%d, %d)" % (first, last))


def _check_loudness(sound, wav_path, ogg_path, duration_seconds, failures, warnings):
    """Compare the loudness the build reported with ffmpeg's own measurement, and with the target.
    Returns ffmpeg's measurements under the names they have in the report."""
    is_measured_integrated = duration_seconds >= INTEGRATED_MIN_SECONDS
    # integrated loudness is measured on the bare file (what "ffmpeg -af ebur128" reports);
    # momentary max is measured with silence around the one-shot so short sounds fill a window
    wav_integrated, _ = measure_loudness(wav_path, pad_with_silence=False)
    ogg_integrated, _ = measure_loudness(ogg_path, pad_with_silence=False)
    _, wav_momentary_max = measure_loudness(wav_path, pad_with_silence=not sound["loop"])
    _, ogg_momentary_max = measure_loudness(ogg_path, pad_with_silence=not sound["loop"])
    if duration_seconds < FFMPEG_INTEGRATED_MIN_SECONDS:
        wav_integrated = ogg_integrated = None
    wav_loudness = wav_integrated if is_measured_integrated else wav_momentary_max
    ogg_loudness = ogg_integrated if is_measured_integrated else ogg_momentary_max
    tolerance = INTEGRATED_TOLERANCE_LU if is_measured_integrated else MOMENTARY_TOLERANCE_LU
    if wav_loudness is None or abs(wav_loudness - sound["loudness_lufs"]) > tolerance:
        failures.append("ffmpeg loudness %s vs build %s" % (wav_loudness, sound["loudness_lufs"]))
    if (ogg_loudness is not None and wav_loudness is not None
            and abs(ogg_loudness - wav_loudness) > MAX_OGG_VS_WAV_LOUDNESS_LU):
        warnings.append("ogg loudness differs from wav by %.1f LU" % (ogg_loudness - wav_loudness))
    if not sound["peak_limited"] and abs(sound["loudness_lufs"] - sound["target_lufs"]) > MAX_TARGET_MISS_LU:
        failures.append("missed loudness target")
    return dict(ffmpeg_I=wav_integrated, ffmpeg_Mmax=wav_momentary_max,
                ffmpeg_ogg_I=ogg_integrated, ffmpeg_ogg_Mmax=ogg_momentary_max)


def _check_character(sound, bands, attack_ms, tail_drop_db, failures):
    """Does the sound still sound like what its name says? Rough checks of its envelope and of
    where its energy sits, which catch a generator that has gone badly wrong."""
    name = sound["name"]
    if not sound["loop"] and tail_drop_db < MIN_TAIL_DROP_DB and name not in CRESCENDO_SOUNDS:
        failures.append("tail does not decay (%.1f dB)" % tail_drop_db)
    if name.startswith(SHARP_ATTACK_PREFIXES) and attack_ms > MAX_SHARP_ATTACK_MS:
        failures.append("no sharp transient (attack %.1f ms)" % attack_ms)
    if name.startswith("glass_") and bands["himid"] + bands["high"] < 0.6:
        failures.append("glass is not bright: %s" % bands)
    if name.startswith("impact_wood") and bands["low"] + bands["mid"] < 0.5:
        failures.append("wood is not mid/hollow: %s" % bands)
    if name.startswith("impact_stone") and bands["sub"] + bands["low"] + bands["mid"] < 0.7:
        failures.append("stone is not low/dense: %s" % bands)
    if name.startswith("impact_ground") and bands["sub"] + bands["low"] < 0.7:
        failures.append("ground thump is not low: %s" % bands)
    if name.startswith(("ambient", "music")) and bands["high"] > 0.05:
        failures.append("bed too bright: %s" % bands)


def _check_loop_seams(wav_seam, ogg_seam, failures, warnings):
    """The loop point must not stand out: a click there is heard every time the loop repeats."""
    if _is_seam_discontinuous(wav_seam):
        failures.append("wav loop point discontinuity %s" % wav_seam)
    if _is_seam_an_outlier(wav_seam):
        failures.append("wav loop point is an outlier step %s" % wav_seam)
    if _is_seam_discontinuous(ogg_seam):
        failures.append("ogg loop point discontinuity %s" % ogg_seam)
    elif _is_seam_an_outlier(ogg_seam):
        # only a warning: lossy encoding moves single samples about, also at the loop point
        warnings.append("ogg loop point step is in the top 0.1%% (%s / %s)" % (
            ogg_seam["jump_percentile"], ogg_seam["curve_percentile"]))


def _is_seam_discontinuous(seam):
    """Is the step or bend at the loop point bigger than any inside the file?"""
    return seam["jump"] > seam["max_step"] or seam["curve"] > seam["max_curve"]


def _is_seam_an_outlier(seam):
    return (seam["jump_percentile"] > SEAM_OUTLIER_PERCENTILE
            or seam["curve_percentile"] > SEAM_OUTLIER_PERCENTILE)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--only")
    parser.add_argument("--no-spectrograms", action="store_true")
    args = parser.parse_args()
    with open(os.path.join(OUT, "manifest.json"), encoding="utf-8") as manifest_file:
        manifest = json.load(manifest_file)
    sounds = manifest["sounds"]
    if args.only:
        wanted_names = set(args.only.split(","))
        sounds = [sound for sound in sounds if sound["name"] in wanted_names]
    os.makedirs(SPECTROGRAM_DIR, exist_ok=True)
    with concurrent.futures.ThreadPoolExecutor(max_workers=max(2, (os.cpu_count() or 4) - 1)) as pool:
        rows = list(pool.map(lambda sound: check_sound(sound, not args.no_spectrograms), sounds))
    failed_count = sum(bool(row["fails"]) for row in rows)
    total_ogg_bytes = sum(row["ogg_bytes"] for row in rows)
    lines = _levels_table(rows)
    lines.append("")
    lines.append("Total OGG size: %.1f KB in %d files. Failures: %d" % (
        total_ogg_bytes / 1024.0, len(rows), failed_count))
    lines += _loop_seam_lines(rows)
    lines.append("")
    lines += _character_table(rows)
    report_text = "\n".join(lines)
    print(report_text)
    if not args.only:
        with open(os.path.join(OUT, "report.json"), "w", encoding="utf-8", newline="\n") as report_file:
            json.dump(dict(total_ogg_bytes=total_ogg_bytes, failures=failed_count, rows=rows), report_file,
                      indent=2)
            report_file.write("\n")
        with open(os.path.join(OUT, "report.md"), "w", encoding="utf-8", newline="\n") as report_file:
            report_file.write(report_text + "\n")
    sys.exit(1 if failed_count else 0)


def _levels_table(rows):
    """Markdown table of each sound's levels and loudness, with its check status."""
    lines = ["| file | dur s | peak dBFS | ogg peak | loudness LUFS | metric | ffmpeg I | ffmpeg Mmax | RMS dB | DC "
             "| ogg KB | status |",
             "|---|---|---|---|---|---|---|---|---|---|---|---|"]
    for row in rows:
        status = "ok" if not row["fails"] else "FAIL: " + "; ".join(row["fails"])
        if row["warnings"]:
            status += " (warn: %s)" % "; ".join(row["warnings"])
        lines.append("| %s | %.3f | %.2f | %.2f | %.1f | %s | %s | %s | %.1f | %.5f | %.1f | %s |" % (
            row["name"], row["duration"], row["peak_db"], row["ogg_peak_db"], row["build_lufs"],
            "I" if row["metric"] == "integrated" else "Mmax", row["ffmpeg_I"], row["ffmpeg_Mmax"],
            row["rms_db"], row["dc"], row["ogg_bytes"] / 1024.0, status))
    return lines


def _loop_seam_lines(rows):
    """For each loop, a blank line and a line with its loop point measurements."""
    lines = []
    for row in rows:
        if not row["loop"]:
            continue
        wav_seam, ogg_seam = row["seam_wav"], row["seam_ogg"]
        lines.append("")
        lines.append("Loop %s seam (fractions of peak): "
                     "wav jump %.5f (percentile %.1f, max step %.5f), curvature %.5f (percentile %.1f, max %.5f); "
                     "ogg jump %.5f (percentile %.1f, max step %.5f), curvature %.5f (percentile %.1f, max %.5f)" % (
                         row["name"],
                         wav_seam["jump"], wav_seam["jump_percentile"], wav_seam["max_step"],
                         wav_seam["curve"], wav_seam["curve_percentile"], wav_seam["max_curve"],
                         ogg_seam["jump"], ogg_seam["jump_percentile"], ogg_seam["max_step"],
                         ogg_seam["curve"], ogg_seam["curve_percentile"], ogg_seam["max_curve"]))
    return lines


def _character_table(rows):
    """Markdown table of each sound's attack, tail and share of energy per frequency band."""
    lines = ["| file | attack ms | tail drop dB | sub <120 | low 120-500 | mid 500-2k | himid 2-6k | high >6k |",
             "|---|---|---|---|---|---|---|---|"]
    for row in rows:
        bands = row["bands"]
        lines.append("| %s | %.1f | %.1f | %.0f%% | %.0f%% | %.0f%% | %.0f%% | %.0f%% |" % (
            row["name"], row["attack_ms"], row["tail_drop_db"], 100 * bands["sub"], 100 * bands["low"],
            100 * bands["mid"], 100 * bands["himid"], 100 * bands["high"]))
    return lines


if __name__ == "__main__":
    main()
