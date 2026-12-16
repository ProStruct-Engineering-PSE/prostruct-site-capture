#!/usr/bin/env python3
"""Build the MADE-UP sample packages in samples/packages/. Nothing here is a real project, house or person.

    python3 tools/samples/make_samples.py          # (re)write the samples
    python3 tools/samples/make_samples.py --check  # exit 1 if the samples on disk differ (make test)

Package 1: a fictional two-storey remodel (remove the kitchen/living wall), project 0000000001, which matches Utsav's
sample questions (samples/site_questions_SAMPLE_v2.json) so the validator can check every question is closed.
Package 2: a correction of package 1 that rechecks the north footing; everything else is carried over with its
original who and when.
Package 3 (v2 additions, D-30: only NEW files, every v0.1 file stays exactly v0.1): the same made-up house captured
with the v2 app on the same day: mesh scans (exterior, attic, crawl space), two video segments with pose logs (the
first cut short by a phone call), scan_frames.json tying each AR session to the building, and capture_v2.json with the
feature list and photo/note positions (or null with a reason).

Images, audio and scans are tiny PLACEHOLDER files, not real captures.
"""
import copy
import hashlib
import json
import math
import pathlib
import shutil
import sys

ROOT = pathlib.Path(__file__).resolve().parents[2]
OUT = ROOT / "samples" / "packages"
QUESTIONS = json.loads((ROOT / "samples" / "site_questions_SAMPLE_v2.json").read_text())

PROJECT = "0000000001"
VISIT_1 = "V20261218-K7Q2M9XA"
VISIT_2 = "V20261222-P3R8T2WC"
VISIT_3 = "V20261218-M3SH8VD2"
ENG = "ENG-0007"
FV = "0.1"
# A valid 1x1 grey JPEG (placeholder photo).
JPEG_1PX = bytes.fromhex(
    "ffd8ffe000104a46494600010100000100010000ffdb004300080606070605080707070909080a0c140d0c0b0b0c1912130f141d1a1f1e1d"
    "1a1c1c20242e2720222c231c1c2837292c30313434341f27393d38323c2e333432ffc0000b080001000101011100ffc4001f00000105010101"
    "01010100000000000000000102030405060708090a0bffc400b5100002010303020403050504040000017d01020300041105122131410613"
    "516107227114328191a1082342b1c11552d1f02433627282090a161718191a25262728292a3435363738393a434445464748494a5354555657"
    "58595a636465666768696a737475767778797a838485868788898a92939495969798999aa2a3a4a5a6a7a8a9aab2b3b4b5b6b7b8b9bac2c3c4"
    "c5c6c7c8c9cad2d3d4d5d6d7d8d9dae1e2e3e4e5e6e7e8e9eaf1f2f3f4f5f6f7f8f9faffda0008010100003f00fbd3ffd9")
PLACEHOLDER = b"PLACEHOLDER: made-up sample file, not a real capture.\n"


def t(hhmm, day="2026-12-18"):
    return f"{day}T{hhmm}:00Z"


def ev(method="measured", photos=(), notes=(), at="17:30", null_reasons=None, mbf=None, note=None):
    return {"method": method, "method_by_field": mbf or {}, "photos": list(photos), "notes": list(notes),
            "recorded_by": ENG, "recorded_at": t(at), "null_reasons": null_reasons or {}, "note": note}


def pt(x, y):
    return {"x_ft": x, "y_ft": y}


def header(visit):
    return {"format_version": FV, "project_number": PROJECT, "visit_id": visit}


def wall(i, floor, a, b, wt, thick, side, status="existing", bearing=None, bearing_reason="Not confirmed on site",
         removal=None, photos=(), extra_null=None, method="scan"):
    nr = {} if bearing is not None else {"bearing": bearing_reason}
    nr.update(extra_null or {})
    return {"id": f"W-{i}", "building_id": "B-1", "floor_id": floor, "start": pt(*a), "end": pt(*b),
            "wall_type_id": wt, "thickness_in": thick, "height_ft": 8.0 if floor == "first" else 8.08,
            "side": side, "status": status, "removal_source": removal, "bearing": bearing,
            **ev(method, photos, at="17:12", null_reasons=nr, mbf={"thickness_in": "measured"} if thick else {})}


