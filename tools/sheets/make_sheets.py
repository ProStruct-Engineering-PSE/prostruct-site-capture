#!/usr/bin/env python3
"""Draw draft existing-conditions sheets from one capture package.

    python3 tools/sheets/make_sheets.py <package folder> --out <folder> [--check]

Writes (see tools/sheets/README.md):
  E-1_<floor>.svg       existing floor plan, one per floor
  E-2_foundation.svg    foundation plan
  E-3_<floor>.svg       framing plan, one per floor that has framing (and E-3_<floor>_sketch.svg when a floor has
                        runs on the scanned plan AND runs on the not-to-scale sketch)
  N-1_not-verified.svg  everything in the package that is not verified, with its reason (N-2, N-3 ... when long)
  <sheet>_notes.svg     only when a sheet's side column is too short for its notes
  sheets.pdf            the same sheets, one per page
  sheets_index.json     the sheet list with counts of what was drawn and what is unknown

Sheet size: 17 x 11 in, landscape. One sheet unit is one point (1/72 in); x runs right, y runs DOWN the sheet.
The plan itself is drawn in the package's own frame with plan x to the right and plan y UP the page, the same
way round as the app's plan preview.

Nothing is guessed: a null value is drawn as "?" and listed with the package's reason; a framing member without a
recorded position is listed under "Not placed on the plan", never drawn.

Python standard library only. Reads local files only. The output depends only on the package (no clock, no
machine names, fixed number formatting, uncompressed PDF), so `--check` can compare it with a stored copy.
Exit code: 0 done, 1 `--check` found a difference, 2 the package could not be read.
"""
import argparse
import json
import math
import os
import re
import sys

TOOL = "site-capture-sheets"
SHEET_W, SHEET_H = 1224.0, 792.0  # 17 x 11 in at 72 points per inch
SHEET_SIZE_TEXT = "17 x 11 in"
MARGIN = 24.0
COL_W = 270.0  # one text column of the side panel
TITLE_H = 132.0
PAD = 70.0  # room around the plan for dimension lines and labels
BUILDING_GAP = 90.0
DRAFT_TEXT = "DRAFT from Site Capture, not for construction"
SKETCH_LEGEND = ("Sketch grid: x to the right, y up the page. Positions and lengths on this sheet show the "
                 "arrangement only. Light dotted outlines: rooms the engineer sketched for orientation.")
SKETCH_STAMP = "SKETCH, NOT TO SCALE: positions are the engineer's sketch, not measured"
# Standard architectural scales, largest first: (text, sheet points per foot).
SCALES = (('1/4" = 1\'-0"', 18.0), ('3/16" = 1\'-0"', 13.5), ('1/8" = 1\'-0"', 9.0), ('1/16" = 1\'-0"', 4.5))
NOT_TO_SCALE_SKETCH = "NOT TO SCALE (sketch)"
NOT_TO_SCALE_FIT = "NOT TO SCALE (reduced to fit the sheet)"
LAYERS = ("frame", "outline", "walls", "framing", "dims", "text", "panel", "title")
EPS = 1e-9
TOUCH_FT = 0.25  # wall ends closer than this are taken as meeting (room outline only)

AREA_KINDS = ("joists", "ceiling_joists", "rafters")
LINE_KINDS = ("beam", "girder", "header")
KIND_WORD = {"joists": "JOISTS", "ceiling_joists": "CLG JOISTS", "rafters": "RAFTERS", "beam": "BM",
             "girder": "GIR", "header": "HDR", "post": "POST", "bearing_wall": "BRG WALL", "stud": "STUD"}
# structure.members[].type -> the framing_plan run kind it is drawn as.
TYPE_KIND = {"joist": "joists", "ceiling_joist": "ceiling_joists", "rafter": "rafters", "beam": "beam",
             "header": "header", "girder": "girder", "post": "post", "stud": "stud"}
FOUNDATION_KINDS = ("girder", "post")

WALL_LINE_NOTE = ("The package does not say whether a wall's stored line is its centreline or one face (open "
                  "questions Q-EXP-2 and Q-13). A written dimension can differ from a face-to-face tape by up to "
                  "one wall thickness.")
DIMENSION_LEGEND = ("Dimensions are between the stored wall line ends (see package), scan accuracy not "
                    "field-verified.")
AXES_LEGEND = "Plan x runs to the right, plan y runs up the page (as in the app's plan preview)."


ANY = object()  # "every building" in Package.walls_on (a building id can itself be missing, i.e. None)


class SheetError(Exception):
    """The package cannot be read. Shown to the user; exit code 2."""


# ---------------------------------------------------------------------------------------------------------------------
# Small helpers

def is_number(v):
    return isinstance(v, (int, float)) and not isinstance(v, bool) and math.isfinite(v)


def as_list(v):
    return v if isinstance(v, list) else []


def as_dict(v):
    return v if isinstance(v, dict) else {}


def records(doc, key):
    """The dict entries of a list in a package file; anything else is skipped."""
    return [r for r in as_list(as_dict(doc).get(key)) if isinstance(r, dict)]


def null_reason(record, field):
    r = as_dict(as_dict(record).get("null_reasons")).get(field)
    return r if isinstance(r, str) and r.strip() else None


def reason_or_none_given(record, field):
    return null_reason(record, field) or "no reason given in the package"


def fnum(v):
    """Fixed number text for the output files: two decimals, no trailing zeros, never -0."""
    s = "%.2f" % v
    s = s.rstrip("0").rstrip(".")
    return "0" if s in ("-0", "") else s


def plain_number(v):
    if not is_number(v):
        return "?"
    return str(int(v)) if float(v).is_integer() else fnum(v)


def _fraction(n, d):
    while n % 2 == 0 and d > 1:
        n //= 2
        d //= 2
    return f"{n}/{d}"


def feet_inches(ft):
    """Decimal feet as feet-inches to the nearest 1/8 in: 12.1 -> 12'-1 1/4". Not a number -> "?"."""
    if not is_number(ft):
        return "?"
    eighths = int(math.floor(abs(ft) * 96 + 0.5 + 1e-9))
    feet, rest = divmod(eighths, 96)
    inches, frac = divmod(rest, 8)
    text = f"{feet}'-{inches}"
    if frac:
        text += " " + _fraction(frac, 8)
    return ("-" if ft < 0 and eighths else "") + text + '"'


def inches_text(v):
    """Inches as written on a drawing: 3.5 -> 3 1/2", 0.5 -> 1/2". Values off the 1/16 grid stay decimal."""
    if not is_number(v):
        return "?"
    x = abs(v) * 16
    if abs(x - round(x)) > 1e-6:
        return fnum(v) + '"'
    whole, frac = divmod(int(round(x)), 16)
    if frac and whole:
        text = f"{whole} {_fraction(frac, 16)}"
    elif frac:
        text = _fraction(frac, 16)
    else:
        text = str(whole)
    return ("-" if v < 0 and x else "") + text + '"'


def slug(text):
    s = re.sub(r"[^A-Za-z0-9_-]+", "-", str(text)).strip("-")
    return s or "unnamed"


_REPLACE = {"\u2018": "'", "\u2019": "'", "\u201c": '"', "\u201d": '"', "\u2013": "-", "\u2014": "-",
            "\u2026": "...", "\u2032": "'", "\u2033": '"', "\u2022": "*", "\u2192": "->", "\u2264": "<=",
            "\u2265": ">=", "\u00a0": " ", "\t": " ", "\n": " ", "\r": " "}


def clean_text(value):
    """Text safe for both back-ends: Latin-1 only (anything else becomes "?"), no control characters."""
    out = []
    for ch in str(value):
        for c in _REPLACE.get(ch, ch):
            o = ord(c)
            out.append("?" if o < 32 or 127 <= o < 160 or o > 255 else c)
    return "".join(out)


# Helvetica advance widths (1/1000 of the font size) for characters 32..126; used to place and wrap text.
_HELV = (278, 278, 355, 556, 556, 889, 667, 191, 333, 333, 389, 584, 278, 333, 278, 278, 556, 556, 556, 556, 556,
         556, 556, 556, 556, 556, 278, 278, 584, 584, 584, 556, 1015, 667, 667, 722, 722, 667, 611, 778, 722, 278,
         500, 667, 556, 833, 722, 778, 667, 778, 722, 667, 611, 722, 667, 944, 667, 667, 611, 278, 278, 278, 469,
         556, 333, 556, 556, 500, 556, 556, 278, 556, 556, 222, 222, 500, 222, 833, 556, 556, 556, 556, 333, 500,
         278, 556, 500, 722, 500, 500, 500, 334, 260, 334, 584)


def text_width(text, size, bold=False):
    total = 0
    for ch in text:
        o = ord(ch)
        total += _HELV[o - 32] if 32 <= o <= 126 else 556
    return total * size / 1000.0 * (1.07 if bold else 1.0)


def wrap_text(text, width, size, bold=False):
    """Break text into lines no wider than `width`. A single word that is too long is cut, never dropped."""
    lines, cur = [], ""
    for word in clean_text(text).split(" "):
        if not word:
            continue
        while text_width(word, size, bold) > width and len(word) > 1:
            cut = len(word) - 1
            while cut > 1 and text_width(word[:cut], size, bold) > width:
                cut -= 1
            if cur:
                lines.append(cur)
                cur = ""
            lines.append(word[:cut])
            word = word[cut:]
        trial = word if not cur else cur + " " + word
        if cur and text_width(trial, size, bold) > width:
            lines.append(cur)
            cur = word
        else:
            cur = trial
    if cur:
        lines.append(cur)
    return lines or [""]


# ---------------------------------------------------------------------------------------------------------------------
# Geometry

def direction_vector(direction):
    """A member's `direction` as a unit vector in the plan frame (y up): "x", "y" or degrees
    counter-clockwise from x. Anything else -> None."""
    if direction == "x":
        return (1.0, 0.0)
    if direction == "y":
        return (0.0, 1.0)
    if is_number(direction):
        a = math.radians(direction)
        return (math.cos(a), math.sin(a))
    return None


def point_of(p):
    p = as_dict(p)
    if is_number(p.get("x_ft")) and is_number(p.get("y_ft")):
        return (float(p["x_ft"]), float(p["y_ft"]))
    return None


def dist(a, b):
    return math.hypot(b[0] - a[0], b[1] - a[1])


def lerp(a, b, t):
    return (a[0] + (b[0] - a[0]) * t, a[1] + (b[1] - a[1]) * t)


def polygon_area(poly):
    return sum(poly[i][0] * poly[(i + 1) % len(poly)][1] - poly[(i + 1) % len(poly)][0] * poly[i][1]
               for i in range(len(poly))) / 2.0


def polygon_centroid(poly):
    a = polygon_area(poly)
    if abs(a) < EPS:
        return None
    cx = cy = 0.0
    for i in range(len(poly)):
        (x0, y0), (x1, y1) = poly[i], poly[(i + 1) % len(poly)]
        k = x0 * y1 - x1 * y0
        cx += (x0 + x1) * k
        cy += (y0 + y1) * k
    return (cx / (6 * a), cy / (6 * a))


def point_in_polygon(p, poly):
    inside = False
    for i in range(len(poly)):
        (x0, y0), (x1, y1) = poly[i], poly[(i + 1) % len(poly)]
        if (y0 > p[1]) != (y1 > p[1]) and p[0] < x0 + (p[1] - y0) * (x1 - x0) / (y1 - y0):
            inside = not inside
    return inside


def _edge_distance(p, poly):
    best = float("inf")
    for i in range(len(poly)):
        a, b = poly[i], poly[(i + 1) % len(poly)]
        length2 = (b[0] - a[0]) ** 2 + (b[1] - a[1]) ** 2
        t = 0.0 if length2 < EPS else max(0.0, min(1.0, ((p[0] - a[0]) * (b[0] - a[0]) +
                                                         (p[1] - a[1]) * (b[1] - a[1])) / length2))
        best = min(best, dist(p, lerp(a, b, t)))
    return best


def label_point(poly):
    """A point inside the polygon for a label: the centroid when it is inside, else the inside point of a
    20 x 20 grid that is farthest from the edges. None when the polygon has no area."""
    if len(poly) < 3:
        return None
    c = polygon_centroid(poly)
    if c is None:
        return None
    if point_in_polygon(c, poly):
        return c
    xs, ys = [p[0] for p in poly], [p[1] for p in poly]
    best, best_d = None, -1.0
    for i in range(1, 20):
        for j in range(1, 20):
            p = (min(xs) + (max(xs) - min(xs)) * i / 20.0, min(ys) + (max(ys) - min(ys)) * j / 20.0)
            if point_in_polygon(p, poly):
                d = _edge_distance(p, poly)
                if d > best_d + 1e-9:
                    best, best_d = p, d
    return best


def _touch_param(a, b, c, d, tol):
    """Where segment c-d meets segment a-b, as the fraction along a-b; None when they do not meet."""
    length = dist(a, b)
    if length < EPS:
        return None
    ux, uy = (b[0] - a[0]) / length, (b[1] - a[1]) / length
    den = ux * (d[1] - c[1]) - uy * (d[0] - c[0])
    if abs(den) > 1e-9:
        # crossing lines
        t = ((c[0] - a[0]) * (d[1] - c[1]) - (c[1] - a[1]) * (d[0] - c[0])) / den
        len_cd = dist(c, d)
        if len_cd < EPS:
            return None
        s = ((c[0] - a[0]) * uy - (c[1] - a[1]) * ux) / den  # fraction along c-d
        if -tol <= t <= length + tol and -tol / len_cd <= s <= 1 + tol / len_cd:
            return max(0.0, min(1.0, t / length))
    return None


