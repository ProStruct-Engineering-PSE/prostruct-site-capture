#!/usr/bin/env python3
"""Export one capture package in the plan generator's conventions (agreed with Utsav, 2026-12-21: D-PG-1..10).

    python3 tools/plangen_export/export.py <package folder> --out <folder>
        [--checklist shared/checklists/standard-v0.1.json] [--check]

Writes six files (see tools/plangen_export/README.md and docs/PLANGEN_HANDOFF.md):
  walls.json         walls as start/end + thickness + wall_line, decimal feet, x left to right, y down the page,
                     origin at the outside face of the left and top walls of the plan as drawn; tape checks
  framing.json       every existing framing member, placed in the same frame as the walls
  answers.jsonl      one line per captured fact that has a plan generator field path (`plangen_map` in the
                     checklist file), chimneys keyed by plan generator id or by a position
  not_verified.json  facts that are null (with the reason), conflicts, and captured values that have no field
                     path yet
  EXPORT_README.md   what was done for this package, in plain English
  manifest.json      project_number, visit_id, replaces, visit_mode, date. Written LAST by the server: a reader
                     treats the export folder as complete only when this file is there.

Python standard library only. Reads local files only. The output depends only on the package and the checklist
file (no clock, no machine names), so `--check` can compare it with a stored copy, and running it twice gives the
same bytes (the server relies on that to retry safely).
Exit code: 0 done, 1 `--check` found a difference, 2 the package or checklist could not be read.
"""
import argparse
import json
import math
import os
import re
import sys

WHO = "site-capture"
STEP = 1
DECIMALS = 4
EPS = 1e-6
# manifest.json is last on purpose: the server uploads the files in this order.
OUTPUT_FILES = ("walls.json", "framing.json", "answers.jsonl", "not_verified.json", "EXPORT_README.md",
                "manifest.json")
# The package files the export reads. The server downloads only these (never photos, scans, audio or video).
INPUT_FILES = ("manifest.json", "floorplan.json", "structure.json", "framing_plan.json", "measurements.json",
               "checklist.json", "site_answers.json", "site.json", "plangen_fields.json")
DEFAULT_CHECKLIST = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "shared",
                                 "checklists", "standard-v0.1.json")
# A plan generator question id ("stage1:Q5", "Q3"). Those are never written as a key by this tool.
QUESTION_ID = re.compile(r"(^|:)Q\d+$|^stage\d+:", re.IGNORECASE)

# The walls frame: y is mirrored so it grows down the page; nothing is rotated (D-PG-3).
MIRROR_Y = ((1, 0), (0, -1))

WALL_LINES = ("centreline", "face", "unknown")
FACE_SIDES = ("left", "right")
MEMBER_USES = ("roof", "ceiling", "floor", "deck")
USE_FROM_TYPE = {"rafter": "roof", "ceiling_joist": "ceiling", "joist": "floor"}
ENDS_TYPES = ("beam", "girder", "header")
RUN_SHAPE = {"joists": "area", "ceiling_joists": "area", "rafters": "area", "beam": "line", "girder": "line",
             "header": "line", "bearing_wall": "line", "post": "point"}
TYPE_SHAPE = {"joist": "area", "ceiling_joist": "area", "rafter": "area", "beam": "line", "girder": "line",
              "header": "line", "post": "point", "stud": None}
SERVES = ("fireplace_in_use", "abandoned", "appliance", "unknown")
CHIMNEY_CONDITIONS = ("good", "fair", "poor", "damaged")
FOOTING_FIELDS = ("footing_length_in", "footing_width_in", "footing_depth_in")
CORNER = re.compile(r"^[A-Za-z0-9_-]+\.(SW|SE|NW|NE|start|end)$")
PLANGEN_CHIMNEY_KEY = re.compile(r"chimneys\[([A-Za-z0-9_-]*[A-Za-z_-][A-Za-z0-9_-]*)\]")

# Captured facts that have no plan generator field path yet (D-PG-7). They are never answer lines: a value goes to
# `no_field_path`, a null with its reason to `not_verified`. (file, list, field, hint)
NO_FIELD_PATH_YET = (
    ("structure", "post_supports", "support_kind", "what is under a new post today"),
    ("structure", "post_supports", "footing_width_in", "footing under a new post: width"),
    ("structure", "post_supports", "footing_length_in", "footing under a new post: length"),
    ("structure", "post_supports", "footing_depth_in", "footing under a new post: depth"),
    ("structure", "foundations", "cripple_wall_height_in", "cripple wall height"),
    ("structure", "foundations", "crawl_space_height_in", "crawl space height"),
    ("floorplan", "floors", "plate_height_ft", "plate height"),
    ("floorplan", "wall_types", "stud_spacing_in", "stud spacing"),
    ("floorplan", "floors", "attic_clear_height_ft", "attic clear height"),
    ("structure", "foundations", "slab_moisture_barrier_visible", "slab moisture barrier"),
)

UNKNOWN_LINE_ASSUMPTION = (
    "Some walls have wall_line 'unknown': the package does not say whether their start/end points are on the "
    "centreline or on one face. Only to find the origin, such a wall is treated as if its points were on its "
    "centreline. If it was in fact stored on a face, that wall's line (and an origin taken from it) is off by up to "
    "half its thickness.")
AXES_ASSUMPTION = (
    "The package frame is taken as: y is a quarter turn counter-clockwise from x when seen from above. The plan is "
    "drawn with the package x axis left to right and is never rotated toward north.")


class ExportError(Exception):
    """The package or the checklist cannot be read. Shown to the user; exit code 2."""


# ---------------------------------------------------------------------------------------------------------------------
# Small helpers

def r4(v):
    """Round to the fixed number of decimals; never -0.0."""
    v = round(float(v), DECIMALS)
    return 0.0 if v == 0 else v


def is_number(v):
    return isinstance(v, (int, float)) and not isinstance(v, bool) and math.isfinite(v)


def as_list(v):
    return v if isinstance(v, list) else []


def as_dict(v):
    return v if isinstance(v, dict) else {}


def text_or_none(v):
    return v if isinstance(v, str) and v.strip() else None


class _NotFinite(ValueError):
    pass


def _refuse_constant(name):
    raise _NotFinite(name)


def _finite_float(text):
    v = float(text)
    if not math.isfinite(v):
        raise _NotFinite(text)
    return v


def load_json(path, what):
    """NaN, Infinity, -Infinity and numbers too large for a float are not JSON numbers: refused (exit code 2)."""
    try:
        with open(path, encoding="utf-8") as f:
            return json.load(f, parse_constant=_refuse_constant, parse_float=_finite_float)
    except _NotFinite as e:
        raise ExportError(f"{what} holds {e}, which is not a finite number; nothing was written") from None
    except (OSError, UnicodeDecodeError, json.JSONDecodeError) as e:
        raise ExportError(f"{what} could not be read: {type(e).__name__}") from e


