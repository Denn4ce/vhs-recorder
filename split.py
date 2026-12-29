#!/usr/bin/env python3
"""Split a VHS capture into one clip per camcorder recording, using the burned-in stamp.

Usage: python3 split.py "Video Capture 1.mov" [--dry-run]
"""
import argparse
import collections
import csv
import datetime as dt
import os
import re
import statistics
import subprocess
import sys
import tempfile
from pathlib import Path

HERE = Path(__file__).resolve().parent
STAMP_CROP = "crop=iw*0.328:ih*0.181:iw*0.594:ih*0.736,scale=840:-2"  # lower right corner
SAMPLES_PER_SECOND = 2
TOLERANCE = 2      # seconds the camera clock may drift within one recording
MIN_READINGS = 3   # fewer matching readings than this is treated as a misread
MAX_GAP = 10       # longer unreadable stretches between recordings become "undated"

DATE = re.compile(r"(?<!\d)(\d{1,2})[ |]+(\d{1,2})[ |]+((?:19|20)\d\d)")
TIME = re.compile(r"(?<!\d)([01]?\d|2[0-3]):([0-5]\d):([0-5]\d)(?!\d)")

Recording = collections.namedtuple("Recording", "first last offset date")
Clip = collections.namedtuple("Clip", "start end date clock")


def parse(text):
    """Return (seconds since midnight or None, date or None) from recognised text."""
    tod = date = None
    if m := TIME.search(text):
        tod = int(m[1]) * 3600 + int(m[2]) * 60 + int(m[3])
    if m := DATE.search(text):
        try:
            date = dt.date(int(m[3]), int(m[2]), int(m[1]))
        except ValueError:
            pass
    return tod, date


def recordings(readings):
    """Group (video_time, clock, date) readings. While the camera records, clock - video_time is constant."""
    groups = []
    for t, tod, date in readings:
        if tod is None:
            continue
        item = (t, tod - t, date)
        if groups and abs(item[1] - statistics.median(i[1] for i in groups[-1])) <= TOLERANCE:
            groups[-1].append(item)
        else:
            groups.append([item])

    merged = []
    for group in (g for g in groups if len(g) >= MIN_READINGS):
        if merged and abs(statistics.median(i[1] for i in group)
                          - statistics.median(i[1] for i in merged[-1])) <= TOLERANCE:
            merged[-1] += group
        else:
            merged.append(list(group))

    result = []
    for g in merged:
        dates = collections.Counter(i[2] for i in g if i[2])
        result.append(Recording(g[0][0], g[-1][0], statistics.median(i[1] for i in g),
                                dates.most_common(1)[0][0] if dates else None))
    # A lone different date in the middle of one day is a misread.
    for i in range(1, len(result) - 1):
        if result[i - 1].date == result[i + 1].date is not None:
            result[i] = result[i]._replace(date=result[i - 1].date)
    return result


def snap(scenes, low, high, fallback):
    """Time of the strongest picture change between low and high."""
    found = [(score, t) for t, score in scenes.items() if low <= t <= high]
    return max(found)[1] if found else fallback


def clips(recs, footage, scenes):
    """Cut the footage (non-blue intervals) at the boundaries between recordings."""
    if not footage:
        return []
    begin, end = footage[0][0], footage[-1][1]
    spans = []  # (start, end, recording or None)
    cursor = begin
    if recs and recs[0].first - begin > MAX_GAP:
        cursor = recs[0].first
        spans.append((begin, cursor, None))
    for i, rec in enumerate(recs):
        nxt = recs[i + 1] if i + 1 < len(recs) else None
        if nxt is None:
            if end - rec.last > MAX_GAP:
                cut = rec.last + 0.5
                spans += [(cursor, cut, rec), (cut, end, None)]
            else:
                spans.append((cursor, end, rec))
        elif nxt.first - rec.last <= MAX_GAP:
            cut = snap(scenes, rec.last - 0.5, nxt.first + 0.5, (rec.last + nxt.first) / 2)
            spans.append((cursor, cut, rec))
            cursor = cut
        else:
            a = snap(scenes, rec.last, rec.last + 2, rec.last + 0.5)
            b = snap(scenes, nxt.first - 2, nxt.first, nxt.first)
            spans += [(cursor, a, rec), (a, b, None)]
            cursor = b
    if not recs:
        spans = [(begin, end, None)]

    result = []
    for start, stop, rec in spans:
        for f_start, f_stop in footage:
            s, e = max(start, f_start), min(stop, f_stop)
            if e - s < 1:
                continue
            clock = None
            if rec:
                clock = int(round(rec.offset + max(s, rec.first))) % 86400
            result.append(Clip(s, e, rec.date if rec else None, clock))
    return result


