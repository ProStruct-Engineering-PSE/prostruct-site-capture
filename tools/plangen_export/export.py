#!/usr/bin/env python3
"""Export one capture package in the plan generator's conventions.

    python3 tools/plangen_export/export.py <package folder> --out <folder>
        [--checklist shared/checklists/standard-v0.1.json] [--check]

Writes four files (see tools/plangen_export/README.md):
  walls.json         walls as centreline start/end + thickness, decimal feet, x east, y south,
                     origin at the outside face of the west and north walls, with the transform used
  answers.jsonl      one line per captured fact that has a plan generator field path (`plangen_map`
                     in the checklist file)
  not_verified.json  facts that are null (with the reason), conflicts, and captured values that have
                     no field path yet
  EXPORT_README.md   what was done for this package, in plain English

Python standard library only. Reads local files only. The output depends only on the package and the
checklist file (no clock, no machine names), so `--check` can compare it with a stored copy.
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
OUTPUT_FILES = ("walls.json", "answers.jsonl", "not_verified.json", "EXPORT_README.md")
DEFAULT_CHECKLIST = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "shared",
                                 "checklists", "standard-v0.1.json")
# A plan generator question id ("stage1:Q5", "Q3"). Those are never written as a key by this tool.
QUESTION_ID = re.compile(r"(^|:)Q\d+$|^stage\d+:", re.IGNORECASE)

# Quarter turns, counter-clockwise, as whole-number matrices [[a, b], [c, d]]: x' = a*x + b*y, y' = c*x + d*y.
QUARTER_TURNS = {0: ((1, 0), (0, 1)), 1: ((0, -1), (1, 0)), 2: ((-1, 0), (0, -1)), 3: ((0, 1), (-1, 0))}

WALL_LINE_ASSUMPTION = (
    "The package does not say whether a wall's start/end points are on its centreline or on one face "
    "(a wall scanned from both sides is placed on its centreline, a wall seen from one side on that face; "
    "see question Q-13). This export ASSUMES every start/end is the centreline. If a wall was in fact stored "
    "on a face, its line and the origin are off by half that wall's thickness.")
AXES_ASSUMPTION = (
    "The package frame is taken as: y is a quarter turn counter-clockwise from x when seen from above "
    "(the same sense in which north_angle_deg is measured).")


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


# ---------------------------------------------------------------------------------------------------------------------
# (a) Walls

def rotation_for_north(north_angle_deg):
    """Quarter turns (counter-clockwise) that bring north closest to page-up, and what is left over.

    `north_angle_deg` is the angle from the package x axis to true north, counter-clockwise. "Up" is the package
    +y direction (90 degrees) before the y mirror. Returns (k, leftover): rotate by k*90 degrees; afterwards true
    north points `leftover` degrees clockwise from page-up (negative = counter-clockwise), -45 <= leftover < 45.
    """
    d = 90.0 - float(north_angle_deg)
    k = math.floor(d / 90.0 + 0.5)
    return k % 4, d - 90.0 * k


def make_transform(k, tx=0.0, ty=0.0):
    """target = M * package + T, where M = (mirror y) after (k quarter turns)."""
    (a, b), (c, d) = QUARTER_TURNS[k % 4]
    return {"m": ((a, b), (-c, -d)), "t": (tx, ty)}


def apply_transform(tr, x, y):
    (a, b), (c, d) = tr["m"]
    return a * x + b * y + tr["t"][0], c * x + d * y + tr["t"][1]


def inverse_matrix(m):
    """M is a quarter turn followed by a mirror, so its inverse is its transpose."""
    (a, b), (c, d) = m
    return ((a, c), (b, d))


def apply_inverse(tr, x, y):
    (a, b), (c, d) = inverse_matrix(tr["m"])
    u, v = x - tr["t"][0], y - tr["t"][1]
    return a * u + b * v, c * u + d * v


def wall_points(wall):
    """((x1, y1), (x2, y2)) in package feet, or None when a point is missing or not a number."""
    pts = []
    for key in ("start", "end"):
        p = as_dict(wall.get(key))
        if not (is_number(p.get("x_ft")) and is_number(p.get("y_ft"))):
            return None
        pts.append((float(p["x_ft"]), float(p["y_ft"])))
    return tuple(pts)


def wall_outline(p1, p2, thickness_ft):
    """The four corners of the wall's outline: the centreline moved half the thickness to each side.

    Works for a wall at any angle (the corners are found along the wall's normal, not along the axes). With no
    thickness the outline is the centreline itself.
    """
    half = (thickness_ft or 0.0) / 2.0
    dx, dy = p2[0] - p1[0], p2[1] - p1[1]
    length = math.hypot(dx, dy)
    if length < EPS or half == 0:
        return [p1, p2]
    nx, ny = -dy / length * half, dx / length * half
    return [(p1[0] + nx, p1[1] + ny), (p1[0] - nx, p1[1] - ny), (p2[0] + nx, p2[1] + ny), (p2[0] - nx, p2[1] - ny)]


def export_walls(floorplan, not_verified):
    """Returns (buildings, walls, reason_when_empty)."""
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

    buildings_out, walls_out = [], []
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
            usable.append((w, pts, t_in if is_number(t_in) and t_in > 0 else None))

        # 1. Rotation
        north = b.get("north_angle_deg")
        if is_number(north):
            k, leftover = rotation_for_north(north)
            north_block = {"known": True, "north_angle_deg": north, "rotation_deg_ccw": 90 * k,
                           "north_after_deg_clockwise_from_up": r4(leftover)}
        else:
            k = 0
            reason = (null_reason(b, "north_angle_deg") if "north_angle_deg" in b
                      else "not recorded in this visit")
            north_block = {"known": False, "north_angle_deg": None, "rotation_deg_ccw": 0,
                           "north_after_deg_clockwise_from_up": None, "reason": reason}
            if usable:
                not_verified.append({"kind": "north_direction", "key": None, "record_ids": [bid],
                                     "reason": reason,
                                     "effect": "no rotation applied; x is NOT known to be east for this building"})

        # 2. Mirror y (part of the matrix), 3. translation from the outside faces of the exterior walls
        tr = make_transform(k)
        exterior = [u for u in usable if u[0].get("side") == "exterior"]
        basis = exterior or usable
        west, north_walls = [], []
        if basis:
            boxes = []
            for w, (p1, p2), t_in in basis:
                q1, q2 = apply_transform(tr, *p1), apply_transform(tr, *p2)
                corners = wall_outline(q1, q2, t_in / 12.0 if t_in else None)
                boxes.append((w.get("id"), min(c[0] for c in corners), min(c[1] for c in corners)))
            min_x, min_y = min(bx[1] for bx in boxes), min(bx[2] for bx in boxes)
            tr = make_transform(k, -min_x, -min_y)
            west = [bx[0] for bx in boxes if bx[1] - min_x < EPS]
            north_walls = [bx[0] for bx in boxes if bx[2] - min_y < EPS]

        unknown_thickness = [w.get("id") for w, _, t in basis if t is None]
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
            "origin_from": ("outside faces of exterior walls" if exterior else
                            "all walls (no exterior wall in this building)" if usable else "no walls"),
            "west_face_wall_ids": west,
            "north_face_wall_ids": north_walls,
            "walls_bounded_without_thickness": unknown_thickness,
        })

        for w, (p1, p2), t_in in usable:
            q1, q2 = apply_transform(tr, *p1), apply_transform(tr, *p2)
            walls_out.append({
                "id": w.get("id"), "building_id": bid, "floor_id": w.get("floor_id"),
                "start": {"x_ft": r4(q1[0]), "y_ft": r4(q1[1])},
                "end": {"x_ft": r4(q2[0]), "y_ft": r4(q2[1])},
                "thickness_ft": r4(t_in / 12.0) if t_in else None,
                "thickness_in": t_in,
                "side": w.get("side"), "status": w.get("status"),
            })
            if t_in is None:
                not_verified.append({"kind": "wall_thickness", "key": None, "record_ids": [w.get("id")],
                                     "reason": null_reason(w, "thickness_in")})
        if usable:
            not_verified.append({"kind": "wall_line_position", "key": None, "record_ids": [bid],
                                 "reason": "the package does not say whether wall points are on the centreline or "
                                           "on a face; exported as centrelines (assumption)"})

    reason = None
    if not walls_out:
        reason = "structure-only visit: no walls were captured" if floorplan.get("_visit_mode") == "structure_only" \
            else "the package has no floorplan.json" if floorplan.get("_missing") \
            else "the package has no walls with usable start and end points"
    return buildings_out, walls_out, reason


# ---------------------------------------------------------------------------------------------------------------------
# (b) Answers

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


def evidence_note(records, visit_id):
    ids = ", ".join(str(r.get("id")) for r in records)
    photos = []
    for r in records:
        for p in as_list(r.get("photos")):
            if isinstance(p, str) and p not in photos:
                photos.append(p)
    note = f"{ids}; photos {', '.join(photos) if photos else 'none'}; visit {visit_id}"
    for r in records:
        if isinstance(r.get("carried_from_visit"), str):
            note += f"; {r.get('id')} carried from visit {r['carried_from_visit']}"
    return note


def answer_line(key, value, records, visit_id):
    return {"step": STEP, "key": key, "status": "change", "value": value,
            "note": evidence_note(records, visit_id), "who": WHO}


def export_answers(entries, package_files, visit_checklist, visit_id, not_verified, no_field_path):
    """`visit_checklist`: {item id: item} from the package's checklist.json, or None when that file is absent."""
    answers = []
    for item_id, file_name, list_name, field, path, hint in entries:
        records = [r for r in as_list(as_dict(package_files.get(file_name)).get(list_name)) if isinstance(r, dict)]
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
            for r in records:
                if r.get(field) is None:
                    missing(r, None)
                else:
                    no_field_path.append({"hint": hint, **base, "record_id": r.get("id"), "value": r[field],
                                          "note": evidence_note([r], visit_id)})
            continue

        if "[]" in path:                                    # one answer per record, index = order in the package
            for index, r in enumerate(records):
                key = path.replace("[]", f"[{index}]")
                if r.get(field) is None:
                    missing(r, key)
                else:
                    answers.append(answer_line(key, r[field], [r], visit_id))
            continue

        if not records:                                     # one value for the project, but nothing to read it from
            if on_checklist:
                item = visit_checklist[item_id]
                reason = item.get("reason") if isinstance(item.get("reason"), str) and item.get("reason").strip() \
                    else f"no {list_name} record in this visit"
                not_verified.append({"kind": "answer", "key": path, **base, "record_ids": [], "reason": reason})
            continue

        have = [r for r in records if r.get(field) is not None]
        for r in records:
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
    """Returns {file name: text} for the four output files."""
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

    visit_id, project = manifest.get("visit_id"), manifest.get("project_number")
    visit_mode = manifest.get("visit_mode") or "full"
    files = {name: load_optional(package_dir, name + ".json")
             for name in sorted({e[1] for e in entries} | {"floorplan"})}
    floorplan = dict(files["floorplan"])
    floorplan["_visit_mode"] = visit_mode
    floorplan["_missing"] = not os.path.isfile(os.path.join(package_dir, "floorplan.json"))
    visit_checklist = None
    if os.path.isfile(os.path.join(package_dir, "checklist.json")):
        visit_checklist = {i.get("id"): i for i in as_list(load_optional(package_dir, "checklist.json").get("items"))
                           if isinstance(i, dict)}

    wall_nv, answer_nv, no_field_path = [], [], []
    buildings, walls, walls_reason = export_walls(floorplan, wall_nv)
    answers = export_answers(entries, files, visit_checklist, visit_id, answer_nv, no_field_path)
    head = {"visit_id": visit_id, "project_number": project, "visit_mode": visit_mode,
            "package_format_version": manifest.get("format_version"), "who": WHO}

    walls_doc = {
        "format": "site-capture-plangen-walls", **head,
        "units": "decimal feet",
        "axes": {"x": "east (page right)", "y": "south (page down)"},
        "origin": "per building: outside face of the westmost and northmost exterior walls",
        "wall_line": "start/end are the wall centreline; thickness is centred on it",
        "assumptions": [WALL_LINE_ASSUMPTION, AXES_ASSUMPTION],
        "rounding_decimals": DECIMALS,
        "transform": buildings,
        "walls": walls,
        "walls_reason": walls_reason,
    }
    nv_doc = {"format": "site-capture-plangen-not-verified", **head,
              "not_verified": answer_nv + wall_nv, "no_field_path": no_field_path}

    return {
        "walls.json": json.dumps(walls_doc, indent=2, ensure_ascii=False) + "\n",
        "answers.jsonl": "".join(json.dumps(a, ensure_ascii=False) + "\n" for a in answers),
        "not_verified.json": json.dumps(nv_doc, indent=2, ensure_ascii=False) + "\n",
        "EXPORT_README.md": export_readme(head, buildings, walls, walls_reason, answers, nv_doc),
    }


def export_readme(head, buildings, walls, walls_reason, answers, nv_doc):
    out = [f"# Plan generator export for visit {head['visit_id']}", "",
           "Made by `tools/plangen_export/export.py` from the capture package (project "
           f"{head['project_number']}, visit mode `{head['visit_mode']}`). Made-up or real, this folder holds no "
           "names, addresses or GPS positions.", "",
           "## Files", "",
           f"- `walls.json`: {len(walls)} wall(s). Decimal feet, x east, y south, origin at the outside face of the "
           "west and north walls. Each wall is its centreline start/end plus thickness.",
           f"- `answers.jsonl`: {len(answers)} line(s), one per captured fact that has a plan generator field path.",
           f"- `not_verified.json`: {len(nv_doc['not_verified'])} fact(s) not verified (null with the reason, "
           f"or values that conflict), and {len(nv_doc['no_field_path'])} captured value(s) with no field path yet.",
           "", "## Transform used for the walls", ""]
    if walls_reason:
        out += [f"No walls were exported: {walls_reason}.", ""]
    for b in buildings:
        n, t = b["north"], b["translation_ft"]
        out.append(f"### Building {b['building_id']} ({b['wall_count']} wall(s))")
        out.append("")
        if not b["wall_count"]:
            out += ["No walls for this building, so no transform was needed.", ""]
            continue
        if n["known"]:
            left = n["north_after_deg_clockwise_from_up"]
            side = "exactly up the page" if left == 0 else \
                f"{abs(left)} degrees {'clockwise' if left > 0 else 'counter-clockwise'} from up the page"
            out.append(f"1. Rotation: {n['rotation_deg_ccw']} degrees counter-clockwise (north in the package is at "
                       f"{n['north_angle_deg']} degrees from its x axis). Only whole quarter turns are used, so the "
                       f"plan is not skewed; after it, true north points {side}.")
        else:
            out.append(f"1. Rotation: none. North is NOT known for this building (package reason: \"{n['reason']}\"),"
                       " so x is not known to be east. Listed in `not_verified.json`.")
        out.append("2. Mirror: y is flipped, so y grows down the page (south).")
        out.append(f"3. Move: +{t['x']} ft in x and +{t['y']} ft in y, so that the outside faces sit on x = 0 and "
                   f"y = 0. Origin taken from: {b['origin_from']}. West face from wall(s) "
                   f"{', '.join(map(str, b['west_face_wall_ids'])) or 'none'}; north face from wall(s) "
                   f"{', '.join(map(str, b['north_face_wall_ids'])) or 'none'}.".replace("+-", "-"))
        if b["walls_bounded_without_thickness"]:
            out.append("   Wall(s) with unknown thickness were bounded by their centreline only: "
                       f"{', '.join(map(str, b['walls_bounded_without_thickness']))}.")
        m, i = b["matrix"], b["inverse_matrix"]
        out += ["", "As one formula (same for every floor of this building):", "",
                f"    X = {m[0][0]}*x + {m[0][1]}*y + {t['x']}", f"    Y = {m[1][0]}*x + {m[1][1]}*y + {t['y']}", "",
                "and back to package coordinates:", "",
                f"    x = {i[0][0]}*(X - {t['x']}) + {i[0][1]}*(Y - {t['y']})",
                f"    y = {i[1][0]}*(X - {t['x']}) + {i[1][1]}*(Y - {t['y']})", ""]
    out += ["## Assumptions", "", f"- {WALL_LINE_ASSUMPTION}", f"- {AXES_ASSUMPTION}",
            "- The outside face of a wall is found from its outline (centreline moved half the thickness to each "
            "side, along the wall's own normal, so angled walls are handled). The pointed tip where two angled "
            "walls meet is not added.",
            f"- Numbers are rounded to {DECIMALS} decimals (`thickness_in` is copied unrounded).", "",
            "## Answers", "",
            "- Keys come only from `plangen_map` in the checklist file. No question ids are written.",
            "- Values are in Site Capture's own words (for example `df_l`), not translated.",
            "- `chimneys[n]`: n is the chimney's place in the package, starting at 0.",
            "- One value per project but several records: equal values make one line naming every record; different "
            "values make no line and are listed as a conflict in `not_verified.json`.",
            "- `step` is always 1.", ""]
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
