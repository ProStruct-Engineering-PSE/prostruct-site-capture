"""Tests for tools/sheets/make_sheets.py. Standard library only. All data here is made up."""
import contextlib
import glob
import io
import json
import math
import os
import re
import shutil
import subprocess
import sys
import tempfile
import unittest
import xml.etree.ElementTree as ET

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.abspath(os.path.join(HERE, "..", ".."))
sys.path.insert(0, HERE)
import make_sheets as ms  # noqa: E402

SAMPLES = sorted(glob.glob(os.path.join(REPO, "samples", "packages", "0000000001", "*", "")))
STORED = sorted(glob.glob(os.path.join(REPO, "samples", "sheets", "*", "")))
FIRST = os.path.join(REPO, "samples", "packages", "0000000001", "V20261218-K7Q2M9XA")
STRUCTURE_ONLY = os.path.join(REPO, "samples", "packages", "0000000001", "V20261229-S5N4H8ZD")
VISIT = "V20990101-TESTTEST"


# ---------------------------------------------------------------------------------------------------------------------
# Made-up package builders

def read_json(path):
    with open(path, encoding="utf-8") as f:
        return json.load(f)


def folder_bytes(folder):
    out = {}
    for name in os.listdir(folder):
        with open(os.path.join(folder, name), "rb") as f:
            out[name] = f.read()
    return out


def manifest(**extra):
    m = {"format": "site-capture-package", "format_version": "0.1", "project_number": "0000000009",
         "visit_id": VISIT, "date": "2099-01-01", "visited_by": {"engineer_id": "ENG-0001", "name": "Nobody Real"},
         "address": "1 Nowhere Lane (made up)", "gps": {"lat": 12.3456, "lon": -65.4321}}
    m.update(extra)
    return m


def building(bid="B-1", north=90, **extra):
    b = {"id": bid, "name": "House " + bid, "origin": "South-west corner", "north_angle_deg": north,
         "floor_ids": ["first"], "null_reasons": {}}
    b.update(extra)
    return b


def floor(fid="first", bid="B-1", **extra):
    f = {"id": fid, "building_id": bid, "level_ft": 0, "ceiling_height_ft": 8.0, "plate_height_ft": 8.08,
         "null_reasons": {}}
    f.update(extra)
    return f


def wall(wid, x1, y1, x2, y2, t=5.5, side="exterior", fid="first", bid="B-1", **extra):
    w = {"id": wid, "building_id": bid, "floor_id": fid, "start": {"x_ft": x1, "y_ft": y1},
         "end": {"x_ft": x2, "y_ft": y2}, "thickness_in": t, "side": side, "status": "existing", "bearing": None,
         "null_reasons": {}}
    w.update(extra)
    return w


def box_walls(w=40, h=30, fid="first", bid="B-1", prefix="W-"):
    return [wall(prefix + "1", 0, 0, w, 0, fid=fid, bid=bid), wall(prefix + "2", w, 0, w, h, fid=fid, bid=bid),
            wall(prefix + "3", w, h, 0, h, fid=fid, bid=bid), wall(prefix + "4", 0, h, 0, 0, fid=fid, bid=bid)]


def member(mid, mtype, nominal="2x8", spacing=16, direction="x", fid="first", **extra):
    m = {"id": mid, "type": mtype, "floor_id": fid, "location": "Somewhere made up", "room_id": None,
         "nominal": nominal, "plies": 1, "spacing_in": spacing, "span_ft": None, "direction": direction,
         "null_reasons": {}}
    m.update(extra)
    return m


def run(rid, kind, shape, points, member_id=None, _unused=None, frame="floorplan", fid="first", bid="B-1",
        **extra):
    """A framing_plan.json run. A run has no direction of its own (the member holds it); the sixth argument is
    kept only so the calls read `(id, kind, shape, points, member, way the member runs)`."""
    r = {"id": rid, "member_id": member_id, "wall_id": None, "kind": kind, "building_id": bid, "floor_id": fid,
         "room_id": None, "shape": shape,
         "points": None if points is None else [{"x_ft": x, "y_ft": y} for x, y in points],
         "frame": frame, "null_reasons": {}}
    r.update(extra)
    return r


def floorplan(walls=(), buildings=None, floors=None, openings=(), rooms=()):
    return {"format_version": "0.1", "buildings": [building()] if buildings is None else buildings,
            "floors": [floor()] if floors is None else floors, "wall_types": [], "walls": list(walls),
            "openings": list(openings), "rooms": list(rooms)}