def load_optional(folder, name):
    """A package file as a dict, or {} when the file is not there (older or structure-only packages)."""
    path = os.path.join(folder, name)
    if not os.path.isfile(path):
        return {}
    data = load_json(path, name)
    if not isinstance(data, dict):
        raise ExportError(f"{name} is not a JSON object")
    return data


def null_reason(record, field):
    reason = as_dict(record.get("null_reasons")).get(field)
    return reason if isinstance(reason, str) and reason.strip() else "no reason given in the package"


def records(doc, list_name):
    return [r for r in as_list(as_dict(doc).get(list_name)) if isinstance(r, dict)]


def photo_ids(record):
    return [p for p in as_list(record.get("photos")) if isinstance(p, str)]


def apply_plangen_fields(files, pg):
    """Copy the facts of plangen_fields.json (D-PG-9: recorded by the app, kept out of the v0.1 files) onto the
    records they name, so every rule below reads them where an older export looked for them. Unknown ids are
    ignored; a record with no entry keeps the fallback."""
    targets = (("walls", "floorplan", "walls", ("wall_line", "face_side")),
               ("tape_checks", "measurements", "measurements", ("from_corner", "to_corner")),
               ("members", "structure", "members", ("use", "ends")),
               ("chimneys", "structure", "chimneys", ("plan_point", "building_id")))
    for key, file_name, list_name, fields in targets:
        by_id = {r.get("id"): r for r in records(files.get(file_name), list_name)}
        for e in as_list(as_dict(pg).get(key)):
            rec = by_id.get(as_dict(e).get("id"))
            if rec is not None:
                for f in fields:
                    if f in e:
                        rec[f] = e[f]


# ---------------------------------------------------------------------------------------------------------------------
# (a) Walls

def make_transform(tx=0.0, ty=0.0):
    """target = M * package + T, where M mirrors y (D-PG-3: no rotation)."""
    return {"m": MIRROR_Y, "t": (tx, ty)}


def apply_transform(tr, x, y):
    (a, b), (c, d) = tr["m"]
    return a * x + b * y + tr["t"][0], c * x + d * y + tr["t"][1]


def inverse_matrix(m):
    """M is a mirror, so its inverse is its transpose."""
    (a, b), (c, d) = m
    return ((a, c), (b, d))


def apply_inverse(tr, x, y):
    (a, b), (c, d) = inverse_matrix(tr["m"])
    u, v = x - tr["t"][0], y - tr["t"][1]
    return a * u + b * v, c * u + d * v


def point_of(p):
    p = as_dict(p)
    if is_number(p.get("x_ft")) and is_number(p.get("y_ft")):
        return float(p["x_ft"]), float(p["y_ft"])
    return None


def wall_points(wall):
    """((x1, y1), (x2, y2)) in package feet, or None when a point is missing or not a number."""
    p1, p2 = point_of(wall.get("start")), point_of(wall.get("end"))
    return (p1, p2) if p1 and p2 else None


def wall_line_of(wall):
    """(wall_line, face_side) as recorded by the app; ('unknown', None) when not recorded or not usable."""
    line = wall.get("wall_line")
    if line == "centreline":
        return "centreline", None
    if line == "face" and wall.get("face_side") in FACE_SIDES:
        return "face", wall["face_side"]
    return "unknown", None


TAPE_TOLERANCE_IN = 0.5      # D-PG-12: at most half an inch, and never more than a quarter of an end wall's thickness
SQUARE_SIN = math.sin(math.radians(1.0))     # "square corner": the two walls within 1 degree of 90
SHARED_END_FT = 0.01                         # two wall ends meet when they are within this distance


def end_walls_proven_by_tape(usable, page, tape_checks, building_id):
    """D-PG-12, as corrected by Utsav on 2026-12-23. A wall's stored length runs between the LINES of the walls at its
    two ends. When a tape check between two outside corners of a wall (<building>.SW/SE/NW/NE, or the wall's own
    ends) equals the length expected if every end wall whose line is unknown were on its outside face, those end walls
    are on their outside faces. Ends whose line the app recorded count as recorded (a centreline end is half its
    thickness shorter). Square corners only, exterior end walls with a known thickness only, exactly one end wall at
    each end. The taped wall itself is not proven by this. Returns the set of id(record) proven to be faces."""
    by_id = {u[0].get("id"): u for u in usable}
    proven = set()
    for tc in tape_checks:
        wid, tape = tc.get("wall_id"), tc.get("length_ft")
        u = by_id.get(wid)
        if u is None or not is_number(tape):
            continue
        ok = {f"{building_id}.{c}" for c in ("SW", "SE", "NW", "NE")} | {f"{wid}.start", f"{wid}.end"}
        a, b = tc.get("from_corner"), tc.get("to_corner")
        if a == b or a not in ok or b not in ok:
            continue
        (x1, y1), (x2, y2) = page[id(u[0])]
        length = math.hypot(x2 - x1, y2 - y1)
        if length < EPS:
            continue
        ux, uy = (x2 - x1) / length, (y2 - y1) / length
        ends = []
        for px, py in ((x1, y1), (x2, y2)):
            found = []
            for v in usable:
                if v is u or v[0].get("floor_id") != u[0].get("floor_id"):     # a corner is on one floor
                    continue
                (q1, q2) = page[id(v[0])]
                if not any(math.hypot(q[0] - px, q[1] - py) <= SHARED_END_FT for q in (q1, q2)):
                    continue
                vl = math.hypot(q2[0] - q1[0], q2[1] - q1[1])
                if vl < EPS or abs(ux * (q2[0] - q1[0]) / vl + uy * (q2[1] - q1[1]) / vl) > SQUARE_SIN:
                    found = None                     # a wall meets this end, but not at a square corner
                    break
                found.append(v)
            if not found or len(found) != 1:
                ends = None
                break
            ends.append(found[0])
        if not ends:
            continue
        if any(e[0].get("side") != "exterior" or not e[2] for e in ends):
            continue
        tol_ft = min(TAPE_TOLERANCE_IN, min(e[2] for e in ends) / 4.0) / 12.0
        # Expected stored length when every unknown end is a face; a recorded centreline end takes half its thickness.
        expected = tape - sum(e[2] / 24.0 for e in ends if e[3] == "centreline")
        unknown_ends = [e for e in ends if e[3] == "unknown"]
        if unknown_ends and abs(length - expected) <= tol_ft:
            proven.update(id(e[0]) for e in unknown_ends)
    return proven


