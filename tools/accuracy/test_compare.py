"""Tests for tools/accuracy/compare.py. Run: python3 -m unittest discover -s tools/accuracy -p 'test_*.py'"""
from __future__ import annotations

import contextlib
import io
import json
import pathlib
import sys
import tempfile
import unittest

HERE = pathlib.Path(__file__).resolve().parent
ROOT = HERE.parent.parent
sys.path.insert(0, str(HERE))

import compare  # noqa: E402

SAMPLE_PACKAGE = ROOT / "samples/packages/0000000001/V20261218-K7Q2M9XA"
SAMPLE_CSV = ROOT / "samples/accuracy/asbuilt_SAMPLE.csv"


def make_package(folder: pathlib.Path, walls=(), openings=(), rooms=(), measurements=()):
    folder.mkdir(parents=True, exist_ok=True)
    (folder / "floorplan.json").write_text(json.dumps(
        {"walls": list(walls), "openings": list(openings), "rooms": list(rooms), "floors": []}))
    (folder / "measurements.json").write_text(json.dumps({"measurements": list(measurements)}))
    return folder


def wall(wid, x1, y1, x2, y2, **extra):
    return {"id": wid, "start": {"x_ft": x1, "y_ft": y1}, "end": {"x_ft": x2, "y_ft": y2},
            "null_reasons": {}, **extra}


class ParsingTests(unittest.TestCase):
    def test_feet_inches_forms(self):
        cases = {
            "12' 1 1/4\"": 12 + 1.25 / 12,
            "12'-1\"": 12 + 1 / 12,
            "12'": 12.0,
            "3 1/2\"": 3.5 / 12,
            "1/4\"": 0.25 / 12,
            "40' 0\"": 40.0,
            "8'0.5\"": 8 + 0.5 / 12,
            "12 ft 6 in": 12.5,
        }
        for text, feet in cases.items():
            with self.subTest(text=text):
                self.assertAlmostEqual(compare.parse_feet_inches(text), feet, places=9)

    def test_expected_units(self):
        self.assertAlmostEqual(compare.parse_expected("12.5", "ft"), 12.5)
        self.assertAlmostEqual(compare.parse_expected("150", "in"), 12.5)
        self.assertAlmostEqual(compare.parse_expected("48 1/4", "in"), 48.25 / 12)
        self.assertAlmostEqual(compare.parse_expected("12' 6\"", "ftin"), 12.5)
        self.assertAlmostEqual(compare.parse_expected("12' 6\"", ""), 12.5)

    def test_bad_values_raise(self):
        for value, unit in (("", "ft"), ("abc", "ft"), ("12", "m"), ("12", "ftin"), ("1/0", "in"), ("12' x", "ftin")):
            with self.subTest(value=value, unit=unit), self.assertRaises(ValueError):
                compare.parse_expected(value, unit)

    def test_format_feet_inches(self):
        self.assertEqual(compare.format_feet_inches(12 + 1.25 / 12), "12' 1 1/4\"")
        self.assertEqual(compare.format_feet_inches(40.0), "40' 0\"")
        self.assertEqual(compare.format_feet_inches(-0.5), "-0' 6\"")


class ToleranceTests(unittest.TestCase):
    def test_short_lengths_use_one_inch(self):
        self.assertEqual(compare.tolerance_in(3.0), 1.0)            # 2% of 36 in = 0.72 in < 1 in

    def test_long_lengths_use_two_percent(self):
        self.assertAlmostEqual(compare.tolerance_in(40.0), 9.6)    # 2% of 480 in

    def test_boundary_counts_as_within(self):
        elements = {"O-1": {"id": "O-1", "width_ft": 3.0 + 1 / 12, "null_reasons": {}}}
        rows = compare.compare(elements, [(2, {"element_id": "O-1", "field": "width_ft", "expected": "36",
                                               "unit": "in"})])
        self.assertTrue(rows[0].within)
        self.assertAlmostEqual(rows[0].difference_in, 1.0)


class CompareTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.dir = pathlib.Path(self.tmp.name)

    def tearDown(self):
        self.tmp.cleanup()

    def run_rows(self, csv_text, **package):
        pkg = make_package(self.dir / "pkg", **package)
        csv_path = self.dir / "asbuilt.csv"
        csv_path.write_text(csv_text)
        return compare.run(pkg, csv_path)

    def test_wall_length_from_points_including_diagonal(self):
        rows, summary = self.run_rows(
            "element_id,field,expected,unit,note\nW-1,length,5' 0\",ftin,\nW-2,length,10,ft,\n",
            walls=[wall("W-1", 0, 0, 3, 4), wall("W-2", 1, 1, 1, 11)])
        self.assertAlmostEqual(rows[0].package_ft, 5.0)
        self.assertTrue(all(r.within for r in rows))
        self.assertEqual(summary["result"], "PASS")

    def test_sign_of_difference_is_package_minus_expected(self):
        rows, _ = self.run_rows("element_id,field,expected,unit\nO-1,width_ft,34,in\n",
                                openings=[{"id": "O-1", "width_ft": 3.0, "null_reasons": {}}])
        self.assertAlmostEqual(rows[0].difference_in, 2.0)
        self.assertFalse(rows[0].within)

    def test_unknown_element_and_null_value_are_reported_and_not_passing(self):
        rows, summary = self.run_rows(
            "element_id,field,expected,unit\nW-9,length,10,ft\nO-1,height_ft,80,in\nW-1,length,10,ft\n",
            walls=[wall("W-1", 0, 0, 10, 0)],
            openings=[{"id": "O-1", "width_ft": 3.0, "height_ft": None,
                       "null_reasons": {"height_ft": "Blocked by furniture"}}])
        self.assertEqual(rows[0].problem, "not in package")
        self.assertEqual(rows[1].problem, "null: Blocked by furniture")
        self.assertFalse(rows[0].within or rows[1].within)
        self.assertEqual(summary["within_tolerance"], 1)
        self.assertEqual(summary["compared"], 1)
        self.assertEqual(summary["not_compared"], 2)
        self.assertEqual(summary["result"], "FAIL")          # 1 of 3

    def test_null_wall_point_reports_reason(self):
        w = wall("W-1", 0, 0, 10, 0)
        w["end"] = None
        w["null_reasons"] = {"end": "Corner hidden behind cabinets"}
        rows, _ = self.run_rows("element_id,field,expected,unit\nW-1,length,10,ft\n", walls=[w])
        self.assertEqual(rows[0].problem, "null: Corner hidden behind cabinets")

    def test_measurement_room_and_inch_fields(self):
        rows, _ = self.run_rows(
            "element_id,field,expected,unit\nM-1,length_ft,40' 0\",ftin\nR-1,ceiling_height_ft,96,in\n"
            "M-1,thickness_in,5.5,in\n",
            rooms=[{"id": "R-1", "ceiling_height_ft": 8.0, "null_reasons": {}}],
            measurements=[{"id": "M-1", "length_ft": 40.0, "thickness_in": 5.5, "null_reasons": {}}])
        self.assertTrue(all(r.within for r in rows), [r.problem for r in rows])

    def test_missing_field_and_bad_expected_are_not_passing(self):
        rows, _ = self.run_rows("element_id,field,expected,unit\nO-1,sill_height_ft,3,ft\nO-1,width_ft,wide,ft\n",
                                openings=[{"id": "O-1", "width_ft": 3.0, "null_reasons": {}}])
        self.assertIn("not in package", rows[0].problem)
        self.assertTrue(rows[1].problem.startswith("bad expected value"))
        self.assertFalse(rows[0].within or rows[1].within)

    def test_threshold_95_percent(self):
        # Distinct walls: the same element+field twice now counts once.
        walls = [wall(f"W-{i}", 0, 0, 10, 0) for i in range(1, 22)]
        lines = ["element_id,field,expected,unit"] + [f"W-{i},length,10,ft" for i in range(1, 20)] + ["W-20,length,9,ft"]
        _, summary = self.run_rows("\n".join(lines) + "\n", walls=walls)
        self.assertEqual(summary["percent_within"], 95.0)
        self.assertEqual(summary["result"], "PASS")
        lines.append("W-21,length,9,ft")
        _, summary = self.run_rows("\n".join(lines) + "\n", walls=walls)
        self.assertEqual(summary["result"], "FAIL")
        self.assertEqual(summary["max_abs_error_in"], 12.0)

    def test_comments_and_blank_lines_skipped_and_line_numbers_kept(self):
        rows, _ = self.run_rows("# fictional\n\nelement_id,field,expected,unit\n\nW-1,length,10,ft\n",
                                walls=[wall("W-1", 0, 0, 10, 0)])
        self.assertEqual(len(rows), 1)
        self.assertEqual(rows[0].line, 5)

    def test_empty_csv_fails(self):
        _, summary = self.run_rows("element_id,field,expected,unit\n", walls=[])
        self.assertEqual(summary["result"], "FAIL")
        self.assertIsNone(summary["mean_abs_error_in"])

    def test_input_errors(self):
        pkg = make_package(self.dir / "pkg")
        bad_header = self.dir / "bad.csv"
        bad_header.write_text("id,value\nW-1,10\n")
        with self.assertRaises(compare.InputError):
            compare.run(pkg, bad_header)
        with self.assertRaises(compare.InputError):
            compare.run(self.dir / "nope", bad_header)
        (pkg / "measurements.json").unlink()
        good = self.dir / "good.csv"
        good.write_text("element_id,field,expected,unit\n")
        with self.assertRaises(compare.InputError):
            compare.run(pkg, good)

    def test_conflicting_duplicate_rows_are_a_conflict_not_compared(self):
        rows, summary = self.run_rows("element_id,field,expected,unit\nW-1,length,10,ft\nW-1,length,11,ft\n"
                                      "W-1,length,10,ft\n", walls=[wall("W-1", 0, 0, 10, 0)])
        self.assertEqual(len(rows), 1)
        self.assertFalse(rows[0].within)
        self.assertIn("conflicting expected values on lines 2, 3", rows[0].problem)
        self.assertEqual(summary["compared"], 0)
        self.assertEqual(len(summary["warnings"]), 2)

    def test_same_value_written_two_ways_is_a_duplicate(self):
        rows, summary = self.run_rows("element_id,field,expected,unit\nW-1,length,10,ft\nW-1,length,120,in\n",
                                      walls=[wall("W-1", 0, 0, 10, 0)])
        self.assertEqual(len(rows), 1)
        self.assertTrue(rows[0].within)
        self.assertIn("counted once", summary["warnings"][0])

    def test_csv_neither_utf8_nor_cp1252_is_input_error(self):
        pkg = make_package(self.dir / "pkg", walls=[wall("W-1", 0, 0, 10, 0)])
        bad = self.dir / "bad.csv"
        bad.write_bytes(b"element_id,field,expected,unit,note\nW-1,length,10,ft,\x81\n")
        with self.assertRaises(compare.InputError):
            compare.run(pkg, bad)

    def test_package_list_that_is_not_a_list_is_input_error(self):
        pkg = make_package(self.dir / "pkg")
        (pkg / "floorplan.json").write_text(json.dumps({"walls": 5}))
        good = self.dir / "good.csv"
        good.write_text("element_id,field,expected,unit\n")
        with self.assertRaises(compare.InputError):
            compare.run(pkg, good)


