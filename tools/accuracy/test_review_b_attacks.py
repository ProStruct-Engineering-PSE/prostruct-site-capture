"""Independent Part B review: failing tests for compare.py problems (not fixed here)."""
from __future__ import annotations

import contextlib
import io
import json
import pathlib
import sys
import tempfile
import unittest

HERE = pathlib.Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))

import compare  # noqa: E402


def package(folder: pathlib.Path, floorplan, measurements=None) -> pathlib.Path:
    folder.mkdir(parents=True, exist_ok=True)
    (folder / "floorplan.json").write_text(json.dumps(floorplan))
    (folder / "measurements.json").write_text(json.dumps(measurements if measurements is not None else {"measurements": []}))
    return folder


WALL = {"id": "W-1", "start": {"x_ft": 0, "y_ft": 0}, "end": {"x_ft": 12, "y_ft": 0}, "null_reasons": {}}


def run_main(pkg: pathlib.Path, csv_path: pathlib.Path) -> int:
    with contextlib.redirect_stdout(io.StringIO()), contextlib.redirect_stderr(io.StringIO()):
        try:
            return compare.main([str(pkg), str(csv_path)])
        except SystemExit as e:  # argparse
            return int(e.code or 0)
        except Exception:  # an uncaught crash is a Python traceback with exit code 1 ("FAIL"), not 2
            return 1


class ReviewBAttacks(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.dir = pathlib.Path(self.tmp.name)

    def tearDown(self):
        self.tmp.cleanup()

    def test_excel_windows_csv_is_read_not_a_traceback(self):
        # Excel on Windows saves "CSV" as cp1252: a note with "café" or "½" is not UTF-8. The script crashed with
        # UnicodeDecodeError (exit 1 = "FAIL"). The review asked for exit 2; the fix agreed with the lead reads it
        # as Windows-1252 instead (the file is fine, only the encoding differs), so the row is compared: PASS.
        # A file that is neither UTF-8 nor Windows-1252 is exit 2 (test_compare.py).
        pkg = package(self.dir / "p", {"walls": [WALL]})
        csv_path = self.dir / "cp1252.csv"
        csv_path.write_bytes(b"element_id,field,expected,unit,note\r\nW-1,length,12,ft,caf\xe9 wall \xbd\r\n")
        self.assertEqual(run_main(pkg, csv_path), 0)
        rows, _ = compare.run(pkg, csv_path)
        self.assertEqual(rows[0].note, "caf\u00e9 wall \u00bd")

    def test_floorplan_that_is_not_an_object_is_exit_2(self):
        pkg = package(self.dir / "p", [])
        csv_path = self.dir / "a.csv"
        csv_path.write_text("element_id,field,expected,unit\nW-1,length,12,ft\n")
        self.assertEqual(run_main(pkg, csv_path), 2)

    def test_dash_fraction_inches_common_on_us_tapes_and_plans(self):
        # 12' 1-1/4" is the usual way US plans write a length; it is refused as "bad expected value" and the row
        # counts as NOT within tolerance.
        self.assertAlmostEqual(compare.parse_expected("12' 1-1/4\"", "ftin"), 12 + 1.25 / 12)
        self.assertAlmostEqual(compare.parse_expected("1-1/4", "in"), 1.25 / 12)

    def test_inches_of_12_or_more_after_feet_are_refused(self):
        # 12' 13" is a typo (12' 1"? 13' 1"?); it is silently read as 13' 1".
        with self.assertRaises(ValueError):
            compare.parse_expected("12' 13\"", "ftin")

    def test_duplicate_rows_are_reported_not_counted_twice(self):
        # The same element+field listed twice (copy-paste) counts twice toward "percent within" and the mean error;
        # with different expected values both are silently kept.
        pkg = package(self.dir / "p", {"walls": [WALL, {**WALL, "id": "W-2"}]})
        rows, summary = compare.run(pkg, self._csv("element_id,field,expected,unit\n"
                                                   "W-1,length,12,ft\nW-1,length,12,ft\nW-1,length,12,ft\nW-2,length,13,ft\n"))
        self.assertEqual(summary["rows"], 2, "duplicates inflate the result (75% within instead of 50%)")

    def _csv(self, text: str) -> pathlib.Path:
        p = self.dir / "x.csv"
        p.write_text(text)
        return p


if __name__ == "__main__":
    unittest.main()
