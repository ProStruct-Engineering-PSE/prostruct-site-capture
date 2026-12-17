#!/usr/bin/env python3
"""Makes the demo video's narration audio from tools/demo/narration.json.

Voice: Piper (open source, runs on this computer, no paid service) with the LibriTTS voice (CC BY 4.0).
    pip install piper-tts
    python3 tools/demo/make_narration.py --model /path/to/en-us-libritts-high.onnx [--speaker 6]
Writes tools/demo/narration/<id>.mp3 and tools/demo/narration/cues.json (id + seconds). Needs ffmpeg.
"""
import argparse
import json
import subprocess
import sys
import tempfile
from pathlib import Path

HERE = Path(__file__).resolve().parent


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--model", required=True)
    ap.add_argument("--speaker", type=int)
    ap.add_argument("--length-scale", default="1.08", help="above 1 = a little slower")
    a = ap.parse_args()
    spec = json.loads((HERE / "narration.json").read_text())
    speaker = a.speaker if a.speaker is not None else spec["voice"]["speaker"]
    out = HERE / "narration"
    out.mkdir(exist_ok=True)
    cues = []
    with tempfile.TemporaryDirectory() as tmp:
        for cue in spec["cues"]:
            wav = Path(tmp) / f"{cue['id']}.wav"
            subprocess.run([sys.executable, "-m", "piper", "-m", a.model, "-s", str(speaker), "--length-scale", a.length_scale,
                            "--sentence-silence", "0.35", "-f", str(wav)], input=cue["text"].encode(), check=True,
                           stderr=subprocess.DEVNULL)
            mp3 = out / f"{cue['id']}.mp3"
            # Even loudness, 44.1 kHz mono MP3.
            subprocess.run(["ffmpeg", "-y", "-loglevel", "error", "-i", str(wav), "-af", "loudnorm=I=-18:TP=-1.5:LRA=7",
                            "-ar", "44100", "-ac", "1", "-b:a", "96k", str(mp3)], check=True)
            seconds = float(subprocess.run(["ffprobe", "-v", "error", "-show_entries", "format=duration", "-of", "csv=p=0", str(mp3)],
                                           capture_output=True, text=True, check=True).stdout)
            cues.append({"id": cue["id"], "seconds": round(seconds, 2)})
            print(cue["id"], f"{seconds:.1f} s")
    (out / "cues.json").write_text(json.dumps({"speaker": speaker, "cues": cues}, indent=2) + "\n")
    print(f"total speech: {sum(c['seconds'] for c in cues):.0f} s")


if __name__ == "__main__":
    main()