def ffmpeg(*args, **kwargs):
    return subprocess.run(["ffmpeg", "-nostdin", "-v", "error", *map(str, args)], check=True, **kwargs)


def read_stamps(video, work):
    binary = HERE / "ocr"
    source = HERE / "ocr.swift"
    if not binary.exists() or binary.stat().st_mtime < source.stat().st_mtime:
        subprocess.run(["swiftc", "-O", source, "-o", binary], check=True)
    frames = work / "frames"
    frames.mkdir()
    ffmpeg("-i", video, "-vf", f"fps={SAMPLES_PER_SECOND},{STAMP_CROP}", frames / "%06d.png")
    out = subprocess.run([binary, frames], check=True, capture_output=True, text=True).stdout
    readings = []
    for line in out.splitlines():
        name, _, text = line.partition(" ")
        readings.append(((int(name[:-4]) - 1) / SAMPLES_PER_SECOND, *parse(text)))
    return readings


def scene_changes(video, work):
    log = work / "scenes.txt"
    ffmpeg("-i", video, "-an", "-vf",
           f"scale=160:90,select='gt(scene,0.08)',metadata=print:file={log}", "-f", "null", "-")
    scenes, t = {}, None
    for line in log.read_text().splitlines():
        if m := re.search(r"pts_time:([\d.]+)", line):
            t = float(m[1])
        elif line.startswith("lavfi.scene_score=") and t is not None:
            scenes[t] = float(line.split("=")[1])
    return scenes


def is_blue(frame):
    """True if an rgb24 frame is the VCR's blue "no signal" screen."""
    blue = sum(b > 120 and b - max(r, g) > 90 for r, g, b in zip(frame[0::3], frame[1::3], frame[2::3]))
    return blue > 0.9 * len(frame) / 3


def is_black(frame):
    """True if practically the whole rgb24 frame is black; dim scenes are not."""
    dark = sum(max(pixel) < 45 for pixel in zip(frame[0::3], frame[1::3], frame[2::3]))
    return dark > 0.99 * len(frame) / 3


def runs_of_footage(kinds, rate, black_seconds=5):
    """(start, end) of what to keep: blue always goes, black only when it lasts."""
    drop = [kind == "blue" for kind in kinds]
    i = 0
    while i < len(kinds):
        j = i
        while j < len(kinds) and kinds[j] == kinds[i]:
            j += 1
        if kinds[i] == "black" and j - i >= black_seconds * rate:
            drop[i:j] = [True] * (j - i)
        i = j
    runs, start = [], None
    for i, gone in enumerate(drop + [True]):
        if gone and start is not None:
            runs.append((start / rate, i / rate))
            start = None
        elif not gone and start is None:
            start = i
    return runs


def gain_for(loudness, target, ceiling=24.0):
    """One gain in dB for the whole tape, capped so near-silence is not blown up into noise."""
    return round(max(-ceiling, min(ceiling, target - loudness)), 1)


def tape_loudness(video, footage):
    """Integrated loudness (LUFS) of the footage, or None without measurable sound."""
    keep = "+".join(f"between(t,{s:.2f},{e:.2f})" for s, e in footage)
    log = subprocess.run(["ffmpeg", "-nostdin", "-hide_banner", "-nostats", "-i", str(video), "-vn",
                          "-af", f"aselect='{keep}',ebur128=framelog=quiet", "-f", "null", "-"],
                         check=True, capture_output=True, text=True).stderr
    found = re.findall(r"I:\s+(-?[\d.]+) LUFS", log)
    return float(found[-1]) if found and float(found[-1]) > -69 else None


def sound_options(normalise, extra=0.0):
    """ffmpeg options for the total volume change; the limiter prevents clipping."""
    total = round(normalise + extra, 1)
    return ["-af", f"volume={total}dB,alimiter=limit=0.89:level=false"] if total else []


