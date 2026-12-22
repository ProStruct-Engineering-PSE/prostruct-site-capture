#!/usr/bin/env python3
"""Build the MADE-UP sample packages in samples/packages/. Nothing here is a real project, house or person.

    python3 tools/samples/make_samples.py          # (re)write the samples
    python3 tools/samples/make_samples.py --check  # exit 1 if the samples on disk differ (make test)

Package 1: a fictional two-storey remodel (remove the kitchen/living wall), project 0000000001, which matches Utsav's
sample questions (samples/site_questions_SAMPLE_v2.json) so the validator can check every question is closed.
Package 2: a correction of package 1 that rechecks the north footing and the exterior wall finish; everything else is
carried over with its original who and when.

Round 3 (D-CL-1) fields are optional in the schema. Each appears here at least once with a value and at least once as
null with a reason; some records leave some of them out, as a package written before round 3 would.

Package 3: a separate structure-only visit to the same fictional house (visit mode "structure_only"): no room scans, no
tape checks; the rooms, wall types, floor levels, site plan and utilities items are out of scope for the mode. Two of
them were done anyway (one property line, yard photos, electrical panel); the rest are closed with the mode's reason.

Package 4: a separate check-existing-drawings visit to the same fictional house (visit mode "verify_drawings"), built
from package 3's data (nothing scanned). It has the optional file drawing_pins.json: seven pins on two made-up drawings
(as drawn, different, can't verify, and a free note), three items closed by pins, and one "different" pin tied to a
real record. Pin number 4 is missing on purpose: a deleted pin's number is never used again.

Framing on the plan (framing_plan.json, optional file): package 1 places its members on the scanned plan (joists and
ceiling joists as areas tied to rooms, the header as a line, the post as a point, the bearing wall by its wall ID, and
the rafters as "position unknown" with a reason); package 2 carries that over; package 3 has the same members on the
not-to-scale sketch grid (frame "sketch", method "estimated"), with two sketched rooms.
Package 5 (v2 additions, D-30: only NEW files, every v0.1 file stays exactly v0.1): the same made-up house captured
with the v2 app on the same day: mesh scans (exterior, attic, crawl space), two video segments with pose logs (the
first cut short by a phone call), scan_frames.json tying each AR session to the building, and capture_v2.json with the
feature list and photo/note positions (or null with a reason).
Package 6 (round 3 + v2 together, MADE-UP): a second structure-only visit to the same fictional house that has the
round 3 files (visit_mode, framing_plan.json on the sketch grid) AND the v2 files: an exterior mesh scan, a crawl
space mesh scan whose frame is not tied, one video, scan_frames.json and capture_v2.json. Shows both kinds of
optional additions can sit in one package.

Package 7 (job types, D-JT-4/D-JT-6, MADE-UP): a deck visit at the same fictional house (job type "deck_patio_porch",
visit mode "structure_only"). The house's rooms, walls, floors, framing, foundation, roof and utilities items carry
mode_scope "optional_for_job_type": done anyway where package 3 had them, otherwise closed with "Not needed for a
deck/patio/porch visit". The DRAFT deck items DCK-1..7 are recorded with existing package fields (a ledger, a post and
its footing, joists and a beam, two heights); there is no patio cover, so DCK-7 is closed as not present.
Package 8 (MADE-UP): a retaining wall visit (job type "retaining_wall") at the same fictional house, built the same
way, with the DRAFT items RW-1..6 (lengths and heights as measurements, the ground behind and in front as slopes, a
driveway near the top, the rear property line).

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
VISIT_3 = "V20261229-S5N4H8ZD"
VISIT_4 = "V20270105-D7W3K9PB"
# The reason the app writes for an item the visit mode made optional and the engineer did not do.
NOT_NEEDED = "Not needed for a structure-only visit"
NO_SCAN = "No room scan in this visit"
VISIT_5 = "V20261218-M3SH8VD2"   # v2 additions sample
VISIT_6 = "V20270112-C4M8V2QX"   # structure-only + v2 sample
VISIT_7 = "V20270118-DK7P4R2M"   # deck/patio/porch job type sample (D-JT-4)
VISIT_8 = "V20270119-RW3T8N6Q"   # retaining wall job type sample (D-JT-4)
# The reasons the app writes for an item the job type made optional and the engineer did not do (D-JT-6).
NOT_NEEDED_DECK = "Not needed for a deck/patio/porch visit"
NOT_NEEDED_RW = "Not needed for a retaining wall visit"
# A copy of JobTypeRules (ios/.../CaptureModels/VisitMode.swift) for the samples.
OUTSIDE_ONLY_SECTIONS = {"Rooms", "Walls", "Wall types", "Floors", "Framing", "Foundation", "Lateral", "Roof",
                         "Utilities"}
VISIT_9 = "V20270119-H6G2P4ND"   # full visit with the plan generator hand-off fields (D-PG-9)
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


def run(i, kind, member, floor, points, frame="floorplan", at="17:50", room=None, wall=None, sketch_room=None,
        reasons=None):
    """One framing run. Sizes, spacing and direction are NOT here: they stay on the member in structure.json."""
    shape = {"joists": "area", "ceiling_joists": "area", "rafters": "area", "post": "point"}.get(kind, "line")
    rec = {"id": f"FP-{i}", "kind": kind, "member_id": member, "wall_id": wall, "building_id": "B-1",
           "floor_id": floor, "room_id": room, "shape": shape,
           "points": None if points is None else [pt(*p) for p in points], "frame": frame}
    if sketch_room:
        rec["sketch_room_id"] = sketch_room
    method = None if points is None else ("estimated" if frame == "sketch" else "seen")
    return {**rec, **ev(method, at=at, null_reasons=reasons)}


RAFTERS_UNKNOWN = {"points": "Rafters seen from the attic hatch only; where they stop over the plan was not followed"}


def framing_plan_v1(v):
    """Framing placed on the scanned plan (same frame as floorplan.json)."""
    return {**header(v), "sketch_rooms": [], "runs": [
        # Tapped the kitchen: the room's outline as it was on the plan at that moment, plus the room ID.
        run(1, "joists", "J-1", "first", [(0, 0), (12.5, 0), (12.5, 30), (0, 30)], room="R-1"),
        run(2, "ceiling_joists", "CJ-1", "second", [(0, 0), (40, 0), (40, 30), (0, 30)], room="R-3"),
        run(3, "header", "H-1", "first", [(25, 0), (30, 0)]),
        run(4, "post", "P-1", "first", [(12.5, 15)]),
        # A bearing wall is the scanned wall itself: no points of its own, so no reason either.
        run(5, "bearing_wall", None, "first", None, wall="W-5"),
        run(6, "rafters", "RF-1", "second", None, reasons=RAFTERS_UNKNOWN),
    ]}


def framing_plan_v3(v, day):
    """The same members on the sketch grid: no scan, so nothing here is a measured position."""
    def sketch(i, name, points):
        return {"id": f"SK-{i}", "name": name, "building_id": "B-1", "floor_id": "first",
                "points": [pt(*p) for p in points], **ev("estimated", at="17:49")}

    plan = {**header(v), "sketch_rooms": [
        sketch(1, "Kitchen", [(0, 0), (12, 0), (12, 30), (0, 30)]),
        sketch(2, "Living room", [(12, 0), (40, 0), (40, 30), (12, 30)])], "runs": [
        run(1, "joists", "J-1", "first", [(0, 0), (12, 0), (12, 30), (0, 30)], "sketch", sketch_room="SK-1"),
        run(2, "ceiling_joists", "CJ-1", "second", [(0, 0), (40, 0), (40, 30), (0, 30)], "sketch"),
        run(3, "header", "H-1", "first", [(25, 0), (30, 0)], "sketch"),
        run(4, "post", "P-1", "first", [(12, 15)], "sketch"),
        run(5, "bearing_wall", None, "first", [(12, 0), (12, 30)], "sketch",
            reasons={"wall_id": "No room scan on this floor"}),
        run(6, "rafters", "RF-1", "second", None, "sketch", reasons=RAFTERS_UNKNOWN),
    ]}
    return json.loads(json.dumps(plan).replace("2026-12-18T", day + "T"))


def build_visit_1():
    v = VISIT_1
    floorplan = {**header(v),
                 "buildings": [{"id": "B-1", "name": "Main house",
                                "origin": "South-west outside corner of the house, at the top of the foundation",
                                "x_axis": "East, along the south (street) wall",
                                "y_axis": "North, along the west wall",
                                "north_angle_deg": 90, "floor_ids": ["first", "second"],
                                "tape_check_ids": ["M-1", "M-2"], "exterior_wall_finish": None,
                                **ev("measured", ["IMG_001"], at="17:05", mbf={"north_angle_deg": "seen"},
                                     null_reasons={"exterior_wall_finish": "Back and sides were behind scaffold wrap "
                                                                           "on the day; only the front was seen"},
                                     note="North taken from the iPad compass, rounded to 90")}],
                 "floors": [
                     {"id": "first", "building_id": "B-1", "level_ft": 0, "ceiling_height_ft": 8.0,
                      "floor_depth_in": 8.0, "roof_slope_in_per_ft": None, "plate_height_ft": 8.08,
                      "attic_clear_height_ft": None,
                      **ev("measured", at="17:10", mbf={"ceiling_height_ft": "scan"},
                           null_reasons={"roof_slope_in_per_ft": "Not applicable: second floor above",
                                         "attic_clear_height_ft": "Not applicable: second floor above"})},
                     {"id": "second", "building_id": "B-1", "level_ft": 8.92, "ceiling_height_ft": 8.08,
                      "floor_depth_in": 8.0, "roof_slope_in_per_ft": 4, "plate_height_ft": None,
                      "attic_clear_height_ft": 4.5,
                      **ev("measured", ["IMG_016"], at="17:40", mbf={"ceiling_height_ft": "scan"},
                           null_reasons={"plate_height_ft": "Insulation covers the top plate in the attic; "
                                                            "not reached"})}],
                 "wall_types": [
                     {"id": "WT-1", "thickness_in": 5.5, "includes_finishes": True, "measured_at_wall_id": "W-1",
                      "measured_at_opening_id": "O-1", "stud_width_in": 1.5, "stud_depth_in": 3.5,
                      "stud_spacing_in": 16,
                      **ev("measured", ["IMG_010"], at="17:08",
                           note="Stucco outside, drywall inside; studs seen at the open door jamb")},
                     {"id": "WT-2", "thickness_in": 4.5, "includes_finishes": True, "measured_at_wall_id": "W-5",
                      "measured_at_opening_id": "O-3", "stud_width_in": 1.5, "stud_depth_in": None,
                      "stud_spacing_in": None,
                      **ev("measured", ["IMG_011"], at="17:09",
                           null_reasons={"stud_depth_in": "Studs not visible: drywall on both sides",
                                         "stud_spacing_in": "Studs not visible: drywall on both sides"})}],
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

    def foundation(i, typ, loc, walls, vals, photos, at, nr, extra=None, note=None):
        """`extra` = round 3 optional fields: {field: value} or {field: (None, reason)}; fields left out stay out."""
        keys = ["footing_width_in", "footing_depth_in", "stem_wall_height_in", "stem_wall_thickness_in",
                "crawl_space_height_in", "slab_thickness_in", "sill_plate_width_in", "sill_plate_depth_in",
                "anchor_bolt_diameter_in", "anchor_bolt_spacing_in", "anchor_bolt_edge_distance_in"]
        rec = {"id": i, "type": typ, "location": loc, "wall_ids": walls}
        rec.update({k: vals.get(k) for k in keys})
        reasons = {k: nr[k] for k in keys if vals.get(k) is None}
        for k, val in (extra or {}).items():
            if isinstance(val, tuple):
                rec[k], reasons[k] = None, val[1]
            else:
                rec[k] = val
        rec.update(ev("measured", photos, at=at, null_reasons=reasons, note=note))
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
                                 "slab_thickness_in": "Not applicable: crawl space"},
                                extra={"footing_bars": (None, hidden),
                                       "concrete_strength_psi": (None, "No record of the concrete strength on site"),
                                       "sill_species": "df_l", "cripple_wall_height_in": 0,
                                       "exterior_grade_above_crawl_in": 6,
                                       "slab_moisture_barrier_visible": (None, "Not applicable: crawl space, no slab")}),
                     foundation("F-2", "crawlspace", "Garage side wall (west)", ["W-4"],
                                {"anchor_bolt_spacing_in": 48, "anchor_bolt_diameter_in": 0.5}, ["IMG_020"], "17:33",
                                {"footing_width_in": hidden, "footing_depth_in": hidden,
                                 "stem_wall_height_in": "Not measured: stored items in the way",
                                 "stem_wall_thickness_in": "Not measured: stored items in the way",
                                 "crawl_space_height_in": "Not measured: stored items in the way",
                                 "slab_thickness_in": "Not applicable: crawl space",
                                 "sill_plate_width_in": "Not measured: stored items in the way",
                                 "sill_plate_depth_in": "Not measured: stored items in the way",
                                 "anchor_bolt_edge_distance_in": "Not measured: stored items in the way"},
                                extra={"sill_species": (None, "No grade stamp visible"),
                                       "cripple_wall_height_in": (None, "Not measured: stored items in the way"),
                                       "exterior_grade_above_crawl_in": (None, "Not measured: stored items in the "
                                                                               "way")}),
                     foundation("F-3", "slab_on_grade", "Attached garage, slab edge at the garage door", [],
                                {"footing_width_in": 12, "footing_depth_in": 12, "slab_thickness_in": 4},
                                ["IMG_020"], "17:37",
                                {k: "Not applicable: slab on grade" for k in
                                 ["stem_wall_height_in", "stem_wall_thickness_in", "crawl_space_height_in"]}
                                | {k: "Not visible: garage wall is finished" for k in
                                   ["sill_plate_width_in", "sill_plate_depth_in", "anchor_bolt_diameter_in",
                                    "anchor_bolt_spacing_in", "anchor_bolt_edge_distance_in"]},
                                extra={"footing_bars": "one_no4_top_and_bottom", "concrete_strength_psi": 2500,
                                       "concrete_strength_source": "Owner's copy of the 1988 permit drawings, "
                                                                   "sheet S1 (fictional)",
                                       "slab_moisture_barrier_visible": False},
                                note="Bars and the missing moisture barrier seen at a broken corner of the slab edge")],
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
                               "reinforced": None, "anchored": False, "position": "exterior_wall", "stories": 2,
                               "footing_width_in": None, "footing_length_in": None, "footing_depth_in": None,
                               "serves": "Living room fireplace", "affected_by_work": False,
                               **ev("measured", ["IMG_024"], at="17:48",
                                    mbf={"height_above_roof_ft": "estimated", "anchored": "seen", "position": "seen",
                                         "stories": "seen", "serves": "seen", "affected_by_work": "seen"},
                                    null_reasons={"reinforced": "Not visible without opening the masonry",
                                                  "footing_width_in": hidden, "footing_length_in": hidden,
                                                  "footing_depth_in": hidden},
                                    note="Height above roof estimated from the ground with the photo")},
                              {"id": "CH-2", "material": "concrete", "plan_width_ft": 1.33, "plan_depth_ft": 1.33,
                               "height_above_roof_ft": None, "condition": "good", "wall_id": None,
                               "reinforced": True, "anchored": None, "position": None, "stories": None,
                               "footing_width_in": 24, "footing_length_in": 24, "footing_depth_in": 12,
                               "serves": None, "affected_by_work": None,
                               **ev("measured", ["IMG_020"], at="17:38", mbf={"reinforced": "seen"},
                                    null_reasons={"height_above_roof_ft": "Top not visible from the ground",
                                                  "anchored": "No access to the attic over the garage",
                                                  "position": "Boxed in between the garage and the house; not "
                                                              "clear which wall it stands on",
                                                  "stories": "Top hidden by the roof framing; not counted",
                                                  "serves": "Nothing visible is connected to it; owner does not know",
                                                  "affected_by_work": "Scope does not say if the garage is touched"},
                                    note="Precast concrete flue; a bar is visible at a broken corner near the "
                                         "base, footing seen at the slab edge")}],
                 "roofing": [{"id": "RC-1", "building_id": "B-1", "material": "asphalt_shingle", "layers": 1,
                              "roof_sheathing": "skip_boards", **ev("seen", ["IMG_023", "IMG_016"], at="17:46")}],
                 # What exists today where the plans put the new beam's posts (never the new posts themselves).
                 "post_supports": [
                     {"id": "PS-1", "location": "North end of wall W-5, at the north exterior wall", "wall_id": "W-5",
                      "support_kind": "girder", "footing_width_in": None, "footing_length_in": None,
                      "footing_depth_in": None,
                      **ev("seen", ["IMG_019"], at="17:36",
                           null_reasons={k: "Not a footing: this spot is over the existing girder" for k in
                                         ["footing_width_in", "footing_length_in", "footing_depth_in"]})},
                     {"id": "PS-2", "location": "Mid-length of wall W-5, at existing post P-1", "wall_id": "W-5",
                      "support_kind": "footing", "footing_width_in": 16, "footing_length_in": 16,
                      "footing_depth_in": 8, **ev("measured", ["IMG_018"], at="17:36")},
                     {"id": "PS-3", "location": "South end of wall W-5, at the south exterior wall", "wall_id": "W-5",
                      "support_kind": None, "footing_width_in": None, "footing_length_in": None,
                      "footing_depth_in": None,
                      **ev(None, at="17:37",
                           null_reasons={k: "Crawl space too low to reach this spot" for k in
                                         ["support_kind", "footing_width_in", "footing_length_in",
                                          "footing_depth_in"]})}],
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
           ("BLD-4", "Building", "Exterior wall finish", "form", True, ["B-1"]),
           ("WT-1", "Wall types", "Each wall type measured at an opening", "form", True, ["WT-1", "WT-2"]),
           ("RM-1", "Rooms", "Scan every room in the work area", "scan", True, ["R-1", "R-2", "R-3"]),
           ("RM-2", "Rooms", "Ceiling height per room", "scan", True, ["R-1", "R-2", "R-3"]),
           ("RM-3", "Rooms", "Doors and windows", "scan", True, ["O-1", "O-2", "O-3", "O-4"]),
           ("FL-1", "Floors", "Floor level and floor depth", "form", True, ["first", "second"]),
           ("FL-2", "Floors", "Plate height per floor", "form", True, ["first", "second"]),
           ("FR-1", "Framing", "Floor joists at the work area", "form", True, ["J-1"]),
           ("FR-2", "Framing", "Ceiling joists and rafters", "form", True, ["CJ-1", "RF-1"]),
           ("FR-3", "Framing", "Beams, headers and posts in the load path", "form", True, ["H-1", "P-1"]),
           ("FR-4", "Framing", "Bearing walls confirmed on site", "form", False, ["W-5"]),
           ("FN-1", "Foundation", "Foundation type, footing, stem wall", "form", True, ["F-1", "F-2", "F-3"]),
           ("FN-2", "Foundation", "Crawl space height, sill plate", "form", True, ["F-1"]),
           ("FN-3", "Foundation", "Anchor bolts", "form", True, ["F-1", "F-2"]),
           ("LT-1", "Lateral", "Wall sheathing where visible", "form", False, ["SH-1"]),
           ("LT-2", "Lateral", "Hold-downs and straps where visible", "form", False, ["HW-1"]),
           ("RF-1", "Roof", "Roofing material, layers, sheathing", "form", True, ["RC-1"]),
           ("RF-2", "Roof", "Roof slope", "form", True, ["second"]),
           ("RF-3", "Roof", "Chimney", "form", True, ["CH-1", "CH-2"]),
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
           ("REM-3", "Remodel", "Headers over openings to be widened", "form", True, []),
           ("REM-4", "Remodel", "What is under each new post location today", "form", True,
            ["PS-1", "PS-2", "PS-3"])]
    items = []
    for iid, sec, title, how, req, caps in std:
        status, reason = "done", None
        if iid == "REM-3":
            status, reason = "closed_with_reason", "No openings are widened in the scope"
        if iid == "BLD-4":
            status, reason = "closed_with_reason", "Back and sides were behind scaffold wrap on the day"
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
            "measurements.json": measurements, "checklist.json": checklist, "site_answers.json": sa,
            "framing_plan.json": framing_plan_v1(v)}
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
    f1["null_reasons"] = {k: r for k, r in f1["null_reasons"].items()
                          if k not in ("footing_width_in", "footing_depth_in")}
    f1["null_reasons"]["footing_bars"] = "No bars seen in the face of the test hole; the concrete was not broken open"
    # Also rechecked: the exterior wall finish, with the scaffold wrap gone.
    b1 = data["floorplan.json"]["buildings"][0]
    b1.pop("carried_from_visit")
    b1.update({"exterior_wall_finish": "stucco", "recorded_at": t("16:05", "2026-12-22")})
    b1["null_reasons"] = {}
    b1["method_by_field"]["exterior_wall_finish"] = "seen"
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
        if it["id"] == "BLD-4":
            it.update({"status": "done", "reason": None})
    manifest.update({"visit_id": v, "replaces": old, "date": "2026-12-22", "started_at": t("16:02", "2026-12-22"),
                     "ended_at": t("16:20", "2026-12-22")})
    return data, photos, notes, manifest


def build_visit_3(v1):
    """A structure-only visit (made up): framing, foundation, roof and damage; nothing scanned."""
    data, photos, notes, manifest = copy.deepcopy(v1)
    v, day = VISIT_3, "2026-12-29"

    def redate(obj):
        if isinstance(obj, dict):
            return {k: redate(x) for k, x in obj.items()}
        if isinstance(obj, list):
            return [redate(x) for x in obj]
        return obj.replace("2026-12-18T", day + "T") if isinstance(obj, str) else obj

    data, photos, notes = redate(data), redate(photos), redate(notes)
    for obj in data.values():
        obj["visit_id"] = v

    fp = data["floorplan.json"]
    fp.update({"wall_types": [], "walls": [], "openings": [], "rooms": []})
    b = fp["buildings"][0]
    b["tape_check_ids"] = []
    # A structure fact, so it is recorded here too: the outside finish was seen from the street.
    b["exterior_wall_finish"] = "stucco"
    b["null_reasons"].pop("exterior_wall_finish", None)
    b["method_by_field"]["exterior_wall_finish"] = "seen"
    # Floor levels are out of scope: the floors are still named (members point at them) and those values say "not
    # needed". Plate height, attic clear height and roof slope are structure facts and stay as measured.
    levels = ["level_ft", "ceiling_height_ft", "floor_depth_in"]
    for floor in fp["floors"]:
        floor.update({f: None for f in levels})
        floor["method_by_field"] = {}
        floor["null_reasons"].update({f: NOT_NEEDED for f in levels})

    st = data["structure.json"]
    for m in st["members"]:
        m["room_id"] = None
        if m["method_by_field"].get("span_ft") == "scan":      # no scan in this visit: the span was taped
            del m["method_by_field"]["span_ft"]
    for key in ("foundations", "sheathing"):
        for rec in st[key]:
            rec["wall_ids"] = []
    for key in ("hardware", "chimneys"):
        for rec in st[key]:
            rec["wall_id"] = None
    st["members"][4]["location"] = "Crawl space under the kitchen/living room wall, mid-length"
    for ps in st.get("post_supports", []):      # no scanned wall to point at: the place is said in words
        ps["wall_id"] = None
        ps["location"] = ps["location"].replace("wall W-5", "the kitchen/living room wall")

    site = data["site.json"]
    # One property line was taped although the mode does not need it. With no scan there is no wall to name: the
    # wall is null with a reason, and the note says where the tape started.
    front = site["property_lines"][0]
    front.update({"from_wall_id": None, "note": "Taped from the outside face of the street-side wall"})
    front["null_reasons"] = {**front["null_reasons"], "from_wall_id": NO_SCAN}
    site.update({"ground_slopes": [], "property_lines": [front], "nearby_structures": []})
    # Done although the mode does not need it: the panel was next to the crawl space hatch.
    panel = site["utilities"][0]
    panel.update({"wall_id": None, "null_reasons": {"wall_id": NO_SCAN}})
    site["utilities"] = [panel]
    data["measurements.json"]["measurements"] = []
    data["framing_plan.json"] = framing_plan_v3(v, day)

    gone = {"IMG_010", "IMG_028", "IMG_029", "IMG_031", "IMG_032"}   # wall type, water heater, gas, shed, slope
    photos = {k: p for k, p in photos.items() if k not in gone}
    scoped = {"BLD-3", "WT-1", "RM-1", "RM-2", "RM-3", "FL-1", "ST-1", "ST-2", "ST-3", "ST-4", "UT-1", "UT-2", "UT-3"}
    for p in photos.values():
        p.update({"room_id": None, "pose": None})
        p["null_reasons"] = {"pose": "Taken outside a room scan (shared scan frame is v2)"}
        p["checklist_item_ids"] = [i for i in p["checklist_item_ids"] if i != "WT-1"]
    for n in notes.values():
        n["room_id"] = None

    done_anyway = {"ST-2": ["PL-1"], "ST-4": ["IMG_030"], "UT-1": ["U-1", "IMG_027"]}
    for it in data["checklist.json"]["items"]:
        if it["id"] in scoped:
            it.update({"required": False, "mode_scope": "optional_for_mode"})
            if it["id"] in done_anyway:
                it.update({"status": "done", "reason": None, "captures": done_anyway[it["id"]]})
            else:
                it.update({"status": "closed_with_reason", "reason": NOT_NEEDED, "captures": []})
        if it["id"] == "BLD-4":
            it.update({"status": "done", "reason": None, "captures": ["B-1"]})
        if it["id"] == "FR-4":      # optional in every mode; no scanned wall to mark in this visit
            it.update({"status": "not_done", "captures": []})
        if it["id"] == "REM-1":     # a job-type extra stays required: closed with a reason of its own
            it.update({"status": "closed_with_reason", "captures": [],
                       "reason": "No room scan in this visit; the wall is named on demolition plan A2.1, keynote 3"})
        it["captures"] = [c for c in it["captures"] if not c.startswith("W-")]
    for a in data["site_answers.json"]["answers"]:
        a["element_ids"] = [e for e in a["element_ids"] if not e.startswith("W-")]
    manifest.update({"visit_id": v, "replaces": None, "date": day, "started_at": t("17:02", day),
                     "ended_at": t("18:01", day), "visit_mode": "structure_only"})
    return data, photos, notes, manifest


def build_visit_4(v3):
    """A check-existing-drawings visit (made up): the engineer pins what was checked on two downloaded drawings."""
    data, photos, notes, manifest = copy.deepcopy(v3)
    v, day = VISIT_4, "2027-01-05"

    def redate(obj):
        if isinstance(obj, dict):
            return {k: redate(x) for k, x in obj.items()}
        if isinstance(obj, list):
            return [redate(x) for x in obj]
        return obj.replace("2026-12-29T", day + "T") if isinstance(obj, str) else obj

    data, photos, notes = redate(data), redate(photos), redate(notes)
    for obj in data.values():
        obj["visit_id"] = v

    drawing, sketch = "FILE-SAMPLE-1", "FILE-SAMPLE-2"      # made-up Hub file IDs (never file names)

    def pin(n, file, page, x, y, item, status, at, photos=(), values=None, reason=None, elements=(), note=None,
            no_photo=None):
        rec = {"id": f"PIN-{n}", "number": n, "drawing_file_id": file, "page": page, "x_frac": x, "y_frac": y,
               "item_id": item, "status": status, "values": values, "reason": reason, "photos": list(photos)}
        if no_photo:
            rec["photo_null_reason"] = no_photo
        rec.update({"element_ids": list(elements), "recorded_by": ENG, "recorded_at": t(at, day), "note": note})
        return rec

    pins = [
        pin(1, drawing, 3, 0.412, 0.655, "FL-1", "confirmed", "17:12", ["IMG_016"]),
        # The drawing shows anchor bolts at 72 in; 48 in was measured. The value lives in record F-2.
        pin(2, drawing, 2, 0.18, 0.47, "FN-3", "different", "17:33", ["IMG_020"],
            values={"anchor_bolt_spacing_in": 48}, elements=["F-2"],
            note="Drawing S1 shows 72 in on centre at this wall"),
        # Pins close only what a drawing can show: forms and measurements (D-R3-2). Never a photo item.
        pin(3, drawing, 1, 0.805, 0.23, "FR-4", "cant_verify", "17:50",
            reason="Ceiling is finished: can't see which walls carry the joists",
            no_photo="Nothing to see in a photo"),
        pin(5, drawing, 1, 0.9, 0.31, "ST-3", "confirmed", "17:53", ["IMG_030"]),
        pin(6, drawing, 1, 0.52, 0.08, "ST-1", "confirmed", "17:54", ["IMG_030"]),
        pin(7, drawing, 1, 0.77, 0.6, None, None, "17:55", ["IMG_001"],
            note="Gas meter is on this wall, as drawn (made-up sample)"),
        pin(8, sketch, 1, 0.25, 0.75, None, None, "17:38", ["IMG_020"],
            note="Hairline crack in the garage slab near this corner (made-up sample)"),
    ]
    data["drawing_pins.json"] = {
        **header(v),
        "drawings": [
            {"file_id": drawing, "kind": "pdf", "pages": 3, "bytes": 482113, "updated_at": "2026-12-10T09:00:00Z",
             "null_reasons": {}},
            {"file_id": sketch, "kind": "image", "pages": 1, "bytes": None, "updated_at": None,
             "null_reasons": {"bytes": "Not recorded when the drawing was downloaded",
                              "updated_at": "Not recorded when the drawing was downloaded"}}],
        "pins": pins}

    def place(n):
        p = next(x for x in pins if x["number"] == n)
        return f"pin {n} on drawing {p['drawing_file_id']}, page {p['page']}"

    # Floor levels were confirmed against the section drawing, not measured again: null, with the pin's own reason
    # (the app writes the same words on the floor records as on checklist item FL-1).
    as_drawn = "Confirmed as drawn: " + place(1)
    for floor in data["floorplan.json"]["floors"]:
        floor["null_reasons"] = {f: (as_drawn if r == NOT_NEEDED else r) for f, r in floor["null_reasons"].items()}

    # What the app writes for an item closed by pins: status closed_with_reason, a reason that names the pins, and
    # closed_by_pins. Evidence wins: FN-3 has a record with values, so it is done and only links its pin.
    closed = {"FL-1": ("Confirmed as drawn: " + place(1), ["PIN-1"]),
              "ST-1": ("Confirmed as drawn: " + place(6), ["PIN-6"]),
              "ST-3": ("Confirmed as drawn: " + place(5), ["PIN-5"]),
              "FR-4": ("Can't verify against the drawing: " + place(3)
                       + ": Ceiling is finished: can't see which walls carry the joists", ["PIN-3"])}
    # Photo items are closed by the engineer's own reason, never by a pin.
    by_hand = {"UT-2": "Water heater closet was locked", "UT-3": "Gas meter is behind a locked side gate"}
    still_scoped = {"BLD-3", "WT-1", "RM-1", "RM-2", "RM-3"}    # what a check-existing-drawings visit makes optional
    for it in data["checklist.json"]["items"]:
        if it.get("mode_scope") and it["id"] not in still_scoped:
            it.pop("mode_scope")
            it["required"] = True
        elif it.get("mode_scope"):
            it["reason"] = "Not needed for a check-existing-drawings visit"
        if it["id"] in closed:
            reason, by = closed[it["id"]]
            it.update({"status": "closed_with_reason", "reason": reason, "captures": by, "closed_by_pins": by})
        if it["id"] in by_hand:
            it.update({"status": "closed_with_reason", "reason": by_hand[it["id"]], "captures": []})
        if it["id"] == "FN-3":
            it["captures"] = it["captures"] + ["PIN-2"]
    manifest.update({"visit_id": v, "replaces": None, "date": day, "started_at": t("17:02", day),
                     "ended_at": t("18:01", day), "visit_mode": "verify_drawings"})
    return data, photos, notes, manifest


# ---------------------------------------------------------------- package 3: v2 additions (MADE-UP)

def build_visit_9(v1):
    """A full visit made with the app that records what the plan generator export needs (D-PG-9, made up), in the
    new optional file plangen_fields.json (the v0.1 files stay exactly v0.1): each wall's line (centreline or face),
    tape-check corners picked on the plan, chimney points on the plan, member use and the ends of the header. What a
    chimney serves comes from the pick list, in the chimney's own `serves` field."""
    data, photos, notes, manifest = copy.deepcopy(v1)
    v, day = VISIT_9, "2027-01-19"

    def redate(obj):
        if isinstance(obj, dict):
            return {k: redate(x) for k, x in obj.items()}
        if isinstance(obj, list):
            return [redate(x) for x in obj]
        return obj.replace("2026-12-18T", day + "T") if isinstance(obj, str) else obj

    data, photos, notes = redate(data), redate(photos), redate(notes)
    for obj in data.values():
        obj["visit_id"] = v

    # Walls: the sample stores the outside walls on their OUTSIDE face; going round the house counter-clockwise
    # (start to end), that is the right face. The kitchen/living room wall W-5 was seen from both rooms: centreline.
    walls = []
    for w in data["floorplan.json"]["walls"]:
        walls.append({"id": w["id"], "wall_line": "face", "face_side": "right"} if w["side"] == "exterior"
                     else {"id": w["id"], "wall_line": "centreline"})
    corners = {"M-1": ("B-1.SW", "B-1.SE"), "M-2": ("B-1.SW", "B-1.NW")}
    tape_checks = [{"id": m["id"], "from_corner": corners[m["id"]][0], "to_corner": corners[m["id"]][1]}
                   for m in data["measurements.json"]["measurements"] if m["id"] in corners]
    use = {"J-1": "floor", "CJ-1": "ceiling", "RF-1": "roof", "H-1": "floor"}
    members = []
    for m in data["structure.json"]["members"]:
        if m["id"] in use:
            e = {"id": m["id"], "use": use[m["id"]]}
            if m["id"] == "H-1":                     # a header sits on the jack studs of its own wall at both ends
                e["ends"] = {"start": "W-1", "end": "W-1"}
            members.append(e)
    chimneys = [{"id": "CH-1", "building_id": "B-1", "plan_point": pt(-1.0, 15.0)},
                {"id": "CH-2", "building_id": "B-1", "plan_point": pt(41.5, 2.0)}]
    data["plangen_fields.json"] = {"format": "site-capture-plangen-fields", "format_version": "0.1",
                                   "project_number": PROJECT, "visit_id": v, "walls": walls,
                                   "tape_checks": tape_checks, "members": members, "chimneys": chimneys}
    ch1 = data["structure.json"]["chimneys"][0]
    ch1.update({"serves": "fireplace_in_use",
                "note": "Living room fireplace. Height above roof estimated from the ground with the photo"})
    manifest.update({"visit_id": v, "replaces": None, "date": day, "started_at": t("17:02", day),
                     "ended_at": t("18:01", day)})
    return data, photos, notes, manifest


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