def face_side_away_from(centroid, page_pts):
    """'left' or 'right' (looking from start to end on the page): the face the line is on when the wall's body lies
    toward the centroid of the building (the inside)."""
    (x1, y1), (x2, y2) = page_pts
    length = math.hypot(x2 - x1, y2 - y1)
    lx, ly = (y2 - y1) / length, -(x2 - x1) / length          # left of travel, y down the page
    mx, my = (x1 + x2) / 2.0, (y1 + y2) / 2.0
    return "right" if (centroid[0] - mx) * lx + (centroid[1] - my) * ly > 0 else "left"


def wall_outline(p1, p2, thickness_ft, line="centreline", face_side=None):
    """The corners of the wall's outline in the WALLS frame (y down the page).

    centreline (or unknown): the line moved half the thickness to each side. face: the line is the wall's left or
    right face looking from start to end (as seen on the plan), so the body lies wholly on the other side. Works for a
    wall at any angle (the corners are found along the wall's normal). With no thickness the outline is the line.
    """
    t = thickness_ft or 0.0
    dx, dy = p2[0] - p1[0], p2[1] - p1[1]
    length = math.hypot(dx, dy)
    if length < EPS or t == 0:
        return [p1, p2]
    # Left of the direction of travel on a page whose y grows downward.
    lx, ly = dy / length, -dx / length
    if line == "face":
        sign = -1.0 if face_side == "left" else 1.0          # line on the left face -> body to the right
        ox, oy = lx * t * sign, ly * t * sign
        return [p1, p2, (p1[0] + ox, p1[1] + oy), (p2[0] + ox, p2[1] + oy)]
    half = t / 2.0
    nx, ny = lx * half, ly * half
    return [(p1[0] + nx, p1[1] + ny), (p1[0] - nx, p1[1] - ny), (p2[0] + nx, p2[1] + ny), (p2[0] - nx, p2[1] - ny)]


def export_walls(floorplan, not_verified, tape_checks=()):
    """Returns (buildings, walls, reason_when_empty, transforms by building id, any wall with an unknown line)."""
    buildings_in = [b for b in as_list(floorplan.get("buildings")) if isinstance(b, dict)]
    walls_in = [w for w in as_list(floorplan.get("walls")) if isinstance(w, dict)]
    by_building = {}
    order, known = [], {}
    for b in buildings_in:                                  # a building listed twice is handled once
        if isinstance(b.get("id"), str) and b["id"] not in known:
            order.append(b["id"])
            known[b["id"]] = b
    for w in walls_in:
        bid = w.get("building_id") if isinstance(w.get("building_id"), str) else None   # not text = not known
        if bid not in order:
            order.append(bid)
        by_building.setdefault(bid, []).append(w)

    buildings_out, walls_out, transforms = [], [], {}
    any_unknown = False
    for bid in order:
        b = known.get(bid, {})
        usable = []
        for w in by_building.get(bid, []):
            pts = wall_points(w)
            if pts is None:
                not_verified.append({"kind": "wall_position", "key": None, "record_ids": [w.get("id")],
                                     "reason": "start or end point missing in the package; wall left out of "
                                               "walls.json"})
                continue
            t_in = w.get("thickness_in")
            line, side = wall_line_of(w)
            usable.append([w, pts, t_in if is_number(t_in) and t_in > 0 else None, line, side,
                           "app" if line != "unknown" else "none"])

        # D-PG-12: end walls that an outside-corner tape check proves to be on their outside faces.
        mirror = make_transform()
        page = {id(u[0]): (apply_transform(mirror, *u[1][0]), apply_transform(mirror, *u[1][1])) for u in usable}
        if usable:
            mids = [((a[0] + b_[0]) / 2.0, (a[1] + b_[1]) / 2.0) for a, b_ in page.values()]
            centroid = (sum(m[0] for m in mids) / len(mids), sum(m[1] for m in mids) / len(mids))
            proven = end_walls_proven_by_tape(usable, page, tape_checks, bid)
            for u in usable:
                if id(u[0]) in proven:
                    u[3], u[4], u[5] = "face", face_side_away_from(centroid, page[id(u[0])]), "tape_check"
        usable = [tuple(u) for u in usable]

        # North: kept for reference only (D-PG-3). The plan is never turned toward it.
        north = b.get("north_angle_deg")
        if is_number(north):
            north_block = {"north_angle_deg": north, "use": "reference only: the plan is not rotated toward north"}
        else:
            north_block = {"north_angle_deg": None, "use": "reference only: the plan is not rotated toward north",
                           "reason": null_reason(b, "north_angle_deg") if "north_angle_deg" in b
                           else "not recorded in this visit"}

        # Mirror y, then move so the outside faces of the exterior walls sit on x = 0 and y = 0.
        tr = make_transform()
        exterior = [u for u in usable if u[0].get("side") == "exterior"]
        # D-PG-12: when some exterior walls have a known line (recorded by the app, or proven by a tape check), the
        # origin comes from those alone, so a wall whose line is only assumed cannot move it.
        lined = [u for u in exterior if u[5] != "none"]
        basis = lined or exterior or usable
        left, top = [], []
        if basis:
            boxes = []
            for w, (p1, p2), t_in, line, side, _src in basis:
                q1, q2 = apply_transform(tr, *p1), apply_transform(tr, *p2)
                corners = wall_outline(q1, q2, t_in / 12.0 if t_in else None, line, side)
                boxes.append((w.get("id"), min(c[0] for c in corners), min(c[1] for c in corners)))
            min_x, min_y = min(bx[1] for bx in boxes), min(bx[2] for bx in boxes)
            tr = make_transform(-min_x, -min_y)
            left = [bx[0] for bx in boxes if bx[1] - min_x < EPS]
            top = [bx[0] for bx in boxes if bx[2] - min_y < EPS]
        transforms[bid] = tr

        unknown_thickness = [u[0].get("id") for u in basis if u[2] is None]
        unknown_line = [u[0].get("id") for u in usable if u[3] == "unknown"]
        inv = inverse_matrix(tr["m"])
        buildings_out.append({
            "building_id": bid,
            "wall_count": len(usable),
            "north": north_block,
            "mirror_y": True,
            "translation_ft": {"x": r4(tr["t"][0]), "y": r4(tr["t"][1])},
            "matrix": [list(tr["m"][0]), list(tr["m"][1])],
            "inverse_matrix": [list(inv[0]), list(inv[1])],
            "formula": "target = matrix * package + translation_ft ; "
                       "package = inverse_matrix * (target - translation_ft)",
            "origin_from": ("outside faces of exterior walls with a known line" if lined else
                            "outside faces of exterior walls" if exterior else
                            "all walls (no exterior wall in this building)" if usable else "no walls"),
            "left_face_wall_ids": left,
            "top_face_wall_ids": top,
            "walls_bounded_without_thickness": unknown_thickness,
            "walls_with_unknown_line": unknown_line,
        })

        for w, (p1, p2), t_in, line, side, line_from in usable:
            q1, q2 = apply_transform(tr, *p1), apply_transform(tr, *p2)
            walls_out.append({
                "id": w.get("id"), "building_id": bid, "floor_id": w.get("floor_id"),
                "start": {"x_ft": r4(q1[0]), "y_ft": r4(q1[1])},
                "end": {"x_ft": r4(q2[0]), "y_ft": r4(q2[1])},
                "thickness_ft": r4(t_in / 12.0) if t_in else None,
                "thickness_in": t_in,
                "wall_line": line,
                "face_side": side,
                "wall_line_from": line_from,
                "side": w.get("side"), "status": w.get("status"),
                "bearing": w.get("bearing") if isinstance(w.get("bearing"), bool) else None,
            })
            if t_in is None:
                not_verified.append({"kind": "wall_thickness", "key": None, "record_ids": [w.get("id")],
                                     "reason": null_reason(w, "thickness_in")})
        if unknown_line:
            any_unknown = True
            not_verified.append({"kind": "wall_line_position", "key": None, "record_ids": unknown_line,
                                 "reason": "the package does not say whether these walls' points are on the "
                                           "centreline or on a face; exported with wall_line 'unknown'"})

    reason = None
    if not walls_out:
        reason = "structure-only visit: no walls were captured" if floorplan.get("_visit_mode") == "structure_only" \
            else "the package has no floorplan.json" if floorplan.get("_missing") \
            else "the package has no walls with usable start and end points"
    return buildings_out, walls_out, reason, transforms, any_unknown


