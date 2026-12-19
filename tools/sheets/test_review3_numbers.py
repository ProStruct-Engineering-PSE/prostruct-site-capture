"""Round 3 review: odd numbers end the run with a clear message and exit code 2; nothing is written.
- NaN, Infinity, -Infinity (not JSON) and literals that overflow a float.
- A position far off any building (a beam run 1e12 ft long filled the memory and the process was killed).

    python3 -m unittest discover -s tools/sheets -p 'test_*.py'
"""
import json
import os
import unittest

import make_sheets as ms
from test_make_sheets import Case, framing_package, run


class OddNumbersRefused(Case):
    def assertRefused(self, folder, needle):
        out = os.path.join(self.tmp, "out")
        code, _, err = self.run_cli(folder, "--out", out)
        self.assertEqual(code, 2, err)
        self.assertIn(needle, err)
        self.assertFalse(os.path.exists(out))

    def edit_text(self, folder, name, old, new):
        path = os.path.join(folder, name)
        with open(path, encoding="utf-8") as f:
            text = f.read()
        self.assertIn(old, text)
        with open(path, "w", encoding="utf-8") as f:
            f.write(text.replace(old, new, 1))

    def test_nan_in_a_wall(self):
        folder = framing_package(self)
        self.edit_text(folder, "floorplan.json", '"x_ft": 40', '"x_ft": NaN')
        self.assertRefused(folder, "floorplan.json")

    def test_infinity_in_a_run(self):
        folder = framing_package(self)
        self.edit_text(folder, "framing_plan.json", '"x_ft": 20', '"x_ft": Infinity')
        self.assertRefused(folder, "framing_plan.json")

    def test_overflowing_literal(self):
        folder = framing_package(self)
        self.edit_text(folder, "floorplan.json", '"x_ft": 40', '"x_ft": 1e999')
        self.assertRefused(folder, "floorplan.json")

    def test_beam_far_off_the_plan(self):
        runs = [run("FP-3", "beam", "line", [(20, 0), (1e12, 30)], "BM-1", "y")]
        folder = framing_package(self, runs=runs)
        self.assertRefused(folder, "framing_plan.json")

    def test_wall_far_off_the_plan(self):
        folder = framing_package(self)
        self.edit_text(folder, "floorplan.json", '"x_ft": 40', '"x_ft": 1000000000.0')
        self.assertRefused(folder, "floorplan.json")

    def test_a_long_but_real_building_still_draws(self):
        runs = [run("FP-3", "beam", "line", [(20, 0), (20, 900)], "BM-1", "y")]
        folder = framing_package(self, runs=runs)
        code, _, err = self.run_cli(folder, "--out", os.path.join(self.tmp, "out"))
        self.assertEqual(code, 0, err)


if __name__ == "__main__":
    unittest.main()


class ManyItemsStayQuick(Case):
    """3000 posts took about 11 s (label placement compared every point with every earlier label)."""

    def test_three_thousand_posts(self):
        import time
        from test_make_sheets import box_walls, floorplan, member
        members = [member(f"P-{i}", "post", "4x4", None, None) for i in range(3000)]
        runs = [run(f"FP-{i}", "post", "point", [(1 + i % 38, 1 + (i // 38) % 28)], f"P-{i}") for i in range(3000)]
        folder = self.package(floorplan=floorplan(box_walls()), structure={"members": members},
                              framing_plan={"format_version": "0.1", "runs": runs})
        start = time.monotonic()
        code, _, err = self.run_cli(folder, "--out", os.path.join(self.tmp, "out"))
        self.assertEqual(code, 0, err)
        self.assertLess(time.monotonic() - start, 5.0)