def build_visit_5(v1):
    data, photos, notes, manifest = copy.deepcopy(v1)
    v = VISIT_5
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


# ---------------------------------------------------------------- package 6: round 3 + v2 in one package (MADE-UP)

def build_visit_6(v3):
    """A second structure-only visit (made up) that has round 3's optional files (visit_mode, framing_plan.json on the
    sketch grid) and v2's optional files (scan_frames.json, capture_v2.json, meshes/, video/). Nothing was scanned with
    RoomPlan: the AR sessions are an exterior walk (tied to the building by two outside corners) and the crawl space
    (not tied). Every value is invented."""
    data, photos, notes, manifest = copy.deepcopy(v3)
    v, day = VISIT_6, "2027-01-12"

    def redate(obj):
        if isinstance(obj, dict):
            return {k: redate(x) for k, x in obj.items()}
        if isinstance(obj, list):
            return [redate(x) for x in obj]
        return obj.replace("2026-12-29T", day + "T") if isinstance(obj, str) else obj

    data, photos, notes = redate(data), redate(photos), redate(notes)
    for obj in data.values():
        obj["visit_id"] = v
    tie_ext = tie_matrix(180, 6.0, -2.0, 0.7)
    data["scan_frames.json"] = {
        "_note": "MADE-UP sample: a fictional house; every transform here is invented.", **header(v), "frames": [
            {"id": "SF-1", "label": "Exterior walk (mesh and video)", "kind": "ar_session",
             "started_at": t("17:10", day), "room_ids": [],
             "to_building": {"building_id": "B-1", "method": "two_point", "transform_m": tie_ext,
                             "vertical_tied": True, "residual_in": 0.8, "reference_point_count": 2,
                             "via_frame_id": None},
             "null_reasons": {}, "note": "Two outside corners tapped at the top of the foundation"},
            {"id": "SF-2", "label": "Crawl space", "kind": "ar_session", "started_at": t("17:30", day),
             "room_ids": [], "to_building": None,
             "null_reasons": {"to_building": "No room scan in this visit, so nothing to tie the crawl space to"},
             "note": None}]}
    extra = {}

    def mesh(mid, kind, label, frame, at, end, items, coverage, nr=None):
        extra[f"meshes/{mid}.usdz"] = PLACEHOLDER
        extra[f"meshes/{mid}.ply"] = PLY_TETRA.format(frame=frame).encode()
        extra[f"meshes/{mid}.json"] = dumps({
            "_note": "PLACEHOLDER: made-up sample; the .usdz and .ply files are not real captures.",
            "format_version": FV, "id": mid, "kind": kind, "label": label,
            "usdz_file": f"meshes/{mid}.usdz", "ply_file": f"meshes/{mid}.ply", "recorded_by": ENG,
            "started_at": t(at, day), "ended_at": t(end, day), "room_id": None, "checklist_item_ids": items,
            "scan_frame_id": frame, "thermal_state_max": "nominal", "vertex_count": 4, "face_count": 4,
            "has_classification": False, "bounds_m": {"min": [0, 0, 0], "max": [1, 1, 1]},
            "coverage": coverage, "range_limit_m": 5.0, "ended_because": "stopped", "null_reasons": nr or {},
            "note": None, "carried_from_visit": None}).encode()

    mesh("MESH-1", "exterior", "Exterior walk, all four sides", "SF-1", "17:10", "17:16", ["ST-1"],
         {"cell_size_m": 0.5, "cells_covered": 380, "holes": 2})
    mesh("MESH-2", "crawlspace", "Crawl space from the hatch", "SF-2", "17:30", "17:32", ["FN-2"], None,
         nr={"coverage": "Coverage grid not built: tracking was limited for most of the scan"})
    extra["video/VID-1.mov"] = PLACEHOLDER
    extra["video/VID-1.poses.jsonl"] = pose_rows(8, 0.1)
    extra["video/VID-1.json"] = dumps({
        "_note": "PLACEHOLDER: made-up sample; the .mov file is not a real video.",
        "format_version": FV, "id": "VID-1", "file": "video/VID-1.mov", "pose_log": "video/VID-1.poses.jsonl",
        "recorded_by": ENG, "started_at": t("17:17", day), "ended_at": t("17:18", day), "room_id": None,
        "checklist_item_ids": ["ST-1"], "scan_frame_id": "SF-1", "thermal_state_max": "nominal",
        "width_px": 1920, "height_px": 1440, "fps_nominal": 30, "frame_count": 8, "duration_s": 0.267,
        "codec": "hevc", "has_audio": False, "requested": {"width_px": 3840, "height_px": 2160, "fps": 30},
        "intrinsics": {"fx_px": 1450.0, "fy_px": 1450.0, "cx_px": 960.0, "cy_px": 720.0},
        "ended_because": "stopped", "continues_video_id": None, "null_reasons": {}, "note": None,
        "carried_from_visit": None}).encode()

    placed = {"photos": {}, "notes": {}}
    first = sorted(photos)[0]
    for pid in photos:
        e = placed["photos"][pid] = {"scan_pose": None, "position": None, "null_reasons": {}}
        if pid == first:
            pose = camera_pose(1.0, 0.2, -3.0, yaw_deg=30)
            e["scan_pose"] = {"frame_id": "SF-1", "transform_m": pose}
            e["position"], reasons = position_of(tie_ext, pose)
            e["null_reasons"].update(reasons)
        else:
            e["null_reasons"].update({"scan_pose": NO_AR, "position": NO_AR})
    for nid in notes:
        placed["notes"][nid] = {"scan_pose": None, "position": None,
                                "null_reasons": {"scan_pose": "Recorded with no AR session running",
                                                 "position": "Recorded with no AR session running"}}
    caps = {"ST-1": ["MESH-1", "VID-1"], "FN-2": ["MESH-2"]}
    for it in data["checklist.json"]["items"]:
        it["captures"] = it["captures"] + caps.get(it["id"], [])
    data["capture_v2.json"] = {
        "_note": "MADE-UP sample: round 3 visit mode and framing together with the v2 additions.",
        "format": "site-capture-v2-additions", "format_version": "0.2-draft", "project_number": PROJECT,
        "visit_id": v, "capture_features": ["mesh", "video", "scan_frame"], **placed}
    manifest.update({"visit_id": v, "replaces": None, "date": day, "started_at": t("17:02", day),
                     "ended_at": t("17:58", day),
                     "device": {"model": "iPad Pro (sample)", "os_version": "18.0", "app_version": "0.2.0",
                                "app_build": "1"}})
    return data, photos, notes, manifest, extra