# ---------------------------------------------------------------------------------------------------------------------
# (a2) Tape checks

COMPASS_WORDS = re.compile(r"\b(north|south)[\s-]*(east|west)\b", re.IGNORECASE)
COMPASS_SHORT = re.compile(r"\b(NE|NW|SE|SW)\b")
NOT_OUTSIDE = re.compile(r"\b(inside|interior|inner)\b", re.IGNORECASE)


def corner_from_text(text, building_id):
    """'South-west outside corner' -> 'B-1.SW'. Only when the words clearly name ONE compass corner of the outside
    of the building (the word 'corner', no 'inside'); otherwise None."""
    if not (isinstance(text, str) and isinstance(building_id, str) and "corner" in text.lower()):
        return None
    if NOT_OUTSIDE.search(text):
        return None
    found = {(m.group(1)[0] + m.group(2)[0]).upper() for m in COMPASS_WORDS.finditer(text)}
    found |= set(COMPASS_SHORT.findall(text))
    return f"{building_id}.{found.pop()}" if len(found) == 1 else None


def export_tape_checks(measurements):
    out = []
    for m in records(measurements, "measurements"):
        if m.get("kind") != "tape_check":
            continue
        bid = m.get("building_id") if isinstance(m.get("building_id"), str) else None
        entry = {"id": m.get("id"), "building_id": bid}
        for end in ("from", "to"):
            recorded = m.get(f"{end}_corner")
            if isinstance(recorded, str) and CORNER.match(recorded):
                corner, source = recorded, "picked_on_plan"
            else:
                corner = corner_from_text(m.get(end), bid)
                source = "parsed_from_text" if corner else None
            entry[f"{end}_corner"] = corner
            entry[f"{end}_corner_source"] = source
            entry[f"{end}_text"] = None if source == "picked_on_plan" else text_or_none(m.get(end))
        entry["length_ft"] = m.get("length_ft") if is_number(m.get("length_ft")) else None
        entry["wall_id"] = m.get("wall_id") if isinstance(m.get("wall_id"), str) else None
        out.append(entry)
    return out


# ---------------------------------------------------------------------------------------------------------------------
# (b) Framing

def transform_for(transforms, building_id):
    return transforms.get(building_id) or make_transform()


def page_direction(direction):
    """'x' / 'y' stay; a number of degrees counter-clockwise from package x becomes degrees from +x toward +y,
    clockwise on the page (the y mirror turns the sense around)."""
    if direction in ("x", "y"):
        return direction
    if is_number(direction):
        return r4((-float(direction)) % 360.0)
    return None