def room_polygon(segments, tol=TOUCH_FT):
    """The outline of a room from its walls' lines. A wall may run past the room (one long exterior wall shared
    by two rooms), so each wall is first cut back to where the room's other walls meet it, then the pieces are
    joined end to end. None when the walls do not close into one outline."""
    pieces = []
    for i, (a, b) in enumerate(segments):
        ts = []
        for j, (c, d) in enumerate(segments):
            if i != j:
                t = _touch_param(a, b, c, d, tol)
                if t is not None:
                    ts.append(t)
        if len(ts) >= 2 and (max(ts) - min(ts)) * dist(a, b) > tol:
            pieces.append((lerp(a, b, min(ts)), lerp(a, b, max(ts))))
    if len(pieces) < 3:
        return None
    poly = [pieces[0][0], pieces[0][1]]
    unused = pieces[1:]
    while unused:
        for k, (p, q) in enumerate(unused):
            if dist(p, poly[-1]) <= 2 * tol:
                poly.append(q)
            elif dist(q, poly[-1]) <= 2 * tol:
                poly.append(p)
            else:
                continue
            del unused[k]
            break
        else:
            return None
    if dist(poly[0], poly[-1]) > 2 * tol:
        return None
    poly.pop()
    return poly if len(poly) >= 3 and abs(polygon_area(poly)) > EPS else None


def chord_through(c, d, poly):
    """The stretch of the line through point c with direction d that lies inside the polygon around c:
    (t_back, t_forward), distances along d. None when the line does not cross the outline on both sides."""
    back, forward = None, None
    for i in range(len(poly)):
        p, q = poly[i], poly[(i + 1) % len(poly)]
        ex, ey = q[0] - p[0], q[1] - p[1]
        den = d[0] * ey - d[1] * ex
        if abs(den) < 1e-12:
            continue
        t = ((p[0] - c[0]) * ey - (p[1] - c[1]) * ex) / den
        u = ((p[0] - c[0]) * d[1] - (p[1] - c[1]) * d[0]) / den
        if -1e-9 <= u <= 1 + 1e-9:
            if t > 1e-6 and (forward is None or t < forward):
                forward = t
            if t < -1e-6 and (back is None or t > back):
                back = t
    return None if back is None or forward is None else (back, forward)


def choose_scale(width_ft, height_ft, avail_w, avail_h, sketch=False):
    """(scale text, sheet points per foot). The largest standard scale at which the plan fits; in the sketch
    frame, or when even 1/16 in is too big, the plan is fitted and marked not to scale."""
    width_ft, height_ft = max(width_ft, 1.0), max(height_ft, 1.0)
    fit = max(min(avail_w / width_ft, avail_h / height_ft), 0.01)
    if sketch:
        return (NOT_TO_SCALE_SKETCH, fit * 0.8)  # sketch units have no size: just fill most of the area
    for text, pts in SCALES:
        if width_ft * pts <= avail_w + 1e-6 and height_ft * pts <= avail_h + 1e-6:
            return (text, pts)
    return (NOT_TO_SCALE_FIT, fit)


class View:
    """Places one building's plan on the sheet: plan x to the right, plan y up the page."""

    def __init__(self, scale, left, top, min_x, max_y):
        self.scale, self.left, self.top, self.min_x, self.max_y = scale, left, top, min_x, max_y

    def pt(self, p):
        return (self.left + (p[0] - self.min_x) * self.scale, self.top + (self.max_y - p[1]) * self.scale)

    def vec(self, v):
        """A plan direction as a sheet direction (y flips)."""
        return (v[0], -v[1])


def text_angle(dx, dy):
    """The angle (degrees, counter-clockwise as seen on the sheet) for text along the sheet direction (dx, dy),
    turned so that it never reads upside down."""
    a = math.degrees(math.atan2(-dy, dx))
    while a > 90 + 1e-6:
        a -= 180
    while a <= -90 + 1e-6:
        a += 180
    return 0.0 if abs(a) < 1e-9 else a


# ---------------------------------------------------------------------------------------------------------------------
# Scene model: what is on one sheet, in sheet units, before any file format

class Scene:
    def __init__(self, file_stem, sheet_no, title, columns=1, text_only=False):
        self.file_stem, self.sheet_no, self.title = file_stem, sheet_no, title
        self.items = []
        self.sections = []  # (heading, [paragraph, ...]) for the side panel
        self.notes = []  # keyed notes, [n] on the drawing
        self.counts = {}
        self.scale_text = None
        self.frame = None
        self.text_only = text_only
        self.columns = columns
        self.label_spots = []  # sheet points already taken by labels and heavy lines
        self._spot_grid = {}   # the same points by grid cell, so a free-spot check looks only at nearby points
        panel_w = 0.0 if text_only else COL_W * columns
        self.area = (MARGIN, MARGIN, SHEET_W - MARGIN - panel_w, SHEET_H - MARGIN)
        self.legend = []  # small print along the bottom of the drawing area
        self.top_lines = []  # lines under the sheet heading (floor data)
        self.continued_on = []

    # -- primitives
    def line(self, a, b, width=0.7, dash=None, layer="walls", grey=0.0, key=None):
        self.items.append({"t": "line", "a": a, "b": b, "w": width, "dash": dash, "layer": layer, "grey": grey,
                           "key": key})

    def poly(self, pts, closed=True, width=0.7, dash=None, fill=None, layer="walls", grey=0.0, key=None):
        self.items.append({"t": "poly", "pts": list(pts), "closed": closed, "w": width, "dash": dash,
                           "fill": fill, "layer": layer, "grey": grey, "key": key})

    def text(self, at, text, size=7.0, anchor="start", bold=False, angle=0.0, layer="text", key=None):
        self.items.append({"t": "text", "at": at, "s": clean_text(text), "size": size, "anchor": anchor,
                           "bold": bold, "angle": angle, "layer": layer, "key": key})

    def arrow(self, a, b, double=False, width=0.9, layer="framing", key=None):
        self.items.append({"t": "arrow", "a": a, "b": b, "double": double, "w": width, "layer": layer,
                           "key": key})

    # -- bookkeeping
    def count(self, name, n=1):
        self.counts[name] = self.counts.get(name, 0) + n

    def unknown(self, n=1):
        self.count("unknown_values", n)

    def note(self, text):
        """Add a keyed note (once) and return its mark, e.g. "[3]"."""
        text = clean_text(text)
        if text not in self.notes:
            self.notes.append(text)
        return f"[{self.notes.index(text) + 1}]"

    def section(self, heading, paragraphs):
        self.sections.append((heading, list(paragraphs)))

    def find(self, key):
        return [i for i in self.items if i.get("key") == key]

    def texts(self):
        return [i["s"] for i in self.items if i["t"] == "text"]

    def centred_label(self, at, text, direction=(1.0, 0.0), size=6.5, bold=False, layer="text", key=None):
        """Text centred on a point (both ways), running along a sheet direction."""
        ang = text_angle(direction[0], direction[1])
        r = math.radians(ang)
        down = (math.sin(r), math.cos(r))
        self.text((at[0] + down[0] * size * 0.35, at[1] + down[1] * size * 0.35), text, size=size,
                  anchor="middle", bold=bold, angle=ang, layer=layer, key=key)

    # -- keeping labels off each other: `label_spots` holds points that are already taken
    def claim(self, points):
        points = list(points)
        self.label_spots += points
        for p in points:
            self._spot_grid.setdefault((math.floor(p[0] / SPOT_CELL), math.floor(p[1] / SPOT_CELL)), []).append(p)

    def is_free(self, points, clearance):
        """Same answer as comparing with every taken point, but only the grid cells within `clearance` are read."""
        reach = int(math.ceil(clearance / SPOT_CELL))
        for p in points:
            cx, cy = math.floor(p[0] / SPOT_CELL), math.floor(p[1] / SPOT_CELL)
            for gx in range(cx - reach, cx + reach + 1):
                for gy in range(cy - reach, cy + reach + 1):
                    for q in self._spot_grid.get((gx, gy), ()):
                        if dist(p, q) < clearance:
                            return False
        return True

    def place_label(self, candidates, text, direction=(1.0, 0.0), size=7.0, bold=True, clearance=7.0,
                    layer="framing", key=None):
        """Write a centred label at the first candidate spot that is clear of what is already there (the
        first one when none is clear), and take that spot."""
        length = text_width(clean_text(text), size, bold)
        spot = candidates[0]
        for cand in candidates:
            if self.is_free(along_points(cand, direction, length), clearance):
                spot = cand
                break
        self.claim(along_points(spot, direction, length))
        self.centred_label(spot, text, direction, size=size, bold=bold, layer=layer, key=key)
        return spot


def along_points(centre, direction, length, step=6.0):
    """Points every `step` along a stretch of `length` centred on `centre` (a label's footprint)."""
    norm = math.hypot(direction[0], direction[1]) or 1.0
    u = (direction[0] / norm, direction[1] / norm)
    n = max(1, int(math.ceil(length / step)))
    return [(centre[0] + u[0] * (i / n - 0.5) * length, centre[1] + u[1] * (i / n - 0.5) * length)
            for i in range(n + 1)]


def path_points(pts, step=6.0):
    """Points every `step` along a polyline (a heavy line's footprint)."""
    out = []
    for a, b in zip(pts, pts[1:]):
        out += along_points(lerp(a, b, 0.5), (b[0] - a[0], b[1] - a[1]), dist(a, b), step)
    return out or list(pts)


def arrow_parts(item, head=6.0):
    """An arrow as a shaft plus one or two filled triangles; both back-ends draw these."""
    a, b = item["a"], item["b"]
    length = dist(a, b)
    if length < EPS:
        return (a, b, [])
    ux, uy = (b[0] - a[0]) / length, (b[1] - a[1]) / length
    head = min(head, length / 2.0)

    def tri(tip, sx, sy):
        base = (tip[0] - sx * head, tip[1] - sy * head)
        return [tip, (base[0] - sy * head * 0.35, base[1] + sx * head * 0.35),
                (base[0] + sy * head * 0.35, base[1] - sx * head * 0.35)]
    heads = [tri(b, ux, uy)]
    if item["double"]:
        heads.append(tri(a, -ux, -uy))
    return (a, b, heads)


# ---------------------------------------------------------------------------------------------------------------------
# Package

PACKAGE_FILES = (("floorplan", "floorplan.json"), ("structure", "structure.json"), ("site", "site.json"),
                 ("measurements", "measurements.json"), ("checklist", "checklist.json"),
                 ("framing_plan", "framing_plan.json"), ("drawing_pins", "drawing_pins.json"))


# A position or size further than this from the plan's zero is not a building: refused, never drawn. (A beam run
# 1e12 ft long made the sheet hold billions of points and the process ran out of memory.)
MAX_FEET = 10000.0
SPOT_CELL = 8.0  # sheet points; grid cell for label_spots


class _NotFinite(ValueError):
    pass


def _refuse_constant(name):
    raise _NotFinite(name)


def _finite_float(text):
    v = float(text)
    if not math.isfinite(v):
        raise _NotFinite(text)
    return v


def _too_far(obj, where=""):
    """The first `*_ft` number beyond MAX_FEET (or `*_in` beyond 12 times that), as a path, or None."""
    if isinstance(obj, dict):
        for k, v in obj.items():
            if is_number(v) and ((k.endswith("_ft") and abs(v) > MAX_FEET)
                                 or (k.endswith("_in") and abs(v) > 12 * MAX_FEET)):
                return f"{where}{k}"
            found = _too_far(v, f"{where}{k}.")
            if found:
                return found
    elif isinstance(obj, list):
        for i, v in enumerate(obj):
            found = _too_far(v, f"{where}[{i}].")
            if found:
                return found
    return None


def load_json(path, what):
    """NaN, Infinity and numbers too large for a float are not JSON: refused. So is a size or position beyond
    MAX_FEET. The caller ends with exit code 2 and writes nothing."""
    try:
        with open(path, encoding="utf-8") as f:
            data = json.load(f, parse_constant=_refuse_constant, parse_float=_finite_float)
    except OSError as e:
        raise SheetError(f"cannot read {what}: {e.strerror or e}") from None
    except _NotFinite as e:
        raise SheetError(f"{what} holds {e}, which is not a finite number") from None
    except ValueError as e:
        raise SheetError(f"{what} is not valid JSON: {e}") from None
    far = _too_far(data)
    if far:
        raise SheetError(f"{what}: {far} is more than {MAX_FEET:.0f} ft from the plan's zero; "
                         "this is not a building position (check the package)")
    return data