def build_visit_1():
    v = VISIT_1
    floorplan = {**header(v),
                 "buildings": [{"id": "B-1", "name": "Main house",
                                "origin": "South-west outside corner of the house, at the top of the foundation",
                                "x_axis": "East, along the south (street) wall",
                                "y_axis": "North, along the west wall",
                                "north_angle_deg": 90, "floor_ids": ["first", "second"],
                                "tape_check_ids": ["M-1", "M-2"],
                                **ev("measured", ["IMG_001"], at="17:05", mbf={"north_angle_deg": "seen"},
                                     note="North taken from the iPad compass, rounded to 90")}],
                 "floors": [
                     {"id": "first", "building_id": "B-1", "level_ft": 0, "ceiling_height_ft": 8.0,
                      "floor_depth_in": 8.0, "roof_slope_in_per_ft": None,
                      **ev("measured", at="17:10", mbf={"ceiling_height_ft": "scan"},
                           null_reasons={"roof_slope_in_per_ft": "Not applicable: second floor above"})},
                     {"id": "second", "building_id": "B-1", "level_ft": 8.92, "ceiling_height_ft": 8.08,
                      "floor_depth_in": 8.0, "roof_slope_in_per_ft": 4,
                      **ev("measured", ["IMG_016"], at="17:40", mbf={"ceiling_height_ft": "scan"})}],
                 "wall_types": [
                     {"id": "WT-1", "thickness_in": 5.5, "includes_finishes": True, "measured_at_wall_id": "W-1",
                      "measured_at_opening_id": "O-1", "stud_width_in": 1.5, "stud_depth_in": 3.5,
                      **ev("measured", ["IMG_010"], at="17:08",
                           note="Stucco outside, drywall inside; studs seen at the open door jamb")},
                     {"id": "WT-2", "thickness_in": 4.5, "includes_finishes": True, "measured_at_wall_id": "W-5",
                      "measured_at_opening_id": "O-3", "stud_width_in": 1.5, "stud_depth_in": None,
                      **ev("measured", ["IMG_011"], at="17:09",
                           null_reasons={"stud_depth_in": "Studs not visible: drywall on both sides"})}],
                 "walls": [
                     wall(1, "first", (0, 0), (40, 0), "WT-1", 5.5, "exterior", photos=["IMG_010"]),
                     wall(2, "first", (40, 0), (40, 30), "WT-1", 5.5, "exterior"),
                     wall(3, "first", (40, 30), (0, 30), "WT-1", 5.5, "exterior"),
                     wall(4, "first", (0, 30), (0, 0), "WT-1", 5.5, "exterior"),
                     wall(5, "first", (12.5, 0), (12.5, 30), "WT-2", 4.5, "interior", status="to_be_removed",
                          bearing=True, removal={"kind": "plan_sheet", "ref": "A2.1 demolition plan, keynote 3"},
                          photos=["IMG_011", "IMG_022"]),
                     wall(11, "second", (0, 0), (40, 0), "WT-1", 5.5, "exterior"),
                     wall(12, "second", (40, 0), (40, 30), "WT-1", 5.5, "exterior"),
                     wall(13, "second", (40, 30), (0, 30), "WT-1", 5.5, "exterior"),
                     wall(14, "second", (0, 30), (0, 0), None, None, "exterior",
                          extra_null={"wall_type_id": "Looks thicker than WT-1; no opening to measure it at",
                                      "thickness_in": "Wall type not confirmed"}),
                 ],
                 "openings": [
                     {"id": "O-1", "kind": "door", "wall_id": "W-1", "offset_ft": 6.0, "width_ft": 3.0,
                      "height_ft": 6.67, "sill_height_ft": 0, **ev("scan", ["IMG_010"], at="17:12")},
                     {"id": "O-2", "kind": "window", "wall_id": "W-1", "offset_ft": 25.0, "width_ft": 5.0,
                      "height_ft": 4.0, "sill_height_ft": 3.0,
                      **ev("scan", at="17:12", mbf={"sill_height_ft": "measured"})},
                     {"id": "O-3", "kind": "opening", "wall_id": "W-5", "offset_ft": 12.0, "width_ft": 3.0,
                      "height_ft": 6.67, "sill_height_ft": 0, **ev("scan", ["IMG_011"], at="17:13")},
                     {"id": "O-4", "kind": "window", "wall_id": "W-13", "offset_ft": 10.0, "width_ft": 3.0,
                      "height_ft": 4.0, "sill_height_ft": 3.0, **ev("scan", at="17:41")}],
                 "rooms": [
                     {"id": "R-1", "name": "Kitchen", "floor_id": "first", "scan_file": "scans/R-1.usdz",
                      "wall_ids": ["W-1", "W-3", "W-4", "W-5"], "ceiling_height_ft": 8.0, **ev("scan", at="17:14")},
                     {"id": "R-2", "name": "Living room", "floor_id": "first", "scan_file": "scans/R-2.usdz",
                      "wall_ids": ["W-1", "W-2", "W-3", "W-5"], "ceiling_height_ft": 8.0,
                      **ev("scan", at="17:18")},
                     {"id": "R-3", "name": "Bedroom", "floor_id": "second", "scan_file": "scans/R-3.usdz",
                      "wall_ids": ["W-11", "W-12", "W-13", "W-14"], "ceiling_height_ft": 8.08,
                      **ev("scan", at="17:42")}],
                 }

    def member(i, typ, floor, loc, room, nominal, w, d, plies, sp, span, direction, sg, cond, photos, at,
               mbf=None, nr=None, method="measured", cond_note=None):
        nr = dict(nr or {})
        if sg is None:
            nr.setdefault("species_grade", "No grade stamp visible")
        if sp is None:
            nr.setdefault("spacing_in", "Not applicable: single member")
        return {"id": i, "type": typ, "floor_id": floor, "location": loc, "room_id": room, "nominal": nominal,
                "width_in": w, "depth_in": d, "plies": plies, "spacing_in": sp, "span_ft": span,
                "direction": direction, "species_grade": sg, "condition": cond, "condition_note": cond_note,
                **ev(method, photos, at=at, mbf=mbf, null_reasons=nr)}

    def foundation(i, typ, loc, walls, vals, photos, at, nr):
        keys = ["footing_width_in", "footing_depth_in", "stem_wall_height_in", "stem_wall_thickness_in",
                "crawl_space_height_in", "slab_thickness_in", "sill_plate_width_in", "sill_plate_depth_in",
                "anchor_bolt_diameter_in", "anchor_bolt_spacing_in", "anchor_bolt_edge_distance_in"]
        rec = {"id": i, "type": typ, "location": loc, "wall_ids": walls}
        rec.update({k: vals.get(k) for k in keys})
        rec.update(ev("measured", photos, at=at, null_reasons={k: nr[k] for k in keys if vals.get(k) is None}))
        return rec

    hidden = "Not visible: below grade"
    structure = {**header(v),
                 "members": [
                     member("J-1", "joist", "second", "Over the kitchen", "R-1", "2x8", 1.5, 7.25, 1, 16, 12.1, "x",
                            None, "good", ["IMG_014", "IMG_015"], "17:20", mbf={"span_ft": "scan"}),
                     member("CJ-1", "ceiling_joist", "second", "Attic over the bedroom", "R-3", "2x6", 1.5, 5.5, 1,
                            16, 14.6, "y", None, "good", ["IMG_016"], "17:44"),
                     member("RF-1", "rafter", "second", "Whole roof", None, "2x6", 1.5, 5.5, 1, 24, 16.2, "y",
                            "DF-L No. 2", "fair", ["IMG_016"], "17:45", mbf={"species_grade": "seen"},
                            cond_note="Water stain at the chimney"),
                     member("H-1", "header", "first", "Over window O-2", "R-2", "4x10", 3.5, 9.25, 1, None, 5.5, "x",
                            None, "good", ["IMG_017"], "17:24", method="estimated",
                            nr={"species_grade": "Covered by drywall"}),
                     member("P-1", "post", "first", "Crawl space under W-5, mid-length", None, "4x4", 3.5, 3.5, 1, None,
                            1.67, None, None, "fair", ["IMG_018"], "17:30",
                            nr={"direction": "Not applicable: vertical post"}, cond_note="Surface rot at the base")],
                 "foundations": [
                     foundation("F-1", "crawlspace", "North exterior wall", ["W-3"],
                                {"stem_wall_height_in": 18, "stem_wall_thickness_in": 6, "crawl_space_height_in": 20,
                                 "sill_plate_width_in": 3.5, "sill_plate_depth_in": 1.5,
                                 "anchor_bolt_diameter_in": 0.5, "anchor_bolt_spacing_in": 72,
                                 "anchor_bolt_edge_distance_in": 1.75}, ["IMG_019", "IMG_021"], "17:31",
                                {"footing_width_in": hidden, "footing_depth_in": hidden,
                                 "slab_thickness_in": "Not applicable: crawl space"}),
                     foundation("F-2", "crawlspace", "Garage side wall (west)", ["W-4"],
                                {"anchor_bolt_spacing_in": 48, "anchor_bolt_diameter_in": 0.5}, ["IMG_020"], "17:33",
                                {"footing_width_in": hidden, "footing_depth_in": hidden,
                                 "stem_wall_height_in": "Not measured: stored items in the way",
                                 "stem_wall_thickness_in": "Not measured: stored items in the way",
                                 "crawl_space_height_in": "Not measured: stored items in the way",
                                 "slab_thickness_in": "Not applicable: crawl space",
                                 "sill_plate_width_in": "Not measured: stored items in the way",
                                 "sill_plate_depth_in": "Not measured: stored items in the way",
                                 "anchor_bolt_edge_distance_in": "Not measured: stored items in the way"})],
                 "sheathing": [{"id": "SH-1", "wall_ids": ["W-1", "W-2", "W-3", "W-4"],
                                "material": "horizontal_boards", "thickness_in": 0.75,
                                "seen_at": "Crawl space, inside face of the rim",
                                **ev("measured", ["IMG_025"], at="17:34")}],
                 "hardware": [{"id": "HW-1", "kind": "holddown", "label": None, "wall_id": "W-4",
                               "location": "South-west corner, crawl space",
                               **ev("seen", ["IMG_026"], at="17:35",
                                    null_reasons={"label": "Stamp not readable"})}],
                 "chimneys": [{"id": "CH-1", "material": "brick", "plan_width_ft": 2.0, "plan_depth_ft": 3.0,
                               "height_above_roof_ft": 3.5, "condition": "fair", "wall_id": "W-4",
                               **ev("measured", ["IMG_024"], at="17:48", mbf={"height_above_roof_ft": "estimated"},
                                    note="Height above roof estimated from the ground with the photo")}],
                 "roofing": [{"id": "RC-1", "building_id": "B-1", "material": "asphalt_shingle", "layers": 1,
                              "roof_sheathing": "skip_boards", **ev("seen", ["IMG_023", "IMG_016"], at="17:46")}],
                 }
    site = {**header(v),
            "ground_slopes": [{"id": "GS-1", "building_id": "B-1", "near_wall_id": "W-3", "direction": "y",
                               "drop_ft": 1.5, "over_distance_ft": 20.0,
                               **ev("measured", ["IMG_032"], at="17:52", mbf={"drop_ft": "estimated"})}],
            "property_lines": [
                {"id": "PL-1", "side": "front", "from_wall_id": "W-1", "distance_ft": 20.0, "identified_by": "plans",
                 "identified_note": "Site plan sheet A1.0", **ev("measured", ["IMG_001"], at="17:53")},
                {"id": "PL-2", "side": "rear", "from_wall_id": "W-3", "distance_ft": 25.5, "identified_by": "fence",
                 "identified_note": "Wood fence; owner not sure it is on the line",
                 **ev("measured", ["IMG_030"], at="17:54")},
                {"id": "PL-3", "side": "left", "from_wall_id": "W-4", "distance_ft": 5.2,
                 "identified_by": "survey_marker", "identified_note": "Brass pin at the front corner",
                 **ev("measured", at="17:55")},
                {"id": "PL-4", "side": "right", "from_wall_id": "W-2", "distance_ft": None, "identified_by": "other",
                 "identified_note": "Not reached",
                 **ev(None, at="17:56", null_reasons={"distance_ft": "Locked side gate; no access to that side"})}],
            "nearby_structures": [{"id": "NS-1", "kind": "shed", "description": "Detached wood shed",
                                   "from_wall_id": "W-2", "distance_ft": 6.5,
                                   **ev("measured", ["IMG_031"], at="17:57")}],
            "utilities": [
                {"id": "U-1", "kind": "electrical_panel", "wall_id": "W-2", **ev("seen", ["IMG_027"], at="17:58")},
                {"id": "U-2", "kind": "water_heater", "wall_id": "W-3", **ev("seen", ["IMG_028"], at="17:59")},
                {"id": "U-3", "kind": "gas_meter", "wall_id": "W-2", **ev("seen", ["IMG_029"], at="17:59")}],
            "yard": {"photos": ["IMG_030"], "note": "Lawn at the back, slopes down to the north fence"},
            }
    measurements = {**header(v), "measurements": [
        {"id": "M-1", "kind": "tape_check", "length_ft": 40.0, "from": "South-west outside corner",
         "to": "South-east outside corner", "wall_id": "W-1", "building_id": "B-1", "used_for": ["B-1"],
         "plan_length_ft": 39.96, "difference_in": 0.48, **ev("measured", at="17:06")},
        {"id": "M-2", "kind": "tape_check", "length_ft": 30.0, "from": "South-west outside corner",
         "to": "North-west outside corner", "wall_id": "W-4", "building_id": "B-1", "used_for": ["B-1"],
         "plan_length_ft": 30.04, "difference_in": -0.48, **ev("measured", at="17:07")},
        {"id": "M-3", "kind": "height", "length_ft": 8.0, "from": "Kitchen floor", "to": "Kitchen ceiling",
         "wall_id": None, "building_id": "B-1", "used_for": ["R-1"], "plan_length_ft": None, "difference_in": None,
         **ev("measured", at="17:15", null_reasons={"plan_length_ft": "Not a tape check"})}]}

    std = [("ARR-1", "Arrive", "Street-front photo", "photo", True, ["IMG_001"]),
           ("ARR-2", "Arrive", "Address number photo", "photo", True, ["IMG_002"]),
           ("ARR-3", "Arrive", "GPS, date, time", "auto", True, []),
           ("BLD-1", "Building", "Origin, x and y directions per building", "form", True, ["B-1"]),
           ("BLD-2", "Building", "North angle per building", "form", False, ["B-1"]),
           ("BLD-3", "Building", "Two or more overall tape dimensions", "measurement", True, ["M-1", "M-2"]),
           ("WT-1", "Wall types", "Each wall type measured at an opening", "form", True, ["WT-1", "WT-2"]),
           ("RM-1", "Rooms", "Scan every room in the work area", "scan", True, ["R-1", "R-2", "R-3"]),
           ("RM-2", "Rooms", "Ceiling height per room", "scan", True, ["R-1", "R-2", "R-3"]),
           ("RM-3", "Rooms", "Doors and windows", "scan", True, ["O-1", "O-2", "O-3", "O-4"]),
           ("FL-1", "Floors", "Floor level and floor depth", "form", True, ["first", "second"]),
           ("FR-1", "Framing", "Floor joists at the work area", "form", True, ["J-1"]),
           ("FR-2", "Framing", "Ceiling joists and rafters", "form", True, ["CJ-1", "RF-1"]),
           ("FR-3", "Framing", "Beams, headers and posts in the load path", "form", True, ["H-1", "P-1"]),
           ("FR-4", "Framing", "Bearing walls confirmed on site", "form", False, ["W-5"]),
           ("FN-1", "Foundation", "Foundation type, footing, stem wall", "form", True, ["F-1", "F-2"]),
           ("FN-2", "Foundation", "Crawl space height, sill plate", "form", True, ["F-1"]),
           ("FN-3", "Foundation", "Anchor bolts", "form", True, ["F-1", "F-2"]),
           ("LT-1", "Lateral", "Wall sheathing where visible", "form", False, ["SH-1"]),
           ("LT-2", "Lateral", "Hold-downs and straps where visible", "form", False, ["HW-1"]),
           ("RF-1", "Roof", "Roofing material, layers, sheathing", "form", True, ["RC-1"]),
           ("RF-2", "Roof", "Roof slope", "form", True, ["second"]),
           ("RF-3", "Roof", "Chimney", "form", True, ["CH-1"]),
           ("ST-1", "Site", "Ground slope near the building", "form", True, ["GS-1"]),
           ("ST-2", "Site", "Distance to each property line", "measurement", True,
            ["PL-1", "PL-2", "PL-3", "PL-4"]),
           ("ST-3", "Site", "Structures within about 10 ft", "measurement", True, ["NS-1"]),
           ("ST-4", "Site", "Yard photos and note", "photo", True, ["IMG_030"]),
           ("UT-1", "Utilities", "Electrical panel", "photo", True, ["U-1"]),
           ("UT-2", "Utilities", "Water heater", "photo", True, ["U-2"]),
           ("UT-3", "Utilities", "Gas meter", "photo", True, ["U-3"]),
           ("DM-1", "Damage", "Cracks, rot, settlement, water damage", "photo", False, []),
           ("WA-1", "Work area", "Planned work area photos", "photo", True, ["IMG_011", "IMG_022"]),
           ("REM-1", "Remodel", "Walls to be removed, with source", "form", True, ["W-5"]),
           ("REM-2", "Remodel", "Framing above each wall to be removed", "form", True, ["J-1"]),
           ("REM-3", "Remodel", "Headers over openings to be widened", "form", True, [])]
    items = []
    for iid, sec, title, how, req, caps in std:
        status, reason = "done", None
        if iid == "REM-3":
            status, reason = "closed_with_reason", "No openings are widened in the scope"
        if iid == "DM-1":
            status = "not_done"
        items.append({"id": iid, "source": "standard", "section": sec, "title": title, "how": how,
                      "required": req, "status": status, "reason": reason, "captures": caps})
    answers = site_answers_v1(v)
    for q in QUESTIONS["questions"]:
        a = next(x for x in answers if x["key"] == q["key"])
        closed = a["answer"] is None
        items.append({"id": f"PG-{q['key']}", "source": "plan_gen", "section": "Plan gen questions",
                      "title": q["question"], "how": "form", "required": True,
                      "status": "closed_with_reason" if closed else "done",
                      "reason": a.get("null_reason") if closed else None,
                      "captures": a["element_ids"] + a["photos"]})
    checklist = {**header(v), "job_type": "remodel", "standard_list_version": "0.1-draft",
                 "question_set_id": QUESTIONS["question_set_id"],
                 "fable": {"status": "standin", "schema_version": None}, "items": items}
    sa = {"format": "site-answers", "format_version": "0.2-draft", "project_number": PROJECT,
          "question_set_id": QUESTIONS["question_set_id"], "visit_id": v, "answers": answers}
    photos = {}
    photo_meta = {"IMG_001": ("17:03", None, ["ARR-1"]), "IMG_002": ("17:03", None, ["ARR-2"]),
                  "IMG_010": ("17:08", "R-1", ["WT-1"]), "IMG_011": ("17:09", "R-1", ["WT-1", "WA-1"]),
                  "IMG_014": ("17:20", "R-1", ["FR-1", "PG-stage1:Q1"]),
                  "IMG_015": ("17:20", "R-1", ["FR-1", "PG-stage1:Q1"]), "IMG_016": ("17:44", "R-3", ["FR-2"]),
                  "IMG_017": ("17:24", "R-2", ["FR-3"]), "IMG_018": ("17:30", None, ["FR-3"]),
                  "IMG_019": ("17:31", None, ["FN-2", "FN-3"]), "IMG_020": ("17:33", None, ["FN-3", "PG-stage1:Q4"]),
                  "IMG_021": ("17:32", None, ["FN-1", "PG-stage1:Q2"]),
                  "IMG_022": ("17:22", "R-1", ["REM-1", "PG-stage1:Q3", "WA-1"]),
                  "IMG_023": ("17:46", None, ["RF-1", "PG-stage1:Q5"]), "IMG_024": ("17:48", None, ["RF-3"]),
                  "IMG_025": ("17:34", None, ["LT-1"]), "IMG_026": ("17:35", None, ["LT-2"]),
                  "IMG_027": ("17:58", None, ["UT-1"]), "IMG_028": ("17:59", None, ["UT-2"]),
                  "IMG_029": ("17:59", None, ["UT-3"]), "IMG_030": ("17:54", None, ["ST-4"]),
                  "IMG_031": ("17:57", None, ["ST-3"]), "IMG_032": ("17:52", None, ["ST-1"])}
    for pid, (at, room, items_) in photo_meta.items():
        in_scan = room is not None
        photos[pid] = {"format_version": FV, "id": pid, "file": f"photos/{pid}.jpg", "taken_at": t(at),
                       "taken_by": ENG, "room_id": room, "checklist_item_ids": items_,
                       "element_ids": [], "wall_id": None,
                       "gps": {"lat": 37.0001, "lon": -122.0001, "accuracy_m": 6.0},
                       "pose": {"frame": f"scan:{room}", "transform": [1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0,
                                                                        1.2, 1.5, -0.8, 1]} if in_scan else None,
                       "width_px": 1, "height_px": 1,
                       "null_reasons": {} if in_scan else {"pose": "Taken outside a room scan (shared scan frame is "
                                                                   "v2)"},
                       "carried_from_visit": None}
    notes = {"NOTE_001": {"format_version": FV, "id": "NOTE_001", "audio_file": "notes/NOTE_001.m4a",
                          "recorded_at": t("17:21"), "recorded_by": ENG, "duration_s": 6.2, "room_id": "R-1",
                          "photo_id": "IMG_014", "checklist_item_id": "FR-1",
                          "transcript": "Joists over the kitchen are two by eight at sixteen inches.",
                          "locale": "en-US", "null_reasons": {}, "carried_from_visit": None},
             "NOTE_002": {"format_version": FV, "id": "NOTE_002", "audio_file": "notes/NOTE_002.m4a",
                          "recorded_at": t("17:36"), "recorded_by": ENG, "duration_s": 4.0, "room_id": None,
                          "photo_id": "IMG_026", "checklist_item_id": "LT-2", "transcript": None, "locale": "en-US",
                          "null_reasons": {"transcript": "On-device speech recognition was not available"},
                          "carried_from_visit": None}}
    structure["members"][0]["notes"] = ["NOTE_001"]
    structure["hardware"][0]["notes"] = ["NOTE_002"]
    data = {"floorplan.json": floorplan, "structure.json": structure, "site.json": site,
            "measurements.json": measurements, "checklist.json": checklist, "site_answers.json": sa}
    manifest_base = {"format": "site-capture-package", "format_version": FV, "project_number": PROJECT,
                     "visit_id": v, "replaces": None, "date": "2026-12-18", "started_at": t("17:02"),
                     "ended_at": t("18:01"),
                     "visited_by": {"engineer_id": ENG, "name": "Sample Engineer (fictional)"},
                     "job_type": "remodel", "address": "100 Example Street, Sampletown, CA (fictional)",
                     "gps": {"lat": 37.0001, "lon": -122.0001, "accuracy_m": 6.0}, "null_reasons": {},
                     "device": {"model": "iPad Pro (sample)", "os_version": "18.0", "app_version": "0.1.0",
                                "app_build": "1"},
                     "standins_active": ["question_source", "fable_checklist"],
                     "hub_project_link": PROJECT}
    return data, photos, notes, manifest_base