def export_framing(structure, framing_plan, transforms, walls_by_id, visit_id, not_verified):
    members = records(structure, "members")
    runs = records(framing_plan, "runs")
    runs_by_member = {}
    for r in runs:
        if isinstance(r.get("member_id"), str):
            runs_by_member.setdefault(r["member_id"], []).append(r)
    out = []

    def placement(run):
        """(shape, points, frame, placed, placed_reason) for one run."""
        bid = run.get("building_id") if isinstance(run.get("building_id"), str) else None
        frame = run.get("frame") if run.get("frame") in ("floorplan", "sketch") else None
        pts = [point_of(p) for p in as_list(run.get("points"))]
        if run.get("points") is not None and pts and all(pts):
            tr = transform_for(transforms, bid) if frame != "sketch" else make_transform()
            return ([{"x_ft": r4(x), "y_ft": r4(y)} for x, y in (apply_transform(tr, *p) for p in pts)],
                    frame, True, None)
        wid = run.get("wall_id")
        if run.get("kind") == "bearing_wall" and isinstance(wid, str) and wid in walls_by_id:
            w = walls_by_id[wid]
            return [dict(w["start"]), dict(w["end"])], "floorplan", True, None
        return None, frame, False, null_reason(run, "points") if "points" in as_dict(run.get("null_reasons")) \
            else "no position on the plan in the package"

    for m in members:
        typ = m.get("type")
        use = m.get("use") if m.get("use") in MEMBER_USES else USE_FROM_TYPE.get(typ)
        if m.get("use") in MEMBER_USES:
            use_source = "recorded"
        elif use:
            use_source = "from_member_type"
        else:
            use_source = None
        grade = text_or_none(m.get("species_grade"))
        base = {
            "id": m.get("id"), "type": typ,
            "use": use, "use_source": use_source,
            "use_reason": None if use else ("null in the package: " + null_reason(m, "use") if "use" in m
                                            else "not recorded by the app yet, and the member type does not say"),
            "nominal": m.get("nominal"), "width_in": m.get("width_in"), "depth_in": m.get("depth_in"),
            "plies": m.get("plies"), "spacing_in": m.get("spacing_in"), "span_ft": m.get("span_ft"),
            "direction": page_direction(m.get("direction")),
            "grade_stamp": grade,
            "grade_stamp_reason": None if grade else null_reason(m, "species_grade"),
            "condition": m.get("condition"),
            "member_floor_id": m.get("floor_id"),
        }
        if typ in ENDS_TYPES:
            ends = as_dict(m.get("ends")) if isinstance(m.get("ends"), dict) else None
            if ends is not None:
                base["ends"] = {k: ends.get(k) if isinstance(ends.get(k), str) else None for k in ("start", "end")}
                base["ends_reason"] = None
            else:
                base["ends"] = None
                base["ends_reason"] = "not recorded by the app yet"
        tail = {"method": m.get("method"), "photos": photo_ids(m)}
        my_runs = runs_by_member.get(m.get("id")) or [None]
        for run in my_runs:
            entry = dict(base)
            if run is None:
                entry.update({"run_id": None, "building_id": None, "floor_id": m.get("floor_id"),
                              "shape": TYPE_SHAPE.get(typ), "frame": None, "points": None, "position_method": None,
                              "bears_on_wall": None,
                              "placed": False, "placed_reason": "not drawn on the plan (no run in framing_plan.json)"})
            else:
                pts, frame, placed, why = placement(run)
                entry.update({"run_id": run.get("id"),
                              "building_id": run.get("building_id") if isinstance(run.get("building_id"), str)
                              else None,
                              "floor_id": run.get("floor_id"),
                              "shape": RUN_SHAPE.get(run.get("kind"), TYPE_SHAPE.get(typ)),
                              "frame": "walls" if frame == "floorplan" else frame,
                              "points": pts, "position_method": run.get("method"), "bears_on_wall": None,
                              "placed": placed, "placed_reason": why})
            entry.update(tail)
            out.append(entry)
            if not entry["placed"]:
                not_verified.append({"kind": "framing_position", "key": None,
                                     "record_ids": [x for x in (m.get("id"), entry["run_id"]) if x],
                                     "reason": entry["placed_reason"]})

    for run in runs:                                        # bearing walls: a run with no member
        if run.get("kind") != "bearing_wall":
            continue
        pts, frame, placed, why = placement(run)
        wid = run.get("wall_id") if isinstance(run.get("wall_id"), str) else None
        out.append({"id": run.get("id"), "type": "bearing_wall", "use": None, "use_source": None,
                    "use_reason": "a wall, not a member", "nominal": None, "width_in": None, "depth_in": None,
                    "plies": None, "spacing_in": None, "span_ft": None, "direction": None, "grade_stamp": None,
                    "grade_stamp_reason": "a wall, not a member", "condition": None, "member_floor_id": None,
                    "run_id": run.get("id"),
                    "building_id": run.get("building_id") if isinstance(run.get("building_id"), str) else None,
                    "floor_id": run.get("floor_id"), "shape": "line",
                    "frame": "walls" if frame == "floorplan" else frame, "points": pts,
                    "position_method": run.get("method"), "bears_on_wall": wid, "placed": placed, "placed_reason": why,
                    "method": run.get("method"), "photos": photo_ids(run)})
    return out


# ---------------------------------------------------------------------------------------------------------------------
# (c) Answers

def read_plangen_map(checklist):
    """[(item_id, file, list, field, path, hint)] in checklist order. Nothing here is hard-coded in the tool."""
    entries = []
    groups = [as_list(checklist.get("items"))]
    extras = checklist.get("extras")
    groups += [as_list(v) for v in extras.values()] if isinstance(extras, dict) else [as_list(extras)]
    for group in groups:
        for item in group:
            if not isinstance(item, dict):
                continue
            for m in as_list(item.get("plangen_map")):
                if not isinstance(m, dict):
                    continue
                record, field, path = m.get("record"), m.get("field"), m.get("path")
                if not (isinstance(record, str) and record.count(".") == 1 and isinstance(field, str) and field):
                    raise ExportError(f"checklist item {item.get('id')}: plangen_map entry needs "
                                      "record '<file>.<list>' and a field")
                if path is not None:
                    if not isinstance(path, str) or not path.strip():
                        raise ExportError(f"checklist item {item.get('id')}: path must be text or null")
                    if QUESTION_ID.search(path):
                        raise ExportError(f"checklist item {item.get('id')}: '{path}' looks like a question id; "
                                          "only field paths are exported")
                file_name, list_name = record.split(".")
                entries.append((item.get("id"), file_name, list_name, field, path, m.get("hint")))
    return entries


def evidence_note(recs, visit_id):
    ids = ", ".join(str(r.get("id")) for r in recs)
    photos = []
    for r in recs:
        for p in photo_ids(r):
            if p not in photos:
                photos.append(p)
    note = f"{ids}; photos {', '.join(photos) if photos else 'none'}; visit {visit_id}"
    for r in recs:
        if isinstance(r.get("carried_from_visit"), str):
            note += f"; {r.get('id')} carried from visit {r['carried_from_visit']}"
    return note


def answer_line(key, value, recs, visit_id, extra_note=None, chimney=None):
    note = evidence_note(recs, visit_id) + (f"; {extra_note}" if extra_note else "")
    line = {"step": STEP, "key": key, "status": "change", "value": value, "note": note, "who": WHO}
    if chimney is not None:
        line["chimney"] = chimney
    return line


def map_serves(text):
    """(value, note) for a chimney's `serves`: the app's pick-list word as it is; free text only when it clearly
    means one thing; otherwise 'unknown' with the words in the note (D-PG-6)."""
    if text in SERVES:
        return text, None
    t = text.lower()
    hits = set()
    if re.search(r"\b(not in use|abandoned|unused|disused|sealed|capped|no longer used)\b", t):
        hits.add("abandoned")
    if re.search(r"\b(furnace|water heater|boiler|stove|insert|appliance|heater)\b", t):
        hits.add("appliance")
    if re.search(r"\bfireplaces?\b", t) and "abandoned" not in hits:
        hits.add("fireplace_in_use")
    note = f"serves as recorded: '{text}'"
    if len(hits) == 1:
        return hits.pop(), note
    return "unknown", note


def plangen_chimney_ids(site_answers):
    """{chimney record id: plan generator chimney id} from the package's site answers, when an answer names a
    chimney record and a plan generator key or field path `chimneys[<id>]...`."""
    out = {}
    for a in records(site_answers, "answers"):
        ids = [e for e in as_list(a.get("element_ids")) if isinstance(e, str)]
        for k in ("field_path", "path", "key"):
            m = PLANGEN_CHIMNEY_KEY.search(a.get(k) or "") if isinstance(a.get(k), str) else None
            if m:
                for e in ids:
                    out.setdefault(e, m.group(1))
                break
    return out


