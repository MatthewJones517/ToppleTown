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

from dsp import (SAMPLE_RATE, SEED, apply_gain, block_dc, db_to_gain, fade_in_out, gain_to_db,  # noqa: E402
                 peak_level, seeded_rng_for)
from loudness import integrated_loudness, max_momentary_loudness  # noqa: E402
from sounds import SOUNDS  # noqa: E402

OUT = os.path.join(HERE, "out")
WAV_DIR = os.path.join(OUT, "wav")
OGG_DIR = os.path.join(OUT, "ogg")
MANIFEST_PATH = os.path.join(OUT, "manifest.json")
INSTALL_DIR = os.path.join(os.path.dirname(os.path.dirname(HERE)), "assets", "audio")   # what the game loads
WAV_CEILING_DB = -1.5   # sample peak ceiling of the masters
OGG_CEILING_DB = -1.0   # decoded peak ceiling of the lossy files
OGG_QUALITY = "5"
# A one-shot's mean is removed under a fade-in at least this long (seconds), however short its own.
MIN_MEAN_REMOVAL_FADE_IN = 0.002
# A peak-limited sound still counts as on target when it lands within this many LU of it.
ON_TARGET_TOLERANCE_LU = 0.2
SQUASH_SEARCH_STEPS = 12
# Lossy encoding can overshoot the peak ceiling: how often to turn the sound down and re-encode.
MAX_ENCODE_ATTEMPTS = 5
OGG_RETRY_MARGIN_DB = 0.1


def write_wav(path, samples):
    pcm = array.array("h", (int(round(max(-1.0, min(1.0, sample)) * 32767.0)) for sample in samples))
    if sys.byteorder != "little":
        pcm.byteswap()
    with wave.open(path, "wb") as wav_file:
        wav_file.setnchannels(1)
        wav_file.setsampwidth(2)
        wav_file.setframerate(SAMPLE_RATE)
        wav_file.writeframes(pcm.tobytes())


def encode_ogg(wav_path, ogg_path, duration_seconds):
    # Short files get small Ogg pages: when all audio sits in one page the end-trim position is
    # ambiguous and decoders disagree on the sample count (ffmpeg drops or adds ~128 samples).
    if duration_seconds < 0.5:
        page_microseconds = "10000"
    elif duration_seconds < 3.0:
        page_microseconds = "50000"
    else:
        page_microseconds = "250000"
    subprocess.run(["ffmpeg", "-y", "-hide_banner", "-loglevel", "error", "-i", wav_path,
                    "-map_metadata", "-1", "-fflags", "+bitexact", "-flags:a", "+bitexact",
                    "-ac", "1", "-ar", str(SAMPLE_RATE), "-c:a", "libvorbis", "-q:a", OGG_QUALITY,
                    "-page_duration", page_microseconds, ogg_path],
                   check=True)


def decode_float(path):
    """The samples of an audio file as ffmpeg decodes them (32 bit floats, mono)."""
    raw = subprocess.run(["ffmpeg", "-hide_banner", "-loglevel", "error", "-i", path,
                          "-f", "f32le", "-c:a", "pcm_f32le", "-ac", "1", "-"],
                         check=True, stdout=subprocess.PIPE).stdout
    samples = array.array("f")
    samples.frombytes(raw)
    if sys.byteorder != "little":
        samples.byteswap()
    return samples


def remove_mean_windowed(samples, fade_in_seconds, fade_out_seconds):
    """Make the one-shot exactly zero mean without disturbing its zero end points."""
    window = fade_in_out([1.0] * len(samples), fade_in_seconds, fade_out_seconds)
    window_sum = sum(window)
    if window_sum <= 0:
        return samples
    windowed_mean = sum(samples) / window_sum
    return [samples[i] - windowed_mean * window[i] for i in range(len(samples))]


def soft_limit(samples, ceiling, knee=0.5):
    """Transparent below knee*ceiling, tanh shaped above, never exceeds ceiling."""
    knee_level = ceiling * knee
    headroom = ceiling - knee_level
    tanh = math.tanh
    limited = [0.0] * len(samples)
    for i, sample in enumerate(samples):
        magnitude = sample if sample >= 0 else -sample
        if magnitude > knee_level:
            magnitude = knee_level + headroom * tanh((magnitude - knee_level) / headroom)
            sample = magnitude if sample >= 0 else -magnitude
        limited[i] = sample
    return limited


