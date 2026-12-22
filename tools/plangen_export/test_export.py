"""Tests for tools/plangen_export/export.py. Standard library only. All data here is made up."""
import glob
import json
import math
import os
import random
import sys
import tempfile
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.abspath(os.path.join(HERE, "..", ".."))
sys.path.insert(0, HERE)
import export  # noqa: E402

SAMPLES = sorted(glob.glob(os.path.join(REPO, "samples", "packages", "0000000001", "*", "")))
VISIT = "V20990101-TESTTEST"

CHECKLIST = {"items": [
    {"id": "BLD-4", "plangen_map": [
        {"record": "floorplan.buildings", "field": "exterior_wall_finish", "path": "finishes.exterior_wall"}]},
    {"id": "FN-1", "plangen_map": [
        {"record": "structure.foundations", "field": "footing_width_in", "path": "existing_footings.width_in"},
        {"record": "structure.foundations", "field": "footing_bars", "path": "existing_footings.bars"}]},
    {"id": "RF-1", "plangen_map": [
        {"record": "structure.roofing", "field": "roof_sheathing", "path": None, "hint": "roof panel type"}]},
    {"id": "RF-3", "plangen_map": [
        {"record": "structure.chimneys", "field": "material", "path": "chimneys[].material"},
        {"record": "structure.chimneys", "field": "stories", "path": "chimneys[].stories"}]},
    {"id": "ARR-1"},
]}


def wall(wid, x1, y1, x2, y2, t=6.0, side="exterior", floor="first", building="B-1", **extra):
    w = {"id": wid, "building_id": building, "floor_id": floor, "start": {"x_ft": x1, "y_ft": y1},
         "end": {"x_ft": x2, "y_ft": y2}, "thickness_in": t, "side": side, "status": "existing",
         "null_reasons": {}}
    w.update(extra)
    return w


def rectangle(width, depth, t=6.0, **kw):
    """Four exterior walls, centrelines on a width x depth rectangle from (0, 0)."""
    return [wall("W-1", 0, 0, width, 0, t, **kw), wall("W-2", width, 0, width, depth, t, **kw),
            wall("W-3", width, depth, 0, depth, t, **kw), wall("W-4", 0, depth, 0, 0, t, **kw)]


def building(north=90, bid="B-1", **extra):
    b = {"id": bid, "name": "PRIVATE-NAME", "north_angle_deg": north, "photos": ["IMG_001"], "null_reasons": {}}
    b.update(extra)
    return b


class Pkg:
    """A made-up package in a temporary folder."""

    def __init__(self, test, floorplan=None, structure=None, checklist_items=("BLD-4", "FN-1", "RF-1", "RF-3"),
                 manifest=None, checklist=CHECKLIST, extra_files=None):
        self.tmp = tempfile.TemporaryDirectory()
        test.addCleanup(self.tmp.cleanup)
        self.dir = os.path.join(self.tmp.name, "pkg")
        os.makedirs(self.dir)
        m = {"format": "site-capture-package", "format_version": "0.1", "project_number": "0000000001",
             "visit_id": VISIT, "address": "PRIVATE-ADDRESS", "gps": {"lat": 12.345678, "lon": -98.765432},
             "visited_by": {"engineer_id": "ENG-0001", "name": "PRIVATE-PERSON"}}
        m.update(manifest or {})
        files = {"manifest.json": m}
        if floorplan is not None:
            files["floorplan.json"] = floorplan
        if structure is not None:
            files["structure.json"] = structure
        if checklist_items is not None:
            files["checklist.json"] = {"items": [{"id": i, "status": "done", "reason": None}
                                                 if isinstance(i, str) else i for i in checklist_items]}
        files.update(extra_files or {})
        for name, data in files.items():
            with open(os.path.join(self.dir, name), "w", encoding="utf-8") as f:
                json.dump(data, f)
        self.checklist_path = os.path.join(self.tmp.name, "checklist-list.json")
        with open(self.checklist_path, "w", encoding="utf-8") as f:
            json.dump(checklist, f)

    def run(self):
        self.raw = export.build_export(self.dir, self.checklist_path)
        self.walls_doc = json.loads(self.raw["walls.json"])
        self.walls = {w["id"]: w for w in self.walls_doc["walls"]}
        self.transform = {t["building_id"]: t for t in self.walls_doc["transform"]}
        self.answers = [json.loads(line) for line in self.raw["answers.jsonl"].splitlines()]
        self.nv_doc = json.loads(self.raw["not_verified.json"])
        self.nv = self.nv_doc["not_verified"]
        return self


def read_text(path):
    with open(path, encoding="utf-8") as f:
        return f.read()


def read_json(path):
    return json.loads(read_text(path))


def pts(w):
    return (w["start"]["x_ft"], w["start"]["y_ft"]), (w["end"]["x_ft"], w["end"]["y_ft"])


def back(tr, x, y):
    """Package coordinates from exported ones, using only what the transform block states."""
    (a, b), (c, d) = tr["inverse_matrix"]
    u, v = x - tr["translation_ft"]["x"], y - tr["translation_ft"]["y"]
    return a * u + b * v, c * u + d * v


