"""D-PG-9: plangen_fields.json, the optional file with the facts the plan generator export needs (wall line,
tape-check corners, member use and ends, chimney point). Made-up data only."""
import json
import pathlib
import unittest

import validate_package as vp

ROOT = pathlib.Path(__file__).resolve().parents[2]
SAMPLE = ROOT / "samples" / "packages" / "0000000001" / "V20270119-H6G2P4ND"
QUESTIONS = ROOT / "samples" / "site_questions_SAMPLE_v2.json"


def load():
    data = {name: json.loads((SAMPLE / f"{name}.json").read_text())
            for name in ("floorplan", "structure", "measurements")}
    data["plangen_fields"] = json.loads((SAMPLE / "plangen_fields.json").read_text())
    return data


def errors(data):
    rep = vp.Report()
    vp.check_plangen_fields(data, rep)
    return rep.errors


def schema_errors(pg):
    rep = vp.Report()
    vp.check_schema(pg, vp.load_schemas()["plangen_fields"], "plangen_fields.json", rep)
    return rep.errors


class PlangenFieldTests(unittest.TestCase):
    def test_sample_with_every_field_is_valid(self):
        self.assertEqual(vp.validate(SAMPLE, QUESTIONS).errors, [])
        self.assertEqual(errors(load()), [])
        self.assertEqual(schema_errors(load()["plangen_fields"]), [])

    def test_v01_files_of_the_sample_carry_none_of_it(self):
        for name in ("floorplan.json", "structure.json", "measurements.json"):
            text = (SAMPLE / name).read_text()
            for word in ("wall_line", "face_side", "from_corner", "plan_point", '"ends"', '"use"'):
                self.assertNotIn(word, text, name)

    def test_wall_line_and_face_side_go_together(self):
        d = load()
        del d["plangen_fields"]["walls"][0]["face_side"]
        w5 = next(w for w in d["plangen_fields"]["walls"] if w["id"] == "W-5")
        w5["face_side"] = "left"
        self.assertEqual(errors(d), ["plangen_fields.json wall W-1: wall_line 'face' needs face_side (left or right)",
                                     "plangen_fields.json wall W-5: face_side is only for wall_line 'face'"])

    def test_schema_refuses_unknown_words(self):
        for edit in (lambda pg: pg["walls"][0].update(wall_line="unknown"),
                     lambda pg: pg["walls"][0].update(face_side="inside"),
                     lambda pg: pg["tape_checks"][0].update(from_corner="SW corner"),
                     lambda pg: pg["members"][0].update(use="attic"),
                     lambda pg: pg["members"][3].update(ends={"start": "R-1", "end": None}),
                     lambda pg: pg["chimneys"][0].pop("plan_point"),
                     lambda pg: pg["walls"][0].update(bearing=True)):
            pg = load()["plangen_fields"]
            edit(pg)
            self.assertTrue(schema_errors(pg))

    def test_entries_name_real_records_once(self):
        d = load()
        pg = d["plangen_fields"]
        pg["walls"].append({"id": "W-99", "wall_line": "centreline"})
        pg["walls"].append(dict(pg["walls"][0]))
        pg["tape_checks"].append({"id": "M-3", "from_corner": "W-1.start"})      # M-3 is a height
        pg["chimneys"][1]["id"] = "CH-9"
        self.assertEqual(errors(d), ["plangen_fields.json walls: W-99 is not a wall in this package",
                                     "plangen_fields.json walls: W-1 is listed twice",
                                     "plangen_fields.json tape_checks: M-3 is not a tape check in this package",
                                     "plangen_fields.json chimneys: CH-9 is not a chimney in this package"])

    def test_corners_point_at_real_buildings_and_walls(self):
        d = load()
        d["plangen_fields"]["tape_checks"][0].update(from_corner="B-9.SW", to_corner="W-99.end")
        self.assertEqual(errors(d), [
            "plangen_fields.json tape check M-1: from_corner names building B-9, which does not exist",
            "plangen_fields.json tape check M-1: to_corner names wall W-99, which does not exist"])

    def test_ends_only_on_beams_girders_headers_and_name_walls_or_posts(self):
        d = load()
        members = d["plangen_fields"]["members"]
        members[0]["ends"] = {"start": "W-1", "end": None}                     # J-1, a joist
        h = next(x for x in members if x["id"] == "H-1")
        h["ends"] = {"start": "P-1", "end": "J-1"}                             # P-1 is a post (fine); J-1 is not
        self.assertEqual(errors(d), [
            "plangen_fields.json member J-1: ends are only for a beam, girder or header",
            "plangen_fields.json member H-1: ends.end 'J-1' is not a wall or a post in this package"])

    def test_chimney_building_must_exist(self):
        d = load()
        d["plangen_fields"]["chimneys"][1]["building_id"] = "B-7"
        self.assertEqual(errors(d), ["plangen_fields.json chimney CH-2: building B-7 does not exist"])

    def test_package_without_the_file_is_unchanged(self):
        old = ROOT / "samples" / "packages" / "0000000001" / "V20261218-K7Q2M9XA"
        self.assertFalse((old / "plangen_fields.json").exists())
        self.assertEqual(vp.validate(old, QUESTIONS).errors, [])


if __name__ == "__main__":
    unittest.main()