def render(name):
    """Build one sound: generate it, bring it to its loudness target, write its WAV and OGG.
    Returns its manifest entry plus render_s, the seconds the build took."""
    started_at = time.time()
    spec = SOUNDS[name]
    samples = _generate_clean(name, spec)
    loudness_metric, measure_loudness = _loudness_measure_for(samples, spec["loop"])
    samples, is_peak_limited, squash_db = _normalize_loudness(samples, spec, measure_loudness)
    loudness = measure_loudness(samples)
    samples, ogg_peak, ogg_trim_gain = _write_wav_and_ogg(name, samples)
    was_turned_down_for_ogg = ogg_trim_gain != 1.0
    if was_turned_down_for_ogg:
        is_peak_limited = True
    return dict(
        name=name, category=spec["category"], description=spec["description"], loop=spec["loop"],
        wav="wav/%s.wav" % name, ogg="ogg/%s.ogg" % name,
        sample_rate=SAMPLE_RATE, channels=1, samples=len(samples),
        duration_s=round(len(samples) / SAMPLE_RATE, 4),
        spec_duration_s=list(spec["duration_range"]),
        peak_dbfs=round(gain_to_db(peak_level(samples)), 2), ogg_peak_dbfs=round(gain_to_db(ogg_peak), 2),
        loudness_lufs=round(loudness + gain_to_db(ogg_trim_gain), 2), loudness_metric=loudness_metric,
        target_lufs=spec["target_lufs"], peak_limited=is_peak_limited,
        soft_limit_drive_db=round(squash_db, 2),
        ogg_bytes=os.path.getsize(_ogg_path(name)), render_s=round(time.time() - started_at, 2))


def _wav_path(name):
    return os.path.join(WAV_DIR, name + ".wav")


def _ogg_path(name):
    return os.path.join(OGG_DIR, name + ".ogg")


def _generate_clean(name, spec):
    """Run the sound's generator and remove any DC offset. A one-shot also gets its fades; a
    loop gets none, because its end must run on into its start."""
    samples = spec["generator"](seeded_rng_for(name), **spec["generator_args"])
    if spec["loop"]:
        mean = sum(samples) / len(samples)
        return [sample - mean for sample in samples]
    fade_in_seconds, fade_out_seconds = spec["fade_seconds"]
    samples = fade_in_out(block_dc(samples), fade_in_seconds, fade_out_seconds)
    return remove_mean_windowed(samples, max(fade_in_seconds, MIN_MEAN_REMOVAL_FADE_IN), fade_out_seconds)


def _loudness_measure_for(samples, is_loop):
    """The loudness measure that suits this sound, as (manifest name, function of samples).

    Integrated loudness needs about a second of sound, so shorter ones are measured by their
    loudest 400 ms. A loop is measured played twice, as the game plays it end to end.
    """
    if len(samples) < SAMPLE_RATE:
        return "momentary_max", max_momentary_loudness
    if is_loop:
        return "integrated", lambda loop: integrated_loudness(loop + loop)
    return "integrated", integrated_loudness


def _normalize_loudness(samples, spec, measure_loudness):
    """Scale samples to the sound's loudness target, as far as the peak ceiling allows.

    Returns (samples, is_peak_limited, squash_db). is_peak_limited says the ceiling kept the
    sound below its target; squash_db is how hard the soft limiter was driven to make up for it.
    """
    gain_to_target = db_to_gain(spec["target_lufs"] - measure_loudness(samples))
    peak = peak_level(samples)
    ceiling = db_to_gain(WAV_CEILING_DB)
    would_exceed_ceiling = peak * gain_to_target > ceiling
    if not would_exceed_ceiling:
        return apply_gain(samples, gain_to_target), False, 0.0
    gain_to_ceiling = ceiling / peak
    may_squash = spec["max_squash_db"] > 0
    if not may_squash:
        return apply_gain(samples, gain_to_ceiling), True, 0.0
    # Peak limited: recover loudness with a soft limiter, at most spec["max_squash_db"] dB of drive.
    squash_gain = _squash_gain_for_target(samples, spec, measure_loudness, gain_to_target, gain_to_ceiling,
                                          ceiling)
    squash_db = gain_to_db(squash_gain / gain_to_ceiling)
    samples = soft_limit(apply_gain(samples, squash_gain), ceiling)
    fade_in_seconds, fade_out_seconds = spec["fade_seconds"]
    samples = remove_mean_windowed(samples, max(fade_in_seconds, MIN_MEAN_REMOVAL_FADE_IN), fade_out_seconds)
    is_off_target = abs(measure_loudness(samples) - spec["target_lufs"]) > ON_TARGET_TOLERANCE_LU
    return samples, is_off_target, squash_db