def footage_intervals(video, scenes, rate=4, size=(32, 18)):
    """Intervals that are neither blue screen nor prolonged black."""
    raw = ffmpeg("-i", video, "-an", "-vf", f"fps={rate},scale={size[0]}:{size[1]}",
                 "-pix_fmt", "rgb24", "-f", "rawvideo", "-", capture_output=True).stdout
    step = size[0] * size[1] * 3
    frames = (raw[i * step:(i + 1) * step] for i in range(len(raw) // step))
    runs = runs_of_footage(["blue" if is_blue(f) else "black" if is_black(f) else "picture" for f in frames], rate)
    return [(snap(scenes, s - 0.4, s + 0.4, s), snap(scenes, e - 0.4, e + 0.4, e)) for s, e in runs]


def recorded_at(clip):
    """Recording moment in this Mac's time zone, or None if the stamp was unreadable."""
    if clip.date is None or clip.clock is None:
        return None
    return (dt.datetime.combine(clip.date, dt.time()) + dt.timedelta(seconds=clip.clock)).astimezone()


def name_for(clip, number, tape="undated"):
    """Path inside the library: yyyy/Month/dd/date_time.mp4."""
    when = recorded_at(clip)
    if when is None:
        return f"undated/{tape}_{number:03d}.mp4"
    return f"{when:%Y/%B/%d/%Y-%m-%d_%H-%M-%S}.mp4"


def metadata_for(clip):
    """ffmpeg options that write the recording moment into the video."""
    when = recorded_at(clip)
    if when is None:
        return []
    utc = when.astimezone(dt.timezone.utc)
    return ["-metadata", f"title={when:%Y-%m-%d %H:%M:%S}",
            "-metadata", f"creation_time={utc:%Y-%m-%dT%H:%M:%SZ}",
            "-metadata", f"com.apple.quicktime.creationdate={when:%Y-%m-%dT%H:%M:%S%z}"]


def set_file_date(path, clip):
    """Make Finder show the recording date as the file's date."""
    if when := recorded_at(clip):
        os.utime(path, (when.timestamp(), when.timestamp()))


def unused(path):
    """Never overwrite: add _2, _3, ... if the name is taken."""
    candidate, n = path, 1
    while candidate.exists():
        n += 1
        candidate = path.with_name(f"{path.stem}_{n}{path.suffix}")
    return candidate


def position(seconds):
    return f"{int(seconds // 60)}:{seconds % 60:05.2f}"


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("video", type=Path)
    parser.add_argument("--out", type=Path, help="library folder (default: 'VHS captures' next to the video)")
    parser.add_argument("--dry-run", action="store_true", help="only write the list of clips")
    parser.add_argument("--loudness", type=float, metavar="LUFS",
                        help="apply one volume change to the whole tape, e.g. -16")
    parser.add_argument("--gain", type=float, default=0.0, metavar="DB",
                        help="extra volume change, on top of --loudness")
    parser.add_argument("--bitrate", default="8M", help="video bitrate of the clips")
    args = parser.parse_args()
    if not args.video.is_file():
        sys.exit(f"No such file: {args.video}")
    library = args.out or args.video.with_name("VHS captures")
    listing = library / "lists" / f"{args.video.stem}.csv"
    if listing.exists() and not args.dry_run:
        sys.exit(f"This tape was already split (see {listing}); delete that list to do it again")

    with tempfile.TemporaryDirectory() as tmp:
        work = Path(tmp)
        print("Reading date stamps...", flush=True)
        readings = read_stamps(args.video, work)
        print("Finding picture changes and blue screens...", flush=True)
        scenes = scene_changes(args.video, work)
        footage = footage_intervals(args.video, scenes)
        result = clips(recordings(readings), footage, scenes)
        normalise = 0.0
        if args.loudness is not None and footage and not args.dry_run:
            print("Measuring loudness...", flush=True)
            if (measured := tape_loudness(args.video, footage)) is not None:
                gain = gain_for(measured, args.loudness)
                print(f"Tape is {measured} LUFS; changing volume by {gain:+} dB", flush=True)
                normalise = gain
        sound = sound_options(normalise, args.gain)

    listing.parent.mkdir(parents=True, exist_ok=True)
    rows = []
    for number, clip in enumerate(result, 1):
        target = library / name_for(clip, number, args.video.stem)
        if not args.dry_run:
            target.parent.mkdir(parents=True, exist_ok=True)
            target = unused(target)
            print(f"[{number}/{len(result)}] {target.relative_to(library)}", flush=True)
            ffmpeg("-n", "-ss", f"{clip.start:.3f}", "-i", args.video, "-t", f"{clip.end - clip.start:.3f}",
                   "-c:v", "h264_videotoolbox", "-b:v", args.bitrate, *sound, "-c:a", "aac", "-b:a", "160k",
                   "-movflags", "+faststart+use_metadata_tags", *metadata_for(clip), target)
            set_file_date(target, clip)
        rows.append([target.relative_to(library), position(clip.start), position(clip.end),
                     f"{clip.end - clip.start:.1f}"])
    if args.dry_run:
        listing = listing.with_name(listing.stem + " (preview).csv")
    with open(listing, "w", newline="") as f:
        csv.writer(f).writerows([["file", "from", "to", "seconds"], *rows])
    print(f"{len(result)} clips listed in {listing}")

if __name__ == "__main__":
    main()