class WallTests(unittest.TestCase):
    def test_rectangle_with_north_along_y_maps_to_expected_corners(self):
        # Package: x east, y north, 40 x 30 ft centrelines, 6 in walls. South wall W-1, north wall W-3.
        p = Pkg(self, {"buildings": [building(90)], "walls": rectangle(40, 30)}).run()
        self.assertEqual(pts(p.walls["W-3"]), ((40.25, 0.25), (0.25, 0.25)))      # north wall: top of the page
        self.assertEqual(pts(p.walls["W-1"]), ((0.25, 30.25), (40.25, 30.25)))    # south wall: bottom
        self.assertEqual(pts(p.walls["W-4"]), ((0.25, 0.25), (0.25, 30.25)))      # west wall: left
        t = p.transform["B-1"]
        self.assertEqual(t["translation_ft"], {"x": 0.25, "y": 30.25})
        self.assertEqual(t["left_face_wall_ids"], ["W-4"])
        self.assertEqual(t["top_face_wall_ids"], ["W-3"])
        self.assertTrue(t["mirror_y"])
        self.assertEqual(p.walls["W-1"]["thickness_ft"], 0.5)
        self.assertEqual(p.walls["W-1"]["thickness_in"], 6.0)
        self.assertIsNone(p.walls_doc["walls_reason"])

    def test_review_pg_north_never_rotates_the_plan(self):
        # D-PG-3: whatever north is, the plan keeps the package x axis left to right; north is kept for reference.
        for north in (0, 78, 90, 180, 270, -90, None):
            b = building(north, null_reasons={} if north is not None else {"north_angle_deg": "Compass not steady"})
            p = Pkg(self, {"buildings": [b], "walls": rectangle(40, 30)}).run()
            t = p.transform["B-1"]
            self.assertEqual(t["matrix"], [[1, 0], [0, -1]], north)
            self.assertEqual(pts(p.walls["W-3"]), ((40.25, 0.25), (0.25, 0.25)), north)
            self.assertEqual(t["north"]["north_angle_deg"], north)
            self.assertNotIn("rotation_deg_ccw", t["north"])
            self.assertEqual(t["left_face_wall_ids"], ["W-4"])
            self.assertEqual(t["top_face_wall_ids"], ["W-3"])
        self.assertEqual(t["north"]["reason"], "Compass not steady")
        self.assertEqual([e for e in p.nv if e["kind"] == "north_direction"], [])
        self.assertFalse(hasattr(export, "rotation_for_north"))

    def test_null_thickness_stays_with_null_and_is_listed(self):
        walls = rectangle(40, 30)
        walls[1]["thickness_in"] = None
        walls[1]["null_reasons"] = {"thickness_in": "Wall type not confirmed"}
        p = Pkg(self, {"buildings": [building()], "walls": walls}).run()
        self.assertIsNone(p.walls["W-2"]["thickness_ft"])
        self.assertIsNone(p.walls["W-2"]["thickness_in"])
        hit = [e for e in p.nv if e["kind"] == "wall_thickness"]
        self.assertEqual([(e["record_ids"], e["reason"]) for e in hit], [(["W-2"], "Wall type not confirmed")])
        self.assertEqual(p.transform["B-1"]["walls_bounded_without_thickness"], ["W-2"])

    def test_interior_walls_do_not_set_the_origin_and_fields_are_kept(self):
        walls = rectangle(40, 30) + [wall("W-9", -5, 10, 20, 10, 4.5, side="interior", status="to_be_removed")]
        p = Pkg(self, {"buildings": [building()], "walls": walls}).run()
        self.assertEqual(p.transform["B-1"]["translation_ft"], {"x": 0.25, "y": 30.25})
        w = p.walls["W-9"]
        self.assertEqual((w["side"], w["status"], w["floor_id"], w["building_id"]),
                         ("interior", "to_be_removed", "first", "B-1"))
        self.assertEqual(w["thickness_ft"], 0.375)
        self.assertEqual(w["start"]["x_ft"], -4.75)

    def test_same_transform_for_every_floor(self):
        upper = [wall("W-1%d" % i, w["start"]["x_ft"] + 10, w["start"]["y_ft"], w["end"]["x_ft"] + 10,
                      w["end"]["y_ft"], floor="second") for i, w in enumerate(rectangle(20, 30))]
        p = Pkg(self, {"buildings": [building()], "walls": rectangle(40, 30) + upper}).run()
        self.assertEqual(len(p.walls_doc["transform"]), 1)
        self.assertEqual(p.walls["W-10"]["start"], {"x_ft": 10.25, "y_ft": 30.25})   # package (10, 0)

    def test_two_buildings_each_get_their_own_origin(self):
        walls = rectangle(40, 30) + [wall("W-2%d" % i, w["start"]["x_ft"] + 100, w["start"]["y_ft"] + 50,
                                          w["end"]["x_ft"] + 100, w["end"]["y_ft"] + 50, building="B-2")
                                     for i, w in enumerate(rectangle(20, 20))]
        p = Pkg(self, {"buildings": [building(90), building(0, "B-2")], "walls": walls}).run()
        self.assertEqual(p.transform["B-1"]["translation_ft"], {"x": 0.25, "y": 30.25})
        self.assertEqual(p.transform["B-2"]["translation_ft"], {"x": -99.75, "y": 70.25})
        for bid in ("B-1", "B-2"):
            mine = [w for w in p.walls.values() if w["building_id"] == bid]
            self.assertEqual(min(min(w["start"]["x_ft"], w["end"]["x_ft"]) for w in mine), 0.25)
            self.assertEqual(min(min(w["start"]["y_ft"], w["end"]["y_ft"]) for w in mine), 0.25)

    def test_angled_wall_is_bounded_along_its_own_normal(self):
        # A diamond: every wall at 45 degrees, 12 in thick. The west tip of the outline is the corner of the wall
        # outline, half a thickness along the normal: 0.5 * cos(45) west of the centreline's west end.
        walls = [wall("W-1", 0, 10, 10, 20, 12), wall("W-2", 10, 20, 20, 10, 12),
                 wall("W-3", 20, 10, 10, 0, 12), wall("W-4", 10, 0, 0, 10, 12)]
        p = Pkg(self, {"buildings": [building()], "walls": walls}).run()
        off = round(0.5 * math.cos(math.radians(45)), 4)
        self.assertEqual(p.transform["B-1"]["translation_ft"], {"x": off, "y": round(20 + off, 4)})
        self.assertEqual(p.walls["W-1"]["start"], {"x_ft": off, "y_ft": round(10 + off, 4)})

    def test_property_lengths_kept_and_round_trip_with_stated_inverse(self):
        rnd = random.Random(20261218)
        for _ in range(200):
            walls = [wall("W-%d" % i, rnd.uniform(-80, 80), rnd.uniform(-80, 80), rnd.uniform(-80, 80),
                          rnd.uniform(-80, 80), rnd.choice([3.5, 4.5, 5.5, 8.0, None]),
                          side=rnd.choice(["exterior", "interior"]), floor=rnd.choice(["first", "second"]))
                     for i in range(rnd.randint(1, 8))]
            north = rnd.choice([None, rnd.uniform(-360, 720)])
            b = building(north, null_reasons={} if north is not None else {"north_angle_deg": "Not checked"})
            p = Pkg(self, {"buildings": [b], "walls": walls}).run()
            tr = p.transform["B-1"]
            for w in walls:
                (x1, y1), (x2, y2) = pts(p.walls[w["id"]])
                before = math.hypot(w["end"]["x_ft"] - w["start"]["x_ft"], w["end"]["y_ft"] - w["start"]["y_ft"])
                self.assertAlmostEqual(math.hypot(x2 - x1, y2 - y1), before, delta=3e-4)
                bx, by = back(tr, x1, y1)
                self.assertAlmostEqual(bx, w["start"]["x_ft"], delta=2e-4)
                self.assertAlmostEqual(by, w["start"]["y_ft"], delta=2e-4)
                bx, by = back(tr, x2, y2)
                self.assertAlmostEqual(bx, w["end"]["x_ft"], delta=2e-4)
                self.assertAlmostEqual(by, w["end"]["y_ft"], delta=2e-4)
            # The outside faces of the exterior walls (or of all walls if none is exterior) touch x = 0 and y = 0.
            basis = [w for w in walls if w["side"] == "exterior"] or walls
            xs, ys = [], []
            for w in basis:
                q1, q2 = pts(p.walls[w["id"]])
                for cx, cy in export.wall_outline(q1, q2, (w["thickness_in"] or 0) / 12.0):
                    xs.append(cx)
                    ys.append(cy)
            self.assertAlmostEqual(min(xs), 0, delta=2e-4)
            self.assertAlmostEqual(min(ys), 0, delta=2e-4)

    def test_mirror_means_the_matrix_flips_handedness(self):
        (a, b), (c, d) = export.make_transform()["m"]
        self.assertEqual(a * d - b * c, -1)
        tr = export.make_transform(3.5, -2.25)
        x, y = export.apply_inverse(tr, *export.apply_transform(tr, 7.0, -11.0))
        self.assertEqual((x, y), (7.0, -11.0))

    def test_wall_without_points_is_left_out_and_listed(self):
        walls = rectangle(40, 30) + [{"id": "W-9", "building_id": "B-1", "floor_id": "first", "start": None,
                                      "end": {"x_ft": 1, "y_ft": 2}, "thickness_in": 4.5, "side": "interior"}]
        p = Pkg(self, {"buildings": [building()], "walls": walls}).run()
        self.assertNotIn("W-9", p.walls)
        self.assertEqual([e["record_ids"] for e in p.nv if e["kind"] == "wall_position"], [["W-9"]])

    def test_review3_building_listed_twice_does_not_write_its_walls_twice(self):
        p = Pkg(self, {"buildings": [building(), building()], "walls": rectangle(40, 30)}).run()
        self.assertEqual([w["id"] for w in p.walls_doc["walls"]], ["W-1", "W-2", "W-3", "W-4"])
        self.assertEqual([t["building_id"] for t in p.walls_doc["transform"]], ["B-1"])

    def test_review3_building_id_of_a_wrong_type_does_not_crash(self):
        walls = rectangle(40, 30) + [wall("W-9", 0, 0, 5, 0, building={"a": 1}), wall("W-10", 0, 0, 5, 0, building=None)]
        p = Pkg(self, {"buildings": [building()], "walls": walls}).run()
        self.assertEqual(len(p.walls_doc["walls"]), 6)
        self.assertEqual([t["building_id"] for t in p.walls_doc["transform"]], ["B-1", None])
        self.assertEqual(p.walls["W-9"]["building_id"], None)

    def test_review_pg_unknown_wall_line_is_stated_and_listed(self):
        p = Pkg(self, {"buildings": [building()], "walls": rectangle(40, 30)}).run()
        self.assertEqual({w["wall_line"] for w in p.walls.values()}, {"unknown"})
        self.assertEqual({w["face_side"] for w in p.walls.values()}, {None})
        self.assertTrue(any("unknown" in a and "centreline" in a for a in p.walls_doc["assumptions"]))
        self.assertIn("unknown", p.raw["EXPORT_README.md"])
        self.assertEqual([e["record_ids"] for e in p.nv if e["kind"] == "wall_line_position"],
                         [["W-1", "W-2", "W-3", "W-4"]])
        self.assertEqual(p.transform["B-1"]["walls_with_unknown_line"], ["W-1", "W-2", "W-3", "W-4"])

    def test_review_pg_recorded_wall_line_moves_the_origin_to_the_true_outside_face(self):
        # The four walls stored on their OUTSIDE face (as the app does for a wall seen from outside only). Package
        # y is up; looking from start to end (counter-clockwise round the house), the outside face is the RIGHT face.
        walls = rectangle(40, 30)
        for w in walls:
            w.update(wall_line="face", face_side="right")
        p = Pkg(self, {"buildings": [building()], "walls": walls}).run()
        self.assertEqual(p.transform["B-1"]["translation_ft"], {"x": 0.0, "y": 30.0})
        self.assertEqual(pts(p.walls["W-4"]), ((0.0, 0.0), (0.0, 30.0)))
        self.assertEqual((p.walls["W-4"]["wall_line"], p.walls["W-4"]["face_side"]), ("face", "right"))
        self.assertEqual([e for e in p.nv if e["kind"] == "wall_line_position"], [])
        self.assertFalse(any("unknown" in a for a in p.walls_doc["assumptions"]))
        # Stored on the INSIDE face (left face going counter-clockwise): the body is outside the line.
        for w in walls:
            w.update(face_side="left")
        p = Pkg(self, {"buildings": [building()], "walls": walls}).run()
        self.assertEqual(p.transform["B-1"]["translation_ft"], {"x": 0.5, "y": 30.5})
        # Centreline recorded: same as the old assumption.
        for w in walls:
            w.update(wall_line="centreline")
            del w["face_side"]
        p = Pkg(self, {"buildings": [building()], "walls": walls}).run()
        self.assertEqual(p.transform["B-1"]["translation_ft"], {"x": 0.25, "y": 30.25})
        self.assertEqual(p.walls["W-1"]["wall_line"], "centreline")

    def test_review_pg_face_without_a_side_is_unknown(self):
        walls = rectangle(40, 30)
        walls[0].update(wall_line="face", face_side="up")
        walls[1].update(wall_line="something")
        p = Pkg(self, {"buildings": [building()], "walls": walls}).run()
        self.assertEqual((p.walls["W-1"]["wall_line"], p.walls["W-1"]["face_side"]), ("unknown", None))
        self.assertEqual(p.walls["W-2"]["wall_line"], "unknown")