def chimney_position(ch, transforms, walls_by_id, building_ids):
    """The chimney object for an answer line (D-PG-6): its point on the plan in the walls frame."""
    wid = ch.get("wall_id") if isinstance(ch.get("wall_id"), str) else None
    point = point_of(ch.get("plan_point"))
    if point:
        bid = ch.get("building_id") if isinstance(ch.get("building_id"), str) else \
            walls_by_id[wid]["building_id"] if wid in walls_by_id else \
            building_ids[0] if len(building_ids) == 1 else None
        x, y = apply_transform(transform_for(transforms, bid), *point)
        return {"id": None, "x_ft": r4(x), "y_ft": r4(y), "wall_id": wid, "position_from": "plan_point"}
    if wid in walls_by_id:
        w = walls_by_id[wid]
        return {"id": None, "x_ft": r4((w["start"]["x_ft"] + w["end"]["x_ft"]) / 2),
                "y_ft": r4((w["start"]["y_ft"] + w["end"]["y_ft"]) / 2), "wall_id": wid,
                "position_from": "wall_midpoint"}
    return {"id": None, "x_ft": None, "y_ft": None, "wall_id": wid, "position_from": None,
            "position_reason": "no point on the plan and no scanned wall to place it on" if not wid
            else "its wall is not in walls.json"}


def export_chimneys(map_fields, chimneys, chimney_ids, positions, visit_id, on_checklist, not_verified,
                    item_id="RF-3"):
    """Answer lines for every chimney. `map_fields`: [(field, path)] from plangen_map, in order."""
    answers = []
    paths = {f: p for f, p in map_fields}
    for ch in chimneys:
        pid = chimney_ids.get(ch.get("id"))
        chimney = None if pid else positions[ch.get("id")]

        def key(field):
            path = paths.get(field) or f"chimneys[].{field}"
            return path.replace("[]", f"[{pid}]") if pid else path

        def missing(field, reason=None):
            if field in ch or reason:
                not_verified.append({"kind": "answer", "key": key(field), "checklist_item": item_id,
                                     "source": f"structure.chimneys.{field}", "record_ids": [ch.get("id")],
                                     "reason": reason or null_reason(ch, field),
                                     **({"chimney": chimney} if chimney else {})})
            elif on_checklist:
                not_verified.append({"kind": "answer", "key": key(field), "checklist_item": item_id,
                                     "source": f"structure.chimneys.{field}", "record_ids": [ch.get("id")],
                                     "reason": "not recorded in this visit",
                                     **({"chimney": chimney} if chimney else {})})

        values = []                                         # (field, value, extra note)
        for field, _ in map_fields:
            if field in FOOTING_FIELDS:
                continue
            v = ch.get(field)
            if v is None:
                missing(field)
            elif field == "serves":
                if isinstance(v, str):
                    values.append((field, *map_serves(v)))
            else:
                values.append((field, v, None))
        for field, source, scale in (("plan_width_in", "plan_width_ft", 12), ("plan_depth_in", "plan_depth_ft", 12),
                                     ("height_above_roof_ft", "height_above_roof_ft", 1)):
            v = ch.get(source)
            if is_number(v):
                values.append((field, r4(v * scale), None))
            elif source in ch:
                missing(field, null_reason(ch, source))
        if ch.get("condition") in CHIMNEY_CONDITIONS:
            values.append(("condition", ch["condition"], None))
        elif "condition" in ch:
            missing("condition")
        footing = {f: ch.get(f) for f in FOOTING_FIELDS}
        if not any(f in paths for f in FOOTING_FIELDS):
            pass                                            # the checklist file maps no footing field
        elif all(is_number(v) for v in footing.values()):
            values += [(f, footing[f], None) for f in FOOTING_FIELDS]
        elif any(f in ch for f in FOOTING_FIELDS) or on_checklist:
            unknown = [f for f in FOOTING_FIELDS if not is_number(footing[f])]
            for f in FOOTING_FIELDS:
                if is_number(footing[f]):
                    missing(f, f"sent only with all three footing sizes; not known: {', '.join(unknown)}")
                elif f in ch:
                    missing(f)
                else:
                    missing(f, "not recorded in this visit")
        for field, value, extra in values:
            answers.append(answer_line(key(field), value, [ch], visit_id, extra, chimney))
    return answers


def export_answers(entries, package_files, visit_checklist, visit_id, not_verified, no_field_path, chimney_ctx):
    """`visit_checklist`: {item id: item} from the package's checklist.json, or None when that file is absent."""
    answers = []
    chimney_fields = [(f, p) for _, fn, ln, f, p, _ in entries if (fn, ln) == ("structure", "chimneys") and p]
    chimneys_done = False
    for item_id, file_name, list_name, field, path, hint in entries:
        recs = records(package_files.get(file_name), list_name)
        source = f"{file_name}.{list_name}.{field}"
        on_checklist = visit_checklist is not None and item_id in visit_checklist
        base = {"checklist_item": item_id, "source": source}

        def missing(record, key):
            """A field that is null (reason from the package) or absent (only reported if the item was asked)."""
            if field in record:
                not_verified.append({"kind": "answer", "key": key, **base, "record_ids": [record.get("id")],
                                     "reason": null_reason(record, field), **({"hint": hint} if hint else {})})
            elif on_checklist:
                not_verified.append({"kind": "answer", "key": key, **base, "record_ids": [record.get("id")],
                                     "reason": "not recorded in this visit", **({"hint": hint} if hint else {})})

        if path is None:                                    # words only, no field path: never an answer line
            for r in recs:
                if r.get(field) is None:
                    missing(r, None)
                else:
                    no_field_path.append({"hint": hint, **base, "record_id": r.get("id"), "value": r[field],
                                          "note": evidence_note([r], visit_id)})
            continue

        if (file_name, list_name) == ("structure", "chimneys"):
            if not chimneys_done:                           # every chimney field at once, chimney by chimney
                chimneys_done = True
                answers += export_chimneys(chimney_fields, recs, chimney_ctx["ids"], chimney_ctx["positions"],
                                           visit_id, on_checklist, not_verified, item_id)
            continue

        if "[]" in path:                                    # one answer per record, index = order in the package
            for index, r in enumerate(recs):
                key = path.replace("[]", f"[{index}]")
                if r.get(field) is None:
                    missing(r, key)
                else:
                    answers.append(answer_line(key, r[field], [r], visit_id))
            continue

        if not recs:                                        # one value for the project, but nothing to read it from
            if on_checklist:
                item = visit_checklist[item_id]
                reason = item.get("reason") if isinstance(item.get("reason"), str) and item.get("reason").strip() \
                    else f"no {list_name} record in this visit"
                not_verified.append({"kind": "answer", "key": path, **base, "record_ids": [], "reason": reason})
            continue

        have = [r for r in recs if r.get(field) is not None]
        for r in recs:
            if r.get(field) is None:
                missing(r, path)
        if not have:
            continue
        groups = []                                         # records grouped by equal value, in package order
        for r in have:
            for g in groups:
                if g[0] == r[field] and isinstance(g[0], bool) == isinstance(r[field], bool):
                    g[1].append(r)
                    break
            else:
                groups.append((r[field], [r]))
        if len(groups) == 1:
            answers.append(answer_line(path, groups[0][0], groups[0][1], visit_id))
        else:
            ids = [str(r.get("id")) for r in have]
            not_verified.append({"kind": "conflict", "key": path, **base, "record_ids": ids,
                                 "reason": "conflict: differs between " + " and ".join(ids),
                                 "values": [{"record_id": r.get("id"), "value": r[field],
                                             "note": evidence_note([r], visit_id)} for r in have]})
    return answers