def site_answers_v1(v):
    q = {x["key"]: x for x in QUESTIONS["questions"]}

    def a(key, elements, answer, method, mbf, photos, at, null_reasons=None, null_reason=None):
        rec = {"key": key, "question": q[key]["question"], "element_ids": elements, "answer": answer}
        if null_reason is not None:
            rec["null_reason"] = null_reason
        else:
            rec["null_reasons"] = null_reasons or {}
        rec.update({"method": method, "method_by_field": mbf, "photos": photos, "answered_by": ENG,
                    "answered_at": t(at), "note": None})
        return rec

    return [
        a("stage1:Q1", ["J-1"], {"width_in": 1.5, "depth_in": 7.25, "spacing_in": 16, "span_ft": 12.1,
                                 "direction": "x", "species_grade": None},
          "measured", {"span_ft": "scan"}, ["IMG_014", "IMG_015"], "17:20",
          null_reasons={"species_grade": "No grade stamp visible"}),
        a("stage1:Q2", ["F-1"], None, None, {}, ["IMG_021"], "17:32",
          null_reason="Footing is below grade and could not be dug out during the visit"),
        a("stage1:Q3", ["J-1", "W-5"], {"value": "Perpendicular to the wall, resting on it"}, "seen", {},
          ["IMG_022"], "17:22"),
        a("stage1:Q4", ["F-2"], {"anchor_bolt_spacing_in": 48}, "measured", {}, ["IMG_020"], "17:33"),
        a("stage1:Q5", ["RC-1"], {"value": "No"}, "seen", {}, ["IMG_023"], "17:46"),
    ]