class NoWallTests(unittest.TestCase):
    def test_structure_only_package_with_zero_walls(self):
        p = Pkg(self, {"buildings": [building(None, null_reasons={"north_angle_deg": "Not needed"})], "walls": []},
                manifest={"visit_mode": "structure_only"}).run()
        self.assertEqual(p.walls_doc["walls"], [])
        self.assertIn("structure-only", p.walls_doc["walls_reason"])
        self.assertEqual(p.walls_doc["visit_mode"], "structure_only")
        self.assertEqual([e for e in p.nv if e["kind"].startswith(("north", "wall"))], [])

    def test_package_with_only_a_manifest(self):
        p = Pkg(self, checklist_items=None).run()
        self.assertEqual(p.walls_doc["walls"], [])
        self.assertIn("no floorplan.json", p.walls_doc["walls_reason"])
        self.assertEqual(p.answers, [])
        self.assertEqual(p.nv_doc["not_verified"], [])
        self.assertEqual(p.nv_doc["no_field_path"], [])

    def test_future_files_and_unknown_fields_do_not_crash(self):
        fp = {"buildings": [building(future_field={"a": 1})], "walls": rectangle(40, 30, future="x"),
              "future_list": [1, 2]}
        p = Pkg(self, fp, extra_files={"drawing_pins.json": {"pins": [{"id": "PIN-1"}]},
                                       "framing_plan.json": {"runs": [{"id": "FP-1"}]}}).run()
        self.assertEqual(len(p.walls), 4)

    def test_no_manifest_is_refused(self):
        with tempfile.TemporaryDirectory() as d:
            with self.assertRaises(export.ExportError):
                export.build_export(d)
            self.assertEqual(export.main([d, "--out", os.path.join(d, "out")]), 2)
            self.assertFalse(os.path.exists(os.path.join(d, "out")))
        self.assertEqual(export.main([os.path.join(HERE, "no-such-folder"), "--out", HERE]), 2)


def foundation(fid, **fields):
    f = {"id": fid, "photos": ["IMG_0%s" % fid[-1]], "null_reasons": {}}
    f.update(fields)
    return f


