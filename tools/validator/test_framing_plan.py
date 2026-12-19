"""Framing on the plan (the optional file framing_plan.json): the samples pass, a package without the file passes,
and each broken copy fails for the reason it was broken.

    python3 -m unittest discover -s tools/validator -p 'test_*.py'
"""
import json
import unittest

import test_validate_package as base
from test_validate_package import Broken, PKG, QUESTIONS, ROOT, vp

SKETCH = ROOT / "samples" / "packages" / "0000000001" / "V20261229-S5N4H8ZD"
FILE = "framing_plan.json"


def run(obj, rid):
    return next(r for r in obj["runs"] if r["id"] == rid)


class SamplesPass(unittest.TestCase):
    def test_scanned_plan_sample(self):
        rep = vp.validate(PKG, QUESTIONS)
        self.assertEqual(rep.errors, [])
        self.assertEqual([w for w in rep.warnings if FILE in w], [])
        plan = json.loads((PKG / FILE).read_text())
        self.assertEqual({r["frame"] for r in plan["runs"]}, {"floorplan"})
        # One run of each shape, a bearing wall by its wall ID, and one with no position and a reason.
        self.assertEqual({r["shape"] for r in plan["runs"]}, {"area", "line", "point"})
        wall = run(plan, "FP-5")
        self.assertEqual((wall["kind"], wall["wall_id"], wall["points"], wall["null_reasons"]),
                         ("bearing_wall", "W-5", None, {}))
        unknown = run(plan, "FP-6")
        self.assertIsNone(unknown["points"])
        self.assertGreaterEqual(len(unknown["null_reasons"]["points"]), 3)
        # Sizes, spacing and direction are not repeated in the run: they stay on the member.
        for r in plan["runs"]:
            for f in ("nominal", "spacing_in", "direction", "width_in", "depth_in"):
                self.assertNotIn(f, r)
        self.assertIn(FILE, [f["path"] for f in json.loads((PKG / "manifest.json").read_text())["files"]])

    def test_correction_carries_the_runs(self):
        self.assertEqual(vp.validate(base.CORRECTION, QUESTIONS).errors, [])
        plan = json.loads((base.CORRECTION / FILE).read_text())
        self.assertEqual({r.get("carried_from_visit") for r in plan["runs"]}, {PKG.name})

    def test_sketch_sample(self):
        self.assertEqual(vp.validate(SKETCH, QUESTIONS).errors, [])
        plan = json.loads((SKETCH / FILE).read_text())
        self.assertEqual({r["frame"] for r in plan["runs"]}, {"sketch"})
        # Nothing on a sketch is a measured position.
        self.assertEqual({r["method"] for r in plan["runs"] if r["points"] is not None}, {"estimated"})
        self.assertEqual(len(plan["sketch_rooms"]), 2)
        wall = next(r for r in plan["runs"] if r["kind"] == "bearing_wall")
        self.assertIsNone(wall["wall_id"])
        self.assertIn("wall_id", wall["null_reasons"])

    def test_old_package_without_the_file_still_passes(self):
        b = Broken()
        self.addCleanup(b.cleanup)
        (b.dir / FILE).unlink()
        b.edit("manifest.json", lambda m: m.update({"files": [f for f in m["files"] if f["path"] != FILE]}))
        self.assertEqual(b.errors(QUESTIONS), [])