def mark_carried(obj, visit):
    """Every record keeps its who/when and gets carried_from_visit, except where the correction sets it."""
    if isinstance(obj, dict):
        if "recorded_by" in obj or "taken_by" in obj or "answered_by" in obj:
            obj["carried_from_visit"] = visit
        for val in obj.values():
            mark_carried(val, visit)
    elif isinstance(obj, list):
        for val in obj:
            mark_carried(val, visit)


def build_visit_2(v1):
    data, photos, notes, manifest = copy.deepcopy(v1)
    old, v = VISIT_1, VISIT_2
    for obj in list(data.values()):
        obj["visit_id"] = v
        mark_carried(obj, old)
    for p in photos.values():
        p["carried_from_visit"] = old
    for n in notes.values():
        n["carried_from_visit"] = old
    # Rechecked on 2026-12-22: the north footing, from a test hole the owner dug.
    f1 = data["structure.json"]["foundations"][0]
    f1.pop("carried_from_visit")
    f1.update({"footing_width_in": 12, "footing_depth_in": 15, "photos": ["IMG_019", "IMG_021", "IMG_033"],
               "recorded_by": ENG, "recorded_at": t("16:10", "2026-12-22"),
               "note": "Footing measured in a test hole at mid-length of W-3"})
    f1["null_reasons"] = {"slab_thickness_in": "Not applicable: crawl space"}
    photos["IMG_033"] = {"format_version": FV, "id": "IMG_033", "file": "photos/IMG_033.jpg",
                         "taken_at": t("16:10", "2026-12-22"), "taken_by": ENG, "room_id": None,
                         "checklist_item_ids": ["FN-1", "PG-stage1:Q2"], "element_ids": ["F-1"], "wall_id": "W-3",
                         "gps": {"lat": 37.0001, "lon": -122.0001, "accuracy_m": 5.0}, "pose": None,
                         "width_px": 1, "height_px": 1,
                         "null_reasons": {"pose": "Taken outside a room scan (shared scan frame is v2)"},
                         "carried_from_visit": None}
    sa = data["site_answers.json"]
    q2 = next(a for a in sa["answers"] if a["key"] == "stage1:Q2")
    q2.pop("null_reason")
    q2.pop("carried_from_visit")
    q2.update({"answer": {"footing_width_in": 12, "footing_depth_in": 15}, "null_reasons": {},
               "method": "measured", "photos": ["IMG_021", "IMG_033"], "answered_at": t("16:10", "2026-12-22")})
    for it in data["checklist.json"]["items"]:
        if it["id"] == "PG-stage1:Q2":
            it.update({"status": "done", "reason": None, "captures": ["F-1", "IMG_021", "IMG_033"]})
    manifest.update({"visit_id": v, "replaces": old, "date": "2026-12-22", "started_at": t("16:02", "2026-12-22"),
                     "ended_at": t("16:20", "2026-12-22")})
    return data, photos, notes, manifest


