#!/usr/bin/env python3
"""Stand-in guard.

    check_standins.py --report    list active stand-ins (exit 0)
    check_standins.py --release   exit 1 if ANY stand-in is active (Release builds and production deploys call this)
"""
import json
import pathlib
import sys

ROOT = pathlib.Path(__file__).resolve().parents[2]
standins = json.loads((ROOT / "contracts" / "standins.json").read_text())["standins"]
active = [s for s in standins if s["active"]]
if "--release" in sys.argv:
    if active:
        print("error: release blocked, stand-ins still active:")
        for s in active:
            print(f"  - {s['name']}: {s['replaces']} (real one from {s['provider']})")
        sys.exit(1)
    print("no stand-ins active")
else:
    print(f"stand-ins active: {len(active)} ({', '.join(s['name'] for s in active) or 'none'})")