class BrokenFramingFails(unittest.TestCase):
    def setUp(self):
        self.b = Broken()

    def tearDown(self):
        self.b.cleanup()

    def break_run(self, rid, fn):
        self.b.edit(FILE, lambda o: fn(run(o, rid)))

    def assertFails(self, needle):
        errs = self.b.errors(QUESTIONS)
        self.assertTrue(any(needle in e for e in errs), f"expected an error containing {needle!r}, got {errs}")

    def test_duplicate_id(self):
        self.break_run("FP-2", lambda r: r.update({"id": "FP-1"}))
        self.assertFails("ID is used twice")

    def test_member_does_not_exist(self):
        self.break_run("FP-1", lambda r: r.update({"member_id": "J-9"}))
        self.assertFails("member 'J-9' does not exist")

    def test_kind_does_not_match_member_type(self):
        self.break_run("FP-1", lambda r: r.update({"member_id": "CJ-1"}))
        self.assertFails("kind joists does not match member 'CJ-1' (ceiling_joist)")

    def test_member_run_without_member(self):
        self.break_run("FP-4", lambda r: r.update({"member_id": None}))
        self.assertFails("needs member_id")

    def test_shape_does_not_match_kind(self):
        self.break_run("FP-3", lambda r: r.update({"shape": "area"}))
        self.assertFails("a header run is drawn as line, not area")

    def test_point_counts(self):
        self.break_run("FP-1", lambda r: r.update({"points": r["points"][:2]}))
        self.assertFails("an area needs at least 3 different points")
        self.break_run("FP-3", lambda r: r.update({"points": [r["points"][0], r["points"][0]]}))
        self.assertFails("a line needs exactly 2 different points")
        self.break_run("FP-4", lambda r: r.update({"points": r["points"] * 2}))
        self.assertFails("a point needs exactly 1 point")

    def test_unknown_position_needs_a_reason(self):
        self.break_run("FP-6", lambda r: r.update({"null_reasons": {}}))
        self.assertFails("'points' is null without a reason")

    def test_reason_too_short(self):
        self.break_run("FP-6", lambda r: r.update({"null_reasons": {"points": "  ? "}}))
        self.assertFails("blank or too short")

    def test_reason_given_for_a_position_that_exists(self):
        self.break_run("FP-4", lambda r: r.update({"null_reasons": {"points": "Not sure"}}))
        self.assertFails("gives a reason for 'points' but it has a value")

    def test_position_without_method(self):
        self.break_run("FP-4", lambda r: r.update({"method": None}))
        self.assertFails("has a position but no method")

    def test_no_position_but_a_method(self):
        self.break_run("FP-6", lambda r: r.update({"method": "seen"}))
        self.assertFails("no position, so no method")

    def test_bearing_wall_must_exist(self):
        self.break_run("FP-5", lambda r: r.update({"wall_id": "W-99"}))
        self.assertFails("wall 'W-99' does not exist")

    def test_bearing_wall_must_be_marked_bearing(self):
        self.break_run("FP-5", lambda r: r.update({"wall_id": "W-1"}))
        self.assertFails("wall 'W-1' is not marked bearing: true")

    def test_bearing_wall_on_scanned_plan_needs_its_wall(self):
        self.break_run("FP-5", lambda r: r.update({"wall_id": None, "null_reasons": {"points": "Not sure where"}}))
        self.assertFails("a bearing wall on the scanned plan needs wall_id")

    def test_bearing_wall_with_wall_has_no_points_of_its_own(self):
        self.break_run("FP-5", lambda r: r.update({"points": [{"x_ft": 12.5, "y_ft": 0}, {"x_ft": 12.5, "y_ft": 30}],
                                                   "method": "seen"}))
        self.assertFails("the wall holds the position")

    def test_wall_id_on_a_member_run(self):
        self.break_run("FP-3", lambda r: r.update({"wall_id": "W-1"}))
        self.assertFails("only a bearing wall run has wall_id")

    def test_floor_building_room_must_exist(self):
        self.break_run("FP-1", lambda r: r.update({"floor_id": "third"}))
        self.assertFails("floor 'third' does not exist")
        self.break_run("FP-1", lambda r: r.update({"floor_id": "first", "building_id": "B-9"}))
        self.assertFails("building 'B-9' does not exist")
        self.break_run("FP-1", lambda r: r.update({"building_id": "B-1", "room_id": "R-9"}))
        self.assertFails("room 'R-9' does not exist")

    def test_room_on_another_floor(self):
        self.break_run("FP-1", lambda r: r.update({"room_id": "R-3"}))
        self.assertFails("room 'R-3' is on another floor")

    def test_sketch_frame_on_a_scanned_floor(self):
        self.break_run("FP-4", lambda r: r.update({"frame": "sketch", "method": "estimated"}))
        self.assertFails("frame must be 'floorplan'")

    def test_unknown_null_reason_field(self):
        self.break_run("FP-4", lambda r: r.update({"null_reasons": {"kind": "Not sure"}}))
        self.assertFails("null_reasons names unknown field 'kind'")

    def test_size_copied_into_a_run_is_refused(self):
        """Sizes live on the member only: the schema has no such field in a run."""
        self.break_run("FP-1", lambda r: r.update({"nominal": "2x8"}))
        self.assertFails("unknown field 'nominal'")

    def test_text_scan_reaches_the_file(self):
        self.break_run("FP-4", lambda r: r.update({"note": "call 555-123-4567"}))
        self.assertFails("looks like a phone number")

    def test_wrong_visit_id(self):
        self.b.edit(FILE, lambda o: o.update({"visit_id": "V20261218-AAAAAAAA"}))
        self.assertFails("visit_id V20261218-AAAAAAAA differs")