# ---------------------------------------------------------------- package 3: v2 additions (MADE-UP)

def num(x):
    """Round to 6 places; whole numbers as ints (so the JSON stays short and stable)."""
    v = round(x, 6)
    return int(v) if v == int(v) else v


def tie_matrix(theta_deg, tx, ty, tz):
    """AR session frame (metres, y up) to building frame (metres, plan x/y, z up): plan point (X, -Z) turned by theta
    counter-clockwise, then shifted; z = Y + tz. Column-major (docs/V2_ARCHITECTURE.md §4)."""
    c, s = math.cos(math.radians(theta_deg)), math.sin(math.radians(theta_deg))
    return [num(c), num(s), 0, 0, 0, 0, 1, 0, num(s), num(-c), 0, 0, num(tx), num(ty), num(tz), 1]


def camera_pose(x, y, z, yaw_deg=0.0, pitch_deg=0.0):
    """Camera-to-frame transform: turned yaw about the frame's y (up), then pitched about the camera's x."""
    cy, sy = math.cos(math.radians(yaw_deg)), math.sin(math.radians(yaw_deg))
    cp, sp = math.cos(math.radians(pitch_deg)), math.sin(math.radians(pitch_deg))
    # R = Ry(yaw) * Rx(pitch); columns of R.
    c0 = (cy, 0, -sy)
    c1 = (sy * sp, cp, cy * sp)
    c2 = (sy * cp, -sp, cy * cp)
    return [num(c0[0]), num(c0[1]), num(c0[2]), 0, num(c1[0]), num(c1[1]), num(c1[2]), 0,
            num(c2[0]), num(c2[1]), num(c2[2]), 0, num(x), num(y), num(z), 1]