CONTENT_TYPES = {".json": "application/json", ".jpg": "image/jpeg", ".m4a": "audio/mp4",
                 ".usdz": "model/vnd.usdz+zip", ".ply": "application/x-ply", ".mov": "video/quicktime",
                 ".jsonl": "application/x-ndjson"}


def _standard_extra(iid):
    """One DRAFT job-type extra from the shared standard list, as a checklist.json item (not done yet)."""
    std = json.loads((ROOT / "shared" / "checklists" / "standard-v0.1.json").read_text())
    it = next(i for v in std["extras"].values() for i in v if i["id"] == iid)
    return {"id": iid, "source": "standard", "section": it["section"], "title": it["title"], "how": it["how"],
            "required": it["required"], "status": "not_done", "reason": None, "captures": []}


def outside_only_visit(v3, v, day, job_type, not_needed, extra_ids, optional_ids):
    """Packages 7 and 8: package 3's structure-only visit to the same made-up house, as a visit of another job type.
    Remodel extras out, the job type's DRAFT extras in, and the job type's optional items scoped (D-JT-6)."""
    data, photos, notes, manifest = copy.deepcopy(v3)

    def redate(obj):
        if isinstance(obj, dict):
            return {k: redate(x) for k, x in obj.items()}
        if isinstance(obj, list):
            return [redate(x) for x in obj]
        return obj.replace("2026-12-29T", day + "T") if isinstance(obj, str) else obj

    data, photos, notes = redate(data), redate(photos), redate(notes)
    for obj in data.values():
        obj["visit_id"] = v
    data["checklist.json"]["job_type"] = job_type
    # Floor levels: not needed for this job type (the job type's reason replaces the mode's).
    for floor in data["floorplan.json"]["floors"]:
        floor["null_reasons"] = {k: (not_needed if r == NOT_NEEDED else r) for k, r in floor["null_reasons"].items()}
    items = [i for i in data["checklist.json"]["items"] if i["section"] != "Remodel"]
    std_end = max(n for n, i in enumerate(items) if i["source"] == "standard") + 1
    items[std_end:std_end] = [_standard_extra(i) for i in extra_ids]
    for it in items:
        if it["source"] != "standard":
            continue
        if it["section"] in OUTSIDE_ONLY_SECTIONS or it["id"] in optional_ids:
            it.update({"required": False, "mode_scope": "optional_for_job_type"})
            if it["status"] != "done":
                it.update({"status": "closed_with_reason", "reason": not_needed, "captures": []})
    data["checklist.json"]["items"] = items
    for pid in list(photos):           # the remodel's wall photos are not part of this visit
        photos[pid]["checklist_item_ids"] = [i for i in photos[pid]["checklist_item_ids"] if not i.startswith("REM-")]
    manifest.update({"visit_id": v, "replaces": None, "date": day, "started_at": t("09:02", day),
                     "ended_at": t("10:05", day), "visit_mode": "structure_only", "job_type": job_type})
    return data, photos, notes, manifest


