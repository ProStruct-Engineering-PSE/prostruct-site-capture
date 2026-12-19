"""Round 3 review: NaN, Infinity and -Infinity are not JSON numbers. Python's json module accepts them (and turns
1e999 into Infinity), so the validator must refuse them itself and name the file.

    python3 -m unittest discover -s tools/validator -p 'test_*.py'
"""
import json
import unittest

from test_validate_package import Broken, QUESTIONS, vp

FILE = "framing_plan.json"


class NotANumberFails(unittest.TestCase):
    def setUp(self):
        self.b = Broken()

    def tearDown(self):
        self.b.cleanup()

    def first_point_x(self, value):
        def fn(o):
            run = next(r for r in o["runs"] if r["points"])
            run["points"][0]["x_ft"] = value
        self.b.edit(FILE, fn)

    def assertRefused(self, file_name):
        errs = self.b.errors(QUESTIONS)
        self.assertTrue(any(file_name in e and "not a finite number" in e for e in errs),
                        f"expected {file_name} to be refused, got {errs}")

    def test_nan_in_framing_point(self):
        self.first_point_x(float("nan"))
        self.assertRefused(FILE)

    def test_infinity_in_framing_point(self):
        self.first_point_x(float("inf"))
        self.assertRefused(FILE)

    def test_minus_infinity_in_floorplan(self):
        self.b.edit("floorplan.json", lambda o: o["walls"][0].update({"length_ft": float("-inf")}))
        self.assertRefused("floorplan.json")

    def test_huge_literal_that_overflows_to_infinity(self):
        p = self.b.dir / FILE
        text = p.read_text()
        obj = json.loads(text)
        run = next(r for r in obj["runs"] if r["points"])
        run["points"][0]["x_ft"] = 123456.789
        p.write_text(json.dumps(obj, indent=2).replace("123456.789", "1e999"))
        self.b.refresh()
        self.assertRefused(FILE)


if __name__ == "__main__":
    unittest.main()