class CommandLineTests(unittest.TestCase):
    def call(self, *args):
        out, err = io.StringIO(), io.StringIO()
        with contextlib.redirect_stdout(out), contextlib.redirect_stderr(err):
            code = compare.main([str(a) for a in args])
        return code, out.getvalue(), err.getvalue()

    def test_sample_passes_with_one_outlier(self):
        code, out, _ = self.call(SAMPLE_PACKAGE, SAMPLE_CSV)
        self.assertEqual(code, 0)
        self.assertIn("Result: PASS", out)
        self.assertIn("20 of 21", out)

    def test_sample_json(self):
        code, out, _ = self.call(SAMPLE_PACKAGE, SAMPLE_CSV, "--json")
        self.assertEqual(code, 0)
        data = json.loads(out)
        self.assertEqual(data["summary"]["rows"], 21)
        self.assertEqual(data["summary"]["within_tolerance"], 20)
        outlier = [r for r in data["rows"] if not r["within"]]
        self.assertEqual([(r["element_id"], r["field"]) for r in outlier], [("O-4", "width_ft")])
        self.assertAlmostEqual(outlier[0]["difference_in"], -2.0)

    def test_stricter_threshold_fails_with_exit_1(self):
        code, out, _ = self.call(SAMPLE_PACKAGE, SAMPLE_CSV, "--threshold", "100")
        self.assertEqual(code, 1)
        self.assertIn("Result: FAIL", out)

    def test_unreadable_input_exit_2(self):
        code, _, err = self.call(SAMPLE_PACKAGE, ROOT / "does-not-exist.csv")
        self.assertEqual(code, 2)
        self.assertIn("error:", err)

    def test_sample_csv_says_it_is_fictional(self):
        first = SAMPLE_CSV.read_text().splitlines()[0]
        self.assertTrue(first.startswith("#"))
        self.assertIn("MADE-UP", first)


if __name__ == "__main__":
    unittest.main()