class Package:
    def __init__(self, folder):
        manifest_path = os.path.join(folder, "manifest.json")
        if not os.path.isfile(manifest_path):
            raise SheetError(f"no manifest.json in {folder}: this is not a capture package folder")
        self.manifest = as_dict(load_json(manifest_path, "manifest.json"))
        self.present = {}
        for name, file_name in PACKAGE_FILES:
            path = os.path.join(folder, file_name)
            self.present[name] = os.path.isfile(path)
            setattr(self, name, as_dict(load_json(path, file_name)) if self.present[name] else {})
        fp = self.floorplan
        self.buildings = records(fp, "buildings")
        self.floors = records(fp, "floors")
        self.walls = records(fp, "walls")
        self.openings = records(fp, "openings")
        self.rooms = records(fp, "rooms")
        self.members = records(self.structure, "members")
        self.runs = records(self.framing_plan, "runs")
        self.sketch_rooms = records(self.framing_plan, "sketch_rooms")
        self.wall_by_id = {w.get("id"): w for w in self.walls}
        self.member_by_id = {m.get("id"): m for m in self.members}
        self.wall_line = {}
        for w in self.walls:
            a, b = point_of(w.get("start")), point_of(w.get("end"))
            if a and b and dist(a, b) > EPS:
                self.wall_line[w.get("id")] = (a, b)
        mode = self.manifest.get("visit_mode")
        self.visit_mode = mode if isinstance(mode, str) and mode else None

    # -- ids and order
    def building_ids(self):
        ids = [b.get("id") for b in self.buildings]
        for src in (self.floors, self.walls, self.runs):
            for r in src:
                if r.get("building_id") not in ids:
                    ids.append(r.get("building_id"))
        return ids

    def building_name(self, bid):
        for b in self.buildings:
            if b.get("id") == bid:
                name = b.get("name")
                return f"{bid} {name}" if isinstance(name, str) and name else str(bid)
        return str(bid) if bid is not None else "(no building id)"

    def floor_ids(self):
        ids = []
        for src in (self.floors, self.walls):
            for r in src:
                fid = r.get("floor_id") if src is self.walls else r.get("id")
                if isinstance(fid, str) and fid not in ids:
                    ids.append(fid)
        return ids

    def walls_on(self, floor_id, building_id=ANY):
        """Walls of a floor that have a usable line; of one building when a building id is given."""
        return [w for w in self.walls if w.get("floor_id") == floor_id and w.get("id") in self.wall_line
                and (building_id is ANY or w.get("building_id") == building_id)]

    def lowest_floor(self, building_id):
        """The floor the foundation plan is drawn on: the lowest known level; when a level is unknown, the
        first floor the building lists (the app lists floors from the bottom up)."""
        floors = [f for f in self.floors if f.get("building_id") == building_id]
        if floors and all(is_number(f.get("level_ft")) for f in floors):
            return min(floors, key=lambda f: f["level_ft"]).get("id")
        for b in self.buildings:
            if b.get("id") == building_id:
                listed = [f for f in as_list(b.get("floor_ids")) if isinstance(f, str)]
                if listed:
                    return listed[0]
        if floors:
            return floors[0].get("id")
        on = [w.get("floor_id") for w in self.walls if w.get("building_id") == building_id]
        return on[0] if on else None


# ---------------------------------------------------------------------------------------------------------------------
# Laying buildings out on a sheet

def layout_views(scene, boxes, sketch=False, top_room=50.0, bottom_room=46.0):
    """boxes: {building id: (min_x, min_y, max_x, max_y)} in plan feet. Each building has its own origin, so
    two or more are drawn side by side (never on top of each other). Returns {building id: View}."""
    x0, y0, x1, y1 = scene.area
    y0 += top_room
    y1 -= bottom_room
    ids = list(boxes)
    widths = [max(boxes[i][2] - boxes[i][0], 1.0) for i in ids]
    heights = [max(boxes[i][3] - boxes[i][1], 1.0) for i in ids]
    # Many buildings: first the gap between them shrinks, then the room around each, so that the row still
    # fits between the sheet border and the side panel (it used to run off the sheet from five buildings on).
    n, pad, gap = len(ids), PAD, BUILDING_GAP
    spare = (x1 - x0) - 15.0 * n
    if 2 * pad * n + gap * (n - 1) > spare:
        gap = max((spare - 2 * pad * n) / max(n - 1, 1), 0.0)
        pad = min(pad, max(spare / (2.0 * n), 0.0))
    avail_w = (x1 - x0) - 2 * pad * n - gap * (n - 1)
    avail_h = (y1 - y0) - 2 * PAD
    scene.scale_text, scale = choose_scale(sum(widths), max(heights), avail_w, avail_h, sketch)
    total = sum(w * scale + 2 * pad for w in widths) + gap * (n - 1)
    left = x0 + ((x1 - x0) - total) / 2.0
    views = {}
    for i, w, h in zip(ids, widths, heights):
        top = y0 + ((y1 - y0) - h * scale) / 2.0
        views[i] = View(scale, left + pad, top, boxes[i][0], boxes[i][1] + h)
        views[i].box = (left + pad, top, left + pad + w * scale, top + h * scale)
        left += w * scale + 2 * pad + gap
    return views


def bounding_boxes(points_by_building):
    boxes = {}
    for bid, pts in points_by_building.items():
        if pts:
            boxes[bid] = (min(p[0] for p in pts), min(p[1] for p in pts), max(p[0] for p in pts),
                          max(p[1] for p in pts))
    return boxes


def label_buildings(scene, pkg, views):
    if len(views) < 2:
        return
    for bid, view in views.items():
        x0, _, x1, y1 = view.box
        scene.text(((x0 + x1) / 2.0, y1 + PAD - 8), pkg.building_name(bid), size=8, anchor="middle", bold=True,
                   key=f"building:{bid}")
    scene.note("Buildings are drawn side by side. Each building has its own origin; how far apart they stand "
               "and how they are turned to each other is not in the package.")


def keep_text_inside(scene, inset=2.0):
    """Slide a label on the drawing along its own direction until it is inside the drawing area. A label that
    is too long for that is cut, ends in "..." and a note mark, and the note carries the whole text (nothing
    is dropped). Called before the side panel is written, so the note is printed."""
    box = ((scene.area[0] + inset, scene.area[2] - inset), (scene.area[1] + inset, scene.area[3] - inset))
    for item in scene.items:
        if item["t"] != "text" or item["layer"] in ("panel", "title"):
            continue
        full, keep, mark = item["s"], len(item["s"]), None
        a = math.radians(item["angle"])
        u = (math.cos(a), -math.sin(a))
        while True:
            width = text_width(item["s"], item["size"], item["bold"])
            start = {"start": 0.0, "middle": -width / 2.0, "end": -width}[item["anchor"]]
            lo, hi = float("-inf"), float("inf")
            for axis in (0, 1):
                if abs(u[axis]) < 1e-9:
                    continue  # sliding along the text does not move it this way
                for along in (start, start + width):
                    p = item["at"][axis] + u[axis] * along
                    t0, t1 = sorted(((box[axis][0] - p) / u[axis], (box[axis][1] - p) / u[axis]))
                    lo, hi = max(lo, t0), min(hi, t1)
            if lo <= hi or keep <= 1:
                break
            if mark is None:
                mark = scene.note(f"Label cut to fit the sheet. In full: {full}")
            keep -= 1
            item["s"] = full[:keep].rstrip() + "... " + mark
        if lo <= hi:
            t = min(max(0.0, lo), hi)
            item["at"] = (item["at"][0] + u[0] * t, item["at"][1] + u[1] * t)


def empty_frame(scene, lines, key="empty"):
    x0, y0, x1, y1 = scene.area
    cx, cy = (x0 + x1) / 2.0, (y0 + y1) / 2.0
    w, h = 520.0, 60.0 + 14 * len(lines)
    scene.poly([(cx - w / 2, cy - h / 2), (cx + w / 2, cy - h / 2), (cx + w / 2, cy + h / 2),
                (cx - w / 2, cy + h / 2)], width=0.8, dash=(6, 4), layer="frame", key=key)
    for i, line in enumerate(lines):
        scene.text((cx, cy - 7 * (len(lines) - 1) + 14 * i + 3), line, size=10 if i == 0 else 8,
                   anchor="middle", bold=(i == 0), key=f"{key}:text" if i == 0 else None)
    scene.count("empty_frames")


def draw_north(scene, pkg, building_ids, sketch=False):
    """A north arrow per building whose north is known; a note with the reason otherwise."""
    x0, y0, x1, _ = scene.area
    slot = 0
    for bid in building_ids:
        b = next((r for r in pkg.buildings if r.get("id") == bid), None)
        who = f" ({bid})" if len(building_ids) > 1 else ""
        if b is None:
            scene.note(f"North not verified{who}: no building record in the package")
            scene.unknown()
            continue
        angle = b.get("north_angle_deg")
        if not is_number(angle):
            scene.note(f"North not verified{who}: {reason_or_none_given(b, 'north_angle_deg')}")
            scene.unknown()
            continue
        if sketch:
            scene.note(f"North not shown{who}: a sketch has no recorded direction")
            continue
        c = (x1 - 34 - slot * 64, y0 + 40)
        v = (math.cos(math.radians(angle)), -math.sin(math.radians(angle)))
        scene.arrow((c[0] - v[0] * 16, c[1] - v[1] * 16), (c[0] + v[0] * 16, c[1] + v[1] * 16), layer="dims",
                    key=f"north:{bid}")
        scene.centred_label((c[0] + v[0] * 23, c[1] + v[1] * 23), "N", size=9, bold=True, layer="dims")
        if who:
            scene.text((c[0], y0 + 76), str(bid), size=6, anchor="middle", layer="dims")
        scene.count("north_arrows")
        slot += 1


def draw_axes(scene):
    x0, _, _, y1 = scene.area
    o = (x0 + 16, y1 - 46)
    scene.arrow(o, (o[0] + 26, o[1]), layer="dims", width=0.6)
    scene.arrow(o, (o[0], o[1] - 26), layer="dims", width=0.6)
    scene.text((o[0] + 29, o[1] + 2.5), "x", size=7, layer="dims")
    scene.text((o[0] - 2, o[1] - 29), "y", size=7, layer="dims")


def draw_origin(scene, view):
    o = view.pt((0.0, 0.0))
    scene.line((o[0] - 5, o[1]), (o[0] + 5, o[1]), width=0.5, layer="dims")
    scene.line((o[0], o[1] - 5), (o[0], o[1] + 5), width=0.5, layer="dims", key="origin")
    scene.text((o[0] - 9, o[1] + 14), "0,0", size=5.5, anchor="end", layer="dims")


def outward_normal(a, b, centre):
    """Unit normal of sheet segment a-b that points away from `centre`."""
    length = dist(a, b)
    n = (-(b[1] - a[1]) / length, (b[0] - a[0]) / length)
    mid = lerp(a, b, 0.5)
    if (mid[0] - centre[0]) * n[0] + (mid[1] - centre[1]) * n[1] < 0:
        n = (-n[0], -n[1])
    return n


def offset(p, n, d):
    return (p[0] + n[0] * d, p[1] + n[1] * d)


def thin_outline(scene, pkg, views, floor_of, exterior_only=False):
    """The walls as light single lines, as a background for the foundation and framing plans."""
    drawn = 0
    for bid, view in views.items():
        for w in pkg.walls_on(floor_of(bid), bid):
            if exterior_only and w.get("side") != "exterior":
                continue
            a, b = pkg.wall_line[w["id"]]
            scene.line(view.pt(a), view.pt(b), width=0.6, layer="outline", grey=0.55, key=f"outline:{w['id']}")
            drawn += 1
    return drawn


# ---------------------------------------------------------------------------------------------------------------------
# E-1 existing floor plan

def opening_label(scene, o):
    kind = {"door": "D", "window": "W"}.get(o.get("kind"), "OPG")
    w, h = o.get("width_ft"), o.get("height_ft")
    text = f"{kind} {feet_inches(w)} x {feet_inches(h)}"
    missing = [f for f in ("width_ft", "height_ft") if not is_number(o.get(f))]
    if o.get("kind") == "window":
        text += f", sill {feet_inches(o.get('sill_height_ft'))}"
        if not is_number(o.get("sill_height_ft")):
            missing.append("sill_height_ft")
    for f in missing:
        scene.unknown()
        text += " " + scene.note(f"{o.get('id')} {f} not verified: {reason_or_none_given(o, f)}")
    return text


