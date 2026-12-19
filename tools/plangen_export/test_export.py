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
        self.assertEqual(t["north"]["rotation_deg_ccw"], 0)
        self.assertEqual(t["translation_ft"], {"x": 0.25, "y": 30.25})
        self.assertEqual(t["west_face_wall_ids"], ["W-4"])
        self.assertEqual(t["north_face_wall_ids"], ["W-3"])
        self.assertTrue(t["mirror_y"])
        self.assertEqual(p.walls["W-1"]["thickness_ft"], 0.5)
        self.assertEqual(p.walls["W-1"]["thickness_in"], 6.0)
        self.assertIsNone(p.walls_doc["walls_reason"])

    def test_north_along_x_turns_the_plan_a_quarter(self):
        # Package x points north (north_angle 0). W-2 (x = 40) is then the north wall, W-1 (y = 0) the east wall.
        p = Pkg(self, {"buildings": [building(0)], "walls": rectangle(40, 30)}).run()
        self.assertEqual(p.transform["B-1"]["north"]["rotation_deg_ccw"], 90)
        self.assertEqual(p.transform["B-1"]["north_face_wall_ids"], ["W-2"])
        self.assertEqual(p.transform["B-1"]["west_face_wall_ids"], ["W-3"])
        self.assertEqual(pts(p.walls["W-2"]), ((30.25, 0.25), (0.25, 0.25)))
        self.assertEqual(pts(p.walls["W-1"]), ((30.25, 40.25), (30.25, 0.25)))

    def test_every_quarter_puts_north_on_top(self):
        for north, north_wall in ((90, "W-3"), (0, "W-2"), (270, "W-1"), (180, "W-4"), (-90, "W-1"), (450, "W-3")):
            p = Pkg(self, {"buildings": [building(north)], "walls": rectangle(40, 30)}).run()
            self.assertEqual(p.transform["B-1"]["north_face_wall_ids"], [north_wall], north)
            self.assertEqual(p.transform["B-1"]["north"]["north_after_deg_clockwise_from_up"], 0, north)

    def test_leftover_angle_is_reported_and_plan_is_not_skewed(self):
        p = Pkg(self, {"buildings": [building(78)], "walls": rectangle(40, 30)}).run()
        n = p.transform["B-1"]["north"]
        self.assertEqual(n["rotation_deg_ccw"], 0)
        self.assertEqual(n["north_after_deg_clockwise_from_up"], 12.0)
        self.assertEqual(pts(p.walls["W-3"]), ((40.25, 0.25), (0.25, 0.25)))      # still square to the page
        p = Pkg(self, {"buildings": [building(100)], "walls": rectangle(40, 30)}).run()
        self.assertEqual(p.transform["B-1"]["north"]["north_after_deg_clockwise_from_up"], -10.0)
        for north in range(-400, 400, 7):
            k, left = export.rotation_for_north(north)
            self.assertTrue(-45 <= left < 45)
            self.assertAlmostEqual((north + 90 * k + left - 90) % 360, 0)

    def test_north_unknown_no_rotation_and_listed(self):
        b = building(None, null_reasons={"north_angle_deg": "Compass not steady next to the steel shed"})
        p = Pkg(self, {"buildings": [b], "walls": rectangle(40, 30)}).run()
        n = p.transform["B-1"]["north"]
        self.assertFalse(n["known"])
        self.assertEqual(n["rotation_deg_ccw"], 0)
        self.assertEqual(pts(p.walls["W-3"]), ((40.25, 0.25), (0.25, 0.25)))
        hit = [e for e in p.nv if e["kind"] == "north_direction"]
        self.assertEqual(len(hit), 1)
        self.assertEqual(hit[0]["reason"], "Compass not steady next to the steel shed")
        self.assertIn("North is NOT known", p.raw["EXPORT_README.md"])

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
        self.assertEqual(p.transform["B-2"]["north"]["rotation_deg_ccw"], 90)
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
        for k in range(4):
            (a, b), (c, d) = export.make_transform(k)["m"]
            self.assertEqual(a * d - b * c, -1)
            tr = export.make_transform(k, 3.5, -2.25)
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

    def test_centreline_assumption_is_stated(self):
        p = Pkg(self, {"buildings": [building()], "walls": rectangle(40, 30)}).run()
        self.assertTrue(any("ASSUMES" in a and "centreline" in a for a in p.walls_doc["assumptions"]))
        self.assertIn("ASSUMES", p.raw["EXPORT_README.md"])
        self.assertEqual([e["record_ids"] for e in p.nv if e["kind"] == "wall_line_position"], [["B-1"]])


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

    def test_chimney_index_is_the_order_in_the_package(self):
        ch = [{"id": "CH-7", "material": "brick", "stories": None, "photos": [],
               "null_reasons": {"stories": "Top hidden"}},
              {"id": "CH-2", "material": "concrete", "stories": 1, "photos": ["IMG_005"], "null_reasons": {}}]
        p = Pkg(self, structure={"chimneys": ch}).run()
        self.assertEqual([(a["key"], a["value"]) for a in p.answers],
                         [("chimneys[0].material", "brick"), ("chimneys[1].material", "concrete"),
                          ("chimneys[1].stories", 1)])
        self.assertEqual(p.answers[0]["note"], "CH-7; photos none; visit " + VISIT)
        self.assertEqual([(e["key"], e["reason"]) for e in p.nv if e["record_ids"]],
                         [("chimneys[0].stories", "Top hidden")])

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

    def test_sample_output_folder_is_up_to_date(self):
        visit = os.path.basename(os.path.dirname(SAMPLES[0]))
        out = os.path.join(REPO, "samples", "plangen_export", visit)
        self.assertEqual(export.main([SAMPLES[0], "--out", out, "--check"]), 0)

    def test_no_names_addresses_or_gps_in_any_output(self):
        fp = {"buildings": [building(exterior_wall_finish="stucco")], "walls": rectangle(40, 30)}
        p = Pkg(self, fp, structure={"foundations": [foundation("F-1", footing_width_in=12)]}).run()
        text = "".join(p.raw.values())
        for private in ("PRIVATE", "12.345678", "98.765432", "ENG-0001"):
            self.assertNotIn(private, text)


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
                self.assertNotIn("[]", a["key"])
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