class Case(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.mkdtemp(prefix="sheets-test-")
        self.addCleanup(shutil.rmtree, self.tmp, True)

    def package(self, name="pkg", manifest_doc=None, **files):
        """Write a made-up package folder; files are given as floorplan=..., structure=... (dicts)."""
        folder = os.path.join(self.tmp, name)
        os.makedirs(folder, exist_ok=True)
        docs = {"manifest": manifest() if manifest_doc is None else manifest_doc}
        docs.update(files)
        for key, doc in docs.items():
            with open(os.path.join(folder, key + ".json"), "w", encoding="utf-8") as f:
                if isinstance(doc, str):
                    f.write(doc)
                else:
                    json.dump(doc, f)
        return folder

    def scenes(self, folder):
        scenes, _ = ms.build_scenes(ms.Package(folder))
        return {s.file_stem: s for s in scenes}

    def one(self, scene, key):
        found = scene.find(key)
        self.assertEqual(len(found), 1, f"{key}: {len(found)} items")
        return found[0]

    def panel_text(self, scene):
        return " ".join(i["s"] for i in scene.items if i["t"] == "text" and i["layer"] == "panel")

    def run_cli(self, *args):
        out, err = io.StringIO(), io.StringIO()
        with contextlib.redirect_stdout(out), contextlib.redirect_stderr(err):
            code = ms.main(list(args))
        return code, out.getvalue(), err.getvalue()


def framing_package(case, **kw):
    """A 40 x 30 ft box with joists, a doubled beam, a post, a bearing wall and things that are not placed."""
    walls = box_walls() + [wall("W-5", 20, 0, 20, 30, t=4.5, side="interior")]
    members = [member("J-1", "joist", "2x8", 16, "x", span_ft=12.1),
               member("J-2", "joist", "2x10", None, "y", null_reasons={"spacing_in": "Covered by insulation"}),
               member("BM-1", "beam", "2x10", None, "y", plies=2),
               member("P-1", "post", "4x4", None, None),
               member("H-1", "header", "4x10", None, "x"),
               member("G-1", "girder", "4x8", None, "x"),
               member("RF-1", "rafter", "2x6", 24, 30)]
    runs = [run("FP-1", "joists", "area", [(0, 0), (20, 0), (20, 30), (0, 30)], "J-1", "x"),
            run("FP-2", "joists", "area", [(20, 0), (40, 0), (40, 30), (20, 30)], "J-2", "y"),
            run("FP-3", "beam", "line", [(20, 0), (20, 30)], "BM-1", "y"),
            run("FP-4", "post", "point", [(20, 15)], "P-1"),
            run("FP-5", "bearing_wall", "line", None, wall_id="W-1"),  # no points: the wall holds the position
            run("FP-6", "header", "line", None, "H-1", null_reasons={"points": "Position not sketched on site"}),
            run("FP-7", "girder", "line", [(0, 15), (40, 15)], "G-1", "x"),
            run("FP-8", "rafters", "area", [(0, 0), (40, 0), (40, 30), (0, 30)], "RF-1", 30)]
    runs = kw.pop("runs", runs)
    return case.package(floorplan=floorplan(walls), structure={"members": members},
                        framing_plan={"format_version": "0.1", "runs": runs}, **kw)


# ---------------------------------------------------------------------------------------------------------------------

class Formatting(unittest.TestCase):
    def test_feet_inches_to_the_nearest_eighth(self):
        for ft, text in ((40, "40'-0\""), (12.1, "12'-1 1/4\""), (6.67, "6'-8\""), (0, "0'-0\""),
                         (8.08, "8'-1\""), (11.999, "12'-0\""), (39.96, "39'-11 1/2\""), (0.0104, "0'-0 1/8\""),
                         (3.5, "3'-6\""), (-1.5, "-1'-6\""), (1.0 / 96 * 3, "0'-0 3/8\""), (-0.0001, "0'-0\"")):
            self.assertEqual(ms.feet_inches(ft), text, ft)

    def test_feet_inches_never_guesses(self):
        for bad in (None, "12", True, float("nan"), float("inf")):
            self.assertEqual(ms.feet_inches(bad), "?")

    def test_inches(self):
        for v, text in ((3.5, '3 1/2"'), (0.5, '1/2"'), (72, '72"'), (0, '0"'), (1.75, '1 3/4"'), (0.3, '0.3"'),
                        (None, "?"), (0.0625, '1/16"')):
            self.assertEqual(ms.inches_text(v), text, v)

    def test_fixed_number_text(self):
        self.assertEqual([ms.fnum(v) for v in (1, 1.5, 1.005, -0.001, 0.0, 12.3456, 100.0)],
                         ["1", "1.5", "1", "0", "0", "12.35", "100"])

    def test_clean_text_keeps_latin1_and_replaces_the_rest(self):
        self.assertEqual(ms.clean_text("caf\u00e9 \u201cA\u201d \u2013 4\u2033 \u4e2d\u6587 \u2603\n\tend\x00"),
                         'caf\u00e9 "A" - 4" ?? ?  end?')

    def test_wrap_keeps_every_character(self):
        text = "Not measured: " + "stored-items-in-the-way-" * 12 + " and more words here to wrap around"
        lines = ms.wrap_text(text, 120, 7)
        self.assertGreater(len(lines), 3)
        self.assertTrue(all(ms.text_width(line, 7) <= 120 for line in lines))
        self.assertEqual("".join(lines).replace(" ", ""), text.replace(" ", ""))

    def test_pdf_string_escapes(self):
        self.assertEqual(ms.pdf_string(r"a (b) \ c"), r"(a \(b\) \\ c)")
        self.assertEqual(ms.pdf_string("caf\u00e9 \u2603"), r"(caf\351 ?)")

    def test_pdf_date_only_from_a_plain_date(self):
        self.assertEqual(ms.pdf_date("2026-12-18"), "D:20261218000000Z")
        for bad in (None, "18/12/2026", "2026-12-18T10:00:00Z", 20261218):
            self.assertIsNone(ms.pdf_date(bad))


class Geometry(unittest.TestCase):
    def test_scale_choice(self):
        self.assertEqual(ms.choose_scale(40, 30, 790, 560), ('1/4" = 1\'-0"', 18.0))
        self.assertEqual(ms.choose_scale(40, 30, 790, 500), ('3/16" = 1\'-0"', 13.5))
        self.assertEqual(ms.choose_scale(80, 30, 790, 500), ('1/8" = 1\'-0"', 9.0))
        self.assertEqual(ms.choose_scale(150, 60, 790, 500), ('1/16" = 1\'-0"', 4.5))

    def test_scale_too_big_for_any_standard_scale_is_marked(self):
        text, pts = ms.choose_scale(400, 100, 790, 500)
        self.assertEqual(text, ms.NOT_TO_SCALE_FIT)
        self.assertAlmostEqual(pts, 790 / 400)

    def test_sketch_is_never_given_a_scale(self):
        text, pts = ms.choose_scale(10, 10, 790, 500, sketch=True)
        self.assertEqual(text, "NOT TO SCALE (sketch)")
        self.assertLessEqual(pts * 10, 500)

    def test_direction_vectors(self):
        self.assertEqual(ms.direction_vector("x"), (1.0, 0.0))
        self.assertEqual(ms.direction_vector("y"), (0.0, 1.0))
        for deg, want in ((0, (1, 0)), (90, (0, 1)), (180, (-1, 0)), (30, (math.sqrt(3) / 2, 0.5)),
                          (-45, (math.sqrt(0.5), -math.sqrt(0.5)))):
            got = ms.direction_vector(deg)
            self.assertAlmostEqual(got[0], want[0])
            self.assertAlmostEqual(got[1], want[1])
        for bad in (None, "z", "30", True, float("nan")):
            self.assertIsNone(ms.direction_vector(bad))

    def test_view_puts_plan_y_up_the_page(self):
        v = ms.View(10.0, 100.0, 50.0, 0.0, 30.0)
        self.assertEqual(v.pt((0, 30)), (100.0, 50.0))
        self.assertEqual(v.pt((40, 0)), (500.0, 350.0))
        self.assertEqual(v.vec((0.0, 1.0)), (0.0, -1.0))

    def test_text_never_reads_upside_down(self):
        self.assertEqual(ms.text_angle(1, 0), 0)
        self.assertEqual(ms.text_angle(-1, 0), 0)
        self.assertAlmostEqual(ms.text_angle(0, -1), 90)  # up the page
        self.assertAlmostEqual(ms.text_angle(0, 1), 90)
        self.assertAlmostEqual(ms.text_angle(-1, -1), -45)

    def test_room_outline_cuts_a_shared_long_wall_back(self):
        # Kitchen: the south and north walls run the full 40 ft, the room is only 12.5 ft of them.
        segs = [((0, 0), (40, 0)), ((40, 30), (0, 30)), ((0, 30), (0, 0)), ((12.5, 0), (12.5, 30))]
        poly = ms.room_polygon(segs)
        self.assertIsNotNone(poly)
        self.assertAlmostEqual(abs(ms.polygon_area(poly)), 12.5 * 30)
        x, y = ms.label_point(poly)
        self.assertAlmostEqual(x, 6.25)
        self.assertAlmostEqual(y, 15.0)

    def test_label_point_of_an_l_shaped_room_is_inside(self):
        poly = [(0, 0), (30, 0), (30, 4), (4, 4), (4, 30), (0, 30)]
        self.assertFalse(ms.point_in_polygon(ms.polygon_centroid(poly), poly))
        self.assertTrue(ms.point_in_polygon(ms.label_point(poly), poly))

    def test_open_walls_make_no_outline(self):
        self.assertIsNone(ms.room_polygon([((0, 0), (10, 0)), ((10, 0), (10, 10)), ((30, 30), (40, 40))]))
        self.assertIsNone(ms.room_polygon([]))

    def test_chord_through_a_box(self):
        box = [(0, 0), (10, 0), (10, 4), (0, 4)]
        self.assertEqual(ms.chord_through((5, 2), (1, 0), box), (-5.0, 5.0))
        back, fwd = ms.chord_through((5, 2), (0, 1), box)
        self.assertAlmostEqual(back, -2)
        self.assertAlmostEqual(fwd, 2)


class FloorPlanSheet(Case):
    def setUp(self):
        super().setUp()
        self.first = self.scenes(FIRST)

    def test_dimension_text_is_the_stored_wall_length(self):
        s = self.first["E-1_first"]
        self.assertEqual(self.one(s, "dim:W-1")["s"], "40'-0\"")
        self.assertEqual(self.one(s, "dim:W-2")["s"], "30'-0\"")
        self.assertEqual(s.find("dim:W-5"), [])  # interior: length is on the wall label instead
        self.assertIn("30'-0\"", self.one(s, "wall-label:W-5")["s"])
        self.assertEqual(s.counts["dimensions"], 5)

    def test_plan_reads_like_the_app_preview(self):
        s = self.first["E-1_first"]
        south, north = self.one(s, "dimline:W-1"), self.one(s, "dimline:W-3")
        west, east = self.one(s, "dimline:W-4"), self.one(s, "dimline:W-2")
        self.assertGreater(south["a"][1], north["a"][1])  # y = 0 is lower on the page than y = 30
        self.assertLess(west["a"][0], east["a"][0])
        self.assertIn("plan y runs up the page", " ".join(s.texts()))

    def test_room_names_sit_inside_their_rooms(self):
        s = self.first["E-1_first"]
        kitchen, living = self.one(s, "room:R-1"), self.one(s, "room:R-2")
        self.assertEqual((kitchen["s"], living["s"]), ("Kitchen", "Living room"))
        west = self.one(s, "wall:W-4")["pts"]
        divider = self.one(s, "wall:W-5")["pts"]
        east = self.one(s, "wall:W-2")["pts"]
        self.assertTrue(max(p[0] for p in west) < kitchen["at"][0] < min(p[0] for p in divider))
        self.assertTrue(max(p[0] for p in divider) < living["at"][0] < min(p[0] for p in east))
        self.assertEqual(self.one(s, "room-clg:R-1")["s"], "CLG 8'-0\"")

    def test_openings_are_gaps_with_sizes(self):
        s = self.first["E-1_first"]
        self.assertEqual(self.one(s, "opening-label:O-1")["s"], "D 3'-0\" x 6'-8\"")
        self.assertEqual(self.one(s, "opening-label:O-2")["s"], "W 5'-0\" x 4'-0\", sill 3'-0\"")
        self.assertEqual(self.one(s, "opening-label:O-3")["s"], "OPG 3'-0\" x 6'-8\"")
        # W-1 is 40 ft with two openings: three solid pieces
        pieces = [i for i in s.items if i["t"] == "poly" and i["layer"] == "walls" and i["w"] == 0.9]
        self.assertEqual(len(pieces), 3 + 1 + 1 + 1 + 2)

    def test_wall_to_be_removed_is_dashed_and_said(self):
        s = self.first["E-1_first"]
        self.assertIsNotNone(self.one(s, "wall:W-5")["dash"])
        self.assertIn("(to be removed)", self.one(s, "wall-label:W-5")["s"])
        self.assertIsNone(self.one(s, "wall:W-1")["dash"])

    def test_unknown_thickness_is_a_labelled_single_dashed_line(self):
        s = self.first["E-1_second"]
        w14 = self.one(s, "wall:W-14")
        self.assertEqual(w14["t"], "line")
        self.assertIsNotNone(w14["dash"])
        self.assertRegex(self.one(s, "wall-label:W-14")["s"], r"thickness \? \[\d\]")
        self.assertTrue(any("W-14 thickness not verified: Wall type not confirmed" in n for n in s.notes))
        self.assertEqual(self.one(s, "wall:W-12")["t"], "poly")

    def test_floor_data_and_unknown_plate_height(self):
        self.assertIn("plate height 8'-1\"", self.one(self.first["E-1_first"], "floor-data")["s"])
        second = self.first["E-1_second"]
        self.assertRegex(self.one(second, "floor-data")["s"], r"plate height \? \[1\]")
        self.assertIn("Insulation covers the top plate", second.notes[0])

    def test_tape_checks_and_the_centreline_question_are_in_the_notes(self):
        s = self.first["E-1_first"]
        text = self.panel_text(s)
        self.assertIn("M-1 on W-1: tape 40'-0\", plan 39'-11 1/2\", difference 0.48 in", text)
        self.assertIn("Q-EXP-2", text)
        self.assertIn("Dimensions are between the stored wall line ends (see package), scan accuracy not "
                      "field-verified.", s.texts())

    def test_north_arrow_only_when_known(self):
        s = self.first["E-1_first"]
        arrow = self.one(s, "north:B-1")
        self.assertAlmostEqual(arrow["a"][0], arrow["b"][0])  # 90 degrees from x: straight up the page
        self.assertLess(arrow["b"][1], arrow["a"][1])
        folder = self.package(floorplan=floorplan(box_walls(), buildings=[building(
            north=None, null_reasons={"north_angle_deg": "Compass would not settle"})]))
        s = self.scenes(folder)["E-1_first"]
        self.assertEqual(s.find("north:B-1"), [])
        self.assertIn("North not verified: Compass would not settle", s.notes)

    def test_north_at_an_angle(self):
        folder = self.package(floorplan=floorplan(box_walls(), buildings=[building(north=0)]))
        arrow = self.one(self.scenes(folder)["E-1_first"], "north:B-1")
        self.assertAlmostEqual(arrow["a"][1], arrow["b"][1])
        self.assertGreater(arrow["b"][0], arrow["a"][0])  # north along +x: points right

    def test_opening_with_unknown_size_or_place(self):
        ops = [{"id": "O-1", "kind": "window", "wall_id": "W-1", "offset_ft": 4, "width_ft": 3, "height_ft": None,
                "sill_height_ft": None, "null_reasons": {"height_ft": "Blind was down"}},
               {"id": "O-2", "kind": "door", "wall_id": "W-2", "offset_ft": None, "width_ft": 3, "height_ft": 6.67,
                "null_reasons": {"offset_ft": "Scan missed the jamb"}}]
        s = self.scenes(self.package(floorplan=floorplan(box_walls(), openings=ops)))["E-1_first"]
        self.assertRegex(self.one(s, "opening-label:O-1")["s"], r"^W 3'-0\" x \?, sill \? \[\d\] \[\d\]$")
        self.assertIn("O-1 height_ft not verified: Blind was down", s.notes)
        self.assertIn("O-1 sill_height_ft not verified: no reason given in the package", s.notes)
        self.assertEqual(s.find("opening-label:O-2"), [])  # no place: listed, not drawn
        self.assertTrue(any(n.startswith("O-2 (door) on W-2 is not drawn") and "Scan missed the jamb" in n
                            for n in s.notes))
        self.assertEqual(self.one(s, "wall:W-2")["t"], "poly")
        self.assertEqual(s.counts["openings_not_placed"], 1)

    def test_crowded_opening_labels_move_to_the_side_panel(self):
        ops = [{"id": f"O-{i}", "kind": "window", "wall_id": "W-1", "offset_ft": 2 + 3 * i, "width_ft": 2,
                "height_ft": 3, "sill_height_ft": 3, "null_reasons": {}} for i in range(4)]
        s = self.scenes(self.package(floorplan=floorplan(box_walls(), openings=ops)))["E-1_first"]
        self.assertEqual(self.one(s, "opening-label:O-2")["s"], "O-2")
        self.assertIn("O-2 on W-1: W 2'-0\" x 3'-0\", sill 3'-0\"", self.panel_text(s))

    def test_walls_at_an_angle(self):
        walls = [wall("W-1", 0, 0, 30, 40), wall("W-2", 30, 40, -10, 70), wall("W-3", -10, 70, 0, 0)]
        s = self.scenes(self.package(floorplan=floorplan(walls)))["E-1_first"]
        self.assertEqual(self.one(s, "dim:W-1")["s"], "50'-0\"")
        self.assertNotEqual(self.one(s, "dim:W-1")["angle"], 0)
        self.assertEqual(s.counts["walls"], 3)

    def test_wall_without_a_line_is_listed_not_drawn(self):
        walls = box_walls() + [wall("W-9", 0, 0, 0, 0), {"id": "W-10", "floor_id": "first", "start": None}]
        s = self.scenes(self.package(floorplan=floorplan(walls)))["E-1_first"]
        self.assertEqual(s.counts["walls"], 4)
        self.assertTrue(any(n.startswith("W-9 is not drawn") for n in s.notes))
        self.assertTrue(any(n.startswith("W-10 is not drawn") for n in s.notes))

    def test_two_buildings_are_side_by_side(self):
        walls = box_walls(20, 20) + box_walls(15, 25, bid="B-2", prefix="X-")
        fp = floorplan(walls, buildings=[building(), building("B-2", north=None)],
                       floors=[floor(), floor(bid="B-2")])
        s = self.scenes(self.package(floorplan=fp))["E-1_first"]
        b1 = [p for k in ("W-1", "W-2", "W-3", "W-4") for p in self.one(s, f"wall:{k}")["pts"]]
        b2 = [p for k in ("X-1", "X-2", "X-3", "X-4") for p in self.one(s, f"wall:{k}")["pts"]]
        self.assertLess(max(p[0] for p in b1) + 60, min(p[0] for p in b2))
        self.assertEqual(self.one(s, "building:B-2")["s"], "B-2 House B-2")
        self.assertTrue(any("side by side" in n for n in s.notes))
        self.assertEqual(len(s.find("north:B-1")), 1)
        self.assertIn("North not verified (B-2): no reason given in the package", s.notes)

    def test_everything_stays_on_the_sheet(self):
        for folder in SAMPLES:
            for s in self.scenes(folder).values():
                for i in s.items:
                    pts = [i["at"]] if i["t"] == "text" else ([i["a"], i["b"]] if "a" in i else i["pts"])
                    for x, y in pts:
                        self.assertTrue(0 <= x <= ms.SHEET_W and 0 <= y <= ms.SHEET_H, (s.file_stem, i))


class StructureOnly(Case):
    def setUp(self):
        super().setUp()
        self.sheets = self.scenes(STRUCTURE_ONLY)

    def test_floor_sheets_are_made_with_a_labelled_empty_frame(self):
        for stem in ("E-1_first", "E-1_second"):
            s = self.sheets[stem]
            self.assertEqual(self.one(s, "empty:text")["s"],
                             "No room scan in this visit (structure only): no floor plan")
            self.assertEqual(s.counts.get("walls", 0), 0)
            self.assertEqual(s.scale_text, "no drawing")

    def test_not_needed_items_have_their_own_heading(self):
        text = self.panel_text(self.sheets["N-1_not-verified"])
        head = "NOT NEEDED FOR THIS VISIT TYPE (visit mode: structure_only)"
        self.assertIn(head, text)
        needed, not_needed = text.split(head)
        self.assertIn("RM-1 Scan every room in the work area: Not needed for a structure-only visit", not_needed)
        self.assertNotIn("RM-1", needed)
        self.assertIn("REM-1 Walls to be removed, with source: No room scan in this visit", needed)
        self.assertIn("FR-4 Bearing walls confirmed on site (optional)", needed)

    def test_title_block_carries_the_visit_mode(self):
        self.assertEqual(self.one(self.sheets["E-2_foundation"], "title:mode")["s"], "Visit mode: structure_only")

    def test_foundation_records_are_written_without_a_plan(self):
        s = self.sheets["E-2_foundation"]
        text = self.panel_text(s)
        self.assertIn("F-1 CRAWLSPACE not located on the plan (the package names no wall for it)", text)
        self.assertEqual(s.find("foundation:F-1"), [])


class TitleBlock(Case):
    def test_every_sheet_has_the_title_block(self):
        sheets = self.scenes(FIRST)
        for n, s in enumerate(sheets.values(), 1):
            self.assertEqual(self.one(s, "title:draft")["s"], "DRAFT from Site Capture, not for construction")
            self.assertEqual(self.one(s, "title:project")["s"], "Project number: 0000000001")
            self.assertEqual(self.one(s, "title:visit")["s"], "Visit: V20261218-K7Q2M9XA")
            self.assertEqual(self.one(s, "title:date")["s"], "Visit date: 2026-12-18")
            self.assertEqual(self.one(s, "title:mode")["s"], "Visit mode: full (not stated in the package)")
            self.assertEqual(self.one(s, "title:engineer")["s"], "Engineer ID: ENG-0007")
            self.assertIn(f"Sheet {n} of {len(sheets)}", self.one(s, "title:count")["s"])
            self.assertIn("17 x 11 in", self.one(s, "title:count")["s"])
            self.assertIn(s.sheet_no, self.one(s, "title:sheet")["s"])

    def test_no_address_gps_or_names_in_any_output(self):
        for folder in SAMPLES + [framing_package(self)]:
            m = read_json(os.path.join(folder, "manifest.json"))
            secrets = [m["address"], m["visited_by"]["name"], str(m["gps"]["lat"]), str(m["gps"]["lon"])]
            for name, data in ms.build_outputs(folder).items():
                for secret in secrets:
                    self.assertNotIn(secret.encode("utf-8"), data, (name, secret))

    def test_the_tool_does_not_add_made_up_sample(self):
        for data in ms.build_outputs(framing_package(self)).values():
            self.assertNotIn(b"ade-up", data)


class FramingSheet(Case):
    def setUp(self):
        super().setUp()
        self.folder = framing_package(self)
        self.sheets = self.scenes(self.folder)
        self.s = self.sheets["E-3_first"]

    def test_area_run_label_comes_from_the_member(self):
        self.assertEqual(self.one(self.s, "run-label:FP-1")["s"], '2x8 @ 16" o.c.')
        self.assertEqual(self.one(self.s, "run-detail:FP-1")["s"], "J-1 JOISTS, span 12'-1 1/4\"")

    def test_arrow_follows_the_direction(self):
        ax = self.one(self.s, "arrow:FP-1")
        self.assertTrue(ax["double"])
        self.assertAlmostEqual(ax["a"][1], ax["b"][1])  # "x": level on the page
        ay = self.one(self.s, "arrow:FP-2")
        self.assertAlmostEqual(ay["a"][0], ay["b"][0])  # "y": straight up the page
        a30 = self.one(self.s, "arrow:FP-8")
        dx, dy = a30["b"][0] - a30["a"][0], a30["b"][1] - a30["a"][1]
        self.assertAlmostEqual(math.degrees(math.atan2(-dy, dx)), 30)  # counter-clockwise from x, y up

    def test_arrow_stays_inside_its_area(self):
        area = self.one(self.s, "run:FP-1")["pts"]
        arrow = self.one(self.s, "arrow:FP-1")
        for p in (arrow["a"], arrow["b"]):
            self.assertTrue(ms.point_in_polygon(p, area))

    def test_overlapping_areas_do_not_share_a_label_spot(self):
        spots = [self.one(self.s, f"run-label:{r}")["at"] for r in ("FP-1", "FP-2", "FP-8")]
        for i in range(3):
            for j in range(i + 1, 3):
                self.assertGreater(ms.dist(spots[i], spots[j]), 20)

    def test_null_spacing_is_a_question_mark_with_its_reason(self):
        self.assertEqual(self.one(self.s, "run-label:FP-2")["s"], "2x10 @ ? o.c. [1]")
        self.assertIn("J-2 spacing_in not verified: Covered by insulation", self.s.notes)

    def test_beam_post_and_plies(self):
        beam = self.one(self.s, "run:FP-3")
        self.assertFalse(beam["closed"])
        self.assertGreaterEqual(beam["w"], 2)
        self.assertEqual(self.one(self.s, "run-label:FP-3")["s"], "(2) 2x10 BM (BM-1)")
        post = self.one(self.s, "run:FP-4")
        self.assertEqual(post["fill"], 0.0)
        self.assertEqual(self.one(self.s, "run-label:FP-4")["s"], "4x4 POST (P-1)")

    def test_bearing_wall_run_uses_the_wall_line(self):
        brg = self.one(self.s, "run:FP-5")
        outline = self.one(self.s, "outline:W-1")
        self.assertEqual([brg["pts"][0], brg["pts"][1]], [outline["a"], outline["b"]])
        self.assertEqual(self.one(self.s, "brg:W-1")["s"], "W-1 BRG (confirmed on site)")

    def test_bearing_flag_on_a_wall_is_drawn_without_a_run(self):
        walls = box_walls() + [wall("W-5", 12.5, 0, 12.5, 30, side="interior", bearing=True)]
        s = self.scenes(self.package(floorplan=floorplan(walls)))["E-3_first"]
        self.assertEqual(len(s.find("brg-wall:W-5")), 1)
        self.assertEqual(self.one(s, "brg:W-5")["s"], "W-5 BRG (confirmed on site)")

    def test_bearing_wall_run_and_flag_are_drawn_once(self):
        s = self.scenes(FIRST)["E-3_first"]
        self.assertEqual(len(s.find("run:FP-5")), 1)
        self.assertEqual(s.find("brg-wall:W-5"), [])
        self.assertEqual(self.one(s, "brg:W-5")["s"], "W-5 BRG (confirmed on site)")
        self.assertNotIn("E-3_first_sketch", self.scenes(FIRST))

    def test_run_without_points_is_listed_never_drawn(self):
        self.assertEqual(self.s.find("run:FP-6"), [])
        text = self.panel_text(self.s)
        self.assertIn("NOT PLACED ON THE PLAN", text)
        self.assertIn("H-1: 4x10 HDR, runs x. Where: Somewhere made up. Not placed: Position not sketched on site",
                      text)
        self.assertEqual(self.s.counts["not_placed"], 1)
        self.assertEqual(self.s.counts["runs_placed"], 7)

    def test_member_without_a_run_is_listed(self):
        runs = [run("FP-1", "joists", "area", [(0, 0), (20, 0), (20, 30), (0, 30)], "J-1", "x")]
        s = self.scenes(framing_package(self, name="few", runs=runs))["E-3_first"]
        text = self.panel_text(s)
        self.assertIn("BM-1: (2) 2x10 BM, runs y. Where: Somewhere made up. Not placed: no position recorded for "
                      "it in framing_plan.json", text)
        self.assertEqual(s.counts["not_placed"], 6)

    def test_no_framing_plan_file_means_nothing_is_placed(self):
        folder = self.package("noplan", floorplan=floorplan(box_walls()),
                              structure={"members": [member("J-1", "joist", span_ft=12.1,
                                                            location="Over the kitchen")]})
        s = self.scenes(folder)["E-3_first"]
        self.assertEqual(s.counts.get("runs_placed", 0), 0)
        self.assertEqual([i for i in s.items if i["t"] == "arrow" and i["layer"] == "framing"], [])
        text = self.panel_text(s)
        self.assertIn('J-1 JOISTS, span 12\'-1 1/4": 2x8 @ 16" o.c., runs x. Where: Over the kitchen. Not placed: '
                      "this package has no framing_plan.json", text)

    def test_run_is_drawn_on_its_own_floor_and_names_the_members_floor(self):
        # The first sample: J-1 is a second-floor joist, drawn over first-floor room R-1.
        sheets = self.scenes(FIRST)
        first, second = sheets["E-3_first"], sheets["E-3_second"]
        self.assertEqual(len(first.find("run:FP-1")), 1)
        self.assertEqual(second.find("run:FP-1"), [])
        self.assertEqual(self.one(first, "run-label:FP-1")["s"], '2x8 @ 16" o.c.')
        self.assertEqual(self.one(first, "run-detail:FP-1")["s"], "J-1 JOISTS, second-floor framing,")
        self.assertIn("span 12'-1 1/4\"", first.texts())
        self.assertNotIn("J-1", self.panel_text(second))  # placed elsewhere: not "not placed" on its own floor
        self.assertEqual(self.one(second, "run-detail:FP-2")["s"], "CJ-1 CLG JOISTS, span 14'-7 1/4\"")
        # arrows follow the member's direction: J-1 runs x, CJ-1 runs y
        a = self.one(first, "arrow:FP-1")
        self.assertAlmostEqual(a["a"][1], a["b"][1])
        a = self.one(second, "arrow:FP-2")
        self.assertAlmostEqual(a["a"][0], a["b"][0])
        # labels and arrow stay inside the joist area
        area = self.one(first, "run:FP-1")["pts"]
        xs = [p[0] for p in area]
        for key in ("run-label:FP-1", "run-detail:FP-1"):
            item = self.one(first, key)
            half = ms.text_width(item["s"], item["size"], item["bold"]) / 2.0
            self.assertTrue(min(xs) <= item["at"][0] - half and item["at"][0] + half <= max(xs), key)

    def test_sample_rafters_without_a_position_are_listed(self):
        second = self.scenes(FIRST)["E-3_second"]
        self.assertEqual(second.find("run:FP-6"), [])
        self.assertIn('RF-1 RAFTERS, span 16\'-2 3/8": 2x6 @ 24" o.c., runs y. Where: Whole roof. Not placed: '
                      "Rafters seen from the attic hatch only", self.panel_text(second))

    def test_member_with_one_placed_run_is_not_listed_for_its_other_run(self):
        runs = [run("FP-1", "joists", "area", [(0, 0), (20, 0), (20, 30), (0, 30)], "J-1"),
                run("FP-2", "joists", "area", None, "J-1", null_reasons={"points": "Other side not reached"}),
                run("FP-3", "joists", "area", [(20, 0), (40, 0), (40, 30), (20, 30)], "J-1")]
        s = self.scenes(framing_package(self, name="multi", runs=runs))["E-3_first"]
        self.assertEqual(s.counts["runs_placed"], 2)
        self.assertNotIn("J-1", self.panel_text(s))
        self.assertIn("BM-1", self.panel_text(s))

    def test_structure_only_sample_sketch(self):
        sheets = self.scenes(STRUCTURE_ONLY)
        s = sheets["E-3_first"]
        self.assertEqual(s.frame, "sketch")
        self.assertEqual(len(s.find("sketch-stamp")), 1)
        self.assertEqual(self.one(s, "sketch-room-name:SK-1")["s"], "Kitchen (sketch room SK-1)")
        room = self.one(s, "sketch-room:SK-2")
        self.assertIsNotNone(room["dash"])
        self.assertGreater(room["grey"], 0.3)
        self.assertEqual(len(s.find("run:FP-5")), 1)  # bearing wall drawn as a sketched line, no wall id
        self.assertIn("BRG WALL (confirmed on site)", s.texts())
        self.assertEqual(self.one(s, "run-label:FP-3")["s"], "4x10 HDR (H-1, span 5'-6\")")
        self.assertEqual(s.counts["runs_placed"], 4)
        self.assertEqual(s.counts["sketch_rooms"], 2)
        e2 = sheets["E-2_foundation"]
        self.assertEqual(e2.frame, "sketch")
        self.assertEqual(len(e2.find("run:FP-4")), 1)
        self.assertEqual(len(e2.find("sketch-room:SK-1")), 1)
        self.assertEqual(e2.find("run:FP-3"), [])

    def test_unknown_member_draws_no_arrow(self):
        runs = [run("FP-1", "joists", "area", [(0, 0), (20, 0), (20, 30), (0, 30)], "J-9")]
        s = self.scenes(framing_package(self, name="nodir", runs=runs))["E-3_first"]
        self.assertEqual(s.find("arrow:FP-1"), [])
        self.assertRegex(self.one(s, "run-label:FP-1")["s"], r"^\? JOISTS \[1\], direction \? \[2\]$")
        self.assertTrue(any("member J-9 is not in structure.json" in n for n in s.notes))

    def test_member_direction_null_draws_no_arrow(self):
        members = [member("J-1", "joist", direction=None, null_reasons={"direction": "Could not see the joists"})]
        runs = [run("FP-1", "joists", "area", [(0, 0), (20, 0), (20, 30), (0, 30)], "J-1")]
        folder = self.package("nullway", floorplan=floorplan(box_walls()), structure={"members": members},
                              framing_plan={"runs": runs})
        s = self.scenes(folder)["E-3_first"]
        self.assertEqual(s.find("arrow:FP-1"), [])
        self.assertRegex(self.one(s, "run-label:FP-1")["s"], r'^2x8 @ 16" o\.c\., direction \? \[1\]$')
        self.assertIn("FP-1 direction not verified: Could not see the joists. No arrow is drawn.", s.notes)

    def test_direction_comes_from_the_member_only(self):
        r = dict(run("FP-1", "joists", "area", [(0, 0), (20, 0), (20, 30), (0, 30)], "J-2"), direction="x")
        arrow = self.one(self.scenes(framing_package(self, name="mdir", runs=[r]))["E-3_first"], "arrow:FP-1")
        self.assertAlmostEqual(arrow["a"][0], arrow["b"][0])  # J-2 runs y; a stray run.direction is ignored

    def test_sketch_frame_is_stamped_and_not_to_scale(self):
        runs = [run("FP-1", "joists", "area", [(0, 0), (4, 0), (4, 3), (0, 3)], "J-1", "x", frame="sketch"),
                run("FP-2", "post", "point", [(2, 1)], "P-1", frame="sketch")]
        folder = self.package("sk", structure={"members": [member("J-1", "joist"), member("P-1", "post", "4x4")]},
                              floorplan=floorplan(), framing_plan={"runs": runs})
        s = self.scenes(folder)["E-3_first"]
        self.assertEqual(self.one(s, "sketch-stamp")["s"],
                         "SKETCH, NOT TO SCALE: positions are the engineer's sketch, not measured")
        self.assertEqual(s.scale_text, "NOT TO SCALE (sketch)")
        self.assertEqual(self.one(s, "scale")["s"], "Scale: NOT TO SCALE (sketch)")
        self.assertEqual(s.find("north:B-1"), [])
        self.assertEqual(s.counts["runs_placed"], 2)
        self.assertEqual(s.find("origin"), [])

    def test_a_floor_with_both_frames_gets_two_sheets(self):
        runs = [run("FP-1", "joists", "area", [(0, 0), (20, 0), (20, 30), (0, 30)], "J-1", "x"),
                run("FP-2", "beam", "line", [(0, 0), (5, 0)], "BM-1", "x", frame="sketch"),
                run("FP-3", "post", "point", [(1, 1)], "P-1", frame="plan9")]
        sheets = self.scenes(framing_package(self, name="both", runs=runs))
        plan, sketch = sheets["E-3_first"], sheets["E-3_first_sketch"]
        self.assertEqual(len(plan.find("run:FP-1")), 1)
        self.assertEqual(plan.find("run:FP-2"), [])
        self.assertEqual(len(sketch.find("run:FP-2")), 1)
        self.assertEqual(sketch.find("run:FP-1"), [])
        self.assertEqual(sketch.find("outline:W-1"), [])  # scanned walls are not put on a sketch
        self.assertIn("its frame 'plan9' is not one this tool knows", self.panel_text(plan))
        self.assertNotIn("BM-1", self.panel_text(plan))  # placed on the sketch sheet, so not "not placed"

    def test_bad_points_are_not_drawn(self):
        runs = [run("FP-1", "joists", "area", [(0, 0), (20, 0)], "J-1", "x"),
                run("FP-2", "beam", "line", [(0, 0)], "BM-1"),
                dict(run("FP-3", "post", "point", [(1, 1)], "P-1"), points=[{"x_ft": "a", "y_ft": 1}]),
                dict(run("FP-4", "post", "point", [(1, 1)], "P-1"), shape="blob")]
        s = self.scenes(framing_package(self, name="bad", runs=runs))["E-3_first"]
        self.assertEqual(s.counts.get("runs_placed", 0), 0)
        self.assertEqual(s.counts["not_placed"], 4 + 4)
        self.assertIn("its points are not usable for its shape", self.panel_text(s))


class FoundationSheet(Case):
    def test_foundation_is_labelled_at_its_walls(self):
        s = self.scenes(FIRST)["E-2_foundation"]
        self.assertEqual(self.one(s, "foundation-label:F-1:W-3")["s"], "F-1 crawlspace (W-3)")
        line, outline = self.one(s, "foundation:F-1"), self.one(s, "outline:W-3")
        self.assertEqual((line["a"], line["b"]), (outline["a"], outline["b"]))
        self.assertEqual(s.find("outline:W-5"), [])  # interior walls are not part of the outline
        text = self.panel_text(s)
        self.assertIn("F-1 CRAWLSPACE at W-3", text)
        self.assertIn("Footing: ? (Not visible: below grade)", text)
        self.assertIn('Stem wall: 18" high x 6" thick', text)
        self.assertIn('Sill plate: 3 1/2" x 1 1/2", species df_l', text)
        self.assertIn('Anchor bolts: 1/2" dia. @ 72" o.c., edge distance 1 3/4"', text)
        self.assertIn("F-3 SLAB ON GRADE not located on the plan", text)
        self.assertIn('Footing: 12" wide x 12" deep, bars one_no4_top_and_bottom', text)
        self.assertIn("Concrete strength: 2500 psi", text)
        self.assertIn("Concrete strength source: Owner's copy of the 1988 permit drawings", text)

    def test_post_supports_are_listed_not_placed(self):
        s = self.scenes(FIRST)["E-2_foundation"]
        text = self.panel_text(s)
        self.assertIn('PS-2 (wall W-5): Mid-length of wall W-5, at existing post P-1. Sits on: footing; footing '
                      '16" x 16" x 8" deep', text)
        self.assertIn("Sits on: ?; footing ? x ? x ? deep", text)
        self.assertNotIn("GIRDERS AND POSTS NOT PLACED ON THE PLAN", text)  # P-1 is placed in this sample
        self.assertEqual(self.one(s, "run-label:FP-4")["s"], "4x4 POST (P-1, span 1'-8\")")

    def test_post_without_a_run_is_listed_on_the_foundation_plan(self):
        folder = self.package(floorplan=floorplan(box_walls()), structure={"members": [member("P-1", "post", "4x4")]})
        text = self.panel_text(self.scenes(folder)["E-2_foundation"])
        self.assertIn("GIRDERS AND POSTS NOT PLACED ON THE PLAN P-1: 4x4 POST", text)

    def test_girder_and_post_runs_on_the_lowest_floor_are_drawn(self):
        s = self.scenes(framing_package(self))["E-2_foundation"]
        self.assertEqual(len(s.find("run:FP-7")), 1)
        self.assertEqual(self.one(s, "run-label:FP-7")["s"], "4x8 GIR (G-1)")
        self.assertEqual(len(s.find("run:FP-4")), 1)
        self.assertEqual(s.find("run:FP-1"), [])  # joists belong on the framing plan
        self.assertEqual(s.find("run:FP-3"), [])

    def test_upper_floor_posts_stay_off_the_foundation_plan(self):
        fp = floorplan(box_walls(), buildings=[building(floor_ids=["first", "second"])],
                       floors=[floor(), floor("second", level_ft=9)])
        runs = [run("FP-1", "post", "point", [(5, 5)], "P-2", fid="second")]
        folder = self.package(floorplan=fp, framing_plan={"runs": runs},
                              structure={"members": [member("P-2", "post", "4x4", fid="second")]})
        sheets = self.scenes(folder)
        self.assertEqual(sheets["E-2_foundation"].find("run:FP-1"), [])
        self.assertEqual(len(sheets["E-3_second"].find("run:FP-1")), 1)

    def test_sketch_girder_without_walls(self):
        runs = [run("FP-1", "girder", "line", [(0, 2), (6, 2)], "G-1", "x", frame="sketch")]
        folder = self.package(floorplan=floorplan(), framing_plan={"runs": runs},
                              structure={"members": [member("G-1", "girder", "4x8")],
                                         "foundations": [{"id": "F-1", "type": None, "wall_ids": [],
                                                          "footing_width_in": 12, "null_reasons": {}}]})
        s = self.scenes(folder)["E-2_foundation"]
        self.assertEqual(s.frame, "sketch")
        self.assertEqual(len(s.find("sketch-stamp")), 1)
        self.assertEqual(len(s.find("run:FP-1")), 1)
        self.assertIn("F-1 TYPE ? not located on the plan", self.panel_text(s))

    def test_a_long_foundation_list_gets_a_second_column_and_loses_nothing(self):
        f = {"id": "F-1", "type": "crawlspace", "location": "Made-up wall", "wall_ids": [],
             "footing_width_in": None, "footing_depth_in": 12, "footing_bars": None, "stem_wall_height_in": 18,
             "stem_wall_thickness_in": None, "slab_thickness_in": None, "anchor_bolt_diameter_in": 0.5,
             "anchor_bolt_spacing_in": None, "anchor_bolt_edge_distance_in": None, "null_reasons": {}}
        many = [dict(f, id=f"F-{i}") for i in range(1, 41)]
        sheets = self.scenes(self.package(structure={"foundations": many}))
        self.assertEqual(sheets["E-2_foundation"].columns, 2)
        self.assertIn("E-2_foundation_notes", sheets)
        text = " ".join(self.panel_text(s) for s in sheets.values() if s.file_stem.startswith("E-2"))
        for i in range(1, 41):
            self.assertIn(f"F-{i} CRAWLSPACE", text)
        self.assertEqual(self.one(sheets["E-2_foundation"], "notes-continue")["s"],
                         "Notes continue on sheet E-2_foundation_notes")


class NotVerified(Case):
    def test_every_null_reason_in_the_samples_is_listed(self):
        for folder in SAMPLES:
            sheets = self.scenes(folder)
            text = " ".join(self.panel_text(s) for k, s in sheets.items() if k.startswith("N-"))
            squeezed = text.replace(" ", "")
            for name in ("floorplan.json", "structure.json", "site.json", "measurements.json"):
                doc = read_json(os.path.join(folder, name))
                for value in doc.values():
                    for rec in (value if isinstance(value, list) else [value]):
                        if isinstance(rec, dict):
                            for field, why in rec.get("null_reasons", {}).items():
                                self.assertIn(field, text)
                                self.assertIn(why.replace(" ", ""), squeezed, (rec.get("id"), field))

    def test_same_reason_fields_share_a_line(self):
        text = self.panel_text(self.scenes(FIRST)["N-1_not-verified"])
        self.assertIn("foundations F-1: footing_width_in, footing_depth_in, footing_bars: Not visible: below grade",
                      text)

    def test_checklist_and_pins(self):
        checklist = {"items": [
            {"id": "A-1", "title": "Thing one", "status": "closed_with_reason", "reason": "Locked room"},
            {"id": "A-2", "title": "Thing two", "status": "closed_with_reason", "reason": "Not needed here",
             "mode_scope": "optional_for_mode", "required": False},
            {"id": "A-3", "title": "Thing three", "status": "not_done", "required": True},
            {"id": "A-4", "title": "Thing four", "status": "done"}, "junk"]}
        pins = {"pins": [
            {"id": "PIN-1", "number": 1, "drawing_file_id": "file-abc", "page": 2, "item_id": "A-1",
             "status": "cant_verify", "reason": "Ceiling is finished"},
            {"id": "PIN-2", "number": 2, "status": "confirmed"},
            {"id": "PIN-3", "status": "cant_verify"}, 7]}
        folder = self.package(manifest_doc=manifest(visit_mode="verify_drawings"), checklist=checklist,
                              drawing_pins=pins)
        text = self.panel_text(self.scenes(folder)["N-1_not-verified"])
        self.assertIn("A-1 Thing one: Locked room", text)
        self.assertIn("NOT NEEDED FOR THIS VISIT TYPE (visit mode: verify_drawings) A-2 Thing two: Not needed here",
                      text)
        self.assertIn("A-3 Thing three (required)", text)
        self.assertNotIn("A-4", text)
        self.assertIn("DRAWING PINS MARKED CAN'T VERIFY PIN-1 (pin number 1), checklist item A-1, drawing page 2: "
                      "Ceiling is finished PIN-3: no reason given in the package", text)
        self.assertNotIn("PIN-2", text)
        self.assertNotIn("file-abc", text)

    def test_pins_file_of_an_unknown_shape_is_tolerated(self):
        for doc in ([1, 2, 3], {"pins": "soon"}, {"something_else": {}}):
            folder = self.package(name="p", drawing_pins=doc)
            self.assertIn("N-1_not-verified", self.scenes(folder))

    def test_a_long_list_runs_onto_more_sheets_and_loses_nothing(self):
        walls = [wall(f"W-{i}", 0, i, 10, i, t=None, side="interior",
                      null_reasons={"thickness_in": f"Reason number {i} zz", "bearing": f"Other reason {i} qq"})
                 for i in range(450)]
        sheets = self.scenes(self.package(floorplan=floorplan(walls)))
        n_sheets = [s for k, s in sheets.items() if k.startswith("N-")]
        self.assertGreaterEqual(len(n_sheets), 3)
        self.assertEqual([s.sheet_no for s in n_sheets], [f"N-{i + 1}" for i in range(len(n_sheets))])
        text = " ".join(self.panel_text(s) for s in n_sheets)
        for i in range(450):
            self.assertIn(f"Reason number {i} zz", text)
            self.assertIn(f"Other reason {i} qq", text)
        # The floor sheet's own notes (450 unknown thicknesses) overflow onto a notes sheet, all still there.
        self.assertIn("E-1_first_notes", sheets)
        e_text = " ".join(self.panel_text(s) for k, s in sheets.items() if k.startswith("E-1_first"))
        for i in range(450):
            self.assertIn(f"W-{i} thickness not verified: Reason number {i} zz.", e_text)
        last = list(sheets.values())[-1]
        self.assertIn(f"Sheet {len(sheets)} of {len(sheets)}", self.one(last, "title:count")["s"])

    def test_text_stays_inside_its_column(self):
        for s in self.scenes(STRUCTURE_ONLY).values():
            for i in s.items:
                if i["layer"] == "panel":
                    self.assertLessEqual(i["at"][0] + ms.text_width(i["s"], i["size"], i["bold"]),
                                         ms.SHEET_W - ms.MARGIN, i["s"])
                    self.assertLessEqual(i["at"][1], ms.SHEET_H - ms.MARGIN)

    def test_nothing_to_list(self):
        text = self.panel_text(self.scenes(self.package())["N-1_not-verified"])
        self.assertIn("The package lists nothing as not verified.", text)


class Robustness(Case):
    def test_manifest_only_package(self):
        sheets = self.scenes(self.package())
        self.assertEqual(list(sheets), ["E-1_no-floors", "E-2_foundation", "N-1_not-verified"])
        self.assertEqual(self.one(sheets["E-1_no-floors"], "empty:text")["s"], "No floor plan in this package")

    def test_v01_package_without_round_3_fields(self):
        m = manifest()
        self.assertNotIn("visit_mode", m)
        folder = self.package(manifest_doc=m, floorplan=floorplan(box_walls()),
                              structure={"members": [member("J-1", "joist")],
                                         "foundations": [{"id": "F-1", "type": "crawlspace", "wall_ids": ["W-1"],
                                                          "footing_width_in": 12, "footing_depth_in": None,
                                                          "null_reasons": {}}]},
                              checklist={"items": [{"id": "A", "title": "T", "status": "done"}]})
        sheets = self.scenes(folder)
        self.assertEqual(list(sheets), ["E-1_first", "E-2_foundation", "E-3_first", "N-1_not-verified"])
        text = self.panel_text(sheets["E-2_foundation"])
        self.assertIn('Footing: 12" wide x ? deep, bars -', text)
        self.assertNotIn("Sill plate", text)  # the key is not in this package: left out, not shown as unknown

    def test_empty_and_odd_files(self):
        folder = self.package(floorplan={"walls": "none", "buildings": [3, None], "floors": [{"id": "first"}]},
                              structure={"members": [{"id": "X-1"}], "foundations": [{}],
                                         "post_supports": [{}], "chimneys": [{"footing_width_in": 3}]},
                              site=[], measurements={"measurements": [{"kind": "tape_check"}]},
                              framing_plan={"runs": [{}, {"id": "FP-2", "kind": "joists", "shape": "area",
                                                          "points": "here"}]})
        outputs = ms.build_outputs(folder)
        self.assertIn("sheets.pdf", outputs)

    def test_unknown_future_files_are_ignored(self):
        folder = self.package(floorplan=floorplan(box_walls()))
        before = ms.build_outputs(folder)
        with open(os.path.join(folder, "roof_plan.json"), "w") as f:
            f.write("{not json at all")
        os.makedirs(os.path.join(folder, "future_folder"))
        self.assertEqual(ms.build_outputs(folder), before)

    def test_missing_manifest_is_a_clear_error(self):
        empty = os.path.join(self.tmp, "empty")
        os.makedirs(empty)
        code, _, err = self.run_cli(empty, "--out", os.path.join(self.tmp, "out"))
        self.assertEqual(code, 2)
        self.assertIn("no manifest.json", err)
        self.assertFalse(os.path.exists(os.path.join(self.tmp, "out")))
        code, _, err = self.run_cli(os.path.join(self.tmp, "nowhere"), "--out", os.path.join(self.tmp, "out"))
        self.assertEqual(code, 2)

    def test_broken_json_is_a_clear_error(self):
        folder = self.package(floorplan="{broken")
        code, _, err = self.run_cli(folder, "--out", os.path.join(self.tmp, "out"))
        self.assertEqual(code, 2)
        self.assertIn("floorplan.json is not valid JSON", err)

    def test_floor_ids_that_would_share_a_file_name_fail_clearly(self):
        fp = floorplan(floors=[floor("a b"), floor("a/b")])
        with self.assertRaises(ms.SheetError):
            ms.build_outputs(self.package(floorplan=fp))

    def test_odd_text_survives_both_back_ends(self):
        rooms = [{"id": "R-1", "name": "K\u00fcche <&> \u201cnook\u201d \u4e2d (a\\b)", "floor_id": "first",
                  "wall_ids": ["W-1", "W-2", "W-3", "W-4"], "ceiling_height_ft": None, "null_reasons": {}}]
        folder = self.package(floorplan=floorplan(box_walls(), rooms=rooms))
        outputs = ms.build_outputs(folder)
        root = ET.fromstring(outputs["E-1_first.svg"])
        texts = [t.text for t in root.iter("{http://www.w3.org/2000/svg}text")]
        self.assertIn('K\u00fcche <&> "nook" ? (a\\b)', texts)
        self.assertIn(rb'(K\374che <&> "nook" ? \(a\\b\))', outputs["sheets.pdf"])
        self.assertRegex(" ".join(texts), r"CLG \? \[\d\]")


class Outputs(Case):
    def test_all_sample_packages_render(self):
        self.assertGreaterEqual(len(SAMPLES), 3)
        for folder in SAMPLES:
            outputs = ms.build_outputs(folder)
            index = json.loads(outputs["sheets_index.json"])
            self.assertEqual(index["visit_id"], os.path.basename(os.path.dirname(folder)))
            self.assertEqual([s["file"] for s in index["sheets"]] + ["sheets.pdf", "sheets_index.json"],
                             list(outputs))
            self.assertTrue(any(s["file"] == "E-2_foundation.svg" for s in index["sheets"]))
            self.assertEqual([s["page"] for s in index["sheets"]], list(range(1, len(index["sheets"]) + 1)))

    def test_output_is_the_same_every_time(self):
        for folder in SAMPLES + [framing_package(self)]:
            self.assertEqual(ms.build_outputs(folder), ms.build_outputs(folder))

    def test_svg_parses_and_has_layers(self):
        outputs = ms.build_outputs(framing_package(self))
        for name, data in outputs.items():
            if name.endswith(".svg"):
                root = ET.fromstring(data)
                self.assertEqual(root.tag, "{http://www.w3.org/2000/svg}svg")
                self.assertEqual(root.get("viewBox"), "0 0 1224 792")
                self.assertEqual((root.get("width"), root.get("height")), ("17in", "11in"))
                layers = [g.get("id") for g in root.iter("{http://www.w3.org/2000/svg}g")]
                self.assertIn("layer-title", layers)
                data.decode("ascii")  # Latin-1 text goes through as-is only when present; here all ASCII
        root = ET.fromstring(outputs["E-3_first.svg"])
        self.assertIn("layer-framing", [g.get("id") for g in root.iter("{http://www.w3.org/2000/svg}g")])

    def check_pdf(self, data, pages):
        self.assertTrue(data.startswith(b"%PDF-1.4\n"))
        self.assertTrue(data.endswith(b"%%EOF\n"))
        self.assertNotIn(b"FlateDecode", data)
        xref_at = int(re.search(rb"startxref\n(\d+)\n%%EOF\n$", data).group(1))
        self.assertEqual(data[xref_at:xref_at + 5], b"xref\n")
        lines = data[xref_at:].split(b"\n")
        count = int(lines[1].split()[1])
        self.assertEqual(lines[2], b"0000000000 65535 f ")
        raw = data[xref_at + len(lines[0]) + len(lines[1]) + 2:]
        for n in range(1, count):
            entry = raw[20 * n:20 * n + 20]
            self.assertRegex(entry, rb"^\d{10} 00000 n \n$")
            off = int(entry[:10])
            self.assertTrue(data[off:].startswith(b"%d 0 obj\n" % n), n)
        self.assertEqual(count, 6 + 2 * pages)
        self.assertIn(b"/Size %d " % count, data)
        self.assertEqual(len(re.findall(rb"/Type /Page ", data)), pages)
        self.assertIn(b"/Count %d " % pages, data)
        self.assertEqual(data.count(b"/MediaBox [0 0 1224 792]"), pages)
        for m in re.finditer(rb"<< /Length (\d+) >>\nstream\n", data):
            end = m.end() + int(m.group(1))
            self.assertEqual(data[end:end + 9], b"endstream")
        self.assertIn(b"/BaseFont /Helvetica ", data)
        self.assertNotIn(b"/FontFile", data)
        data[data.index(b"\n", 10) + 1:].decode("ascii")  # everything after the binary marker line is ASCII

    def test_pdf_structure(self):
        for folder in SAMPLES + [framing_package(self)]:
            outputs = ms.build_outputs(folder)
            pages = len([n for n in outputs if n.endswith(".svg")])
            self.check_pdf(outputs["sheets.pdf"], pages)

    def test_pdf_date_comes_from_the_visit_date_only(self):
        pdf = ms.build_outputs(self.package())["sheets.pdf"]
        self.assertIn(b"/CreationDate (D:20990101000000Z)", pdf)
        pdf = ms.build_outputs(self.package(name="nodate", manifest_doc=manifest(date="soon")))["sheets.pdf"]
        self.assertNotIn(b"CreationDate", pdf)
        self.assertNotIn(b"ModDate", pdf)

    @unittest.skipUnless(shutil.which("pdftotext"), "pdftotext is not installed (extra check only)")
    def test_a_pdf_reader_finds_the_text_on_every_page(self):
        outputs = ms.build_outputs(framing_package(self))
        path = os.path.join(self.tmp, "sheets.pdf")
        with open(path, "wb") as f:
            f.write(outputs["sheets.pdf"])
        done = subprocess.run(["pdftotext", "-layout", path, "-"], capture_output=True, check=True)
        self.assertEqual(done.stderr, b"")
        pages = done.stdout.decode("utf-8").split("\f")[:-1]
        self.assertEqual(len(pages), len(outputs) - 2)
        for page in pages:
            self.assertIn("DRAFT from Site Capture, not for construction", page)
        self.assertIn('2x8 @ 16" o.c.', done.stdout.decode("utf-8"))

    def test_cli_writes_checks_and_clears_old_sheets(self):
        folder = self.package(floorplan=floorplan(box_walls(), floors=[floor(), floor("second", level_ft=9)]))
        out = os.path.join(self.tmp, "out")
        code, text, _ = self.run_cli(folder, "--out", out)
        self.assertEqual(code, 0)
        self.assertEqual(sorted(os.listdir(out)), ["E-1_first.svg", "E-1_second.svg", "E-2_foundation.svg",
                                                   "N-1_not-verified.svg", "sheets.pdf", "sheets_index.json"])
        self.assertEqual(self.run_cli(folder, "--out", out, "--check")[0], 0)
        # the package changes: the stored copy is out of date, and --check writes nothing
        with open(os.path.join(folder, "floorplan.json"), "w") as f:
            json.dump(floorplan(box_walls(41, 30)), f)
        with open(os.path.join(out, "keep-me.txt"), "w") as f:
            f.write("not ours")
        before = folder_bytes(out)
        code, _, err = self.run_cli(folder, "--out", out, "--check")
        self.assertEqual(code, 1)
        self.assertIn("E-1_first.svg", err)
        self.assertIn("E-1_second.svg (no longer made)", err)
        self.assertEqual(folder_bytes(out), before)
        self.assertEqual(self.run_cli(folder, "--out", out)[0], 0)
        self.assertEqual(sorted(os.listdir(out)), ["E-1_first.svg", "E-2_foundation.svg", "N-1_not-verified.svg",
                                                   "keep-me.txt", "sheets.pdf", "sheets_index.json"])
        self.assertEqual(self.run_cli(folder, "--out", os.path.join(self.tmp, "never"), "--check")[0], 1)

    def test_stored_sample_sheets_are_up_to_date(self):
        self.assertGreaterEqual(len(STORED), 2)
        for stored in STORED:
            visit = os.path.basename(os.path.dirname(stored))
            folder = os.path.join(REPO, "samples", "packages", "0000000001", visit)
            code, _, err = self.run_cli(folder, "--out", stored, "--check")
            self.assertEqual(code, 0, err)

    def test_index_counts(self):
        index = json.loads(ms.build_outputs(FIRST)["sheets_index.json"])
        by_file = {s["file"]: s for s in index["sheets"]}
        self.assertEqual(by_file["E-1_first.svg"]["counts"],
                         {"dimensions": 5, "north_arrows": 1, "openings": 3, "rooms": 2, "walls": 5})
        self.assertEqual(by_file["E-1_first.svg"]["scale"], '3/16" = 1\'-0"')
        self.assertEqual(by_file["E-1_second.svg"]["counts"]["unknown_values"], 2)
        self.assertEqual(index["sheet_size_in"], [17, 11])
        self.assertEqual(index["not_verified"]["checklist_not_needed_for_mode"], 0)
        self.assertGreater(index["not_verified"]["null_value_lines"], 20)
        self.assertIn("framing_plan.json", index["package_files_read"])
        self.assertEqual(by_file["E-3_first.svg"]["counts"]["runs_placed"], 4)
        self.assertEqual(by_file["E-3_second.svg"]["counts"], {"north_arrows": 1, "not_placed": 1, "runs_placed": 1})


# ---------------------------------------------------------------------------------------------------------------------
# Round 3 review: cases the first tests did not try

def text_ends(item):
    """Both ends of a text item's baseline on the sheet (its width from the tool's own font table)."""
    width = ms.text_width(item["s"], item["size"], item["bold"])
    start = {"start": 0.0, "middle": -width / 2.0, "end": -width}[item["anchor"]]
    a = math.radians(item["angle"])
    x, y = item["at"]
    return [(x + math.cos(a) * k, y - math.sin(a) * k) for k in (start, start + width)]


class Review3(Case):
    def assert_drawing_inside_its_area(self, scene):
        """Everything of the drawing itself (not the side panel, the title block or the border) is inside the
        drawing area: on the sheet, and not over the side panel or the title block."""
        x0, y0, x1, y1 = scene.area
        for i in scene.items:
            if i["layer"] in ("panel", "title", "frame"):
                continue
            pts = text_ends(i) if i["t"] == "text" else ([i["a"], i["b"]] if "a" in i else i["pts"])
            for x, y in pts:
                self.assertTrue(x0 - 0.01 <= x <= x1 + 0.01 and y0 - 0.01 <= y <= y1 + 0.01,
                                (scene.file_stem, i.get("key"), i.get("s"), round(x), round(y)))

    def test_review3_long_names_stay_inside_the_drawing_area_and_lose_nothing(self):
        long_name = "Made-up long room name " * 12
        rooms = [{"id": "R-1", "name": long_name, "floor_id": "first", "wall_ids": ["W-1", "W-2", "W-3", "W-4"],
                  "ceiling_height_ft": 8, "null_reasons": {}}]
        buildings = [building(name="N" * 300), building("B-2", name="M" * 300)]
        fp = floorplan(box_walls() + box_walls(bid="B-2", prefix="X-"), buildings=buildings,
                       floors=[floor(), floor(bid="B-2")], rooms=rooms)
        members = [member("P-1", "post", nominal="6x6 made-up treated post " * 6),
                   member("J-1", "joist", nominal="2x12 " * 40)]
        runs = [run("FP-1", "post", "point", [(40, 30)], "P-1"),
                run("FP-2", "joists", "area", [(38, 0), (40, 0), (40, 30), (38, 30)], "J-1")]
        folder = self.package(floorplan=fp, structure={"members": members},
                              framing_plan={"format_version": "0.1", "runs": runs})
        scenes = self.scenes(folder)
        for s in scenes.values():
            if not s.text_only:
                self.assert_drawing_inside_its_area(s)
        e1 = scenes["E-1_first"]
        self.assertRegex(self.one(e1, "room:R-1")["s"], r"^Made-up long room name .*\.\.\. \[\d+\]$")
        everything = " ".join(t for s in scenes.values() for t in s.texts())
        self.assertIn("M" * 300, everything.replace(" ", ""))  # the whole name is still on the sheets (wrapped)
        self.assertIn(("2x12 " * 40).strip().replace(" ", ""), everything.replace(" ", ""))
        # a short label near the edge is moved, not cut
        folder = self.package(name="edge", floorplan=floorplan(box_walls(900, 20)), structure={"members": [
            member("P-1", "post", nominal="6x6")]}, framing_plan={"runs": [run("FP-1", "post", "point", [(900, 20)],
                                                                                "P-1")]})
        e3 = self.scenes(folder)["E-3_first"]
        self.assert_drawing_inside_its_area(e3)
        self.assertEqual(self.one(e3, "run-label:FP-1")["s"], "6x6 POST (P-1)")

    def test_review3_sketch_room_with_a_long_name_stays_inside(self):
        rooms = [{"id": "SK-1", "name": "A made-up long sketch room name " * 10, "building_id": "B-1",
                  "floor_id": "first", "points": [{"x_ft": 0, "y_ft": 0}, {"x_ft": 12, "y_ft": 0},
                                                  {"x_ft": 12, "y_ft": 30}, {"x_ft": 0, "y_ft": 30}]}]
        runs = [run("FP-1", "joists", "area", [(0, 0), (12, 0), (12, 30), (0, 30)], "J-1", frame="sketch")]
        folder = self.package(floorplan=floorplan([]), structure={"members": [member("J-1", "joist")]},
                              framing_plan={"runs": runs, "sketch_rooms": rooms})
        s = self.scenes(folder)["E-3_first"]
        self.assertEqual(s.scale_text, ms.NOT_TO_SCALE_SKETCH)
        self.assert_drawing_inside_its_area(s)

    def test_review3_five_to_eight_buildings_stay_on_the_sheet(self):
        for n in (5, 6, 8):
            walls, buildings, floors = [], [], []
            for k in range(n):
                walls += box_walls(30 + 3 * k, 20 + 2 * k, bid=f"B-{k}", prefix=f"W{k}-")
                buildings.append(building(f"B-{k}"))
                floors.append(floor(bid=f"B-{k}"))
            folder = self.package(name=f"b{n}", floorplan=floorplan(walls, buildings=buildings, floors=floors))
            scenes = self.scenes(folder)
            for stem in ("E-1_first", "E-2_foundation"):
                self.assert_drawing_inside_its_area(scenes[stem])
            s = scenes["E-1_first"]
            self.assertEqual(s.counts["walls"], 4 * n)
            # still side by side, never on top of each other
            for k in range(n - 1):
                right = max(p[0] for p in self.one(s, f"wall:W{k}-2")["pts"])
                left = min(p[0] for p in self.one(s, f"wall:W{k + 1}-4")["pts"])
                self.assertLess(right + 60, left, (n, k))

    def test_review3_opening_on_a_wall_that_is_not_drawn_is_listed(self):
        openings = [{"id": "O-1", "wall_id": "W-9", "kind": "door", "offset_ft": 1, "width_ft": 3, "height_ft": 7,
                     "null_reasons": {}},
                    {"id": "O-2", "wall_id": "W-404", "kind": "window", "offset_ft": 1, "width_ft": 3,
                     "height_ft": 4, "sill_height_ft": 3, "null_reasons": {}},
                    {"id": "O-3", "wall_id": None, "kind": "door", "offset_ft": None, "width_ft": 2.5,
                     "height_ft": None, "null_reasons": {"wall_id": "Wall not scanned", "height_ft": "Blocked"}}]
        walls = box_walls() + box_walls(fid="second", prefix="U-") + [wall("W-9", 5, 5, 5, 5, fid="second")]
        fp = floorplan(walls, floors=[floor(), floor("second")], openings=openings)
        scenes = self.scenes(self.package(floorplan=fp))
        first, second = scenes["E-1_first"], scenes["E-1_second"]
        self.assertTrue(any(n.startswith("O-1 (door) is not drawn: its wall W-9 has no usable start and end point. "
                                         "Size D 3'-0\" x 7'-0\"") for n in second.notes), second.notes)
        self.assertFalse(any(n.startswith("O-1 ") for n in first.notes))
        self.assertTrue(any(n.startswith("O-2 (window) is not drawn: its wall W-404 is not in floorplan.json")
                            for n in first.notes), first.notes)
        self.assertTrue(any(n.startswith("O-3 (door) is not drawn: the package names no wall for it (Wall not "
                                         "scanned). Size D 2'-6\" x ?") for n in first.notes), first.notes)
        self.assertIn("O-3 height_ft not verified: Blocked", first.notes)
        self.assertFalse(any(n.startswith(("O-2 ", "O-3 ")) for n in second.notes))
        self.assertEqual((first.counts["openings_not_placed"], second.counts["openings_not_placed"]), (2, 1))
        for o in ("O-1", "O-2", "O-3"):
            self.assertEqual(first.find(f"opening:{o}") + second.find(f"opening:{o}"), [])

    def test_review3_bearing_wall_run_with_one_point_is_listed_not_a_crash(self):
        runs = [run("FP-1", "bearing_wall", "point", [(5, 5)])]
        folder = framing_package(self, runs=runs)
        s = self.scenes(folder)["E-3_first"]
        self.assertEqual(s.find("run:FP-1"), [])
        self.assertIn("FP-1: bearing wall None. Not placed: its points are not usable for its shape",
                      self.panel_text(s))
        ms.build_outputs(folder)

    # -- a small PDF reader (standard library only): follows the file the way a viewer does
    def read_pdf(self, data):
        """{object number: body bytes} read through the xref table, plus the trailer text."""
        xref_at = int(re.search(rb"startxref\n(\d+)\n%%EOF\n$", data).group(1))
        m = re.match(rb"xref\n0 (\d+)\n", data[xref_at:])
        count = int(m.group(1))
        table = data[xref_at + m.end():]
        trailer = table[20 * count:]
        self.assertTrue(trailer.startswith(b"trailer\n"), trailer[:20])
        objects, starts = {}, []
        for n in range(1, count):
            off = int(table[20 * n:20 * n + 10])
            head = b"%d 0 obj\n" % n
            self.assertEqual(data[off:off + len(head)], head)
            starts.append(off)
            objects[n] = off + len(head)
        ends = sorted(starts)[1:] + [xref_at]
        for n, end in zip(sorted(objects, key=lambda k: objects[k]), ends):
            body = data[objects[n]:end]
            self.assertTrue(body.endswith(b"\nendobj\n"), n)  # objects touch: no bytes outside any object
            objects[n] = body[:-len(b"\nendobj\n")]
        return objects, trailer

    def pdf_strings(self, stream):
        """The literal strings shown by Tj in a content stream, unescaped; checks the brackets balance."""
        out, i = [], 0
        while True:
            i = stream.find(b"(", i)
            if i < 0:
                return out
            j, cur = i + 1, bytearray()
            while stream[j:j + 1] != b")":
                self.assertNotIn(stream[j:j + 1], (b"(", b"\n", b""), "unescaped bracket or line end in a string")
                if stream[j:j + 1] == b"\\":
                    if stream[j + 1:j + 2] in (b"(", b")", b"\\"):
                        cur += stream[j + 1:j + 2]
                        j += 2
                    else:
                        cur.append(int(stream[j + 1:j + 4], 8))
                        j += 4
                else:
                    cur += stream[j:j + 1]
                    j += 1
            self.assertEqual(stream[j:j + 4], b") Tj")
            out.append(cur.decode("latin-1"))
            i = j + 1

    def test_review3_pdf_page_tree_fonts_streams_and_draft_on_every_page(self):
        odd = 'K\u00fcche (a\\b) ((un)balanced)) \\( <&> "q" \u4e2d\u6587 \u00e9\u00df'
        rooms = [{"id": "R-1", "name": odd, "floor_id": "first", "wall_ids": ["W-1", "W-2", "W-3", "W-4"],
                  "ceiling_height_ft": None, "null_reasons": {"ceiling_height_ft": odd + " " + "long note " * 400}}]
        odd_folder = self.package(floorplan=floorplan(box_walls(), rooms=rooms),
                                  manifest_doc=manifest(visit_id="V(1)\\\u4e2d", project_number="<P&\">"))
        for folder in SAMPLES + [framing_package(self, name="fr"), odd_folder]:
            outputs = ms.build_outputs(folder)
            svgs = [n for n in outputs if n.endswith(".svg")]
            objects, trailer = self.read_pdf(outputs["sheets.pdf"])
            self.assertEqual(len(objects), 5 + 2 * len(svgs))
            self.assertIn(b"/Size %d " % (len(objects) + 1), trailer)
            root = int(re.search(rb"/Root (\d+) 0 R", trailer).group(1))
            self.assertIn(b"/Type /Catalog", objects[root])
            pages = int(re.search(rb"/Pages (\d+) 0 R", objects[root]).group(1))
            self.assertIn(b"/Type /Pages", objects[pages])
            kids = [int(k) for k in re.findall(rb"(\d+) 0 R", re.search(rb"/Kids \[(.*?)\]", objects[pages]).group(1))]
            self.assertEqual(len(kids), len(svgs))
            self.assertEqual(len(set(kids)), len(kids))
            self.assertIn(b"/Count %d " % len(kids), objects[pages])
            info = int(re.search(rb"/Info (\d+) 0 R", trailer).group(1))
            self.assertIn(b"/Title (", objects[info])
            seen_contents = set()
            for kid, svg_name in zip(kids, svgs):
                page = objects[kid]
                self.assertIn(b"/Type /Page ", page)
                self.assertIn(b"/Parent %d 0 R" % pages, page)
                self.assertIn(b"/MediaBox [0 0 1224 792]", page)
                for font in re.findall(rb"/F\d (\d+) 0 R", page):
                    self.assertIn(b"/Type /Font", objects[int(font)])
                    self.assertRegex(objects[int(font)], rb"/BaseFont /Helvetica(-Bold)? ")
                contents = int(re.search(rb"/Contents (\d+) 0 R", page).group(1))
                self.assertNotIn(contents, seen_contents)
                seen_contents.add(contents)
                m = re.match(rb"<< /Length (\d+) >>\nstream\n", objects[contents])
                stream = objects[contents][m.end():]
                self.assertEqual(stream[int(m.group(1)):], b"endstream")
                stream = stream[:int(m.group(1))]
                self.assertEqual(set(re.findall(rb"/(F\d) ", stream)) - set(re.findall(rb"/(F\d) \d+ 0 R", page)),
                                 set())
                strings = self.pdf_strings(stream)
                self.assertIn(ms.DRAFT_TEXT, strings, svg_name)
                # the page says what its SVG says, text for text (same sheet, both back-ends)
                svg = ET.fromstring(outputs[svg_name])
                svg_texts = [t.text or "" for t in svg.iter("{http://www.w3.org/2000/svg}text")]
                self.assertIn(ms.DRAFT_TEXT, svg_texts, svg_name)
                self.assertEqual(sorted(strings), sorted(svg_texts), svg_name)
        self.assertTrue(any('K\u00fcche (a\\b) ((un)balanced)) \\( <&> "q" ??' in t for t in svg_texts + strings))

    def test_review3_no_address_gps_or_names_with_every_optional_file(self):
        for folder in SAMPLES:
            m = read_json(os.path.join(folder, "manifest.json"))
            secrets = [m["address"], m["visited_by"]["name"], str(m["gps"]["lat"]), str(m["gps"]["lon"])]
            for name, data in ms.build_outputs(folder).items():
                for secret in secrets:
                    self.assertNotIn(secret.encode("utf-8"), data, (name, secret))


if __name__ == "__main__":
    unittest.main()