class AnswerTests(unittest.TestCase):
    def test_line_shape(self):
        p = Pkg(self, structure={"foundations": [foundation("F-1", footing_width_in=12)]}).run()
        self.assertEqual(p.answers, [{"step": 1, "key": "existing_footings.width_in", "status": "change",
                                      "value": 12, "note": "F-1; photos IMG_01; visit " + VISIT,
                                      "who": "site-capture"}])
        self.assertEqual(list(p.answers[0]), ["step", "key", "status", "value", "note", "who"])

    def test_equal_values_make_one_line_with_all_ids(self):
        p = Pkg(self, structure={"foundations": [foundation("F-1", footing_width_in=12),
                                                 foundation("F-2", footing_width_in=12.0)]}).run()
        self.assertEqual(len(p.answers), 1)
        self.assertEqual(p.answers[0]["note"], "F-1, F-2; photos IMG_01, IMG_02; visit " + VISIT)

    def test_different_values_make_no_line_but_a_conflict(self):
        p = Pkg(self, structure={"foundations": [foundation("F-1", footing_width_in=12),
                                                 foundation("F-2", footing_width_in=16)]}).run()
        self.assertEqual(p.answers, [])
        hit = [e for e in p.nv if e["kind"] == "conflict"]
        self.assertEqual(len(hit), 1)
        self.assertEqual(hit[0]["key"], "existing_footings.width_in")
        self.assertEqual(hit[0]["reason"], "conflict: differs between F-1 and F-2")
        self.assertEqual([(v["record_id"], v["value"]) for v in hit[0]["values"]], [("F-1", 12), ("F-2", 16)])

    def test_true_and_1_are_not_the_same_value(self):
        p = Pkg(self, structure={"foundations": [foundation("F-1", footing_width_in=1),
                                                 foundation("F-2", footing_width_in=True)]}).run()
        self.assertEqual(p.answers, [])

    def test_null_goes_to_not_verified_with_its_reason(self):
        f = foundation("F-1", footing_width_in=None, footing_bars="none",
                       null_reasons={"footing_width_in": "Not visible: below grade"})
        p = Pkg(self, structure={"foundations": [f]}).run()
        self.assertEqual([a["key"] for a in p.answers], ["existing_footings.bars"])
        self.assertNotIn(None, [a["value"] for a in p.answers])
        hit = [e for e in p.nv if e["key"] == "existing_footings.width_in"]
        self.assertEqual([(e["record_ids"], e["reason"]) for e in hit], [(["F-1"], "Not visible: below grade")])

    def test_value_from_one_record_and_null_in_another(self):
        f2 = foundation("F-2", footing_width_in=None, null_reasons={"footing_width_in": "Not visible: below grade"})
        p = Pkg(self, structure={"foundations": [foundation("F-1", footing_width_in=12), f2]}).run()
        self.assertEqual([(a["key"], a["value"], a["note"].split(";")[0]) for a in p.answers],
                         [("existing_footings.width_in", 12, "F-1")])
        self.assertEqual([e["record_ids"] for e in p.nv if e["key"] == "existing_footings.width_in"], [["F-2"]])

    def test_absent_field_only_listed_when_the_item_was_on_the_visit_checklist(self):
        s = {"foundations": [foundation("F-1")]}
        on = Pkg(self, structure=s, checklist_items=("FN-1",)).run()
        self.assertEqual(sorted((e["key"], e["reason"]) for e in on.nv),
                         [("existing_footings.bars", "not recorded in this visit"),
                          ("existing_footings.width_in", "not recorded in this visit")])
        off = Pkg(self, structure=s, checklist_items=("ARR-1",)).run()
        self.assertEqual(off.nv, [])
        none = Pkg(self, structure=s, checklist_items=None).run()
        self.assertEqual(none.nv, [])

    def test_no_record_at_all_uses_the_checklist_reason(self):
        item = {"id": "FN-1", "status": "closed_with_reason", "required": False, "mode_scope": "optional_for_mode",
                "reason": "Not needed for a verify-drawings visit"}
        p = Pkg(self, structure={"foundations": []}, checklist_items=(item, "RF-3")).run()
        self.assertEqual(sorted((e["key"], e["reason"]) for e in p.nv),
                         [("existing_footings.bars", "Not needed for a verify-drawings visit"),
                          ("existing_footings.width_in", "Not needed for a verify-drawings visit")])

    def test_review_pg_chimney_keys_never_use_package_order(self):
        ch = [{"id": "CH-7", "material": "brick", "stories": None, "wall_id": "W-4", "photos": [],
               "null_reasons": {"stories": "Top hidden"}},
              {"id": "CH-2", "material": "concrete", "stories": 1, "photos": ["IMG_005"], "null_reasons": {}}]
        fp = {"buildings": [building()], "walls": rectangle(40, 30)}
        p = Pkg(self, fp, structure={"chimneys": ch}).run()
        self.assertEqual([(a["key"], a["value"]) for a in p.answers],
                         [("chimneys[].material", "brick"), ("chimneys[].material", "concrete"),
                          ("chimneys[].stories", 1)])
        self.assertEqual(p.answers[0]["chimney"], {"id": None, "x_ft": 0.25, "y_ft": 15.25, "wall_id": "W-4",
                                                   "position_from": "wall_midpoint"})
        self.assertEqual(p.answers[1]["chimney"]["x_ft"], None)
        self.assertEqual(p.answers[1]["chimney"]["position_from"], None)
        self.assertEqual(p.answers[0]["note"], "CH-7; photos none; visit " + VISIT)
        self.assertEqual([(e["key"], e["reason"]) for e in p.nv if (e["key"] or "").startswith("chimneys")],
                         [("chimneys[].stories", "Top hidden")])
        for a in p.answers:
            self.assertNotRegex(a["key"], r"chimneys\[\d+\]")

    def test_review_pg_chimney_point_on_the_plan_wins_over_the_wall_midpoint(self):
        ch = [{"id": "CH-1", "material": "brick", "wall_id": "W-4", "plan_point": {"x_ft": 1.0, "y_ft": 20.0},
               "photos": [], "null_reasons": {}}]
        p = Pkg(self, {"buildings": [building()], "walls": rectangle(40, 30)}, structure={"chimneys": ch}).run()
        self.assertEqual(p.answers[0]["chimney"], {"id": None, "x_ft": 1.25, "y_ft": 10.25, "wall_id": "W-4",
                                                   "position_from": "plan_point"})

    def test_review_pg_plangen_chimney_id_from_the_site_answers(self):
        ch = [{"id": "CH-1", "material": "brick", "photos": [], "null_reasons": {}},
              {"id": "CH-2", "material": "stone", "photos": [], "null_reasons": {}}]
        answers = {"answers": [{"key": "stage1:Q9", "field_path": "chimneys[ch_east].material",
                                "element_ids": ["CH-2"]}]}
        p = Pkg(self, structure={"chimneys": ch}, extra_files={"site_answers.json": answers}).run()
        self.assertEqual([(a["key"], "chimney" in a) for a in p.answers],
                         [("chimneys[].material", True), ("chimneys[ch_east].material", False)])

    def test_review_pg_chimney_fields_units_and_condition(self):
        ch = [{"id": "CH-1", "material": "brick", "plan_width_ft": 2.0, "plan_depth_ft": 1.3333,
               "height_above_roof_ft": 3.5, "condition": "poor", "photos": [], "null_reasons": {}}]
        p = Pkg(self, structure={"chimneys": ch}).run()
        got = {a["key"]: a["value"] for a in p.answers}
        self.assertEqual(got["chimneys[].plan_width_in"], 24.0)
        self.assertEqual(got["chimneys[].plan_depth_in"], 15.9996)
        self.assertEqual(got["chimneys[].height_above_roof_ft"], 3.5)
        self.assertEqual(got["chimneys[].condition"], "poor")

    def test_review_pg_chimney_footing_sent_only_when_all_three_are_known(self):
        full = {"id": "CH-1", "footing_length_in": 24, "footing_width_in": 30, "footing_depth_in": 12, "photos": [],
                "null_reasons": {}}
        part = {"id": "CH-2", "footing_length_in": 24, "footing_width_in": 30, "footing_depth_in": None, "photos": [],
                "null_reasons": {"footing_depth_in": "Below grade"}}
        checklist = dict(CHECKLIST)
        checklist["items"] = CHECKLIST["items"] + [{"id": "RF-9", "plangen_map": [
            {"record": "structure.chimneys", "field": f, "path": "chimneys[].%s" % f}
            for f in ("footing_length_in", "footing_width_in", "footing_depth_in")]}]
        p = Pkg(self, structure={"chimneys": [full, part]}, checklist=checklist).run()
        sent = [(a["key"], a["value"], a["note"].split(";")[0]) for a in p.answers if "footing" in a["key"]]
        self.assertEqual(sent, [("chimneys[].footing_length_in", 24, "CH-1"), ("chimneys[].footing_width_in", 30, "CH-1"),
                                ("chimneys[].footing_depth_in", 12, "CH-1")])
        nv = [(e["key"], e["reason"]) for e in p.nv if e["record_ids"] == ["CH-2"] and "footing" in e["key"]]
        self.assertEqual(nv, [
            ("chimneys[].footing_length_in", "sent only with all three footing sizes; not known: footing_depth_in"),
            ("chimneys[].footing_width_in", "sent only with all three footing sizes; not known: footing_depth_in"),
            ("chimneys[].footing_depth_in", "Below grade")])

    def test_review_pg_serves_is_mapped_only_when_clear(self):
        cases = [("fireplace_in_use", "fireplace_in_use", False), ("appliance", "appliance", False),
                 ("Living room fireplace", "fireplace_in_use", True), ("Furnace flue", "appliance", True),
                 ("Not in use", "abandoned", True), ("Abandoned fireplace", "abandoned", True),
                 ("Fireplace and the furnace", "unknown", True), ("Kitchen", "unknown", True)]
        for text, want, noted in cases:
            value, note = export.map_serves(text)
            self.assertEqual(value, want, text)
            self.assertEqual(note is not None, noted, text)
            if noted:
                self.assertIn(text, note)

    def test_entry_without_path_never_becomes_an_answer(self):
        roofing = [{"id": "RC-1", "roof_sheathing": "plywood", "photos": ["IMG_009"], "null_reasons": {}},
                   {"id": "RC-2", "roof_sheathing": None, "photos": [],
                    "null_reasons": {"roof_sheathing": "No attic access"}}]
        p = Pkg(self, structure={"roofing": roofing}).run()
        self.assertEqual(p.answers, [])
        self.assertEqual(p.nv_doc["no_field_path"],
                         [{"hint": "roof panel type", "checklist_item": "RF-1",
                           "source": "structure.roofing.roof_sheathing", "record_id": "RC-1", "value": "plywood",
                           "note": "RC-1; photos IMG_009; visit " + VISIT}])
        self.assertEqual([(e["key"], e["hint"], e["reason"]) for e in p.nv if e["record_ids"]],
                         [(None, "roof panel type", "No attic access")])

    def test_values_stay_in_our_words_and_carried_records_say_so(self):
        b = building(exterior_wall_finish="brittle_other", carried_from_visit="V20980101-OLDVISIT")
        p = Pkg(self, {"buildings": [b], "walls": []}).run()
        self.assertEqual(p.answers[0]["value"], "brittle_other")
        self.assertEqual(p.answers[0]["note"],
                         "B-1; photos IMG_001; visit %s; B-1 carried from visit V20980101-OLDVISIT" % VISIT)

    def test_paths_come_only_from_the_checklist_file(self):
        custom = {"items": [{"id": "X-1", "plangen_map": [
            {"record": "structure.widgets", "field": "colour", "path": "made.up_for_this_test"}]}]}
        p = Pkg(self, structure={"widgets": [{"id": "WG-1", "colour": "blue"}],
                                 "foundations": [foundation("F-1", footing_width_in=12)]}, checklist=custom).run()
        self.assertEqual([(a["key"], a["value"]) for a in p.answers], [("made.up_for_this_test", "blue")])

    def test_question_id_keys_are_refused(self):
        for bad in ("stage1:Q5", "Q3", "stage2:anything"):
            custom = {"items": [{"id": "X-1", "plangen_map": [
                {"record": "structure.foundations", "field": "footing_width_in", "path": bad}]}]}
            p = Pkg(self, structure={"foundations": []}, checklist=custom)
            with self.assertRaises(export.ExportError):
                p.run()

    def test_sample_output_folders_are_up_to_date(self):
        for folder in SAMPLES:                              # D-PG-8: one stored export per sample package
            visit = os.path.basename(os.path.dirname(folder))
            out = os.path.join(REPO, "samples", "plangen_export", visit)
            self.assertEqual(export.main([folder, "--out", out, "--check"]), 0, visit)

    def test_no_names_addresses_or_gps_in_any_output(self):
        fp = {"buildings": [building(exterior_wall_finish="stucco")], "walls": rectangle(40, 30)}
        p = Pkg(self, fp, structure={"foundations": [foundation("F-1", footing_width_in=12)]}).run()
        text = "".join(p.raw.values())
        for private in ("PRIVATE", "12.345678", "98.765432", "ENG-0001"):
            self.assertNotIn(private, text)