# ---------------------------------------------------------------------------------------------------------------------
# Whole export

def build_export(package_dir, checklist_path=DEFAULT_CHECKLIST):
    """Returns {file name: text} for the output files."""
    if not os.path.isdir(package_dir):
        raise ExportError("the package folder does not exist")
    if not os.path.isfile(os.path.join(package_dir, "manifest.json")):
        raise ExportError("not a capture package: no manifest.json in the folder")
    manifest = load_json(os.path.join(package_dir, "manifest.json"), "manifest.json")
    if not isinstance(manifest, dict):
        raise ExportError("manifest.json is not a JSON object")
    checklist = load_json(checklist_path, "the checklist file")
    if not isinstance(checklist, dict):
        raise ExportError("the checklist file is not a JSON object")
    entries = read_plangen_map(checklist)
    entries += [(None, f, ln, fld, None, hint) for f, ln, fld, hint in NO_FIELD_PATH_YET]

    visit_id, project = manifest.get("visit_id"), manifest.get("project_number")
    visit_mode = manifest.get("visit_mode") or "full"
    files = {name: load_optional(package_dir, name + ".json")
             for name in sorted({e[1] for e in entries} | {"floorplan", "structure", "framing_plan", "measurements",
                                                           "site_answers"})}
    apply_plangen_fields(files, load_optional(package_dir, "plangen_fields.json"))
    floorplan = dict(files["floorplan"])
    floorplan["_visit_mode"] = visit_mode
    floorplan["_missing"] = not os.path.isfile(os.path.join(package_dir, "floorplan.json"))
    visit_checklist = None
    if os.path.isfile(os.path.join(package_dir, "checklist.json")):
        visit_checklist = {i.get("id"): i for i in as_list(load_optional(package_dir, "checklist.json").get("items"))
                           if isinstance(i, dict)}

    wall_nv, framing_nv, answer_nv, no_field_path = [], [], [], []
    tape_checks = export_tape_checks(files["measurements"])
    buildings, walls, walls_reason, transforms, any_unknown = export_walls(floorplan, wall_nv, tape_checks)
    walls_by_id = {w["id"]: w for w in walls if isinstance(w.get("id"), str)}
    framing = export_framing(files["structure"], files["framing_plan"], transforms, walls_by_id, visit_id, framing_nv)
    building_ids = [b["building_id"] for b in buildings if b["building_id"]] or \
        [b.get("id") for b in records(floorplan, "buildings") if isinstance(b.get("id"), str)]
    chimneys = records(files["structure"], "chimneys")
    chimney_ctx = {"ids": plangen_chimney_ids(files["site_answers"]),
                   "positions": {c.get("id"): chimney_position(c, transforms, walls_by_id, building_ids)
                                 for c in chimneys}}
    answers = export_answers(entries, files, visit_checklist, visit_id, answer_nv, no_field_path, chimney_ctx)
    head = {"visit_id": visit_id, "project_number": project, "visit_mode": visit_mode,
            "package_format_version": manifest.get("format_version"), "who": WHO}

    walls_doc = {
        "format": "site-capture-plangen-walls", **head,
        "units": "decimal feet",
        "axes": {"x": "left to right on the page (the package x axis)", "y": "down the page"},
        "origin": "per building: outside face of the left and top exterior walls of the plan as drawn",
        "wall_line": "per wall: 'centreline', 'face' (face_side 'left' or 'right' looking from start to end, as "
                     "seen on the plan) or 'unknown'",
        "north": "north_angle_deg is kept in each transform for reference only; the plan is not rotated",
        "assumptions": ([UNKNOWN_LINE_ASSUMPTION] if any_unknown else []) + [AXES_ASSUMPTION],
        "rounding_decimals": DECIMALS,
        "transform": buildings,
        "walls": walls,
        "walls_reason": walls_reason,
        "tape_checks": tape_checks,
    }
    framing_doc = {
        "format": "site-capture-plangen-framing", **head,
        "units": {"positions": "decimal feet, walls frame", "sizes": "decimal inches", "span": "decimal feet"},
        "direction": "'x' or 'y' (walls frame), or degrees from +x toward +y, clockwise on the page",
        "frame": "'walls' = the same transform as walls.json; 'sketch' = drawn on a grid with no scan, not to scale, "
                 "y mirrored only and NOT aligned with the walls",
        "members": framing,
    }
    nv_doc = {"format": "site-capture-plangen-not-verified", **head,
              "not_verified": answer_nv + wall_nv + framing_nv, "no_field_path": no_field_path}
    replaces = manifest.get("replaces") if isinstance(manifest.get("replaces"), str) else None
    export_manifest = {"project_number": project, "visit_id": visit_id, "replaces": replaces,
                       "visit_mode": visit_mode, "date": manifest.get("date")}

    return {
        "walls.json": json.dumps(walls_doc, indent=2, ensure_ascii=False) + "\n",
        "framing.json": json.dumps(framing_doc, indent=2, ensure_ascii=False) + "\n",
        "answers.jsonl": "".join(json.dumps(a, ensure_ascii=False) + "\n" for a in answers),
        "not_verified.json": json.dumps(nv_doc, indent=2, ensure_ascii=False) + "\n",
        "EXPORT_README.md": export_readme(head, export_manifest, buildings, walls, walls_reason, tape_checks,
                                          framing, answers, nv_doc, any_unknown),
        "manifest.json": json.dumps(export_manifest, indent=2, ensure_ascii=False) + "\n",
    }


