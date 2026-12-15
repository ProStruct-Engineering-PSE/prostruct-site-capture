#!/usr/bin/env python3
"""Copy the standard checklists (shared/checklists/*.json, the single source) into the app's bundle folder
(ios/Packages/CaptureKit/Sources/Checklist/Resources/) so the app works offline.

    python3 tools/checklists/sync_checklists.py          # copy (and remove bundled copies with no source)
    python3 tools/checklists/sync_checklists.py --check  # fail if the bundled copies differ; changes nothing

Agent E owns this script. Every file must be valid JSON and say it is DRAFT until approved.
"""
import json
import pathlib
import sys

ROOT = pathlib.Path(__file__).resolve().parents[2]
SRC = ROOT / "shared" / "checklists"
DST = ROOT / "ios" / "Packages" / "CaptureKit" / "Sources" / "Checklist" / "Resources"


def main(argv):
    check = "--check" in argv
    problems = []
    sources = sorted(SRC.glob("*.json"))
    if not sources:
        problems.append(f"no checklists in {SRC.relative_to(ROOT)}")
    for src in sources:
        data = src.read_bytes()
        try:
            doc = json.loads(data)
        except ValueError as e:
            problems.append(f"{src.relative_to(ROOT)}: not valid JSON ({e})")
            continue
        if doc.get("approved") is not True and "DRAFT" not in str(doc.get("_status", "")):
            problems.append(f"{src.relative_to(ROOT)}: unapproved list must say DRAFT in _status")
        dst = DST / src.name
        if dst.exists() and dst.read_bytes() == data:
            continue
        if check:
            problems.append(f"{dst.relative_to(ROOT)} differs from {src.relative_to(ROOT)}: run "
                            "python3 tools/checklists/sync_checklists.py")
        else:
            DST.mkdir(parents=True, exist_ok=True)
            dst.write_bytes(data)
            print(f"copied {src.relative_to(ROOT)} -> {dst.relative_to(ROOT)}")
    names = {s.name for s in sources}
    for extra in sorted(DST.glob("*.json")):
        if extra.name in names:
            continue
        if check:
            problems.append(f"{extra.relative_to(ROOT)} has no source in {SRC.relative_to(ROOT)}")
        else:
            extra.unlink()
            print(f"removed {extra.relative_to(ROOT)} (no source)")
    for p in problems:
        print("checklists:", p, file=sys.stderr)
    if not problems and check:
        print(f"checklists: {len(sources)} bundled cop{'y' if len(sources) == 1 else 'ies'} up to date")
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