def draw_wall(scene, pkg, view, wall, centre):
    wid = wall["id"]
    pa, pb = pkg.wall_line[wid]
    a, b = view.pt(pa), view.pt(pb)
    length_ft, length = dist(pa, pb), dist(a, b)
    u = ((b[0] - a[0]) / length, (b[1] - a[1]) / length)
    out = outward_normal(a, b, centre)
    exterior = wall.get("side") == "exterior"
    removed = wall.get("status") == "to_be_removed"
    thickness = wall.get("thickness_in")
    half = thickness / 12.0 * view.scale / 2.0 if is_number(thickness) and thickness > 0 else 0.0
    dash = (5, 3) if removed else None

    # Openings that have a place along the wall become gaps.
    gaps = []
    for o in pkg.openings:
        if o.get("wall_id") != wid:
            continue
        off, width = o.get("offset_ft"), o.get("width_ft")
        if is_number(off) and is_number(width) and width > 0 and off < length_ft and off + width > 0:
            gaps.append((max(0.0, off), min(length_ft, off + width), o))
        else:
            why = [f"{f}: {reason_or_none_given(o, f)}" for f in ("offset_ft", "width_ft")
                   if not is_number(o.get(f))] or ["its offset and width do not fall on the wall's stored line"]
            scene.note(f"{o.get('id')} ({o.get('kind')}) on {wid} is not drawn: no place along the wall. "
                       f"Size {opening_label(scene, o)}. " + "; ".join(why))
            scene.unknown()
            scene.count("openings_not_placed")
    gaps.sort(key=lambda g: (g[0], g[1]))
    solids, at = [], 0.0
    for g0, g1, _ in gaps:
        if g0 > at + 1e-6:
            solids.append((at, g0))
        at = max(at, g1)
    if at < length_ft - 1e-6:
        solids.append((at, length_ft))

    def along(ft):
        return (a[0] + u[0] * ft * view.scale, a[1] + u[1] * ft * view.scale)

    for i, (s0, s1) in enumerate(solids):
        p, q = along(s0), along(s1)
        key = f"wall:{wid}" if i == 0 else None
        if half > 0:
            scene.poly([offset(p, out, half), offset(q, out, half), offset(q, out, -half), offset(p, out, -half)],
                       width=0.9, dash=dash, key=key)
        else:
            scene.line(p, q, width=0.9, dash=(4, 3), key=key)
    scene.count("walls")

    # Opening labels on the outside (for an interior wall: one fixed side). When two labels on one wall
    # would run into each other, the plan carries the opening ids and the sizes go to the side panel.
    size = 6.0
    labels = [(g0, g1, o, opening_label(scene, o)) for g0, g1, o in gaps]
    spans = [((g0 + g1) / 2.0 * view.scale, text_width(t, size) / 2.0 + 3) for g0, g1, _, t in labels]
    crowded = any(spans[i][0] + spans[i][1] > spans[i + 1][0] - spans[i + 1][1] for i in range(len(spans) - 1))
    crowded = crowded or any(c - h < -10 or c + h > length + 10 for c, h in spans)
    schedule = []
    for g0, g1, o, text in labels:
        p, q = along(g0), along(g1)
        if o.get("kind") == "window" and half > 0:
            scene.poly([offset(p, out, half), offset(q, out, half), offset(q, out, -half), offset(p, out, -half)],
                       width=0.35, key=f"opening:{o.get('id')}")
            scene.line(p, q, width=0.35)
        else:
            for end in (p, q):
                scene.line(offset(end, out, half + 2), offset(end, out, -half - 2), width=0.35,
                           key=f"opening:{o.get('id')}" if end is p else None)
        shown = str(o.get("id")) if crowded else text
        if crowded:
            schedule.append(f"{o.get('id')} on {wid}: {text}")
        scene.centred_label(offset(lerp(p, q, 0.5), out, half + 4 + size / 2.0), shown, u, size=size,
                            key=f"opening-label:{o.get('id')}")
        scene.count("openings")

    # Inside label: length (interior walls), unknown thickness, to be removed.
    parts = []
    if not exterior:
        parts.append(feet_inches(length_ft))
        scene.count("dimensions")
    if half == 0.0:
        mark = scene.note(f"{wid} thickness not verified: {reason_or_none_given(wall, 'thickness_in')}. "
                          "Drawn as a single dashed line.")
        parts.append(f"thickness ? {mark}")
        scene.unknown()
    if removed:
        parts.append("(to be removed)")
    if parts:
        scene.centred_label(offset(lerp(a, b, 0.5), out, -(half + 4 + size / 2.0)), f"{wid}: " + " ".join(parts),
                            u, size=size, key=f"wall-label:{wid}")

    if exterior:
        d = 30.0
        p, q = offset(a, out, d), offset(b, out, d)
        scene.line(p, q, width=0.4, layer="dims", key=f"dimline:{wid}")
        for end, corner in ((p, a), (q, b)):
            scene.line(offset(corner, out, half + 3), offset(corner, out, d + 4), width=0.3, layer="dims")
            scene.line((end[0] - 3 * (u[0] + out[0]) * 0.7, end[1] - 3 * (u[1] + out[1]) * 0.7),
                       (end[0] + 3 * (u[0] + out[0]) * 0.7, end[1] + 3 * (u[1] + out[1]) * 0.7), width=0.8,
                       layer="dims")
        scene.centred_label(offset(lerp(p, q, 0.5), out, 7.5), feet_inches(length_ft), u, size=7.5,
                            layer="dims", key=f"dim:{wid}")
        scene.count("dimensions")
    return schedule


def room_outline(pkg, room):
    segs = [pkg.wall_line[w] for w in as_list(room.get("wall_ids")) if w in pkg.wall_line]
    return room_polygon(segs), segs


def draw_rooms(scene, pkg, view, floor_id, building_id):
    on_floor = {w["id"] for w in pkg.walls_on(floor_id, building_id)}
    for room in pkg.rooms:
        ids = [w for w in as_list(room.get("wall_ids")) if w in on_floor]
        if room.get("floor_id") != floor_id or not ids:
            continue
        poly, segs = room_outline(pkg, room)
        rid = room.get("id")
        if poly:
            at = label_point(poly)
        else:
            at = None
        if at is None:
            pts = [p for s in segs for p in s]
            at = (sum(p[0] for p in pts) / len(pts), sum(p[1] for p in pts) / len(pts))
            scene.note(f"{rid}: the room's walls do not close into one outline in the package; its name is put "
                       "at the average of its wall ends and may sit outside the room.")
        c = view.pt(at)
        name = room.get("name") if isinstance(room.get("name"), str) and room.get("name") else "?"
        scene.text((c[0], c[1] - 3), name, size=8.5, anchor="middle", bold=True, key=f"room:{rid}")
        height = room.get("ceiling_height_ft")
        clg = f"CLG {feet_inches(height)}"
        if not is_number(height):
            clg += " " + scene.note(f"{rid} ceiling height not verified: "
                                    f"{reason_or_none_given(room, 'ceiling_height_ft')}")
            scene.unknown()
        scene.text((c[0], c[1] + 7), clg, size=7, anchor="middle", key=f"room-clg:{rid}")
        scene.text((c[0], c[1] + 15), str(rid), size=5.5, anchor="middle")
        scene.count("rooms")


def floor_data_lines(scene, pkg, floor_id):
    lines = []
    for f in pkg.floors:
        if f.get("id") != floor_id:
            continue
        parts = []
        for field, label in (("ceiling_height_ft", "ceiling height"), ("plate_height_ft", "plate height"),
                             ("level_ft", "floor level")):
            if field not in f:
                continue
            v = f.get(field)
            text = f"{label} {feet_inches(v)}"
            if not is_number(v):
                text += " " + scene.note(f"Floor '{floor_id}' ({f.get('building_id')}) {label} not verified: "
                                         f"{reason_or_none_given(f, field)}")
                scene.unknown()
            parts.append(text)
        if parts:
            who = f"{f.get('building_id')}: " if len(pkg.building_ids()) > 1 else ""
            lines.append(who + "Floor " + ", ".join(parts))
    return lines


def tape_check_lines(pkg, wall_ids, building_ids, include_unplaced):
    lines = []
    for m in records(pkg.measurements, "measurements"):
        if m.get("kind") != "tape_check":
            continue
        wid = m.get("wall_id")
        if wid in wall_ids or (include_unplaced and wid not in pkg.wall_line
                               and m.get("building_id") in building_ids):
            diff = m.get("difference_in")
            where = f" on {wid}" if wid else ""
            lines.append(f"{m.get('id')}{where}: tape {feet_inches(m.get('length_ft'))}, plan "
                         f"{feet_inches(m.get('plan_length_ft'))}, difference "
                         f"{plain_number(diff) + ' in' if is_number(diff) else '?'}")
    return lines


def sheet_floor_plan(pkg, floor_id, first_floor_sheet):
    scene = Scene(f"E-1_{slug(floor_id)}", "E-1", f"EXISTING FLOOR PLAN: {floor_id}")
    scene.frame = "floorplan"
    walls = pkg.walls_on(floor_id)
    bad = [w for w in pkg.walls if w.get("floor_id") == floor_id and w.get("id") not in pkg.wall_line]
    for w in bad:
        scene.note(f"{w.get('id')} is not drawn: the package has no usable start and end point for it.")
        scene.unknown()
    # An opening whose wall is not drawn has no place on any plan: it is listed (D-SH-5), on its wall's floor,
    # or on the first floor sheet when the package does not say which wall it is in.
    wall_floor = {w.get("id"): w.get("floor_id") for w in pkg.walls if isinstance(w.get("id"), str)}
    for o in pkg.openings:
        wid = o.get("wall_id") if isinstance(o.get("wall_id"), str) else None
        if wid in pkg.wall_line or (wall_floor.get(wid) != floor_id if wid in wall_floor else not first_floor_sheet):
            continue
        why = (f"its wall {wid} has no usable start and end point" if wid in wall_floor else
               f"its wall {wid} is not in floorplan.json" if wid is not None else
               f"the package names no wall for it ({reason_or_none_given(o, 'wall_id')})")
        scene.note(f"{o.get('id')} ({o.get('kind')}) is not drawn: {why}. Size {opening_label(scene, o)}.")
        scene.unknown()
        scene.count("openings_not_placed")
    scene.top_lines = floor_data_lines(scene, pkg, floor_id)
    bids = [b for b in pkg.building_ids() if pkg.walls_on(floor_id, b)]
    if not walls:
        if pkg.visit_mode == "structure_only":
            empty_frame(scene, ["No room scan in this visit (structure only): no floor plan",
                                f"Floor '{floor_id}' has no walls in the package."])
        else:
            empty_frame(scene, ["No walls recorded for this floor: no floor plan",
                                f"Floor '{floor_id}' has no walls in the package."])
        scene.scale_text = "no drawing"
    else:
        pts = {b: [p for w in pkg.walls_on(floor_id, b) for p in pkg.wall_line[w["id"]]] + [(0.0, 0.0)]
               for b in bids}
        views = layout_views(scene, bounding_boxes(pts), top_room=50 + 9 * len(scene.top_lines))
        schedule = []
        for bid, view in views.items():
            mine = pkg.walls_on(floor_id, bid)
            ends = [view.pt(p) for w in mine for p in pkg.wall_line[w["id"]]]
            centre = (sum(p[0] for p in ends) / len(ends), sum(p[1] for p in ends) / len(ends))
            for w in mine:
                schedule += draw_wall(scene, pkg, view, w, centre)
            draw_rooms(scene, pkg, view, floor_id, bid)
            draw_origin(scene, view)
        label_buildings(scene, pkg, views)
        draw_north(scene, pkg, bids)
        draw_axes(scene)
        if schedule:
            scene.section("OPENINGS (shown by id on the plan where labels would overlap)", schedule)
        scene.legend += [DIMENSION_LEGEND, AXES_LEGEND + " 0,0 marks each building's origin."]
        scene.note(WALL_LINE_NOTE)
        origins = [f"{b.get('id')} origin (0,0): {b.get('origin')}" for b in pkg.buildings
                   if b.get("id") in bids and isinstance(b.get("origin"), str) and b.get("origin")]
        if origins:
            scene.section("ORIGIN (in the engineer's words)", origins)
    tapes = tape_check_lines(pkg, {w["id"] for w in walls}, pkg.building_ids(), first_floor_sheet)
    if tapes:
        scene.section("OVERALL TAPE CHECKS (tape against the stored plan)", tapes)
    keep_text_inside(scene)
    return scene


# ---------------------------------------------------------------------------------------------------------------------
# Framing runs (E-3, and girders and posts on E-2)

def member_size(member, kind):
    """The label written for a member: `2x8 @ 16" o.c.`, `(2) 2x10 BM`, `4x4 POST`. Null -> "?"."""
    if member is None:
        return "? " + KIND_WORD.get(kind, "")
    nominal = member.get("nominal") if isinstance(member.get("nominal"), str) and member.get("nominal") else "?"
    plies = member.get("plies")
    prefix = f"({int(plies)}) " if is_number(plies) and plies > 1 else ("(?) " if "plies" in member
                                                                         and not is_number(plies) else "")
    if kind in AREA_KINDS:
        return f"{prefix}{nominal} @ {inches_text(member.get('spacing_in'))} o.c."
    return f"{prefix}{nominal} {KIND_WORD.get(kind, str(kind).upper())}".strip()


def member_unknowns(member, kind):
    if member is None:
        return []
    fields = ["nominal"] + (["spacing_in"] if kind in AREA_KINDS else [])
    if "plies" in member:
        fields.append("plies")
    return [f for f in fields if member.get(f) is None or member.get(f) == ""]


def member_detail(member, kind, drawn_on=ANY):
    """Second label line: id, kind word for area runs, span when recorded. When the run is drawn on another
    floor's plan than the member belongs to (second-floor joists drawn over a first-floor room), it says so."""
    if member is None:
        return ""
    parts = [str(member.get("id"))]
    if kind in AREA_KINDS:
        parts.append(KIND_WORD[kind])
    text = " ".join(parts)
    if drawn_on is not ANY and member.get("floor_id") is not None and member.get("floor_id") != drawn_on:
        text += f", {member['floor_id']}-floor framing"
    if is_number(member.get("span_ft")):
        text += f", span {feet_inches(member['span_ft'])}"
    return text


def run_points(run):
    """The run's points as plan tuples, or None when they are missing or not enough for its shape."""
    raw = run.get("points")
    if not isinstance(raw, list):
        return None
    pts = [point_of(p) for p in raw]
    need = {"area": 3, "line": 2, "point": 1}.get(run.get("shape"))
    if need is None or any(p is None for p in pts) or len(pts) < need:
        return None
    return pts


def run_frame(run):
    f = run.get("frame")
    return "floorplan" if f is None else f


def note_member_unknowns(scene, member, kind):
    """Notes for the "?" in a member's label; returns the note marks to print after the label."""
    marks = []
    for f in member_unknowns(member, kind):
        scene.unknown()
        marks.append(scene.note(f"{member.get('id')} {f} not verified: {reason_or_none_given(member, f)}"))
    return "".join(" " + m for m in marks)