def export_readme(head, export_manifest, buildings, walls, walls_reason, tape_checks, framing, answers, nv_doc,
                  any_unknown):
    lines = {w["wall_line"] for w in walls}
    placed = sum(1 for f in framing if f["placed"])
    out = [f"# Plan generator export for visit {head['visit_id']}", "",
           "Made by `tools/plangen_export/export.py` from the capture package (project "
           f"{head['project_number']}, visit mode `{head['visit_mode']}`"
           + (f", replaces visit {export_manifest['replaces']}" if export_manifest["replaces"] else "")
           + "). This folder holds no names, addresses or GPS positions. Full description: `docs/PLANGEN_HANDOFF.md` "
           "in the Site Capture repository.", "",
           "## Files", "",
           f"- `walls.json`: {len(walls)} wall(s) and {len(tape_checks)} tape check(s). Decimal feet, x left to right, "
           "y down the page, origin at the outside face of the left and top walls of the plan as drawn. Each wall "
           "has start/end, thickness and `wall_line` (centreline, face or unknown).",
           f"- `framing.json`: {len(framing)} framing entr{'y' if len(framing) == 1 else 'ies'}, {placed} placed on "
           "the plan, in the same frame as the walls.",
           f"- `answers.jsonl`: {len(answers)} line(s), one per captured fact that has a plan generator field path.",
           f"- `not_verified.json`: {len(nv_doc['not_verified'])} fact(s) not verified (null with the reason, "
           f"values that conflict, positions not known), and {len(nv_doc['no_field_path'])} captured value(s) with "
           "no field path yet.",
           "- `manifest.json`: project number, visit id, the visit it replaces (or null), visit mode and date. "
           "Written last: the folder is complete only when it is there.",
           "", "## Transform used for the walls", ""]
    if walls_reason:
        out += [f"No walls were exported: {walls_reason}.", ""]
    for b in buildings:
        t = b["translation_ft"]
        out.append(f"### Building {b['building_id']} ({b['wall_count']} wall(s))")
        out.append("")
        if not b["wall_count"]:
            out += ["No walls for this building, so no transform was needed.", ""]
            continue
        n = b["north"]
        out.append("1. Rotation: none. The plan keeps the package x axis left to right. "
                   + (f"North is at {n['north_angle_deg']} degrees from x (for reference only)."
                      if n["north_angle_deg"] is not None else f"North is not known (\"{n['reason']}\")."))
        out.append("2. Mirror: y is flipped, so y grows down the page.")
        out.append(f"3. Move: +{t['x']} ft in x and +{t['y']} ft in y, so that the outside faces sit on x = 0 and "
                   f"y = 0. Origin taken from: {b['origin_from']}. Left face from wall(s) "
                   f"{', '.join(map(str, b['left_face_wall_ids'])) or 'none'}; top face from wall(s) "
                   f"{', '.join(map(str, b['top_face_wall_ids'])) or 'none'}.".replace("+-", "-"))
        if b["walls_bounded_without_thickness"]:
            out.append("   Wall(s) with unknown thickness were bounded by their line only: "
                       f"{', '.join(map(str, b['walls_bounded_without_thickness']))}.")
        if b["walls_with_unknown_line"]:
            out.append("   Wall(s) whose line (centreline or face) is unknown, treated as centreline for the origin "
                       f"only: {', '.join(map(str, b['walls_with_unknown_line']))}.")
        m, i = b["matrix"], b["inverse_matrix"]
        out += ["", "As one formula (same for every floor of this building):", "",
                f"    X = {m[0][0]}*x + {m[0][1]}*y + {t['x']}", f"    Y = {m[1][0]}*x + {m[1][1]}*y + {t['y']}", "",
                "and back to package coordinates:", "",
                f"    x = {i[0][0]}*(X - {t['x']}) + {i[0][1]}*(Y - {t['y']})",
                f"    y = {i[1][0]}*(X - {t['x']}) + {i[1][1]}*(Y - {t['y']})", ""]
    out += ["## Assumptions and what is not known yet", ""]
    if any_unknown:
        out.append(f"- {UNKNOWN_LINE_ASSUMPTION}")
    out += [f"- {AXES_ASSUMPTION}",
            "- Wall lines in this package: " + ", ".join(sorted(lines)) + "." if lines else "- No walls.",
            "- Tape-check corners: picked on the plan when the app recorded them; otherwise read from the engineer's "
            "words only when they clearly name one compass corner of the outside (`B-1.SW`); otherwise null with the "
            "words in `from_text` / `to_text`.",
            "- Framing `use`: recorded by the app, or taken from the member type (rafter = roof, ceiling joist = "
            "ceiling, joist = floor), otherwise null with the reason. `ends` of beams, girders and headers: as "
            "recorded, otherwise null with the reason.",
            "- The outside face of a wall is found from its outline (along the wall's own normal, so angled walls are "
            "handled). The pointed tip where two angled walls meet is not added.",
            f"- Numbers are rounded to {DECIMALS} decimals (`thickness_in` and member sizes are copied unrounded).",
            "", "## Answers", "",
            "- Keys come only from `plangen_map` in the checklist file, plus the chimney fields agreed with the plan "
            "generator (plan_width_in, plan_depth_in, height_above_roof_ft, condition). No question ids are written.",
            "- Values are in Site Capture's own words (for example `df_l`), not translated.",
            "- Chimneys: `chimneys[<id>].<field>` when the plan generator's chimney id is known; otherwise "
            "`chimneys[].<field>` with a `chimney` object giving its position in the walls frame "
            "(`position_from`: `plan_point` or `wall_midpoint`). Footing length, width and depth are sent together "
            "or not at all.",
            "- One value per project but several records: equal values make one line naming every record; different "
            "values make no line and are listed as a conflict in `not_verified.json`.",
            "- `step` is always 1 and `status` always `change`, even when the value matches the plan.", ""]
    return "\n".join(out)


def main(argv=None):
    ap = argparse.ArgumentParser(description="Export a capture package in the plan generator's conventions.")
    ap.add_argument("package", help="package folder (the one holding manifest.json)")
    ap.add_argument("--out", required=True, help="folder to write to (made if missing)")
    ap.add_argument("--checklist", default=DEFAULT_CHECKLIST, help="checklist file holding plangen_map")
    ap.add_argument("--check", action="store_true", help="write nothing; fail if --out differs from a fresh export")
    args = ap.parse_args(argv)
    try:
        outputs = build_export(args.package, args.checklist)
    except ExportError as e:
        print(f"plangen_export: {e}", file=sys.stderr)
        return 2
    if args.check:
        stale = []
        for name in OUTPUT_FILES:
            try:
                with open(os.path.join(args.out, name), encoding="utf-8") as f:
                    if f.read() != outputs[name]:
                        stale.append(name)
            except OSError:
                stale.append(name)
        if stale:
            print(f"plangen_export: out of date: {', '.join(stale)}. Run without --check to refresh.",
                  file=sys.stderr)
            return 1
        print(f"plangen_export: {args.out} is up to date")
        return 0
    os.makedirs(args.out, exist_ok=True)
    for name in OUTPUT_FILES:
        with open(os.path.join(args.out, name), "w", encoding="utf-8", newline="\n") as f:
            f.write(outputs[name])
    print(f"plangen_export: wrote {', '.join(OUTPUT_FILES)} to {args.out}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