class TapeCheckTests(unittest.TestCase):
    def tape(self, mid, frm, to, **extra):
        m = {"id": mid, "kind": "tape_check", "length_ft": 40.0, "from": frm, "to": to, "wall_id": "W-1",
             "building_id": "B-1", "null_reasons": {}}
        m.update(extra)
        return m

    def test_review_pg_corner_words_are_read_only_when_clear(self):
        for text, want in (("South-west outside corner", "B-1.SW"), ("north east corner", "B-1.NE"),
                           ("SE corner of the house", "B-1.SE"), ("Northwest corner, outside", "B-1.NW"),
                           ("South-west inside corner", None), ("Front door", None),
                           ("Between the NE and NW corners", None), ("South-west of the garage", None)):
            self.assertEqual(export.corner_from_text(text, "B-1"), want, text)

    def test_review_pg_tape_checks_in_walls_json(self):
        ms = {"measurements": [self.tape("M-1", "South-west outside corner", "Edge of the porch"),
                               self.tape("M-2", "x", "y", from_corner="W-1.start", to_corner="B-1.SE"),
                               {"id": "M-3", "kind": "height", "length_ft": 8.0}]}
        p = Pkg(self, {"buildings": [building()], "walls": rectangle(40, 30)},
                extra_files={"measurements.json": ms}).run()
        self.assertEqual(p.walls_doc["tape_checks"], [
            {"id": "M-1", "building_id": "B-1", "from_corner": "B-1.SW", "from_corner_source": "parsed_from_text",
             "from_text": "South-west outside corner", "to_corner": None, "to_corner_source": None,
             "to_text": "Edge of the porch", "length_ft": 40.0, "wall_id": "W-1"},
            {"id": "M-2", "building_id": "B-1", "from_corner": "W-1.start", "from_corner_source": "picked_on_plan",
             "from_text": None, "to_corner": "B-1.SE", "to_corner_source": "picked_on_plan", "to_text": None,
             "length_ft": 40.0, "wall_id": "W-1"}])


