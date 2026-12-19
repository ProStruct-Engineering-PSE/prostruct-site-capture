"""Round 3 review: NaN, Infinity and -Infinity are not JSON. The export must stop with a clear error and exit code 2
and write nothing, instead of quietly treating the wall as "point missing".

    python3 -m unittest discover -s tools/plangen_export -p 'test_*.py'
"""
import json
import os
import unittest

import export
from test_export import Pkg, rectangle, building


class NotANumberRefused(unittest.TestCase):
    def check_refused(self, mutate, name="floorplan.json"):
        walls = rectangle(40, 30)
        fp = {"buildings": [building()], "walls": walls}
        p = Pkg(self, fp)
        path = os.path.join(p.dir, name)
        with open(path, encoding="utf-8") as f:
            text = f.read()
        with open(path, "w", encoding="utf-8") as f:
            f.write(mutate(text))
        with self.assertRaises(export.ExportError) as cm:
            export.build_export(p.dir, p.checklist_path)
        self.assertIn(name, str(cm.exception))
        self.assertIn("finite", str(cm.exception))
        out = os.path.join(p.tmp.name, "out")
        self.assertEqual(export.main([p.dir, "--out", out, "--checklist", p.checklist_path]), 2)
        self.assertFalse(os.path.exists(out))

    def test_nan(self):
        self.check_refused(lambda t: t.replace('"x_ft": 40', '"x_ft": NaN', 1))

    def test_infinity(self):
        self.check_refused(lambda t: t.replace('"x_ft": 40', '"x_ft": Infinity', 1))

    def test_minus_infinity_thickness(self):
        self.check_refused(lambda t: t.replace('"thickness_in": 6.0', '"thickness_in": -Infinity', 1))

    def test_overflowing_literal(self):
        self.check_refused(lambda t: t.replace('"x_ft": 40', '"x_ft": 1e999', 1))


if __name__ == "__main__":
    unittest.main()