def position_of(tie, pose, building="B-1", vertical_tied=True):
    """Position record and its null reasons (same maths as the validator's expected_position)."""
    def apply(m, p, w):
        return [m[r] * p[0] + m[4 + r] * p[1] + m[8 + r] * p[2] + w * m[12 + r] for r in range(3)]
    x, y, z = apply(tie, (pose[12], pose[13], pose[14]), 1)
    fx, fy, _ = apply(tie, (-pose[8], -pose[9], -pose[10]), 0)
    reasons = {}  # keys of a capture_v2.json entry's null_reasons
    heading = None
    if math.hypot(fx, fy) >= 0.2:
        heading = round(math.degrees(math.atan2(fy, fx)) % 360, 1)
    else:
        reasons["position.heading_deg"] = "The iPad was pointing straight down"
    zf = round(z / 0.3048, 2) if vertical_tied else None
    if zf is None:
        reasons["position.z_ft"] = "Height not tied for this scan frame"
    return {"building_id": building, "x_ft": round(x / 0.3048, 2), "y_ft": round(y / 0.3048, 2), "z_ft": zf,
            "heading_deg": heading}, reasons


PLY_TETRA = """ply
format ascii 1.0
comment MADE-UP sample mesh (a tetrahedron), not a real capture
comment units m
comment frame {frame}
element vertex 4
property float x
property float y
property float z
element face 4
property list uchar int vertex_indices
end_header
0 0 0
1 0 0
0 1 0
0 0 1
3 0 2 1
3 0 1 3
3 0 3 2
3 1 2 3
"""
NO_AR = "Taken with the plain camera, outside an AR session"


def pose_rows(count, step_m, null_at=None, limited_at=None):
    rows = []
    for i in range(count):
        row = {"i": i, "t_s": round(i / 30, 4), "tracking": "normal", "transform_m": camera_pose(step_m * i, 0, 0)}
        if i == limited_at:
            row.update({"tracking": "limited", "tracking_reason": "excessive_motion"})
        if i == null_at:
            row.update({"tracking": "not_available", "tracking_reason": None, "transform_m": None,
                        "null_reason": "Tracking lost (camera covered)"})
        rows.append(row)
    return "".join(json.dumps(r, separators=(",", ":")) + "\n" for r in rows).encode()


