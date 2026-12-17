#!/usr/bin/env python3
"""Lays the narration over a simulator screen recording and writes the finished demo video.

    python3 tools/demo/mux_demo.py --video raw.mov --rec-start 1766000000.2 --timeline timeline.json \\
        --height 1920 --out site-capture-demo-iphone.mp4

--rec-start is the clock time (seconds since 1970) when the recording began; timeline.json is written by
ios/UITests/DemoTour.swift (clock time of each narrated part). The video is cut to the narrated stretch.
Needs ffmpeg. Narration audio: tools/demo/narration/ (made by make_narration.py).
"""
import argparse
import json
import subprocess
from pathlib import Path

HERE = Path(__file__).resolve().parent


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--video", required=True)
    ap.add_argument("--rec-start", type=float, required=True)
    ap.add_argument("--timeline", required=True)
    ap.add_argument("--height", type=int, default=1920)
    ap.add_argument("--out", required=True)
    a = ap.parse_args()

    lengths = {c["id"]: c["seconds"] for c in json.loads((HERE / "narration/cues.json").read_text())["cues"]}
    cues = [c for c in json.loads(Path(a.timeline).read_text())["cues"] if c["id"] in lengths]
    if not cues:
        raise SystemExit("the timeline has no narrated parts: the walk-through did not start")
    start = max(a.rec_start, cues[0]["t"] - 1.0)
    end = cues[-1]["t"] + lengths[cues[-1]["id"]] + 1.5
    print(f"{len(cues)} narrated parts, {end - start:.0f} s")

    cmd = ["ffmpeg", "-y", "-loglevel", "error", "-ss", f"{start - a.rec_start:.3f}", "-t", f"{end - start:.3f}", "-i", a.video]
    for c in cues:
        cmd += ["-i", str(HERE / "narration" / f"{c['id']}.mp3")]
    parts = []
    for i, c in enumerate(cues, start=1):
        ms = max(0, round((c["t"] - start) * 1000))
        parts.append(f"[{i}:a]adelay={ms}:all=1[a{i}]")
    mix = "".join(f"[a{i}]" for i in range(1, len(cues) + 1))
    parts.append(f"{mix}amix=inputs={len(cues)}:normalize=0:dropout_transition=0,apad[aout]")
    parts.append(f"[0:v]fps=30,scale=-2:{a.height}:flags=lanczos,format=yuv420p[vout]")
    cmd += ["-filter_complex", ";".join(parts), "-map", "[vout]", "-map", "[aout]", "-t", f"{end - start:.3f}",
            "-c:v", "libx264", "-preset", "medium", "-crf", "24", "-c:a", "aac", "-b:a", "128k", "-ac", "2",
            "-movflags", "+faststart", a.out]
    subprocess.run(cmd, check=True)
    print(f"wrote {a.out} ({Path(a.out).stat().st_size / 1e6:.1f} MB)")


if __name__ == "__main__":
    main()