class FramingTests(unittest.TestCase):
    def member(self, mid, typ, **extra):
        m = {"id": mid, "type": typ, "floor_id": "first", "nominal": "2x8", "width_in": 1.5, "depth_in": 7.25,
             "plies": 1, "spacing_in": 16, "span_ft": 12.0, "direction": "x", "species_grade": None,
             "condition": "good", "method": "measured", "photos": ["IMG_009"],
             "null_reasons": {"species_grade": "No grade stamp visible"}}
        m.update(extra)
        return m

    def run_(self, rid, kind, member, points, **extra):
        r = {"id": rid, "kind": kind, "member_id": member, "wall_id": None, "building_id": "B-1", "floor_id": "first",
             "points": points, "frame": "floorplan", "method": "seen", "null_reasons": {}}
        r.update(extra)
        return r

    def export(self, members, runs, walls=True):
        fp = {"buildings": [building()], "walls": rectangle(40, 30) if walls else []}
        p = Pkg(self, fp, structure={"members": members}, extra_files={"framing_plan.json": {"runs": runs}}).run()
        p.framing = json.loads(p.raw["framing.json"])["members"]
        return p

    def test_review_pg_every_member_is_listed_placed_or_not(self):
        members = [self.member("J-1", "joist"), self.member("RF-1", "rafter", direction=30),
                   self.member("CJ-1", "ceiling_joist", species_grade="DF-L No. 2", null_reasons={}),
                   self.member("B-9", "beam", direction="y"), self.member("ST-1", "stud")]
        runs = [self.run_("FP-1", "joists", "J-1", [{"x_ft": 0, "y_ft": 0}, {"x_ft": 10, "y_ft": 0},
                                                    {"x_ft": 10, "y_ft": 10}]),
                self.run_("FP-2", "beam", "B-9", [{"x_ft": 5, "y_ft": 0}, {"x_ft": 5, "y_ft": 30}]),
                self.run_("FP-3", "rafters", "RF-1", None,
                          null_reasons={"points": "Seen from the hatch only"}, method=None)]
        p = self.export(members, runs)
        by = {f["id"]: f for f in p.framing}
        self.assertEqual(list(by), ["J-1", "RF-1", "CJ-1", "B-9", "ST-1"])
        j = by["J-1"]
        self.assertEqual((j["use"], j["use_source"], j["shape"], j["frame"], j["placed"], j["run_id"]),
                         ("floor", "from_member_type", "area", "walls", True, "FP-1"))
        self.assertEqual(j["points"][0], {"x_ft": 0.25, "y_ft": 30.25})     # same transform as the walls
        self.assertEqual((j["grade_stamp"], j["grade_stamp_reason"]), (None, "No grade stamp visible"))
        self.assertEqual((j["width_in"], j["depth_in"], j["spacing_in"], j["span_ft"], j["plies"]),
                         (1.5, 7.25, 16, 12.0, 1))
        self.assertEqual((j["method"], j["photos"]), ("measured", ["IMG_009"]))
        self.assertNotIn("ends", j)
        self.assertEqual(by["RF-1"]["direction"], 330.0)                   # 30 ccw (y up) = 330 clockwise (y down)
        self.assertEqual((by["RF-1"]["use"], by["RF-1"]["placed"], by["RF-1"]["placed_reason"]),
                         ("roof", False, "Seen from the hatch only"))
        self.assertEqual((by["CJ-1"]["use"], by["CJ-1"]["grade_stamp"], by["CJ-1"]["placed"]),
                         ("ceiling", "DF-L No. 2", False))
        self.assertIn("no run", by["CJ-1"]["placed_reason"])
        b = by["B-9"]
        self.assertEqual((b["use"], b["use_source"], b["ends"], b["direction"]), (None, None, None, "y"))
        self.assertTrue(b["use_reason"])
        self.assertTrue(b["ends_reason"])
        self.assertEqual(by["ST-1"]["use"], None)
        self.assertEqual(sorted(e["record_ids"][0] for e in p.nv if e["kind"] == "framing_position"),
                         ["CJ-1", "RF-1", "ST-1"])

    def test_review_pg_recorded_use_and_ends_are_used(self):
        members = [self.member("B-9", "beam", use="floor", ends={"start": "W-4", "end": "P-1"}),
                   self.member("G-1", "girder", ends={"start": "W-1", "end": None}),
                   self.member("J-1", "joist", use="deck")]
        p = self.export(members, [])
        by = {f["id"]: f for f in p.framing}
        self.assertEqual((by["B-9"]["use"], by["B-9"]["use_source"], by["B-9"]["ends"], by["B-9"]["ends_reason"]),
                         ("floor", "recorded", {"start": "W-4", "end": "P-1"}, None))
        self.assertEqual(by["G-1"]["ends"], {"start": "W-1", "end": None})
        self.assertEqual((by["J-1"]["use"], by["J-1"]["use_source"]), ("deck", "recorded"))

    def test_review_pg_bearing_wall_and_several_runs(self):
        walls = rectangle(40, 30) + [wall("W-5", 12.5, 0, 12.5, 30, 4.5, side="interior", bearing=True)]
        fp = {"buildings": [building()], "walls": walls}
        runs = [self.run_("FP-1", "joists", "J-1", [{"x_ft": 0, "y_ft": 0}, {"x_ft": 1, "y_ft": 0},
                                                    {"x_ft": 1, "y_ft": 1}]),
                self.run_("FP-2", "joists", "J-1", [{"x_ft": 20, "y_ft": 0}, {"x_ft": 21, "y_ft": 0},
                                                    {"x_ft": 21, "y_ft": 1}]),
                self.run_("FP-5", "bearing_wall", None, None, wall_id="W-5", method=None)]
        p = Pkg(self, fp, structure={"members": [self.member("J-1", "joist")]},
                extra_files={"framing_plan.json": {"runs": runs}}).run()
        framing = json.loads(p.raw["framing.json"])["members"]
        self.assertEqual([(f["id"], f["run_id"]) for f in framing], [("J-1", "FP-1"), ("J-1", "FP-2"),
                                                                    ("FP-5", "FP-5")])
        bw = framing[2]
        self.assertEqual((bw["type"], bw["bears_on_wall"], bw["placed"], bw["shape"]),
                         ("bearing_wall", "W-5", True, "line"))
        self.assertEqual(bw["points"], [p.walls["W-5"]["start"], p.walls["W-5"]["end"]])

    def test_review_pg_sketch_runs_are_marked_and_not_aligned(self):
        runs = [self.run_("FP-1", "joists", "J-1", [{"x_ft": 0, "y_ft": 0}, {"x_ft": 4, "y_ft": 0},
                                                    {"x_ft": 4, "y_ft": 3}], frame="sketch", method="estimated")]
        p = self.export([self.member("J-1", "joist")], runs, walls=False)
        f = p.framing[0]
        self.assertEqual((f["frame"], f["placed"]), ("sketch", True))
        self.assertEqual(f["points"][2], {"x_ft": 4.0, "y_ft": -3.0})