def _photo(photos, pid, at, day, item_ids, element_ids=()):
    photos[pid] = {"format_version": FV, "id": pid, "file": f"photos/{pid}.jpg", "taken_at": t(at, day),
                   "taken_by": ENG, "room_id": None, "checklist_item_ids": list(item_ids),
                   "element_ids": list(element_ids), "wall_id": None,
                   "gps": {"lat": 37.0001, "lon": -122.0001, "accuracy_m": 6.0}, "pose": None,
                   "width_px": 1, "height_px": 1,
                   "null_reasons": {"pose": "Taken outside a room scan (shared scan frame is v2)"},
                   "carried_from_visit": None}


def _rec(rid, at, day, photos=(), notes=(), method="measured", null_reasons=None, note=None, **fields):
    return {"id": rid, **fields, "method": method, "method_by_field": {}, "photos": list(photos),
            "notes": list(notes), "recorded_by": ENG, "recorded_at": t(at, day), "null_reasons": null_reasons or {},
            "note": note}


def _member(rid, typ, at, day, location, nominal, w, dpt, spacing, span, direction, photos=(), plies=1,
            null_reasons=None, notes=()):
    nr = {"species_grade": "No grade stamp seen", **(null_reasons or {})}
    return _rec(rid, at, day, photos, notes, null_reasons=nr, type=typ, floor_id="first", location=location,
                room_id=None, nominal=nominal, width_in=w, depth_in=dpt, plies=plies, spacing_in=spacing,
                span_ft=span, direction=direction, species_grade=None, condition="good", condition_note=None)