def _squash_gain_for_target(samples, spec, measure_loudness, gain_to_target, gain_to_ceiling, ceiling):
    """The gain into the soft limiter that lands the sound on its loudness target, or the most
    the sound's max_squash_db allows when even that is not enough."""
    def is_too_loud(gain):
        return measure_loudness(soft_limit(apply_gain(samples, gain), ceiling)) > spec["target_lufs"]

    low = gain_to_ceiling
    high = min(gain_to_target, gain_to_ceiling * db_to_gain(spec["max_squash_db"]))
    if is_too_loud(high):
        # Halve the range (in dB) until it closes in on the gain that just reaches the target.
        for _ in range(SQUASH_SEARCH_STEPS):
            middle = math.sqrt(low * high)
            if is_too_loud(middle):
                high = middle
            else:
                low = middle
    return high


def _write_wav_and_ogg(name, samples):
    """Write the WAV master and encode it, turning the sound down and trying again while the
    decoded OGG peaks above OGG_CEILING_DB.

    Returns (samples as written, decoded OGG peak, the total gain those retries applied).
    """
    ogg_trim_gain = 1.0
    ogg_peak = 0.0
    for _ in range(MAX_ENCODE_ATTEMPTS):
        write_wav(_wav_path(name), samples)
        encode_ogg(_wav_path(name), _ogg_path(name), len(samples) / SAMPLE_RATE)
        decoded = decode_float(_ogg_path(name))
        ogg_peak = max(max(decoded), -min(decoded))
        if gain_to_db(ogg_peak) <= OGG_CEILING_DB:
            break
        retry_gain = db_to_gain(OGG_CEILING_DB - OGG_RETRY_MARGIN_DB) / ogg_peak
        samples = apply_gain(samples, retry_gain)
        ogg_trim_gain *= retry_gain
    return samples, ogg_peak, ogg_trim_gain


def differing_files(src_dir, dst_dir, names):
    """Compare the files called names in src_dir with their copies in dst_dir, byte for byte.

    Returns [(name, what is wrong)] for the ones that are not identical; empty when all match.
    """
    problems = []
    for name in names:
        src, dst = os.path.join(src_dir, name), os.path.join(dst_dir, name)
        if not os.path.isfile(src):
            problems.append((name, "not built: no such file in %s" % src_dir))
        elif not os.path.isfile(dst):
            problems.append((name, "missing from %s" % dst_dir))
        elif not filecmp.cmp(src, dst, shallow=False):
            problems.append((name, "differs"))
    return problems


def install_files(src_dir, dst_dir, names):
    """Make the files called names in dst_dir identical to those in src_dir.

    Every other file in dst_dir is left alone, and so is a copy that is already identical.
    Returns the names that had to be written.
    """
    os.makedirs(dst_dir, exist_ok=True)
    written = [name for name, _ in differing_files(src_dir, dst_dir, names)]
    for name in written:
        shutil.copyfile(os.path.join(src_dir, name), os.path.join(dst_dir, name))
    return written


def check(sound_names):
    """The --check run: 0 when assets/audio holds exactly what out/ogg holds for these sounds."""
    if not os.path.isdir(OGG_DIR):
        print("check: %s does not exist, so there is nothing to compare: build first "
              "(python tools/audio/build.py)" % OGG_DIR)
        return 1
    problems = differing_files(OGG_DIR, INSTALL_DIR, [name + ".ogg" for name in sound_names])
    for file_name, problem in problems:
        print("  %-24s %s" % (file_name, problem))
    if problems:
        print("check: %d of %d sounds in %s do not match %s (python tools/audio/build.py --install "
              "rebuilds, verifies and copies them)" % (len(problems), len(sound_names), INSTALL_DIR, OGG_DIR))
        return 1
    print("check: all %d sounds in %s match %s" % (len(sound_names), INSTALL_DIR, OGG_DIR))
    return 0


def main():
    args = _parse_args()
    sound_names = _requested_sound_names(args.only)
    if args.check:
        sys.exit(check(sound_names))
    results = _render_all(sound_names, args.jobs)
    _write_manifest(results, is_partial_build=bool(args.only))
    if not args.no_verify:
        _run_verify(args.only)
    if args.install:
        written = install_files(OGG_DIR, INSTALL_DIR, [name + ".ogg" for name in sound_names])
        print("installed %d sounds in %s (%d changed)" % (len(sound_names), INSTALL_DIR, len(written)))


