"""Round 3 review: helper for the Swift parity test (CaptureCoreTests/Review3ParityTests.swift).

    python3 tools/validator/parity_helper.py <cases folder>

Each subfolder of <cases folder> holds floorplan.json and, when there is one, framing_plan.json, drawing_pins.json,
scan_frames.json and/or capture_v2.json (v2) written by the Swift test. For
each one, the sample package V20261218-K7Q2M9XA is copied, those files replace (or are added to) it, the manifest's
sizes and checksums are refreshed, and the package is validated. Prints one line per case: "<name> ok" or
"<name> refused". Made-up sample data only.
"""
import hashlib
import json
import pathlib
import shutil
import sys
import tempfile

HERE = pathlib.Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import validate_package as vp  # noqa: E402

ROOT = HERE.parent.parent
PKG = ROOT / "samples" / "packages" / "0000000001" / "V20261218-K7Q2M9XA"
QUESTIONS = ROOT / "samples" / "site_questions_SAMPLE_v2.json"


def run_case(case: pathlib.Path) -> bool:
    tmp = pathlib.Path(tempfile.mkdtemp())
    try:
        d = tmp / "0000000001" / PKG.name
        shutil.copytree(PKG, d)
        m = json.loads((d / "manifest.json").read_text())
        paths = [f["path"] for f in m["files"]]
        for f in sorted(case.iterdir()):
            shutil.copy(f, d / f.name)
            if f.name not in paths:
                m["files"].append({"path": f.name, "bytes": 0, "sha256": "", "content_type": "application/json"})
        for f in m["files"]:
            b = (d / f["path"]).read_bytes()
            f["bytes"], f["sha256"] = len(b), hashlib.sha256(b).hexdigest()
        (d / "manifest.json").write_text(json.dumps(m, indent=2))
        rep = vp.validate(d, QUESTIONS)
        if rep.errors:
            print(f"# {case.name}: {rep.errors[:3]}", file=sys.stderr)
        return not rep.errors
    finally:
        shutil.rmtree(tmp)


if __name__ == "__main__":
    for case in sorted(pathlib.Path(sys.argv[1]).iterdir()):
        print(case.name, "ok" if run_case(case) else "refused")
