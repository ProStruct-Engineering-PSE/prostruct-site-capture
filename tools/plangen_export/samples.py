#!/usr/bin/env python3
"""Write (or check) the stored plan generator export of EVERY sample package (D-PG-8).

    python3 tools/plangen_export/samples.py           # refresh samples/plangen_export/<visit id>/
    python3 tools/plangen_export/samples.py --check   # change nothing; fail if any stored export is out of date

Each sample package samples/packages/<project>/<visit id>/ has its export in samples/plangen_export/<visit id>/.
Exit code: 0 all up to date (or written), 1 something differs or failed.
"""
import glob
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.abspath(os.path.join(HERE, "..", ".."))
sys.path.insert(0, HERE)
import export  # noqa: E402


def sample_folders():
    return sorted(glob.glob(os.path.join(REPO, "samples", "packages", "*", "*", "manifest.json")))


def main(argv=None):
    argv = sys.argv[1:] if argv is None else argv
    check = "--check" in argv
    failed = 0
    for manifest in sample_folders():
        folder = os.path.dirname(manifest)
        out = os.path.join(REPO, "samples", "plangen_export", os.path.basename(folder))
        code = export.main([folder, "--out", out] + (["--check"] if check else []))
        failed += code != 0
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