def _measure(rid, kind, length, frm, to, at, day, photos=()):
    return _rec(rid, at, day, photos, kind=kind, length_ft=length, **{"from": frm, "to": to}, wall_id=None,
                building_id="B-1", used_for=[], plan_length_ft=None, difference_in=None,
                null_reasons={"plan_length_ft": "Not a tape check"})


def _note(notes, nid, at, day, item, photo, text):
    notes[nid] = {"format_version": FV, "id": nid, "audio_file": f"notes/{nid}.m4a", "recorded_at": t(at, day),
                  "recorded_by": ENG, "duration_s": 5.0, "room_id": None, "photo_id": photo,
                  "checklist_item_id": item, "transcript": text, "locale": "en-US", "null_reasons": {},
                  "carried_from_visit": None}


def _close(data, iid, status, captures=(), reason=None):
    it = next(i for i in data["checklist.json"]["items"] if i["id"] == iid)
    it.update({"status": status, "captures": list(captures), "reason": reason})


def build_visit_7(v3):
    """A deck visit (made up): the DRAFT deck items with existing package fields; the house's items not needed."""
    v, day = VISIT_7, "2027-01-18"
    data, photos, notes, manifest = outside_only_visit(
        v3, v, day, "deck_patio_porch", NOT_NEEDED_DECK, [f"DCK-{n}" for n in range(1, 8)], {"BLD-3"})
    st, ms = data["structure.json"], data["measurements.json"]["measurements"]
    _photo(photos, "IMG_050", "09:20", day, ["DCK-1"], ["BM-1", "HW-2"])
    _photo(photos, "IMG_051", "09:30", day, ["DCK-3"], ["P-2", "PS-4"])
    _photo(photos, "IMG_052", "09:35", day, ["DCK-4"], ["J-2", "BM-2"])
    _photo(photos, "IMG_053", "09:40", day, ["DCK-5"], ["M-11"])
    _photo(photos, "IMG_054", "09:45", day, ["DCK-6"])
    _note(notes, "NOTE_010", "09:21", day, "DCK-1", "IMG_050",
          "Ledger is lagged into the rim joist through the stucco. Metal flashing over the top. Made-up sample.")
    st["members"] += [
        _member("BM-1", "beam", "09:20", day, "Deck ledger on the rear (north) wall of the house", "2x10", 1.5, 9.25,
                None, 16.0, "x", ["IMG_050"], notes=["NOTE_010"],
                null_reasons={"spacing_in": "Not applicable: single member"}),
        _member("P-2", "post", "09:30", day, "Deck post at the north-east corner of the deck", "4x4", 3.5, 3.5, 72.0,
                None, None, ["IMG_051"], null_reasons={"span_ft": "Not applicable: post",
                                                       "direction": "Not applicable: post"}),
        _member("J-2", "joist", "09:35", day, "Deck joists, hung from the ledger", "2x8", 1.5, 7.25, 16.0, 10.0, "y",
                ["IMG_052"]),
        _member("BM-2", "beam", "09:36", day, "Deck beam on the posts, outer edge of the deck", "2x10", 1.5, 9.25,
                None, 6.0, "x", ["IMG_052"], plies=2, null_reasons={"spacing_in": "Not applicable: single member"}),
    ]
    st["hardware"].append(_rec("HW-2", "09:22", day, ["IMG_050"], method="seen", kind="other",
                               label="1/2 in lag screws at 16 in, staggered", wall_id=None,
                               location="Deck ledger, rear (north) wall of the house"))
    st["post_supports"].append(_rec(
        "PS-4", "09:31", day, ["IMG_051"], method="measured", location="Under deck post P-2",
        wall_id=None, support_kind="footing", footing_width_in=12.0, footing_length_in=12.0, footing_depth_in=None,
        null_reasons={"footing_depth_in": "Below grade, not dug out"}))
    ms += [_measure("M-10", "height", 6.5, "Top of the deck boards at the north-east corner", "Ground below",
                    "09:25", day),
           _measure("M-11", "height", 3.0, "Top of the deck boards", "Top of the guardrail", "09:40", day,
                    ["IMG_053"])]
    _close(data, "DCK-1", "done", ["BM-1", "HW-2", "IMG_050", "NOTE_010"])
    _close(data, "DCK-2", "done", ["M-10"])
    _close(data, "DCK-3", "done", ["P-2", "PS-4", "IMG_051"])
    _close(data, "DCK-4", "done", ["J-2", "BM-2", "IMG_052"])
    _close(data, "DCK-5", "done", ["M-11", "IMG_053"])
    _close(data, "DCK-6", "done", ["IMG_054"])
    _close(data, "DCK-7", "closed_with_reason", reason="Not present: no patio cover or pergola")
    return data, photos, notes, manifest