class ManifestTests(unittest.TestCase):
    def test_review_pg_export_manifest_has_only_the_agreed_fields(self):
        p = Pkg(self, manifest={"visit_mode": "verify_drawings", "replaces": "V20981231-OLDOLDOL",
                                "date": "2099-01-01"}).run()
        self.assertEqual(json.loads(p.raw["manifest.json"]),
                         {"project_number": "0000000001", "visit_id": VISIT, "replaces": "V20981231-OLDOLDOL",
                          "visit_mode": "verify_drawings", "date": "2099-01-01"})
        self.assertEqual(export.OUTPUT_FILES[-1], "manifest.json")
        q = Pkg(self).run()
        m = json.loads(q.raw["manifest.json"])
        self.assertEqual((m["replaces"], m["visit_mode"]), (None, "full"))

    def test_review_pg_input_files_are_json_only(self):
        self.assertTrue(all(n.endswith(".json") and "/" not in n for n in export.INPUT_FILES))
        self.assertIn("manifest.json", export.INPUT_FILES)

    def test_review_pg_facts_with_no_field_path_yet(self):
        s = {"post_supports": [{"id": "PS-1", "support_kind": "footing", "footing_width_in": 16, "photos": [],
                                "null_reasons": {}}],
             "foundations": [foundation("F-1", cripple_wall_height_in=None,
                                        null_reasons={"cripple_wall_height_in": "Stored items in the way"})]}
        fp = {"buildings": [building()], "walls": [], "floors": [{"id": "first", "plate_height_ft": 8.1}]}
        p = Pkg(self, fp, structure=s).run()
        hints = sorted(e["hint"] for e in p.nv_doc["no_field_path"])
        self.assertEqual(hints, ["footing under a new post: width", "plate height", "what is under a new post today"])
        self.assertEqual([(e["source"], e["reason"]) for e in p.nv if e.get("hint") == "cripple wall height"],
                         [("structure.foundations.cripple_wall_height_in", "Stored items in the way")])
        self.assertEqual([a for a in p.answers if "plate" in a["key"]], [])


class PlangenFieldsFileTests(unittest.TestCase):
    def test_review_pg_recorded_facts_come_from_plangen_fields_json(self):
        walls = rectangle(40, 30)
        pg = {"walls": [{"id": w["id"], "wall_line": "face", "face_side": "right"} for w in walls]
                       + [{"id": "W-99", "wall_line": "centreline"}],
              "tape_checks": [{"id": "M-1", "from_corner": "W-1.start", "to_corner": "B-1.SE"}],
              "members": [{"id": "B-9", "use": "deck", "ends": {"start": "W-1", "end": None}}],
              "chimneys": [{"id": "CH-1", "building_id": "B-1", "plan_point": {"x_ft": 1.0, "y_ft": 20.0}}]}
        ms = {"measurements": [{"id": "M-1", "kind": "tape_check", "length_ft": 40.0, "from": "x", "to": "y",
                                "building_id": "B-1", "wall_id": "W-1"}]}
        st = {"members": [{"id": "B-9", "type": "beam", "direction": "x", "photos": [], "null_reasons": {}}],
              "chimneys": [{"id": "CH-1", "material": "brick", "photos": [], "null_reasons": {}}]}
        p = Pkg(self, {"buildings": [building()], "walls": walls}, structure=st,
                extra_files={"plangen_fields.json": pg, "measurements.json": ms}).run()
        self.assertEqual(p.transform["B-1"]["translation_ft"], {"x": 0.0, "y": 30.0})
        self.assertEqual({(w["wall_line"], w["face_side"]) for w in p.walls.values()}, {("face", "right")})
        t = p.walls_doc["tape_checks"][0]
        self.assertEqual((t["from_corner"], t["from_corner_source"], t["to_corner"]), ("W-1.start", "picked_on_plan",
                                                                                       "B-1.SE"))
        f = json.loads(p.raw["framing.json"])["members"][0]
        self.assertEqual((f["use"], f["use_source"], f["ends"], f["ends_reason"]),
                         ("deck", "recorded", {"start": "W-1", "end": None}, None))
        self.assertEqual(p.answers[0]["chimney"], {"id": None, "x_ft": 1.0, "y_ft": 10.0, "wall_id": None,
                                                   "position_from": "plan_point"})

    def test_review_pg_input_files_include_plangen_fields(self):
        self.assertIn("plangen_fields.json", export.INPUT_FILES)