def not_placed_line(pkg, member, kind, why, run=None):
    size = member_size(member, kind)
    detail = member_detail(member, kind) if member is not None else (
        f"{run.get('id')} (member {run.get('member_id')} is not in structure.json)" if run else "")
    text = f"{detail}: {size}" if detail else size
    if member is not None:
        d = member.get("direction")
        if kind in AREA_KINDS or kind in LINE_KINDS:
            text += f", runs {d if d in ('x', 'y') else (plain_number(d) + ' deg' if is_number(d) else '?')}"
        if isinstance(member.get("location"), str) and member.get("location"):
            text += f". Where: {member['location']}"
    return f"{text}. Not placed: {why}"


def run_sheet_points(pkg, view, run):
    return [view.pt(p) for p in (run_points(run) or pkg.wall_line[run.get("wall_id")])]


def draw_runs(scene, pkg, views, runs, bearing_walls=()):
    """Draw placed runs (the caller has checked each with run_placeable) and bearing walls flagged on the wall
    record. Heavy lines and posts go first and their footprints are taken, so that the labels of the areas
    (joists, rafters) can keep clear of them."""
    fixed = [r for r in runs if r.get("shape") != "area"]
    walls = [(w, [views[w.get("building_id")].pt(p) for p in pkg.wall_line[w["id"]]]) for w in bearing_walls]
    for r in fixed:
        scene.claim(path_points(run_sheet_points(pkg, views[r.get("building_id")], r)))
    for _, pts in walls:
        scene.claim(path_points(pts))
    for w, pts in walls:
        draw_bearing(scene, pts, w["id"], key=f"brg-wall:{w['id']}")
        scene.count("bearing_walls")
    for r in fixed:
        draw_fixed_run(scene, pkg, views[r.get("building_id")], r)
    for r in runs:
        if r.get("shape") == "area":
            draw_area_run(scene, pkg, views[r.get("building_id")], r)


def run_member(scene, pkg, run):
    """(member or None, size text with note marks, detail text) for a run's label."""
    kind, rid = run.get("kind"), run.get("id")
    member = pkg.member_by_id.get(run.get("member_id")) if run.get("member_id") is not None else None
    size = member_size(member, kind)
    if member is None:
        scene.unknown()
        size += " " + scene.note(f"{rid}: " + (f"member {run.get('member_id')} is not in structure.json"
                                             if run.get("member_id") is not None else
                                             "the run names no member") + "; its size is unknown.")
    size += note_member_unknowns(scene, member, kind)
    return member, size, member_detail(member, kind, run.get("floor_id"))


def draw_fixed_run(scene, pkg, view, run):
    """A beam, girder or header (heavy line), a post (filled square) or a bearing wall."""
    kind, rid = run.get("kind"), run.get("id")
    pts = run_sheet_points(pkg, view, run)
    scene.count("runs_placed")
    if kind == "bearing_wall":
        draw_bearing(scene, pts, run.get("wall_id"), key=f"run:{rid}")
        return
    _, size, detail = run_member(scene, pkg, run)
    text = size + (f" ({detail})" if detail else "")
    if run.get("shape") == "line":
        scene.poly(pts, closed=False, width=2.4, layer="framing", key=f"run:{rid}")
        best = max(range(len(pts) - 1), key=lambda i: (round(dist(pts[i], pts[i + 1]), 6), -i))
        a, b = pts[best], pts[best + 1]
        length = max(dist(a, b), EPS)
        u = ((b[0] - a[0]) / length, (b[1] - a[1]) / length)
        n = (-u[1], u[0])
        spots = [offset(lerp(a, b, t), n, side * 9.0) for t in (0.5, 0.25, 0.75, 0.12, 0.88) for side in (1, -1)]
        scene.place_label(spots, text, u, key=f"run-label:{rid}")
    else:  # point
        for p in pts:
            scene.poly([(p[0] - 3.5, p[1] - 3.5), (p[0] + 3.5, p[1] - 3.5), (p[0] + 3.5, p[1] + 3.5),
                        (p[0] - 3.5, p[1] + 3.5)], fill=0.0, layer="framing", key=f"run:{rid}")
        p = pts[0]
        reach = 12 + text_width(clean_text(text), 7, True) / 2.0
        spots = [(p[0] + sx * reach, p[1] + sy * 11) for sy in (-1, 1, -2.2, 2.2) for sx in (1, -1)]
        scene.place_label(spots, text, key=f"run-label:{rid}")


def draw_area_run(scene, pkg, view, run):
    """Joists, ceiling joists or rafters: the area's outline, a double-headed arrow the way the members run,
    the size above the arrow and the member id (and span) below it."""
    kind, rid = run.get("kind"), run.get("id")
    pts = run_sheet_points(pkg, view, run)
    scene.count("runs_placed")
    member, size, detail = run_member(scene, pkg, run)
    scene.poly(pts, width=0.5, dash=(4, 3), layer="framing", key=f"run:{rid}")
    # The way the members run is stored once, on the member (a run has no direction of its own).
    vec = direction_vector(member.get("direction")) if member is not None else None
    if vec is None:
        scene.unknown()
        why = reason_or_none_given(member, "direction") if member is not None else "the member is not known"
        mark = scene.note(f"{rid} direction not verified: {why}. No arrow is drawn.")
        d, size = (1.0, 0.0), f"{size}, direction ? {mark}"
    else:
        d = view.vec(vec)
    n = (-d[1], d[0])
    ang = math.radians(text_angle(d[0], d[1]))
    up = (-math.sin(ang), -math.cos(ang))
    centre = label_point(pts) or (sum(p[0] for p in pts) / len(pts), sum(p[1] for p in pts) / len(pts))
    # The second line is broken into as many lines as it needs to stay inside a narrow area.
    across_area = chord_through(centre, d, pts) or (-60.0, 60.0)
    room = max((across_area[1] - across_area[0]) * 0.8, 60.0)
    details = []
    for phrase in (detail.split(", ") if detail else []):  # break between phrases, not inside a dimension
        if details and text_width(clean_text(details[-1] + ", " + phrase), 6.5) <= room:
            details[-1] += ", " + phrase
        else:
            if details:
                details[-1] += ","
            details.append(clean_text(phrase))
    length = max([text_width(clean_text(size), 7.5, True)] + [text_width(t, 6.5) for t in details])

    def arrow_reach(c):
        chord = chord_through(c, d, pts) or (-30.0, 30.0)
        return min(-chord[0], chord[1]) * 0.85

    def footprint(c, with_arrow=True):
        rows = [8.0, 0.0] + [-8.0 - 8.0 * i for i in range(len(details))]
        text = [p for k in rows for p in along_points(offset(c, up, k), d, length)]
        if with_arrow and vec is not None:
            text += along_points(c, d, 2 * arrow_reach(c))
        return text

    # First look for a spot where the text and the whole arrow are clear of what is already drawn; an arrow
    # across a busy plan cannot be, so then only the text has to be clear.
    spot = None
    for with_arrow in (True, False):
        for along in (0, 1, -1, 2, -2):
            for across in (0, 1, -1, 2, -2, 3, -3, 4, -4):
                cand = offset(offset(centre, n, 26.0 * across), d, 60.0 * along)
                ends = (offset(cand, d, -length / 2.0), offset(cand, d, length / 2.0))
                if (spot is None and all(point_in_polygon(p, pts) for p in (cand,) + ends)
                        and scene.is_free(footprint(cand, with_arrow), 8.0)):
                    spot = cand
    spot = spot or centre
    scene.claim(footprint(spot))
    if vec is not None:
        reach = arrow_reach(spot)
        scene.arrow(offset(spot, d, -reach), offset(spot, d, reach), double=True, key=f"arrow:{rid}")
    scene.centred_label(offset(spot, up, 8.0), size, d, size=7.5, bold=True, layer="framing",
                        key=f"run-label:{rid}")
    for i, line in enumerate(details):
        scene.centred_label(offset(spot, up, -8.0 - 8.0 * i), line, d, size=6.5, layer="framing",
                            key=f"run-detail:{rid}" if i == 0 else None)