class BrokenSketchFails(unittest.TestCase):
    def setUp(self):
        self.b = Broken(SKETCH)

    def tearDown(self):
        self.b.cleanup()

    def assertFails(self, needle):
        errs = self.b.errors(QUESTIONS)
        self.assertTrue(any(needle in e for e in errs), f"expected an error containing {needle!r}, got {errs}")

    def test_floorplan_frame_without_walls(self):
        self.b.edit(FILE, lambda o: run(o, "FP-4").update({"frame": "floorplan", "method": "seen"}))
        self.assertFails("frame must be 'sketch': this floor has no scanned walls")

    def test_sketch_position_is_never_measured(self):
        self.b.edit(FILE, lambda o: run(o, "FP-4").update({"method": "measured"}))
        self.assertFails("a position on the sketch is always method 'estimated'")

    def test_sketched_bearing_wall_needs_the_reason(self):
        self.b.edit(FILE, lambda o: run(o, "FP-5").update({"null_reasons": {}}))
        self.assertFails("'wall_id' is null without a reason")

    def test_sketch_room_must_exist(self):
        self.b.edit(FILE, lambda o: run(o, "FP-1").update({"sketch_room_id": "SK-9"}))
        self.assertFails("sketch room 'SK-9' does not exist")

    def test_scanned_room_named_on_a_sketch(self):
        self.b.edit(FILE, lambda o: run(o, "FP-1").update({"room_id": "R-1"}))
        self.assertFails("a run on the sketch can't name a scanned room")

    def test_sketch_room_is_estimated(self):
        self.b.edit(FILE, lambda o: o["sketch_rooms"][0].update({"method": "scan"}))
        self.assertFails("a sketch is always method 'estimated'")


class Warnings(unittest.TestCase):
    def warnings(self, rid, fn):
        b = Broken()
        self.addCleanup(b.cleanup)
        b.edit(FILE, lambda o: fn(run(o, rid)))
        rep = vp.validate(b.dir, QUESTIONS)
        self.assertEqual(rep.errors, [])
        return [w for w in rep.warnings if FILE in w]

    def test_point_far_outside_the_walls_warns_only(self):
        w = self.warnings("FP-4", lambda r: r.update({"points": [{"x_ft": 80, "y_ft": 15}]}))
        self.assertTrue(any("outside the walls" in x for x in w), w)

    def test_point_just_outside_does_not_warn(self):
        self.assertEqual(self.warnings("FP-4", lambda r: r.update({"points": [{"x_ft": 43, "y_ft": 15}]})), [])

    def test_line_across_its_member_direction_warns(self):
        # H-1 is recorded as running along x; the line is drawn along y.
        w = self.warnings("FP-3", lambda r: r.update({"points": [{"x_ft": 25, "y_ft": 0}, {"x_ft": 25, "y_ft": 5}]}))
        self.assertTrue(any("degrees away from the direction" in x for x in w), w)


class WrongShapesNeverCrash(unittest.TestCase):
    def test_review3_wrong_types_are_reported_not_crashed_on(self):
        """Whatever is in framing_plan.json, the validator answers with errors, never with a Python exception."""
        edits = [
            lambda o: run(o, "FP-3").update({"points": [{"x_ft": 1}, {"x_ft": 2, "y_ft": 3}]}),
            lambda o: run(o, "FP-3").update({"points": [{"x_ft": "a", "y_ft": 1}, {"x_ft": 2, "y_ft": 3}]}),
            lambda o: run(o, "FP-4").update({"points": [{"x_ft": "a", "y_ft": None}]}),
            lambda o: run(o, "FP-1").update({"id": ["FP-1"]}),
            lambda o: run(o, "FP-1").update({"member_id": {"a": 1}, "room_id": ["R-1"], "sketch_room_id": {"b": 2}}),
            lambda o: run(o, "FP-1").update({"building_id": ["B-1"], "floor_id": {"c": 3}}),
            lambda o: run(o, "FP-5").update({"wall_id": ["W-5"]}),
            lambda o: run(o, "FP-1").update({"kind": ["joists"], "null_reasons": ["points"]}),
            lambda o: o.update({"sketch_rooms": [{"id": ["SK-1"], "building_id": {"a": 1}, "floor_id": [1], "points": 5}]}),
        ]
        for i, edit in enumerate(edits):
            b = Broken()
            self.addCleanup(b.cleanup)
            b.edit(FILE, edit)
            self.assertTrue(b.errors(QUESTIONS), i)

    def test_review3_warnings_do_not_crash_on_a_bad_wall_point_or_member_direction(self):
        """The two warnings read other files; a wrong value there is that file's error, not a crash here."""
        b = Broken()
        self.addCleanup(b.cleanup)
        b.edit("floorplan.json", lambda o: o["walls"][0].update({"start": {"y_ft": 0}}))
        self.assertTrue(b.errors(QUESTIONS))
        c = Broken()
        self.addCleanup(c.cleanup)
        member = run(json.loads((PKG / FILE).read_text()), "FP-3")["member_id"]
        c.edit("structure.json", lambda o: next(m for m in o["members"] if m["id"] == member).update({"direction": "z"}))
        self.assertTrue(c.errors(QUESTIONS))


if __name__ == "__main__":
    unittest.main()