class SampleAndCliTests(unittest.TestCase):
    def test_sample_packages_export(self):
        self.assertGreaterEqual(len(SAMPLES), 2)
        for folder in SAMPLES:
            out = export.build_export(folder)
            walls = json.loads(out["walls.json"])
            for line in out["answers.jsonl"].splitlines():
                a = json.loads(line)
                self.assertEqual((a["step"], a["status"], a["who"]), (1, "change", "site-capture"))
                self.assertIsNotNone(a["value"])
                self.assertNotRegex(a["key"], r"Q\d+$")
                self.assertNotRegex(a["key"], r"\[\d+\]")
                if a["key"].startswith("chimneys[]."):
                    self.assertIn("chimney", a)
            json.loads(out["not_verified.json"])
            # A package with scanned walls exports them. Visits with no room scan (the structure-only sample, the
            # check-existing-drawings sample with its drawing pins) have none.
            if read_json(os.path.join(folder, "floorplan.json")).get("walls"):
                self.assertTrue(walls["walls"], folder)
            text = "".join(out.values())
            self.assertNotIn("Example Street", text)
            self.assertNotIn("Sample Engineer", text)

    def test_real_checklist_has_only_known_paths_shape(self):
        with open(export.DEFAULT_CHECKLIST, encoding="utf-8") as f:
            entries = export.read_plangen_map(json.load(f))
        self.assertTrue(entries)

    def test_output_is_the_same_every_time_and_check_mode_sees_drift(self):
        fp = {"buildings": [building()], "walls": rectangle(40, 30)}
        p = Pkg(self, fp, structure={"foundations": [foundation("F-1", footing_width_in=12)]})
        out = os.path.join(p.tmp.name, "out")
        args = [p.dir, "--out", out, "--checklist", p.checklist_path]
        self.assertEqual(export.main(args + ["--check"]), 1)          # nothing written yet
        self.assertFalse(os.path.exists(out))
        self.assertEqual(export.main(args), 0)
        self.assertEqual(sorted(os.listdir(out)), sorted(export.OUTPUT_FILES))
        first = {n: read_text(os.path.join(out, n)) for n in export.OUTPUT_FILES}
        self.assertEqual(export.main(args), 0)
        self.assertEqual(first, {n: read_text(os.path.join(out, n)) for n in export.OUTPUT_FILES})
        self.assertEqual(export.main(args + ["--check"]), 0)
        with open(os.path.join(out, "answers.jsonl"), "a", encoding="utf-8") as f:
            f.write("{}\n")
        self.assertEqual(export.main(args + ["--check"]), 1)


if __name__ == "__main__":
    unittest.main()


class TapeFaceTests(unittest.TestCase):
    """D-PG-12, as corrected by Utsav on 2026-12-23: a wall's stored length runs between the lines of the walls at its
    two ends. When an outside-corner tape check equals it, those two END walls are on their outside faces (at square
    corners only); the taped wall itself is not proven."""

    def tape(self, mid, wid, length, frm, to):
        return {"id": mid, "kind": "tape_check", "length_ft": length, "from": "x", "to": "y", "from_corner": frm,
                "to_corner": to, "wall_id": wid, "building_id": "B-1", "null_reasons": {}}

    def run_with(self, walls, tapes):
        return Pkg(self, {"buildings": [building()], "walls": walls},
                   extra_files={"measurements.json": {"measurements": tapes}}).run()

    def lines(self, p):
        return {wid: (w["wall_line"], w["wall_line_from"]) for wid, w in p.walls.items()}

    def test_utsavs_case_sample_k7q2m9xa(self):
        folder = next(f for f in SAMPLES if "V20261218-K7Q2M9XA" in f)
        doc = json.loads(export.build_export(folder)["walls.json"])
        walls = {w["id"]: w for w in doc["walls"]}
        # W-1 (40 ft) proves W-4 and W-2; W-4 (30 ft) proves W-1 and W-3.
        for wid in ("W-1", "W-2", "W-3", "W-4"):
            self.assertEqual((walls[wid]["wall_line"], walls[wid]["wall_line_from"]), ("face", "tape_check"), wid)
            self.assertEqual(walls[wid]["face_side"], "right", wid)   # body toward the inside on every side
        # Both edges sit on outside faces now: the outline spans exactly 40 x 30 from (0, 0).
        xs = [c for w in walls.values() if w["side"] == "exterior" for c in (w["start"]["x_ft"], w["end"]["x_ft"])]
        ys = [c for w in walls.values() if w["side"] == "exterior" for c in (w["start"]["y_ft"], w["end"]["y_ft"])]
        self.assertEqual((min(xs), max(xs), min(ys), max(ys)), (0.0, 40.0, 0.0, 30.0))
        self.assertEqual(walls["W-5"]["wall_line"], "unknown")           # interior wall: nothing proves it

    def test_one_tape_proves_only_the_two_end_walls(self):
        p = self.run_with(rectangle(40, 30), [self.tape("M-1", "W-1", 40.0, "B-1.SW", "B-1.SE")])
        self.assertEqual(self.lines(p), {"W-1": ("unknown", "none"), "W-2": ("face", "tape_check"),
                                         "W-3": ("unknown", "none"), "W-4": ("face", "tape_check")})

    def test_a_centreline_reading_proves_nothing(self):
        # Outside corners 40.5 ft apart, stored line 40 ft, 6 in end walls: the end walls are centrelines.
        p = self.run_with(rectangle(40, 30), [self.tape("M-1", "W-1", 40.5, "B-1.SW", "B-1.SE")])
        self.assertEqual({v for v in self.lines(p).values()}, {("unknown", "none")})

    def test_tolerance_is_at_most_half_an_inch(self):
        ok = self.run_with(rectangle(40, 30), [self.tape("M-1", "W-1", 40.0 + 0.4 / 12, "B-1.SW", "B-1.SE")])
        self.assertEqual(ok.walls["W-2"]["wall_line"], "face")
        off = self.run_with(rectangle(40, 30), [self.tape("M-1", "W-1", 40.0 + 0.7 / 12, "B-1.SW", "B-1.SE")])
        self.assertEqual(off.walls["W-2"]["wall_line"], "unknown")

    def test_square_corners_only(self):
        walls = rectangle(40, 30)
        walls[1] = wall("W-2", 40, 0, 41, 30)                            # the east wall leans: not a square corner
        p = self.run_with(walls, [self.tape("M-1", "W-1", 40.0, "B-1.SW", "B-1.SE")])
        self.assertEqual(self.lines(p)["W-2"], ("unknown", "none"))
        self.assertEqual(self.lines(p)["W-4"], ("unknown", "none"))      # both ends must be square, or neither counts

    def test_never_inferred_without_what_it_needs(self):
        cases = {
            "end wall thickness unknown": ([rectangle(40, 30)[0], wall("W-2", 40, 0, 40, 30, t=None)]
                                           + rectangle(40, 30)[2:], self.tape("M-1", "W-1", 40.0, "B-1.SW", "B-1.SE")),
            "end wall interior": ([rectangle(40, 30)[0], wall("W-2", 40, 0, 40, 30, side="interior")]
                                  + rectangle(40, 30)[2:], self.tape("M-1", "W-1", 40.0, "B-1.SW", "B-1.SE")),
            "tape names no wall here": (rectangle(40, 30), self.tape("M-1", "W-9", 40.0, "B-1.SW", "B-1.SE")),
            "not two outside corners": (rectangle(40, 30), self.tape("M-1", "W-1", 40.0, "B-1.SW", None)),
            "another wall's ends": (rectangle(40, 30), self.tape("M-1", "W-1", 40.0, "W-3.start", "W-3.end")),
        }
        for name, (walls, tape) in cases.items():
            p = self.run_with(walls, [tape])
            self.assertFalse([w for w, v in self.lines(p).items() if v[1] == "tape_check"], name)

    def test_a_line_the_app_recorded_is_kept(self):
        walls = rectangle(40, 30)
        walls[1]["wall_line"] = "centreline"
        p = self.run_with(walls, [self.tape("M-1", "W-1", 40.0, "B-1.SW", "B-1.SE")])
        self.assertEqual(self.lines(p)["W-2"], ("centreline", "app"))