def build_visit_8(v3):
    """A retaining wall visit (made up): the DRAFT wall items; the house's items not needed."""
    v, day = VISIT_8, "2027-01-19"
    data, photos, notes, manifest = outside_only_visit(
        v3, v, day, "retaining_wall", NOT_NEEDED_RW, [f"RW-{n}" for n in range(1, 7)], {"BLD-3", "BLD-4"})
    site, ms = data["site.json"], data["measurements.json"]["measurements"]
    _photo(photos, "IMG_060", "09:15", day, ["RW-1"], ["M-20", "M-21", "M-22", "M-23"])
    _photo(photos, "IMG_061", "09:25", day, ["RW-2"], ["M-24"])
    _photo(photos, "IMG_062", "09:35", day, ["RW-3"], ["GS-10", "NS-10"])
    _photo(photos, "IMG_063", "09:40", day, ["RW-4"], ["GS-11", "PL-10"])
    _photo(photos, "IMG_064", "09:45", day, ["RW-5"])
    _photo(photos, "IMG_065", "09:50", day, ["RW-6"])
    _note(notes, "NOTE_011", "09:26", day, "RW-2", "IMG_061",
          "Grouted concrete block wall, about eight inches thick at the top. Made-up sample.")
    _note(notes, "NOTE_012", "09:51", day, "RW-6", "IMG_065",
          "One stepped crack near the east end. The face leans out about one inch over four feet. Made-up sample.")
    ms += [_measure("M-20", "other", 42.0, "West end of the retaining wall", "East end of the retaining wall",
                    "09:10", day, ["IMG_060"]),
           _measure("M-21", "height", 3.5, "Top of the wall at the west end", "Ground in front", "09:12", day),
           _measure("M-22", "height", 4.0, "Top of the wall at the middle", "Ground in front", "09:13", day),
           _measure("M-23", "height", 2.5, "Top of the wall at the east end", "Ground in front", "09:14", day),
           _measure("M-24", "other", 0.67, "Front face at the top of the wall", "Back face at the top of the wall",
                    "09:24", day, ["IMG_061"])]
    no_scan = {"near_wall_id": NO_SCAN}
    site["ground_slopes"] += [
        _rec("GS-10", "09:33", day, ["IMG_062"], null_reasons=no_scan, note="Behind the wall: slopes up away from it",
             building_id="B-1", near_wall_id=None, direction="y", drop_ft=2.0, over_distance_ft=15.0),
        _rec("GS-11", "09:38", day, ["IMG_063"], null_reasons=no_scan, note="In front of the wall: nearly level",
             building_id="B-1", near_wall_id=None, direction="y", drop_ft=0.5, over_distance_ft=10.0)]
    site["nearby_structures"].append(_rec(
        "NS-10", "09:34", day, ["IMG_062"], null_reasons={"from_wall_id": NO_SCAN},
        note="Taped from the back face of the retaining wall", kind="driveway",
        description="Concrete driveway along the top of the wall", from_wall_id=None, distance_ft=3.0))
    site["property_lines"].append(_rec(
        "PL-10", "09:39", day, ["IMG_063"], null_reasons={"from_wall_id": NO_SCAN},
        note="Taped from the front face of the retaining wall", side="rear", from_wall_id=None, distance_ft=5.0,
        identified_by="fence", identified_note="Rear fence; not confirmed by a survey"))
    _close(data, "RW-1", "done", ["M-20", "M-21", "M-22", "M-23", "IMG_060"])
    _close(data, "RW-2", "done", ["M-24", "IMG_061", "NOTE_011"])
    _close(data, "RW-3", "done", ["GS-10", "NS-10", "IMG_062"])
    _close(data, "RW-4", "done", ["GS-11", "PL-10", "IMG_063"])
    _close(data, "RW-5", "done", ["IMG_064"])
    _close(data, "RW-6", "done", ["IMG_065", "NOTE_012"])
    return data, photos, notes, manifest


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
    if rooms:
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
    if "visit_mode" in m:       # optional: packages 1, 2 and 5 have none, which means a full visit
        order.insert(order.index("checklist_summary"), "visit_mode")
    files["manifest.json"] = dumps({k: m[k] for k in order if k in m}).encode()
    return files


def main():
    check = "--check" in sys.argv
    v1 = build_visit_1()
    rooms = ["R-1", "R-2", "R-3"]
    v3 = build_visit_3(v1)
    packages = {VISIT_1: render(v1, rooms), VISIT_2: render(build_visit_2(v1), rooms),
                VISIT_3: render(v3, []), VISIT_4: render(build_visit_4(v3), []),
                VISIT_5: render(build_visit_5(v1), rooms), VISIT_6: render(build_visit_6(v3), []),
                VISIT_7: render(build_visit_7(v3), []), VISIT_8: render(build_visit_8(v3), []),
                VISIT_9: render(build_visit_9(v1), rooms)}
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
    for visit in packages:      # only the folders this script owns
        if (base / visit).exists():
            shutil.rmtree(base / visit)
    for visit, files in packages.items():
        for rel, content in files.items():
            p = base / visit / rel
            p.parent.mkdir(parents=True, exist_ok=True)
            p.write_bytes(content)
    print(f"wrote {len(packages)} sample packages to {base.relative_to(ROOT)}")


if __name__ == "__main__":
    main()