def _parse_args():
    parser = argparse.ArgumentParser(description=__doc__,
                                     formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--only", help="comma separated sound names (their manifest entries are updated)")
    parser.add_argument("--jobs", type=int, default=max(1, (os.cpu_count() or 2) - 1))
    parser.add_argument("--no-verify", action="store_true")
    parser.add_argument("--install", action="store_true",
                        help="after the verification passes, copy the built OGGs into assets/audio")
    parser.add_argument("--check", action="store_true",
                        help="build nothing: compare out/ogg with assets/audio and exit 1 on any difference")
    args = parser.parse_args()
    if args.install and args.no_verify:
        parser.error("--install copies only verified sounds, so it cannot be used with --no-verify")
    if args.check and (args.install or args.no_verify):
        parser.error("--check builds and copies nothing: use it alone or with --only")
    return args


def _requested_sound_names(only):
    """Every sound, or the ones named in the --only value; exits on a name that is not a sound."""
    if not only:
        return list(SOUNDS)
    names = [name for name in only.split(",") if name]
    unknown = [name for name in names if name not in SOUNDS]
    if unknown:
        sys.exit("unknown sounds: %s" % ", ".join(unknown))
    return names


def _render_all(sound_names, jobs):
    """Render the sounds in parallel processes. Returns {name: what render() returned}."""
    os.makedirs(WAV_DIR, exist_ok=True)
    os.makedirs(OGG_DIR, exist_ok=True)
    started_at = time.time()
    results = {}
    # The longest sounds take the longest to render, so they go to the workers first.
    longest_first = sorted(sound_names, key=lambda name: -SOUNDS[name]["duration_range"][1])
    with concurrent.futures.ProcessPoolExecutor(max_workers=jobs) as pool:
        futures = [pool.submit(render, name) for name in longest_first]
        for future in concurrent.futures.as_completed(futures):
            result = future.result()
            results[result["name"]] = result
            print("  %-20s %6.2fs  peak %6.2f dBFS  %7.2f LUFS (%s)%s  [%.1fs]" % (
                result["name"], result["duration_s"], result["peak_dbfs"], result["loudness_lufs"],
                "I" if result["loudness_metric"] == "integrated" else "Mmax",
                "  peak-limited" if result["peak_limited"] else "", result["render_s"]), flush=True)
    print("rendered %d sounds in %.1fs" % (len(results), time.time() - started_at))
    return results


def _write_manifest(results, is_partial_build):
    """Write out/manifest.json. A partial (--only) build updates the entries of the sounds it
    rendered in the existing manifest, and writes nothing when there is no manifest yet."""
    previous_entries = {}
    if is_partial_build and os.path.exists(MANIFEST_PATH):
        with open(MANIFEST_PATH, encoding="utf-8") as manifest_file:
            previous_entries = {entry["name"]: entry for entry in json.load(manifest_file)["sounds"]}
    if is_partial_build and not previous_entries:
        return
    entries = []
    for name in SOUNDS:
        if name in results:
            entry = dict(results[name])
            entry.pop("render_s")   # a timing, which would make the manifest differ from build to build
        elif name in previous_entries:
            entry = previous_entries[name]
        else:
            continue
        entries.append(entry)
    manifest = dict(
        generator="tools/audio/build.py", seed=SEED, sample_rate=SAMPLE_RATE, channels=1,
        ogg_codec="vorbis q%s" % OGG_QUALITY,
        loudness_note="loudness_lufs is BS.1770 integrated loudness for sounds of 1 s or more, "
                      "and maximum momentary loudness (400 ms window) for shorter one-shots",
        variation_groups=_variation_groups(entry["name"] for entry in entries),
        total_ogg_bytes=sum(entry["ogg_bytes"] for entry in entries), sounds=entries)
    with open(MANIFEST_PATH, "w", encoding="utf-8", newline="\n") as manifest_file:
        json.dump(manifest, manifest_file, indent=2)
        manifest_file.write("\n")
    print("wrote manifest.json (%d sounds, %.1f KB of OGG)" % (
        len(entries), manifest["total_ogg_bytes"] / 1024.0))


def _variation_groups(sound_names):
    """The sounds that are numbered variations of one another, grouped under their shared name:
    {"impact_wood": ["impact_wood_1", "impact_wood_2", ...], ...}."""
    groups = {}
    for name in sound_names:
        base, _, number = name.rpartition("_")
        if number.isdigit() and base != "star":   # star_1..3 are a sequence, not random variations
            groups.setdefault(base, []).append(name)
    return groups


def _run_verify(only):
    """Run verify.py on what was built; exit with its exit code if it reports a failure."""
    command = [sys.executable, os.path.join(HERE, "verify.py")]
    if only:
        command += ["--only", only]
    exit_code = subprocess.call(command)
    if exit_code:
        sys.exit(exit_code)


if __name__ == "__main__":
    main()
