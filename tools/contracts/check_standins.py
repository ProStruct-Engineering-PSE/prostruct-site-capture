#!/usr/bin/env python3
"""Stand-in guard.

    check_standins.py --report    list active stand-ins (exit 0)
    check_standins.py --release   exit 1 if any stand-in is active that is not pilot_allowed (Release builds call this)
    check_standins.py --store     exit 1 if ANY stand-in is active (App Store release)
"""
import json
import pathlib
import sys

ROOT = pathlib.Path(__file__).resolve().parents[2]
standins = json.loads((ROOT / "contracts" / "standins.json").read_text())["standins"]
active = [s for s in standins if s["active"]]
if "--release" in sys.argv or "--store" in sys.argv:
    # A pilot (internal TestFlight) build may go out with stand-ins Talha allowed for the pilot (D-DEPLOY-3);
    # an App Store release never.
    blocking = active if "--store" in sys.argv else [s for s in active if not s.get("pilot_allowed")]
    if blocking:
        print("error: release blocked, stand-ins still active:")
        for s in blocking:
            print(f"  - {s['name']}: {s['replaces']} (real one from {s['provider']})")
        sys.exit(1)
    for s in active:
        print(f"warning: pilot build with stand-in {s['name']}: {s['replaces']}")
    print("no blocking stand-ins" if active else "no stand-ins active")
else:
    print(f"stand-ins active: {len(active)} ({', '.join(s['name'] for s in active) or 'none'})")