def build_visit_3(v1):
    data, photos, notes, manifest = copy.deepcopy(v1)
    v = VISIT_3
    for obj in data.values():
        obj["visit_id"] = v
    second_level_m = 8.92 * 0.3048
    ties = {"SF-1": tie_matrix(90, 3.0, 4.5, -0.1), "SF-2": tie_matrix(90, 2.8, 4.6, round(second_level_m - 0.1, 3)),
            "SF-3": tie_matrix(180, 6.0, -2.0, 0.7)}
    ties["SF-4"] = ties["SF-2"]

    def tie(method, matrix, residual=None, points=None, via=None):
        return {"building_id": "B-1", "method": method, "transform_m": matrix, "vertical_tied": True,
                "residual_in": residual, "reference_point_count": points, "via_frame_id": via}

    frames = [
        {"id": "SF-1", "label": "First floor room scans (RoomPlan)", "kind": "roomplan_session",
         "started_at": t("17:06"), "room_ids": ["R-1", "R-2"],
         "to_building": tie("reference_frame", ties["SF-1"]), "null_reasons": {},
         "note": "The building origin was set in this session; height from the scanned floor"},
        {"id": "SF-2", "label": "Second floor room scans (RoomPlan)", "kind": "roomplan_session",
         "started_at": t("17:38"), "room_ids": ["R-3"],
         "to_building": tie("two_point", ties["SF-2"], 0.6, 2), "null_reasons": {},
         "note": "Two outside corners located on both floors"},
        {"id": "SF-3", "label": "Exterior walk (mesh and video)", "kind": "ar_session", "started_at": t("17:50"),
         "room_ids": [], "to_building": tie("two_point", ties["SF-3"], 0.9, 3), "null_reasons": {},
         "note": "Three outside corners tapped at the top of the foundation"},
        {"id": "SF-4", "label": "Attic", "kind": "ar_session", "started_at": t("17:45"), "room_ids": [],
         "to_building": tie("world_map", ties["SF-4"], via="SF-2"), "null_reasons": {},
         "note": "Relocalised with the saved second-floor world map"},
        {"id": "SF-5", "label": "Crawl space", "kind": "ar_session", "started_at": t("17:31"), "room_ids": [],
         "to_building": None,
         "null_reasons": {"to_building": "Could not relocalise in the crawl space and no reference point could be "
                                         "seen from the hatch"}, "note": None},
    ]
    data["scan_frames.json"] = {"_note": "MADE-UP sample: a fictional house; every transform here is invented.",
                                **header(v), "frames": frames}
    extra = {}

    def mesh(mid, kind, label, frame, at, end, items, coverage, ended, thermal, nr=None, bounds=None):
        extra[f"meshes/{mid}.usdz"] = PLACEHOLDER
        extra[f"meshes/{mid}.ply"] = PLY_TETRA.format(frame=frame).encode()
        extra[f"meshes/{mid}.json"] = dumps({
            "_note": "PLACEHOLDER: made-up sample; the .usdz and .ply files are not real captures.",
            "format_version": FV, "id": mid, "kind": kind, "label": label,
            "usdz_file": f"meshes/{mid}.usdz", "ply_file": f"meshes/{mid}.ply", "recorded_by": ENG,
            "started_at": t(at), "ended_at": t(end), "room_id": None, "checklist_item_ids": items,
            "scan_frame_id": frame, "thermal_state_max": thermal, "vertex_count": 4, "face_count": 4,
            "has_classification": False, "bounds_m": bounds or {"min": [0, 0, 0], "max": [1, 1, 1]},
            "coverage": coverage, "range_limit_m": 5.0, "ended_because": ended, "null_reasons": nr or {},
            "note": None, "carried_from_visit": None}).encode()

    mesh("MESH-1", "exterior", "Exterior walk, all four sides", "SF-3", "17:50", "17:56", ["ST-1", "ST-4"],
         {"cell_size_m": 0.5, "cells_covered": 412, "holes": 3}, "stopped", "fair",
         bounds={"min": [-2.0, -0.8, -14.0], "max": [15.0, 6.5, 2.0]})
    mesh("MESH-2", "attic", "Attic over the bedroom", "SF-4", "17:45", "17:48", ["FR-2"],
         {"cell_size_m": 0.5, "cells_covered": 96, "holes": 7}, "thermal", "critical")
    mesh("MESH-3", "crawlspace", "Crawl space from the hatch", "SF-5", "17:31", "17:33", ["FN-2"], None,
         "stopped", "nominal", nr={"coverage": "Coverage grid not built: tracking was limited for most of the scan"})

    def video(vid, frames_n, duration, at, end, ended, cont, intrinsics, nr, rows):
        extra[f"video/{vid}.mov"] = PLACEHOLDER
        extra[f"video/{vid}.poses.jsonl"] = rows
        extra[f"video/{vid}.json"] = dumps({
            "_note": "PLACEHOLDER: made-up sample; the .mov file is not a real video.",
            "format_version": FV, "id": vid, "file": f"video/{vid}.mov", "pose_log": f"video/{vid}.poses.jsonl",
            "recorded_by": ENG, "started_at": t(at), "ended_at": t(end), "room_id": None,
            "checklist_item_ids": ["ST-4"], "scan_frame_id": "SF-3", "thermal_state_max": "fair",
            "width_px": 1920, "height_px": 1440, "fps_nominal": 30, "frame_count": frames_n, "duration_s": duration,
            "codec": "hevc", "has_audio": False, "requested": {"width_px": 3840, "height_px": 2160, "fps": 30},
            "intrinsics": intrinsics, "ended_because": ended, "continues_video_id": cont, "null_reasons": nr,
            "note": None, "carried_from_visit": None}).encode()

    video("VID-1", 12, 0.4, "17:52", "17:53", "interrupted", None,
          {"fx_px": 1450.0, "fy_px": 1450.0, "cx_px": 960.0, "cy_px": 720.0}, {},
          pose_rows(12, 0.1, null_at=8, limited_at=5))
    video("VID-2", 10, 0.334, "17:54", "17:55", "stopped", "VID-1", None,
          {"intrinsics": "Placeholder: shows a null value with its reason"}, pose_rows(10, 0.1))

    room_frame = {"R-1": "SF-1", "R-2": "SF-1", "R-3": "SF-2"}
    exterior = {"IMG_030": camera_pose(1.0, 0.2, -3.0, yaw_deg=30), "IMG_031": camera_pose(4.0, 0.1, -6.0, yaw_deg=90),
                "IMG_032": camera_pose(-1.0, 0.0, -9.0, yaw_deg=200)}
    crawl = {"IMG_019", "IMG_020", "IMG_021"}
    placed = {"photos": {}, "notes": {}}  # capture_v2.json entries; photos/ and notes/ JSON stay exactly v0.1

    def entry(kind, rid):
        placed[kind][rid] = {"scan_pose": None, "position": None, "null_reasons": {}}
        return placed[kind][rid]

    for pid, ph in photos.items():
        e = entry("photos", pid)
        nr = e["null_reasons"]
        if ph["room_id"] in room_frame:
            frame = room_frame[ph["room_id"]]
            pose = ph["pose"]["transform"]
        elif pid in exterior:
            frame, pose = "SF-3", exterior[pid]
        elif pid in crawl:
            frame, pose = "SF-5", camera_pose(0.5, -0.3, -1.0, yaw_deg=10 * int(pid[-2:]))
        else:
            nr.update({"scan_pose": NO_AR, "position": NO_AR})
            continue
        e["scan_pose"] = {"frame_id": frame, "transform_m": pose}
        if frame in ties:
            e["position"], reasons = position_of(ties[frame], pose)
            nr.update(reasons)
        else:
            nr["position"] = "Frame SF-5 (crawl space) is not tied to the building"
    assert set(notes) == {"NOTE_001", "NOTE_002"}, "every note needs an entry when scan_frame is listed"
    n1 = entry("notes", "NOTE_001")
    pose = camera_pose(1.0, 1.2, -1.5, yaw_deg=0, pitch_deg=-90)
    n1["scan_pose"] = {"frame_id": "SF-1", "transform_m": pose}
    n1["position"], reasons = position_of(ties["SF-1"], pose)
    n1["null_reasons"].update(reasons)
    entry("notes", "NOTE_002")["null_reasons"].update({"scan_pose": "Recorded with no AR session running",
                                                         "position": "Recorded with no AR session running"})
    caps = {"ST-4": ["MESH-1", "VID-1", "VID-2"], "FR-2": ["MESH-2"], "FN-2": ["MESH-3"]}
    for it in data["checklist.json"]["items"]:
        it["captures"] = it["captures"] + caps.get(it["id"], [])
    data["capture_v2.json"] = {
        "_note": "MADE-UP sample: v2 additions of a fictional house (D-30: kept out of the v0.1 files).",
        "format": "site-capture-v2-additions", "format_version": "0.2-draft", "project_number": PROJECT,
        "visit_id": v, "capture_features": ["mesh", "video", "scan_frame"], **placed}
    manifest.update({"visit_id": v,
                     "device": {"model": "iPad Pro (sample)", "os_version": "18.0", "app_version": "0.2.0",
                                "app_build": "1"}})
    return data, photos, notes, manifest, extra