def draw_bearing(scene, pts, name, key):
    """A bearing wall: heavy line with short cross ticks."""
    scene.poly(pts, closed=False, width=3.0, layer="framing", key=key)
    best = max(range(len(pts) - 1), key=lambda i: (round(dist(pts[i], pts[i + 1]), 6), -i))
    for i in range(len(pts) - 1):
        a, b = pts[i], pts[i + 1]
        length = dist(a, b)
        if length < EPS:
            continue
        u = ((b[0] - a[0]) / length, (b[1] - a[1]) / length)
        n = (-u[1], u[0])
        for k in range(1, int(length // 12) + 1):
            p = offset(a, u, 12.0 * k - 6.0)
            scene.line(offset(offset(p, n, 4.5), u, 2.5), offset(offset(p, n, -4.5), u, -2.5), width=0.5,
                       layer="framing")
        if i == best:
            spots = [offset(lerp(a, b, t), n, side * 11.0) for t in (0.5, 0.25, 0.75) for side in (1, -1)]
            text = f"{name} BRG (confirmed on site)" if name else "BRG WALL (confirmed on site)"
            scene.place_label(spots, text, u, key=f"brg:{name}" if name else key + ":label")


def run_placeable(pkg, run, frame):
    """None when the run can be drawn in this frame, else the reason it cannot."""
    if run_frame(run) not in ("floorplan", "sketch"):
        return f"its frame '{run.get('frame')}' is not one this tool knows"
    if run.get("kind") == "bearing_wall" and run_points(run) is None:
        # A bearing wall on a scanned floor has no points of its own: its wall holds the position.
        if not (run.get("wall_id") in pkg.wall_line and run_frame(run) == "floorplan"):
            return null_reason(run, "points") or "no points, and its wall has no stored line in this package"
    elif run_points(run) is None or (run.get("kind") == "bearing_wall" and len(run_points(run)) < 2):
        return null_reason(run, "points") or ("no points recorded" if run.get("points") is None else
                                               "its points are not usable for its shape")
    if run_frame(run) != frame:
        return ("it is placed on the engineer's sketch only (see the sketch sheet)" if frame == "floorplan"
                else "it is placed on the scanned plan (see the other framing sheet)")
    return None


def run_kind_of(pkg, run):
    kind = run.get("kind")
    member = pkg.member_by_id.get(run.get("member_id"))
    if kind is None and member is not None:
        kind = TYPE_KIND.get(member.get("type"))
    return kind


def no_plan_reason(pkg):
    if not pkg.present["framing_plan"]:
        return "this package has no framing_plan.json (framing positions were not recorded)"
    return "no position recorded for it in framing_plan.json"


def members_with_run(pkg):
    return {r.get("member_id") for r in pkg.runs if r.get("member_id") is not None}


def members_placed(pkg):
    """Members that have at least one run that can be drawn (on the scanned plan or on the sketch)."""
    return {r.get("member_id") for r in pkg.runs if r.get("member_id") is not None
            and (run_placeable(pkg, r, "floorplan") is None or run_placeable(pkg, r, "sketch") is None)}


def framing_floor_ids(pkg):
    """Floors that get a framing sheet: a run is on the plan it was drawn on (which can be another floor than
    its member's); a member with no run is listed on its own floor."""
    with_run = members_with_run(pkg)
    used = []
    for fid in ([r.get("floor_id") for r in pkg.runs] + [s.get("floor_id") for s in pkg.sketch_rooms]
                + [m.get("floor_id") for m in pkg.members if m.get("id") not in with_run]
                + [w.get("floor_id") for w in pkg.walls if w.get("bearing") is True]):
        if fid not in used:
            used.append(fid)
    ordered = [f for f in pkg.floor_ids() if f in used]
    return ordered + [f for f in used if f not in ordered]


def sketch_rooms_on(pkg, floor_id, building_id=ANY):
    """[(room, plan points)] for the sketch rooms of a floor that have a usable outline."""
    out = []
    for room in pkg.sketch_rooms:
        raw = room.get("points")
        pts = [point_of(p) for p in raw] if isinstance(raw, list) else []
        if (room.get("floor_id") == floor_id and len(pts) >= 3 and None not in pts
                and (building_id is ANY or room.get("building_id") == building_id)):
            out.append((room, pts))
    return out


def draw_sketch_rooms(scene, pkg, views, floor_of):
    """The room rectangles the engineer drew on the sketch for orientation: light dashed outlines with their
    names. They are not measured rooms."""
    for bid, view in views.items():
        for room, plan_pts in sketch_rooms_on(pkg, floor_of(bid), bid):
            pts = [view.pt(p) for p in plan_pts]
            scene.poly(pts, width=0.6, dash=(2, 3), layer="outline", grey=0.45, key=f"sketch-room:{room.get('id')}")
            name = room.get("name") if isinstance(room.get("name"), str) and room.get("name") else "?"
            top = min(pts, key=lambda p: (p[1], p[0]))
            left = min(p[0] for p in pts if abs(p[1] - top[1]) < 1.0)
            at = (left + 6, top[1] + 12)
            text = f"{name} (sketch room {room.get('id')})"
            scene.text(at, text, size=7, layer="outline", key=f"sketch-room-name:{room.get('id')}")
            scene.claim(along_points((at[0] + text_width(clean_text(text), 7) / 2.0, at[1] - 3), (1.0, 0.0),
                                     text_width(clean_text(text), 7)))
            scene.count("sketch_rooms")


def sheet_framing(pkg, floor_id, frame, stem, list_unplaced):
    name = "(no floor given)" if floor_id is None else str(floor_id)
    scene = Scene(stem, "E-3", f"FRAMING PLAN: {name}" + (" (sketch)" if frame == "sketch" else ""))
    scene.frame = frame
    runs = [r for r in pkg.runs if r.get("floor_id") == floor_id]
    placed = [r for r in runs if run_placeable(pkg, r, frame) is None]
    # Bearing walls marked on the wall record itself, when no run already shows them.
    run_walls = {r.get("wall_id") for r in runs if r.get("kind") == "bearing_wall"}
    brg_walls = [w for w in pkg.walls_on(floor_id) if w.get("bearing") is True and w["id"] not in run_walls] \
        if frame == "floorplan" else []
    pts = {}
    if frame == "floorplan":
        for w in pkg.walls_on(floor_id):
            pts.setdefault(w.get("building_id"), []).extend(pkg.wall_line[w["id"]])
    for r in placed:
        got = run_points(r) or list(pkg.wall_line[r.get("wall_id")])
        pts.setdefault(r.get("building_id"), []).extend(got)
    if frame == "sketch":
        for room, room_pts in sketch_rooms_on(pkg, floor_id):
            pts.setdefault(room.get("building_id"), []).extend(room_pts)
    if frame == "floorplan":
        for p in pts.values():
            p.append((0.0, 0.0))
    boxes = bounding_boxes(pts)
    if not boxes:
        empty_frame(scene, ["No framing is placed on a plan for this floor",
                            "Sizes are listed at the right under 'Not placed on the plan'."])
        scene.scale_text = "no drawing"
    else:
        top = 50 + (16 if frame == "sketch" else 0)
        views = layout_views(scene, boxes, sketch=(frame == "sketch"), top_room=top)
        if frame == "floorplan":
            thin_outline(scene, pkg, views, lambda b: floor_id)
            for view in views.values():
                draw_origin(scene, view)
        if frame == "sketch":
            draw_sketch_rooms(scene, pkg, views, lambda b: floor_id)
        draw_runs(scene, pkg, views, placed, brg_walls)
        label_buildings(scene, pkg, views)
        draw_north(scene, pkg, list(views), sketch=(frame == "sketch"))
        draw_axes(scene)
        if frame == "sketch":
            x0, y0, x1, _ = scene.area
            scene.text(((x0 + x1) / 2.0, y0 + 58), SKETCH_STAMP, size=11, anchor="middle", bold=True,
                       key="sketch-stamp")
            scene.legend.append(SKETCH_LEGEND)
        else:
            scene.legend.append(AXES_LEGEND + " Light lines: walls as scanned (see E-1).")
    scene.legend.append("Arrows show the way the members run. Sizes, spacing and direction come from the member in "
                        "structure.json. A run is drawn on the plan the engineer placed it on; when its member "
                        "belongs to another floor, the label names that floor.")
    if list_unplaced:
        lines = []
        placed_members = members_placed(pkg)
        for r in runs:
            why = run_placeable(pkg, r, frame)
            other = "sketch" if frame == "floorplan" else "floorplan"
            if why is None or run_placeable(pkg, r, other) is None or r.get("member_id") in placed_members:
                continue  # drawn here, drawn on the other sheet, or its member is drawn by another run
            kind = run_kind_of(pkg, r)
            if kind == "bearing_wall":
                lines.append(f"{r.get('id')}: bearing wall {r.get('wall_id')}. Not placed: {why}")
            else:
                lines.append(not_placed_line(pkg, pkg.member_by_id.get(r.get("member_id")), kind, why, r))
            scene.count("not_placed")
        with_run = members_with_run(pkg)
        for m in pkg.members:
            if m.get("floor_id") == floor_id and m.get("id") not in with_run:
                lines.append(not_placed_line(pkg, m, TYPE_KIND.get(m.get("type"), m.get("type")),
                                             no_plan_reason(pkg)))
                scene.count("not_placed")
        if lines:
            scene.section("NOT PLACED ON THE PLAN", lines)
    keep_text_inside(scene)
    return scene


def framing_sheets(pkg):
    scenes = []
    for fid in framing_floor_ids(pkg):
        runs = [r for r in pkg.runs if r.get("floor_id") == fid]
        sketch = any(run_placeable(pkg, r, "sketch") is None for r in runs) or bool(sketch_rooms_on(pkg, fid))
        plan = (any(run_placeable(pkg, r, "floorplan") is None for r in runs) or bool(pkg.walls_on(fid))
                or not sketch)
        stem = f"E-3_{slug(fid) if fid is not None else 'no-floor'}"
        if plan:
            scenes.append(sheet_framing(pkg, fid, "floorplan", stem, True))
        if sketch:
            scenes.append(sheet_framing(pkg, fid, "sketch", stem + "_sketch" if plan else stem, not plan))
    return scenes


# ---------------------------------------------------------------------------------------------------------------------
# E-2 foundation plan

def _value(scene, record, field, fmt, missing):
    """Text for one value; a null is "?" and is remembered so the line can carry its reason."""
    v = record.get(field)
    if v is None:
        scene.unknown()
        missing.append(field)
        return "?"
    return fmt(v)


def _word(v):
    return clean_text(v) if isinstance(v, str) else (("yes" if v else "no") if isinstance(v, bool)
                                                     else plain_number(v))


def foundation_block(scene, f):
    """The written record of one foundation. A key the package does not carry is left out; a null is "?"."""
    lines = []

    def row(label, fields, make):
        have = [x for x in fields if x in f]
        if not have:
            return
        missing = []
        text = make(lambda field, fmt=inches_text: _value(scene, f, field, fmt, missing) if field in f else "-")
        reasons = {null_reason(f, m) for m in missing}
        if missing and len(missing) == len(have) and len(reasons) == 1 and None not in reasons:
            text = f"? ({reasons.pop()})"
        lines.append(f"{label}: {text}")

    row("Footing", ("footing_width_in", "footing_depth_in", "footing_bars"),
        lambda v: f"{v('footing_width_in')} wide x {v('footing_depth_in')} deep, bars {v('footing_bars', _word)}")
    row("Stem wall", ("stem_wall_height_in", "stem_wall_thickness_in"),
        lambda v: f"{v('stem_wall_height_in')} high x {v('stem_wall_thickness_in')} thick")
    row("Slab", ("slab_thickness_in",), lambda v: f"{v('slab_thickness_in')} thick")
    row("Slab moisture barrier seen", ("slab_moisture_barrier_visible",),
        lambda v: v("slab_moisture_barrier_visible", _word))
    row("Sill plate", ("sill_plate_width_in", "sill_plate_depth_in", "sill_species"),
        lambda v: f"{v('sill_plate_width_in')} x {v('sill_plate_depth_in')}, species {v('sill_species', _word)}")
    row("Anchor bolts", ("anchor_bolt_diameter_in", "anchor_bolt_spacing_in", "anchor_bolt_edge_distance_in"),
        lambda v: f"{v('anchor_bolt_diameter_in')} dia. @ {v('anchor_bolt_spacing_in')} o.c., edge distance "
                  f"{v('anchor_bolt_edge_distance_in')}")
    row("Cripple wall height", ("cripple_wall_height_in",), lambda v: v("cripple_wall_height_in"))
    row("Crawl space height", ("crawl_space_height_in",), lambda v: v("crawl_space_height_in"))
    row("Outside grade above crawl floor", ("exterior_grade_above_crawl_in",),
        lambda v: v("exterior_grade_above_crawl_in"))
    row("Concrete strength", ("concrete_strength_psi",),
        lambda v: v("concrete_strength_psi", lambda x: plain_number(x) + " psi"))
    if isinstance(f.get("concrete_strength_source"), str) and f.get("concrete_strength_source"):
        lines.append(f"Concrete strength source: {f['concrete_strength_source']}")
    return lines


def footing_text(record):
    return (f"footing {inches_text(record.get('footing_width_in'))} x "
            f"{inches_text(record.get('footing_length_in'))} x {inches_text(record.get('footing_depth_in'))} deep")


def sheet_foundation(pkg, columns=1):
    scene = Scene("E-2_foundation", "E-2", "FOUNDATION PLAN", columns=columns)
    bids = pkg.building_ids()
    lowest = {b: pkg.lowest_floor(b) for b in bids}
    runs = [r for r in pkg.runs if run_kind_of(pkg, r) in FOUNDATION_KINDS
            and r.get("floor_id") == lowest.get(r.get("building_id"))]
    has_walls = any(pkg.walls_on(lowest[b], b) for b in bids)
    frame = "floorplan" if has_walls or any(run_placeable(pkg, r, "floorplan") is None for r in runs) else (
        "sketch" if any(run_placeable(pkg, r, "sketch") is None for r in runs) else "floorplan")
    scene.frame = frame
    placed = [r for r in runs if run_placeable(pkg, r, frame) is None]
    pts = {}
    if frame == "floorplan":
        for b in bids:
            for w in pkg.walls_on(lowest[b], b):
                pts.setdefault(b, []).extend(pkg.wall_line[w["id"]])
    for r in placed:
        pts.setdefault(r.get("building_id"), []).extend(run_points(r))
    if frame == "sketch":
        for b in bids:
            for room, room_pts in sketch_rooms_on(pkg, lowest[b], b):
                pts.setdefault(b, []).extend(room_pts)
    if frame == "floorplan":
        for p in pts.values():
            p.append((0.0, 0.0))
    boxes = bounding_boxes(pts)
    foundations = records(pkg.structure, "foundations")
    located = {}
    views = {}
    if not boxes:
        reason = ("No room scan in this visit (structure only): no building outline" if
                  pkg.visit_mode == "structure_only" else "No walls in the package: no building outline")
        empty_frame(scene, [reason, "Foundation records are written at the right; nothing is placed."])
        scene.scale_text = "no drawing"
    else:
        views = layout_views(scene, boxes, sketch=(frame == "sketch"), top_room=50 + (16 if frame == "sketch"
                                                                                      else 0))
        if frame == "floorplan":
            thin_outline(scene, pkg, views, lambda b: lowest[b], exterior_only=True)
            for view in views.values():
                draw_origin(scene, view)
            for bid, view in views.items():
                mine = pkg.walls_on(lowest[bid], bid)
                if not mine:
                    continue
                ends = [view.pt(p) for w in mine for p in pkg.wall_line[w["id"]]]
                centre = (sum(p[0] for p in ends) / len(ends), sum(p[1] for p in ends) / len(ends))
                ids = {w["id"] for w in mine}
                for f in foundations:
                    for wid in as_list(f.get("wall_ids")):
                        if wid not in ids:
                            continue
                        a, b = (view.pt(p) for p in pkg.wall_line[wid])
                        out = outward_normal(a, b, centre)
                        u = ((b[0] - a[0]) / dist(a, b), (b[1] - a[1]) / dist(a, b))
                        scene.line(a, b, width=2.0, dash=(8, 3), layer="framing", key=f"foundation:{f.get('id')}")
                        kind = f["type"].replace("_", " ") if isinstance(f.get("type"), str) else "type ?"
                        scene.centred_label(offset(lerp(a, b, 0.5), out, 12.0), f"{f.get('id')} {kind} ({wid})",
                                            u, size=8, bold=True, key=f"foundation-label:{f.get('id')}:{wid}")
                        located.setdefault(f.get("id"), []).append(wid)
        if frame == "sketch":
            draw_sketch_rooms(scene, pkg, views, lambda b: lowest[b])
        draw_runs(scene, pkg, views, placed)
        label_buildings(scene, pkg, views)
        draw_north(scene, pkg, list(views), sketch=(frame == "sketch"))
        draw_axes(scene)
        if frame == "sketch":
            x0, y0, x1, _ = scene.area
            scene.text(((x0 + x1) / 2.0, y0 + 58), SKETCH_STAMP, size=11, anchor="middle", bold=True,
                       key="sketch-stamp")
            scene.legend.append(SKETCH_LEGEND)
        else:
            scene.legend.append(AXES_LEGEND + " Light lines: lowest-floor exterior walls as scanned. Heavy "
                                "dashed lines: walls a foundation record names.")
    scene.legend.append("Every ? is a value the package holds as null; reasons are on sheet N-1.")

    for f in foundations:
        fid = f.get("id")
        kind = f["type"].replace("_", " ") if isinstance(f.get("type"), str) else "type ?"
        if f.get("type") is None:
            scene.unknown()
        where = ("at " + ", ".join(located[fid])) if fid in located else "not located on the plan"
        named = [w for w in as_list(f.get("wall_ids")) if w not in located.get(fid, [])]
        if fid not in located:
            where += (" (the package names no wall for it)" if not named else
                      f" (walls {', '.join(str(w) for w in named)} are not drawn on this sheet)")
        lines = []
        if isinstance(f.get("location"), str) and f.get("location"):
            lines.append(f"Where: {f['location']}")
        scene.section(f"{fid}  {kind.upper()}  {where}", lines + foundation_block(scene, f))
        scene.count("foundations")
    if not foundations:
        scene.section("FOUNDATIONS", ["No foundation records in this package."])

    posts = []
    for ps in records(pkg.structure, "post_supports"):
        for field in ("footing_width_in", "footing_length_in", "footing_depth_in", "support_kind"):
            if ps.get(field) is None:
                scene.unknown()
        kind = ps.get("support_kind") if isinstance(ps.get("support_kind"), str) else "?"
        wall = f" (wall {ps.get('wall_id')})" if ps.get("wall_id") else ""
        posts.append(f"{ps.get('id')}{wall}: {ps.get('location') or 'location ?'}. Sits on: {kind}; "
                     f"{footing_text(ps)}")
    if posts:
        scene.section("NEW POST SUPPORT POINTS (located in words only; not placed on the plan)", posts)

    chimneys = []
    for ch in records(pkg.structure, "chimneys"):
        if any(k in ch for k in ("footing_width_in", "footing_length_in", "footing_depth_in")):
            wall = f" at {ch.get('wall_id')}" if ch.get("wall_id") else ""
            chimneys.append(f"{ch.get('id')} {ch.get('material') or '?'} chimney{wall}: {footing_text(ch)}")
            scene.unknown(sum(1 for k in ("footing_width_in", "footing_length_in", "footing_depth_in")
                              if ch.get(k) is None))
    if chimneys:
        scene.section("CHIMNEY FOOTINGS (no position in the package; not placed)", chimneys)

    lines = []
    other = "sketch" if frame == "floorplan" else "floorplan"
    placed_members = {r.get("member_id") for r in placed}
    for r in runs:
        why = run_placeable(pkg, r, frame)
        if why is not None and r.get("member_id") not in placed_members:
            if run_placeable(pkg, r, other) is None:
                why += "; see the framing sheets"
            lines.append(not_placed_line(pkg, pkg.member_by_id.get(r.get("member_id")), run_kind_of(pkg, r),
                                         why, r))
            scene.count("not_placed")
    with_run = members_with_run(pkg)
    lowest_ids = set(lowest.values())
    for m in pkg.members:
        if (TYPE_KIND.get(m.get("type")) in FOUNDATION_KINDS and m.get("id") not in with_run
                and (m.get("floor_id") in lowest_ids or not lowest_ids)):
            lines.append(not_placed_line(pkg, m, TYPE_KIND[m["type"]], no_plan_reason(pkg)))
            scene.count("not_placed")
    if lines:
        scene.section("GIRDERS AND POSTS NOT PLACED ON THE PLAN", lines)
    keep_text_inside(scene)
    return scene


# ---------------------------------------------------------------------------------------------------------------------
# N sheets: everything not verified

NULL_WALK = (("floorplan", "floorplan.json"), ("structure", "structure.json"), ("site", "site.json"),
             ("measurements", "measurements.json"), ("framing_plan", "framing_plan.json"))


def _null_lines(name, value, out):
    if isinstance(value, list):
        for v in value:
            _null_lines(name, v, out)
    elif isinstance(value, dict):
        reasons = value.get("null_reasons")
        if isinstance(reasons, dict) and reasons:
            by_reason = {}
            for field, why in reasons.items():
                why = why if isinstance(why, str) and why.strip() else "no reason given in the package"
                by_reason.setdefault(why, []).append(str(field))
            rid = value.get("id")
            for why, fields in by_reason.items():
                out.append(f"{name}{' ' + str(rid) if rid is not None else ''}: {', '.join(fields)}: {why}")
        for key, v in value.items():
            if isinstance(v, (list, dict)) and key not in ("null_reasons", "method_by_field"):
                _null_lines(f"{name}.{key}", v, out)


def not_verified_sections(pkg):
    """[(heading, [lines])] plus the counts for the index."""
    sections, counts = [], {}
    for attr, file_name in NULL_WALK:
        doc = getattr(pkg, attr)
        lines = []
        for key, value in doc.items():
            if isinstance(value, (list, dict)):
                _null_lines(key, value, lines)
        if lines:
            sections.append((f"NULL VALUES IN {file_name} (record: fields: the package's reason)", lines))
        counts["null_value_lines"] = counts.get("null_value_lines", 0) + len(lines)

    closed, mode, not_done = [], [], []
    for item in records(pkg.checklist, "items"):
        line = f"{item.get('id')} {item.get('title') or ''}".strip()
        if item.get("status") == "closed_with_reason":
            why = item.get("reason") if isinstance(item.get("reason"), str) and item.get("reason") else \
                "no reason given in the package"
            # Not needed for the visit mode, or for the job type (D-JT-6: a deck-only or retaining-wall-only visit).
            (mode if item.get("mode_scope") in ("optional_for_mode", "optional_for_job_type") else closed).append(
                f"{line}: {why}")
        elif item.get("status") == "not_done":
            not_done.append(line + (" (required)" if item.get("required") is True else " (optional)"))
    if closed:
        sections.append(("CHECKLIST ITEMS CLOSED WITH A REASON (needed, could not be done)", closed))
    if not_done:
        sections.append(("CHECKLIST ITEMS NOT DONE (no reason in the package)", not_done))
    if mode:
        sections.append((f"NOT NEEDED FOR THIS VISIT TYPE (visit mode: {pkg.visit_mode or 'not stated'})", mode))
    counts.update(checklist_closed_with_reason=len(closed), checklist_not_done=len(not_done),
                  checklist_not_needed_for_mode=len(mode))

    pins = []
    for pin in records(pkg.drawing_pins, "pins"):
        if pin.get("status") == "cant_verify":
            why = pin.get("reason") if isinstance(pin.get("reason"), str) and pin.get("reason") else \
                "no reason given in the package"
            number = f" (pin number {pin.get('number')})" if pin.get("number") is not None else ""
            page = f", drawing page {pin.get('page')}" if pin.get("page") is not None else ""
            item = f", checklist item {pin.get('item_id')}" if pin.get("item_id") else ""
            pins.append(f"{pin.get('id')}{number}{item}{page}: {why}")
    if pins:
        sections.append(("DRAWING PINS MARKED CAN'T VERIFY", pins))
    counts["pins_cant_verify"] = len(pins)
    if not sections:
        sections.append(("NOT VERIFIED", ["The package lists nothing as not verified."]))
    return sections, counts


# ---------------------------------------------------------------------------------------------------------------------
# Side panel, text sheets, title block

BODY_SIZE, HEAD_SIZE, LINE_H = 7.0, 7.5, 9.0


def panel_entries(scene):
    """The side panel as (text, bold) lines before wrapping; ("", False) is a blank line."""
    entries = []
    for heading, paragraphs in scene.sections:
        entries.append((heading, True))
        entries += [(p, False) for p in paragraphs]
        entries.append(("", False))
    if scene.notes:
        entries.append(("NOTES ([n] on the drawing)", True))
        entries += [(f"[{i + 1}] {n}", False) for i, n in enumerate(scene.notes)]
    while entries and entries[-1][0] == "":
        entries.pop()
    return entries


def flow_text(scene, entries, columns):
    """Write entries down the columns [(x, top, bottom, width)]. Returns the entries that did not fit
    (the rest of a half-written entry included), so nothing is dropped."""
    col, y = 0, None
    entries = list(entries)
    while entries:
        text, bold = entries[0]
        size = HEAD_SIZE if bold else BODY_SIZE
        while col < len(columns):
            x, top, bottom, width = columns[col]
            if y is None:
                y = top + LINE_H
            if text == "" and y == top + LINE_H:
                break  # no blank line at the top of a column
            need = LINE_H * (3 if bold else 1)  # a heading keeps at least two lines under it
            if y + need - LINE_H <= bottom:
                break
            col, y = col + 1, None
        if col >= len(columns):
            return entries
        x, top, bottom, width = columns[col]
        if text == "":
            if y != top + LINE_H:
                y += LINE_H * 0.6
            entries.pop(0)
            continue
        lines = wrap_text(text, width - (0 if bold else 8), size, bold)
        used = 0
        for i, line in enumerate(lines):
            if y > bottom:
                break
            scene.text((x + (0 if bold or i == 0 else 8), y), line, size=size, bold=bold, layer="panel")
            y += LINE_H
            used += 1
        if used < len(lines):
            entries[0] = (" ".join(lines[used:]), bold)
            col, y = col + 1, None
        else:
            entries.pop(0)
    return []


def panel_columns(scene):
    x1 = SHEET_W - MARGIN
    top, bottom = MARGIN + 6, SHEET_H - MARGIN - 6
    if scene.text_only:
        n = 4
        w = (x1 - MARGIN) / n
        head = 34
        return [(MARGIN + w * i + 8, top + head, bottom - (TITLE_H if i == n - 1 else 0), w - 16)
                for i in range(n)]
    cols = []
    for i in range(scene.columns):
        left = x1 - COL_W * (scene.columns - i)
        cols.append((left + 8, top, bottom - (TITLE_H if i == scene.columns - 1 else 0), COL_W - 16))
    return cols


def draw_chrome(scene, pkg, number, total):
    """Border, drawing heading, legend, side panel lines and the title block."""
    x0, y0, x1, y1 = MARGIN, MARGIN, SHEET_W - MARGIN, SHEET_H - MARGIN
    scene.poly([(x0, y0), (x1, y0), (x1, y1), (x0, y1)], width=1.2, layer="frame", key="border")
    if scene.text_only:
        scene.text((x0 + 8, y0 + 20), f"{scene.sheet_no}  {scene.title}", size=12, bold=True, layer="title",
                   key="heading")
    else:
        px = x1 - COL_W * scene.columns
        scene.line((px, y0), (px, y1), width=0.8, layer="frame")
        scene.text((x0 + 8, y0 + 20), f"{scene.sheet_no}  {scene.title}", size=12, bold=True, layer="title",
                   key="heading")
        if scene.scale_text and scene.scale_text != "no drawing":
            text = f"Scale: {scene.scale_text}"
            if not scene.scale_text.startswith("NOT TO SCALE"):
                text += f" when printed at {SHEET_SIZE_TEXT} (100%)"
            scene.text((x0 + 8, y0 + 32), text, size=8, layer="title", key="scale")
        for i, line in enumerate(scene.top_lines):
            scene.text((x0 + 8, y0 + 43 + 9 * i), line, size=7, layer="title", key="floor-data" if i == 0 else None)
        wrapped = [w for line in scene.legend for w in wrap_text(line, px - x0 - 70, 6.5)]
        for i, line in enumerate(wrapped):
            scene.text((x0 + 60, y1 - 8 - 8.5 * (len(wrapped) - 1 - i)), line, size=6.5, layer="title")
    # title block, bottom right
    tx0, ty0 = x1 - COL_W, y1 - TITLE_H
    scene.poly([(tx0, ty0), (x1, ty0), (x1, y1), (tx0, y1)], width=1.0, layer="title", key="title-block")
    m = pkg.manifest
    mode = pkg.visit_mode or "full (not stated in the package)"
    engineer = as_dict(m.get("visited_by")).get("engineer_id")
    rows = [(DRAFT_TEXT, 8.5, True, "title:draft"),
            (f"{scene.sheet_no}  {scene.title}", 9.5, True, "title:sheet"),
            (f"Project number: {m.get('project_number') if m.get('project_number') is not None else '?'}", 7.5,
             False, "title:project"),
            (f"Visit: {m.get('visit_id') if m.get('visit_id') is not None else '?'}", 7.5, False, "title:visit"),
            (f"Visit date: {m.get('date') if m.get('date') is not None else '?'}", 7.5, False, "title:date"),
            (f"Visit mode: {mode}", 7.5, False, "title:mode"),
            (f"Engineer ID: {engineer if engineer is not None else '?'}", 7.5, False, "title:engineer"),
            (f"Sheet {number} of {total}   Sheet size {SHEET_SIZE_TEXT}   Package format "
             f"{m.get('format_version') if m.get('format_version') is not None else '?'}", 6.5, False,
             "title:count")]
    y = ty0 + 14
    for text, size, bold, key in rows:
        for line in wrap_text(text, COL_W - 16, size, bold)[:2]:
            scene.text((tx0 + 8, y), line, size=size, bold=bold, layer="title", key=key)
            y += size + 4.2
            key = None
        if text is DRAFT_TEXT:
            y = ty0 + 36
    scene.line((tx0, ty0 + 21), (x1, ty0 + 21), width=0.6, layer="title")


def text_sheets(stem, sheet_no_prefix, title, entries, numbered):
    """Full-sheet text pages for a list of entries. `numbered` True: N-1, N-2 ...; False: one parent's notes."""
    scenes = []
    while entries:
        n = len(scenes) + 1
        if numbered:
            scene = Scene(f"{sheet_no_prefix}-{n}_{stem}", f"{sheet_no_prefix}-{n}", title, text_only=True)
        else:
            scene = Scene(f"{stem}_notes{'' if n == 1 else n}", sheet_no_prefix,
                          f"{title}: notes continued" + ("" if n == 1 else f" ({n})"), text_only=True)
        left = flow_text(scene, entries, panel_columns(scene))
        if len(left) == len(entries) and left[0] == entries[0]:
            raise SheetError("a note does not fit on an empty sheet")  # cannot happen with wrapped text
        scene.count("text_lines", sum(1 for i in scene.items if i["layer"] == "panel"))
        scenes.append(scene)
        entries = left
    return scenes


# ---------------------------------------------------------------------------------------------------------------------
# All sheets of one package

def build_scenes(pkg):
    """Returns (scenes in page order, counts from the not-verified walk)."""
    drawn = []
    floor_ids = pkg.floor_ids()
    if floor_ids:
        for i, fid in enumerate(floor_ids):
            drawn.append(sheet_floor_plan(pkg, fid, i == 0))
    else:
        scene = Scene("E-1_no-floors", "E-1", "EXISTING FLOOR PLAN")
        scene.frame = "floorplan"
        scene.scale_text = "no drawing"
        why = "This package has no floorplan.json" if not pkg.present["floorplan"] else \
            "floorplan.json lists no floors and no walls"
        empty_frame(scene, [("No room scan in this visit (structure only): no floor plan"
                             if pkg.visit_mode == "structure_only" else "No floor plan in this package"), why])
        drawn.append(scene)
    foundation = sheet_foundation(pkg)
    if flow_text(Scene("trial", "", ""), panel_entries(foundation), panel_columns(foundation)):
        foundation = sheet_foundation(pkg, columns=2)  # a long foundation list gets a second text column
    drawn.append(foundation)
    if pkg.members or pkg.runs or any(w.get("bearing") is True for w in pkg.walls):
        drawn += framing_sheets(pkg)

    scenes = []
    for scene in drawn:
        left = flow_text(scene, panel_entries(scene), panel_columns(scene))
        scenes.append(scene)
        if left:
            extra = text_sheets(scene.file_stem, scene.sheet_no, scene.title, left, numbered=False)
            scene.continued_on = [s.file_stem for s in extra]
            scenes += extra
    sections, nv_counts = not_verified_sections(pkg)
    entries = [("Every value the package holds as not verified, with the reason the package gives. "
                "Nothing here was checked again by this tool.", False), ("", False)]
    for heading, lines in sections:
        entries.append((heading, True))
        entries += [(line, False) for line in lines]
        entries.append(("", False))
    scenes += text_sheets("not-verified", "N", "NOT VERIFIED", entries[:-1], numbered=True)
    for i, scene in enumerate(scenes):
        draw_chrome(scene, pkg, i + 1, len(scenes))
        cont = scene.continued_on
        if cont:
            x0, _, x1, y1 = scene.area
            scene.text((x1 - 8, y1 - 8), f"Notes continue on sheet {', '.join(cont)}", size=7.5, anchor="end",
                       bold=True, layer="title", key="notes-continue")
    return scenes, nv_counts


# ---------------------------------------------------------------------------------------------------------------------
# Back-end 1: SVG

def _xml(s):
    return s.replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;").replace('"', "&quot;")


def _grey(g):
    v = int(round(max(0.0, min(1.0, g)) * 255))
    return "#%02x%02x%02x" % (v, v, v)


def _svg_points(pts):
    return " ".join(f"{fnum(p[0])},{fnum(p[1])}" for p in pts)


def _svg_item(item):
    t = item["t"]
    if t == "text":
        x, y = item["at"]
        attrs = f'x="{fnum(x)}" y="{fnum(y)}" font-size="{fnum(item["size"])}"'
        if item["anchor"] != "start":
            attrs += f' text-anchor="{item["anchor"]}"'
        if item["bold"]:
            attrs += ' font-weight="bold"'
        if item["angle"]:
            attrs += f' transform="rotate({fnum(-item["angle"])} {fnum(x)} {fnum(y)})"'
        return [f'<text {attrs}>{_xml(item["s"])}</text>']
    if t == "arrow":
        a, b, heads = arrow_parts(item)
        out = [f'<line x1="{fnum(a[0])}" y1="{fnum(a[1])}" x2="{fnum(b[0])}" y2="{fnum(b[1])}" '
               f'stroke="#000000" stroke-width="{fnum(item["w"])}"/>']
        out += [f'<polygon points="{_svg_points(h)}" fill="#000000"/>' for h in heads]
        return out
    stroke = f'stroke="{_grey(item["grey"])}" stroke-width="{fnum(item["w"])}"'
    if item["dash"]:
        stroke += ' stroke-dasharray="' + " ".join(fnum(d) for d in item["dash"]) + '"'
    if t == "line":
        a, b = item["a"], item["b"]
        return [f'<line x1="{fnum(a[0])}" y1="{fnum(a[1])}" x2="{fnum(b[0])}" y2="{fnum(b[1])}" {stroke}/>']
    fill = "none" if item["fill"] is None else _grey(item["fill"])
    tag = "polygon" if item["closed"] else "polyline"
    return [f'<{tag} points="{_svg_points(item["pts"])}" fill="{fill}" {stroke}/>']


def write_svg(scene):
    out = ['<?xml version="1.0" encoding="UTF-8"?>',
           f'<svg xmlns="http://www.w3.org/2000/svg" width="17in" height="11in" '
           f'viewBox="0 0 {fnum(SHEET_W)} {fnum(SHEET_H)}" font-family="Helvetica, Arial, sans-serif">',
           f'<title>{_xml(clean_text(scene.sheet_no + " " + scene.title))}</title>',
           f'<rect x="0" y="0" width="{fnum(SHEET_W)}" height="{fnum(SHEET_H)}" fill="#ffffff"/>']
    for layer in LAYERS:
        items = [i for i in scene.items if i["layer"] == layer]
        if not items:
            continue
        out.append(f'<g id="layer-{layer}">')
        for item in items:
            out += _svg_item(item)
        out.append("</g>")
    out.append("</svg>")
    return "\n".join(out) + "\n"


# ---------------------------------------------------------------------------------------------------------------------
# Back-end 2: a minimal PDF 1.4 (one page per sheet, built-in Helvetica, nothing compressed)

def pdf_string(text):
    """A PDF literal string in WinAnsi: backslash and brackets escaped, non-ASCII as octal, the rest plain."""
    out = []
    for ch in clean_text(text):
        o = ord(ch)
        if ch in "\\()":
            out.append("\\" + ch)
        elif o > 126:
            out.append("\\%03o" % o)
        else:
            out.append(ch)
    return "(" + "".join(out) + ")"


def _pdf_path(pts, closed):
    ops = [f"{fnum(pts[0][0])} {fnum(SHEET_H - pts[0][1])} m"]
    ops += [f"{fnum(p[0])} {fnum(SHEET_H - p[1])} l" for p in pts[1:]]
    if closed:
        ops.append("h")
    return " ".join(ops)


def _pdf_item(item):
    t = item["t"]
    if t == "text":
        x, y = item["at"]
        width = text_width(item["s"], item["size"], item["bold"])
        shift = {"start": 0.0, "middle": -width / 2.0, "end": -width}[item["anchor"]]
        a = math.radians(item["angle"])
        c, s = math.cos(a), math.sin(a)
        px, py = x + shift * c, (SHEET_H - y) + shift * s
        return [f"BT /{'F2' if item['bold'] else 'F1'} {fnum(item['size'])} Tf 0 g "
                f"{fnum_4(c)} {fnum_4(s)} {fnum_4(-s)} {fnum_4(c)} {fnum(px)} {fnum(py)} Tm "
                f"{pdf_string(item['s'])} Tj ET"]
    if t == "arrow":
        a, b, heads = arrow_parts(item)
        out = [f"{fnum(item['w'])} w [] 0 d 0 G {_pdf_path([a, b], False)} S"]
        out += [f"0 g {_pdf_path(h, True)} f" for h in heads]
        return out
    dash = "[" + " ".join(fnum(d) for d in item["dash"]) + "] 0 d" if item["dash"] else "[] 0 d"
    head = f"{fnum(item['w'])} w {dash} {fnum(item['grey'])} G"
    if t == "line":
        return [f"{head} {_pdf_path([item['a'], item['b']], False)} S"]
    if item["fill"] is not None:
        return [f"{head} {fnum(item['fill'])} g {_pdf_path(item['pts'], item['closed'])} B"]
    return [f"{head} {_pdf_path(item['pts'], item['closed'])} S"]


def fnum_4(v):
    s = ("%.4f" % v).rstrip("0").rstrip(".")
    return "0" if s in ("-0", "") else s


def pdf_date(date_text):
    """The package's visit date as a PDF date, or None when it is not a plain YYYY-MM-DD."""
    m = re.fullmatch(r"(\d{4})-(\d{2})-(\d{2})", date_text) if isinstance(date_text, str) else None
    return f"D:{m.group(1)}{m.group(2)}{m.group(3)}000000Z" if m else None


def write_pdf(scenes, title, date_text=None):
    """The sheets as one PDF, bytes. Objects: 1 catalog, 2 page tree, 3 and 4 fonts, 5 info, then a page
    object and its content stream per sheet."""
    objects = [None, None,
               b"<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica /Encoding /WinAnsiEncoding >>",
               b"<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica-Bold /Encoding /WinAnsiEncoding >>"]
    info = f"<< /Title {pdf_string(title)} /Producer {pdf_string(TOOL)}"
    date = pdf_date(date_text)
    if date:
        info += f" /CreationDate {pdf_string(date)}"
    objects.append((info + " >>").encode("ascii"))
    kids = []
    for scene in scenes:
        ops = []
        for layer in LAYERS:
            for item in scene.items:
                if item["layer"] == layer:
                    ops += _pdf_item(item)
        stream = ("\n".join(ops) + "\n").encode("ascii")
        page_no = len(objects) + 1
        kids.append(page_no)
        objects.append((f"<< /Type /Page /Parent 2 0 R /MediaBox [0 0 {fnum(SHEET_W)} {fnum(SHEET_H)}] "
                        f"/Resources << /Font << /F1 3 0 R /F2 4 0 R >> >> /Contents {page_no + 1} 0 R >>"
                        ).encode("ascii"))
        objects.append(b"<< /Length " + str(len(stream)).encode("ascii") + b" >>\nstream\n" + stream +
                       b"endstream")
    objects[0] = b"<< /Type /Catalog /Pages 2 0 R >>"
    objects[1] = ("<< /Type /Pages /Kids [" + " ".join(f"{k} 0 R" for k in kids) +
                  f"] /Count {len(kids)} >>").encode("ascii")
    out = bytearray(b"%PDF-1.4\n%\xe2\xe3\xcf\xd3\n")
    offsets = []
    for i, body in enumerate(objects):
        offsets.append(len(out))
        out += f"{i + 1} 0 obj\n".encode("ascii") + body + b"\nendobj\n"
    xref = len(out)
    out += f"xref\n0 {len(objects) + 1}\n".encode("ascii") + b"0000000000 65535 f \n"
    for off in offsets:
        out += ("%010d 00000 n \n" % off).encode("ascii")
    out += (f"trailer\n<< /Size {len(objects) + 1} /Root 1 0 R /Info 5 0 R >>\nstartxref\n{xref}\n%%EOF\n"
            ).encode("ascii")
    return bytes(out)


# ---------------------------------------------------------------------------------------------------------------------
# Output files

OUR_FILE = re.compile(r"^(E-\d+_[A-Za-z0-9_-]+|N-\d+_not-verified)\.svg$")


def build_outputs(package_dir):
    """{file name: bytes} for one package: every sheet as SVG, sheets.pdf and sheets_index.json."""
    pkg = Package(package_dir)
    scenes, nv_counts = build_scenes(pkg)
    outputs = {}
    sheets = []
    for i, scene in enumerate(scenes):
        name = scene.file_stem + ".svg"
        if name in outputs:
            raise SheetError(f"two sheets would be written to {name}: floor ids differ only in punctuation")
        outputs[name] = write_svg(scene).encode("utf-8")
        sheets.append({"page": i + 1, "sheet": scene.sheet_no, "title": clean_text(scene.title), "file": name,
                       "scale": scene.scale_text, "frame": scene.frame,
                       "keyed_notes": len(scene.notes), "counts": dict(sorted(scene.counts.items()))})
    m = pkg.manifest
    outputs["sheets.pdf"] = write_pdf(scenes, f"Site Capture draft sheets {m.get('visit_id') or ''}".strip(),
                                      m.get("date"))
    index = {"tool": TOOL, "draft": DRAFT_TEXT, "sheet_size_in": [17, 11],
             "project_number": m.get("project_number"), "visit_id": m.get("visit_id"), "visit_date": m.get("date"),
             "visit_mode": pkg.visit_mode or "full",
             "package_files_read": [f for n, f in PACKAGE_FILES if pkg.present[n]],
             "sheets": sheets,
             "unknown_values_drawn": sum(s["counts"].get("unknown_values", 0) for s in sheets),
             "not_verified": dict(sorted(nv_counts.items()))}
    outputs["sheets_index.json"] = (json.dumps(index, indent=1, ensure_ascii=True) + "\n").encode("ascii")
    return outputs


def main(argv=None):
    ap = argparse.ArgumentParser(description="Draw draft existing-conditions sheets from a capture package.")
    ap.add_argument("package", help="package folder (the one holding manifest.json)")
    ap.add_argument("--out", required=True, help="folder to write to (made if missing)")
    ap.add_argument("--check", action="store_true", help="write nothing; fail if --out differs from a fresh run")
    args = ap.parse_args(argv)
    try:
        outputs = build_outputs(args.package)
    except SheetError as e:
        print(f"sheets: {e}", file=sys.stderr)
        return 2
    try:
        existing = sorted(os.listdir(args.out))
    except OSError:
        existing = []
    old = [n for n in existing if OUR_FILE.match(n) and n not in outputs]
    if args.check:
        stale = []
        for name, data in outputs.items():
            try:
                with open(os.path.join(args.out, name), "rb") as f:
                    if f.read() != data:
                        stale.append(name)
            except OSError:
                stale.append(name)
        stale += [f"{n} (no longer made)" for n in old]
        if stale:
            print(f"sheets: out of date: {', '.join(stale)}. Run without --check to refresh.", file=sys.stderr)
            return 1
        print(f"sheets: {args.out} is up to date ({len(outputs)} files)")
        return 0
    os.makedirs(args.out, exist_ok=True)
    for name in old:
        os.remove(os.path.join(args.out, name))
    for name, data in outputs.items():
        with open(os.path.join(args.out, name), "wb") as f:
            f.write(data)
    print(f"sheets: wrote {len(outputs)} files to {args.out}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