CONTENT_TYPES = {".json": "application/json", ".jpg": "image/jpeg", ".m4a": "audio/mp4",
                 ".usdz": "model/vnd.usdz+zip", ".ply": "application/x-ply", ".mov": "video/quicktime",
                 ".jsonl": "application/x-ndjson"}


def dumps(obj):
    return json.dumps(obj, indent=2, ensure_ascii=False) + "\n"


def render(pkg, rooms):
    """Return {relative path: bytes} for a whole package, manifest included."""
    data, photos, notes, manifest = pkg[:4]
    files = dict(pkg[4]) if len(pkg) > 4 else {}  # v2 media and records, already as bytes
    for name, obj in data.items():
        files[name] = dumps(obj).encode()
    for pid, meta in photos.items():
        files[f"photos/{pid}.json"] = dumps(meta).encode()
        files[f"photos/{pid}.jpg"] = JPEG_1PX
    for nid, meta in notes.items():
        files[f"notes/{nid}.json"] = dumps(meta).encode()
        files[f"notes/{nid}.m4a"] = PLACEHOLDER
    for r in rooms:
        files[f"scans/{r}.usdz"] = PLACEHOLDER
        files[f"scans/{r}.json"] = dumps({"_note": "PLACEHOLDER for Apple's RoomPlan room data (evidence only)",
                                          "room_id": r}).encode()
    files["floorplan_first.usdz"] = PLACEHOLDER
    files["floorplan_second.usdz"] = PLACEHOLDER
    items = data["checklist.json"]["items"]
    req = [i for i in items if i["required"]]
    opt = [i for i in items if not i["required"]]
    m = dict(manifest)
    m["checklist_summary"] = {"required_total": len(req),
                              "required_done": sum(i["status"] == "done" for i in req),
                              "required_closed_with_reason": sum(i["status"] == "closed_with_reason" for i in req),
                              "optional_total": len(opt), "optional_done": sum(i["status"] == "done" for i in opt)}
    m["files"] = [{"path": p, "bytes": len(b), "sha256": hashlib.sha256(b).hexdigest(),
                   "content_type": CONTENT_TYPES[pathlib.Path(p).suffix]} for p, b in sorted(files.items())]
    order = ["format", "format_version", "project_number", "visit_id", "replaces", "date", "started_at", "ended_at",
             "visited_by", "job_type", "address", "gps", "null_reasons", "device", "checklist_summary",
             "standins_active", "hub_project_link", "files"]
    files["manifest.json"] = dumps({k: m[k] for k in order if k in m}).encode()
    return files


def main():
    check = "--check" in sys.argv
    v1 = build_visit_1()
    rooms = ["R-1", "R-2", "R-3"]
    packages = {VISIT_1: render(v1, rooms), VISIT_2: render(build_visit_2(v1), rooms),
                VISIT_3: render(build_visit_3(v1), rooms)}
    base = OUT / PROJECT
    if check:
        bad = []
        for visit, files in packages.items():
            folder = base / visit
            on_disk = {p.relative_to(folder).as_posix() for p in folder.rglob("*") if p.is_file()} \
                if folder.exists() else set()
            if on_disk != set(files) or any((folder / p).read_bytes() != b for p, b in files.items()):
                bad.append(visit)
        if bad:
            print("samples out of date, run tools/samples/make_samples.py:", ", ".join(bad))
            sys.exit(1)
        print("samples up to date")
        return
    if base.exists():
        shutil.rmtree(base)
    for visit, files in packages.items():
        for rel, content in files.items():
            p = base / visit / rel
            p.parent.mkdir(parents=True, exist_ok=True)
            p.write_bytes(content)
    print(f"wrote {len(packages)} sample packages to {base.relative_to(ROOT)}")


if __name__ == "__main__":
    main()
