#!/usr/bin/env python3
"""Source of truth for the capture package schema v0.1 (DRAFT).

Run `python3 tools/schema/build_schemas.py` to (re)write contracts/package-schema/v0.1/*.schema.json.
`--check` exits 1 if the files on disk differ (used by `make test`).

Records that hold measured values get the shared evidence fields (docs/PACKAGE_SCHEMA.md §3) merged in, so each
generated schema is flat, standard JSON Schema (draft 2020-12) with additionalProperties false.
Value properties carry "x-value": true: the validator requires a null_reasons entry for each one that is null.
"""
import json
import pathlib
import sys

VERSION = "0.1"
ROOT = pathlib.Path(__file__).resolve().parents[2]
OUT = ROOT / "contracts" / "package-schema" / f"v{VERSION}"
COPY = ROOT / "tools" / "validator" / "schemas" / f"v{VERSION}"  # so the validator folder works on its own

METHODS = ["measured", "scan", "seen", "estimated"]
VISIT_ID = r"^V[0-9]{8}-[0-9A-HJKMNP-TV-Z]{8}$"
PROJECT_NUMBER = r"^[0-9]{10}$"
PHOTO_ID = r"^IMG_[0-9]{3,}$"
NOTE_ID = r"^NOTE_[0-9]{3,}$"
PIN_ID = r"^PIN-[0-9]+$"
ENGINEER_ID = r"^ENG-[0-9A-Z]{4,}$"
TIMESTAMP = r"^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}(\.[0-9]+)?Z$"
DATE = r"^[0-9]{4}-[0-9]{2}-[0-9]{2}$"
FLOOR_IDS = ["basement", "first", "second", "third", "attic"]


def s(pattern=None, enum=None, nullable=False):
    d = {"type": ["string", "null"] if nullable else "string"}
    if pattern:
        d["pattern"] = pattern
    if enum:
        d = {"enum": enum + ([None] if nullable else [])}
    return d


def idref(prefix, nullable=False):
    return s(pattern=rf"^{prefix}-[0-9A-Za-z]+$", nullable=nullable)


def idlist(prefix):
    return {"type": "array", "items": idref(prefix)}


def num(minimum=None, value=True):
    d = {"type": ["number", "null"]}
    if minimum is not None:
        d["minimum"] = minimum
    if value:
        d["x-value"] = True
    return d


def val(schema):
    """Mark any (nullable) schema as a value field."""
    schema = dict(schema)
    schema["x-value"] = True
    return schema


def int_val(minimum=0):
    return {"type": ["integer", "null"], "minimum": minimum, "x-value": True}


DIRECTION = {"x-value": True, "anyOf": [{"enum": ["x", "y"]}, {"type": "number", "minimum": 0, "exclusiveMaximum": 360},
                                        {"type": "null"}]}
POINT = {"type": "object", "additionalProperties": False, "required": ["x_ft", "y_ft"],
         "properties": {"x_ft": {"type": "number"}, "y_ft": {"type": "number"}}}
GPS = {"type": ["object", "null"], "additionalProperties": False, "required": ["lat", "lon", "accuracy_m"],
       "properties": {"lat": {"type": "number", "minimum": -90, "maximum": 90},
                      "lon": {"type": "number", "minimum": -180, "maximum": 180},
                      "accuracy_m": {"type": "number", "minimum": 0}}, "x-value": True}

EVIDENCE = {
    "method": {"enum": METHODS + [None]},
    "method_by_field": {"type": "object", "additionalProperties": {"enum": METHODS}},
    "photos": {"type": "array", "items": s(PHOTO_ID)},
    "notes": {"type": "array", "items": s(NOTE_ID)},
    "recorded_by": s(ENGINEER_ID),
    "recorded_at": s(TIMESTAMP),
    "null_reasons": {"type": "object", "additionalProperties": {"type": "string", "minLength": 3}},
    "note": {"type": ["string", "null"]},
    "carried_from_visit": s(VISIT_ID, nullable=True),
}
EVIDENCE_REQUIRED = ["method", "method_by_field", "photos", "notes", "recorded_by", "recorded_at", "null_reasons",
                     "note"]


def record(prefix, props, required_extra=(), optional=None):
    """A record with an id, its own properties and the evidence fields.

    `optional` = properties added after format 0.1 first shipped (round 3). They are never `required`, so a v0.1
    package without them stays valid. An optional value field (x-value) that IS present and null still needs a reason.
    """
    p = {"id": idref(prefix)}
    p.update(props)
    p.update(optional or {})
    p.update(EVIDENCE)
    req = ["id"] + list(props.keys()) + EVIDENCE_REQUIRED
    req = [r for r in req if r not in ("carried_from_visit", "removal_source")] + list(required_extra)
    return {"type": "object", "additionalProperties": False, "required": req, "properties": p}


def arr(item):
    return {"type": "array", "items": item}


def top(title, required, props, description):
    return {"$schema": "https://json-schema.org/draft/2020-12/schema",
            "$id": f"https://prostruct.example/site-capture/package/v{VERSION}/{title}",
            "title": title, "description": description + " DRAFT until Utsav confirms.",
            "type": "object", "additionalProperties": False, "required": required, "properties": props}


HEADER = {"format_version": {"const": VERSION}, "project_number": s(PROJECT_NUMBER), "visit_id": s(VISIT_ID)}
HEADER_REQ = ["format_version", "project_number", "visit_id"]

CONDITION = val({"enum": ["good", "fair", "poor", "damaged", None]})
YES_NO = {"type": ["boolean", "null"]}

# Round 3 (D-CL-1): optional additions. Never required; "unknown / can't see / can't tell / no stamp" is null + a reason.
FLOOR_OPTIONAL = {
    # Top of the wall's top plate above this floor. Not the same as a room's ceiling height.
    "plate_height_ft": num(0),
    # Clear height from the top of the ceiling joists above this floor to the underside of the roof framing.
    "attic_clear_height_ft": num(0),
}

floorplan = top("floorplan.json", HEADER_REQ + ["buildings", "floors", "wall_types", "walls", "openings", "rooms"], {
    **HEADER,
    "buildings": arr(record("B", {
        "name": {"type": "string"},
        "origin": {"type": "string", "minLength": 5},
        "x_axis": {"type": "string", "minLength": 3},
        "y_axis": {"type": "string", "minLength": 3},
        "north_angle_deg": val({"type": ["number", "null"], "minimum": 0, "exclusiveMaximum": 360}),
        "floor_ids": arr({"enum": FLOOR_IDS}),
        # At least 2 per building, checked by the validator (not here): a visit mode can make them optional.
        "tape_check_ids": {"type": "array", "items": idref("M")},
    }, optional={
        # stucco / other brittle (brick veneer, stone) / flexible (siding, panel).
        "exterior_wall_finish": val({"enum": ["stucco", "brittle_other", "flexible", None]}),
    })),
    "floors": arr({"type": "object", "additionalProperties": False,
                   "required": ["id", "building_id", "level_ft", "ceiling_height_ft", "floor_depth_in",
                                "roof_slope_in_per_ft"] + EVIDENCE_REQUIRED,
                   "properties": {"id": {"enum": FLOOR_IDS}, "building_id": idref("B"), "level_ft": num(),
                                  "ceiling_height_ft": num(0), "floor_depth_in": num(0),
                                  "roof_slope_in_per_ft": num(0), **FLOOR_OPTIONAL, **EVIDENCE}}),
    "wall_types": arr(record("WT", {
        "thickness_in": num(0), "includes_finishes": val({"type": ["boolean", "null"]}),
        "measured_at_wall_id": idref("W"), "measured_at_opening_id": idref("O", nullable=True),
        "stud_width_in": num(0), "stud_depth_in": num(0),
    }, optional={"stud_spacing_in": num(0)})),
    "walls": arr(record("W", {
        "building_id": idref("B"), "floor_id": {"enum": FLOOR_IDS}, "start": POINT, "end": POINT,
        "wall_type_id": val(idref("WT", nullable=True)), "thickness_in": num(0), "height_ft": num(0),
        "side": {"enum": ["exterior", "interior"]}, "status": {"enum": ["existing", "to_be_removed"]},
        "removal_source": {"type": ["object", "null"], "additionalProperties": False, "required": ["kind", "ref"],
                           "properties": {"kind": {"enum": ["scope_text", "plan_sheet"]},
                                          "ref": {"type": "string", "minLength": 2}}},
        "bearing": val({"type": ["boolean", "null"]}),
    })),
    "openings": arr(record("O", {
        "kind": {"enum": ["door", "window", "opening"]}, "wall_id": idref("W"), "offset_ft": num(0),
        "width_ft": num(0), "height_ft": num(0), "sill_height_ft": num(0),
    })),
    "rooms": arr(record("R", {
        "name": {"type": "string", "minLength": 2}, "floor_id": {"enum": FLOOR_IDS},
        "scan_file": {"type": ["string", "null"], "pattern": r"^scans/R-[0-9A-Za-z]+\.usdz$"},
        "wall_ids": idlist("W"), "ceiling_height_ft": num(0),
    })),
}, "Buildings, floors, wall types, walls, openings and rooms. One origin per building.")

MEMBER_TYPES = ["joist", "ceiling_joist", "rafter", "beam", "header", "girder", "post", "stud"]
structure = top("structure.json", HEADER_REQ + ["members", "foundations", "sheathing", "hardware", "chimneys",
                                                "roofing"], {
    **HEADER,
    "members": arr(record("(J|CJ|RF|BM|H|G|P|ST)", {
        "type": {"enum": MEMBER_TYPES}, "floor_id": {"enum": FLOOR_IDS}, "location": {"type": "string"},
        "room_id": idref("R", nullable=True), "nominal": val({"type": ["string", "null"]}),
        "width_in": num(0), "depth_in": num(0), "plies": int_val(1), "spacing_in": num(0), "span_ft": num(0),
        "direction": DIRECTION, "species_grade": val({"type": ["string", "null"]}), "condition": CONDITION,
        "condition_note": {"type": ["string", "null"]},
    })),
    "foundations": arr(record("F", {
        "type": val({"enum": ["slab_on_grade", "crawlspace", "basement", "pier_and_beam", "other", None]}),
        "location": {"type": "string"}, "wall_ids": idlist("W"),
        "footing_width_in": num(0), "footing_depth_in": num(0), "stem_wall_height_in": num(0),
        "stem_wall_thickness_in": num(0), "crawl_space_height_in": num(0), "slab_thickness_in": num(0),
        "sill_plate_width_in": num(0), "sill_plate_depth_in": num(0), "anchor_bolt_diameter_in": num(0),
        "anchor_bolt_spacing_in": num(0), "anchor_bolt_edge_distance_in": num(0),
    }, optional={
        # Reinforcing bars in the existing footing. "#4" = a bar half an inch across.
        "footing_bars": val({"enum": ["none", "one_no4_top_and_bottom", "two_no4_top_and_bottom", None]}),
        # Only from a record (old drawings, a test report). Never a guess; the record is named in the words field.
        "concrete_strength_psi": num(0), "concrete_strength_source": {"type": ["string", "null"]},
        # From the grade stamp on the sill plate.
        "sill_species": val({"enum": ["df_l", "hem_fir", "other", None]}),
        "cripple_wall_height_in": num(0),  # 0 = no cripple wall
        # Outside ground above the crawl-space ground (0 = level). Lower outside ground: null with that reason.
        "exterior_grade_above_crawl_in": num(0),
        "slab_moisture_barrier_visible": val(YES_NO),
    })),
    "sheathing": arr(record("SH", {
        "wall_ids": idlist("W"),
        "material": val({"enum": ["none", "diagonal_boards", "horizontal_boards", "plywood", "osb", "let_in_brace",
                                  "other", None]}),
        "thickness_in": num(0), "seen_at": {"type": "string"},
    })),
    "hardware": arr(record("HW", {
        "kind": {"enum": ["holddown", "strap", "tie", "other"]}, "label": val({"type": ["string", "null"]}),
        "wall_id": idref("W", nullable=True), "location": {"type": "string"},
    })),
    "chimneys": arr(record("CH", {
        "material": val({"enum": ["brick", "block", "stone", "concrete", "metal_flue", "other", None]}),
        "plan_width_ft": num(0), "plan_depth_ft": num(0), "height_above_roof_ft": num(0), "condition": CONDITION,
        "wall_id": idref("W", nullable=True),
    }, optional={
        "reinforced": val(YES_NO), "anchored": val(YES_NO),
        "position": val({"enum": ["exterior_wall", "interior", None]}),
        "stories": int_val(1),
        "footing_width_in": num(0), "footing_length_in": num(0), "footing_depth_in": num(0),
        "serves": val({"type": ["string", "null"]}),
        "affected_by_work": val(YES_NO),
    })),
    "roofing": arr(record("RC", {
        "building_id": idref("B"),
        "material": val({"enum": ["asphalt_shingle", "tile_clay", "tile_concrete", "metal", "wood_shake", "built_up",
                                  "other", None]}),
        "layers": int_val(1),
        "roof_sheathing": val({"enum": ["skip_boards", "plywood", "osb", "boards", "unknown", None]}),
    })),
    # Round 3 (D-CL-1), optional list: what exists TODAY at a place where the scope puts a new post (never the new post).
    "post_supports": arr(record("PS", {
        "location": {"type": "string", "minLength": 2}, "wall_id": idref("W", nullable=True),
        "support_kind": val({"enum": ["slab", "footing", "girder", None]}),
        "footing_width_in": num(0), "footing_length_in": num(0), "footing_depth_in": num(0),
    })),
}, "Framing members, foundation, sheathing, hardware, chimneys and roofing. Actual measured sizes.")

# The scanned wall a site distance is measured from. Null (with a reason in null_reasons) when the visit has no room
# scan. Not a value: it never asks for a method. Was a required wall ID before visit modes.
WALL_OR_REASON = {**idref("W", nullable=True), "x-null-reason": True}
site = top("site.json", HEADER_REQ + ["ground_slopes", "property_lines", "nearby_structures", "utilities", "yard"], {
    **HEADER,
    "ground_slopes": arr(record("GS", {
        "building_id": idref("B"), "near_wall_id": WALL_OR_REASON, "direction": DIRECTION, "drop_ft": num(),
        "over_distance_ft": num(0),
    })),
    "property_lines": arr(record("PL", {
        "side": {"enum": ["front", "rear", "left", "right"]}, "from_wall_id": WALL_OR_REASON, "distance_ft": num(0),
        "identified_by": {"enum": ["survey_marker", "fence", "owner", "plans", "other"]},
        "identified_note": {"type": ["string", "null"]},
    })),
    "nearby_structures": arr(record("NS", {
        "kind": {"type": "string"}, "description": {"type": "string"}, "from_wall_id": WALL_OR_REASON,
        "distance_ft": num(0),
    })),
    "utilities": arr(record("U", {
        "kind": {"enum": ["electrical_panel", "water_heater", "gas_meter"]},
        "wall_id": val(idref("W", nullable=True)),
    })),
    "yard": {"type": "object", "additionalProperties": False, "required": ["photos", "note"],
             "properties": {"photos": {"type": "array", "items": s(PHOTO_ID)}, "note": {"type": ["string", "null"]}}},
}, "Site context: ground slope, property lines, nearby structures, utilities, yard.")

measurements = top("measurements.json", HEADER_REQ + ["measurements"], {
    **HEADER,
    "measurements": arr(record("M", {
        "kind": {"enum": ["tape_check", "span", "height", "opening", "other"]}, "length_ft": num(0),
        "from": {"type": "string"}, "to": {"type": "string"}, "wall_id": idref("W", nullable=True),
        "building_id": idref("B", nullable=True), "used_for": {"type": "array", "items": {"type": "string"}},
        "plan_length_ft": num(0), "difference_in": {"type": ["number", "null"]},
    })),
}, "Every typed tape measurement. tape_check rows compare a taped overall dimension with the plan.")

checklist = top("checklist.json", HEADER_REQ + ["job_type", "standard_list_version", "question_set_id", "fable",
                                                "items"], {
    **HEADER,
    "job_type": {"enum": ["adu", "garage_conversion", "addition", "remodel"]},
    "standard_list_version": {"type": "string"},
    "question_set_id": {"type": ["string", "null"]},
    "fable": {"type": "object", "additionalProperties": False, "required": ["status", "schema_version"],
              "properties": {"status": {"enum": ["ok", "failed", "standin"]},
                             "schema_version": {"type": ["string", "null"]}}},
    "items": arr({"type": "object", "additionalProperties": False,
                  "required": ["id", "source", "section", "title", "how", "required", "status", "reason", "captures"],
                  "properties": {"id": {"type": "string"}, "source": {"enum": ["standard", "plan_gen", "fable"]},
                                 "section": {"type": "string"}, "title": {"type": "string"},
                                 "how": {"enum": ["scan", "photo", "measurement", "note", "form", "auto"]},
                                 "required": {"type": "boolean"},
                                 "status": {"enum": ["done", "closed_with_reason", "not_done"]},
                                 "reason": {"type": ["string", "null"]},
                                 "captures": {"type": "array", "items": {"type": "string"}},
                                 # Optional (visit modes): the mode made this item optional. Then required is false
                                 # and an item not done is closed with a reason that names the mode.
                                 "mode_scope": {"enum": ["optional_for_mode"]},
                                 # Optional (drawing pins): the item was closed by these pins of drawing_pins.json
                                 # (then status is closed_with_reason and the reason names the pins).
                                 "closed_by_pins": {"type": "array", "items": s(PIN_ID), "minItems": 1}}}),
}, "Every checklist item with its status, reason if missed, and linked captures.")

# Round 3, Part D1 (D-FP-1): framing placed on the plan. A whole new OPTIONAL file; a package without it is as before.
# A run links to its member (sizes, spacing and direction stay in structure.json) and adds where it is. The rules the
# schema can't say (which kind is which shape, when points may be null, which frame a floor uses) are in the validator.
FRAMING_KINDS = ["joists", "ceiling_joists", "rafters", "beam", "girder", "header", "post", "bearing_wall"]
framing_plan = top("framing_plan.json", HEADER_REQ + ["runs"], {
    **HEADER,
    # Rooms drawn by hand on the not-to-scale sketch grid (floors without a scan). Never measured rooms.
    "sketch_rooms": arr(record("SK", {
        "name": {"type": "string", "minLength": 2}, "building_id": idref("B"), "floor_id": {"enum": FLOOR_IDS},
        "points": {"type": "array", "items": POINT, "minItems": 3},
    })),
    "runs": arr(record("FP", {
        "kind": {"enum": FRAMING_KINDS},
        "member_id": idref("(J|CJ|RF|BM|H|G|P)", nullable=True), "wall_id": idref("W", nullable=True),
        "building_id": idref("B"), "floor_id": {"enum": FLOOR_IDS}, "room_id": idref("R", nullable=True),
        "shape": {"enum": ["area", "line", "point"]},
        # Same frame as floorplan.json when frame is "floorplan"; sketch-grid squares when it is "sketch".
        "points": {"type": ["array", "null"], "items": POINT},
        "frame": {"enum": ["floorplan", "sketch"]},
    }, optional={"sketch_room_id": idref("SK")})),
}, "Where framing is on the plan: runs that link to structure.members (or to a bearing wall). Optional file.")

VISIT_MODES = ["full", "structure_only", "verify_drawings"]
FILE_ENTRY = {"type": "object", "additionalProperties": False, "required": ["path", "bytes", "sha256", "content_type"],
              "properties": {"path": {"type": "string",
                                      "pattern": r"^(?!manifest\.json$)(?!/)(?!.*(^|/)\.\.(/|$))[A-Za-z0-9_\-./]+$"},
                             "bytes": {"type": "integer", "minimum": 0},
                             "sha256": {"type": "string", "pattern": "^[0-9a-f]{64}$"},
                             "content_type": {"type": "string"}}}
manifest = top("manifest.json", ["format", "format_version", "project_number", "visit_id", "replaces", "date",
                                 "started_at", "ended_at", "visited_by", "job_type", "address", "gps", "null_reasons",
                                 "device", "checklist_summary", "standins_active", "hub_project_link", "files"], {
    "format": {"const": "site-capture-package"},
    **HEADER,
    "replaces": s(VISIT_ID, nullable=True),
    "date": s(DATE), "started_at": s(TIMESTAMP), "ended_at": s(TIMESTAMP),
    "visited_by": {"type": "object", "additionalProperties": False, "required": ["engineer_id", "name"],
                   "properties": {"engineer_id": s(ENGINEER_ID), "name": {"type": "string", "minLength": 1}}},
    "job_type": {"enum": ["adu", "garage_conversion", "addition", "remodel"]},
    "address": {"type": "string", "minLength": 5},
    "gps": GPS,
    "null_reasons": {"type": "object", "additionalProperties": {"type": "string", "minLength": 3}},
    "device": {"type": "object", "additionalProperties": False,
               "required": ["model", "os_version", "app_version", "app_build"],
               "properties": {k: {"type": "string"} for k in ["model", "os_version", "app_version", "app_build"]}},
    "checklist_summary": {"type": "object", "additionalProperties": False,
                          "required": ["required_total", "required_done", "required_closed_with_reason",
                                       "optional_total", "optional_done"],
                          "properties": {k: {"type": "integer", "minimum": 0} for k in
                                         ["required_total", "required_done", "required_closed_with_reason",
                                          "optional_total", "optional_done"]}},
    "standins_active": {"type": "array", "items": {"type": "string"}},
    "hub_project_link": {"type": ["string", "null"]},
    "files": {"type": "array", "items": FILE_ENTRY, "minItems": 1},
    # Optional (never in `required`): what kind of visit this was. Absent = "full" (every v0.1 package before modes).
    "visit_mode": {"enum": VISIT_MODES},
}, "Index of the package. Written last: its presence means the package is complete.")

POSE = {"type": ["object", "null"], "additionalProperties": False, "required": ["frame", "transform"],
        "properties": {"frame": {"type": "string"},
                       "transform": {"type": "array", "items": {"type": "number"}, "minItems": 16, "maxItems": 16}},
        "x-value": True}
photo = {"$schema": "https://json-schema.org/draft/2020-12/schema",
         "$id": f"https://prostruct.example/site-capture/package/v{VERSION}/photo.json", "title": "photos/IMG_nnn.json",
         "description": "Tags of one photo. pose = 4x4 column-major camera transform in the room scan's frame, or null"
                        " with a reason. DRAFT until Utsav confirms.",
         "type": "object", "additionalProperties": False,
         "required": ["format_version", "id", "file", "taken_at", "taken_by", "room_id", "checklist_item_ids",
                      "element_ids", "wall_id", "gps", "pose", "width_px", "height_px", "null_reasons",
                      "carried_from_visit"],
         "properties": {"format_version": {"const": VERSION}, "id": s(PHOTO_ID),
                        "file": s(r"^photos/IMG_[0-9]{3,}\.jpg$"), "taken_at": s(TIMESTAMP),
                        "taken_by": s(ENGINEER_ID), "room_id": idref("R", nullable=True),
                        "checklist_item_ids": arr({"type": "string"}), "element_ids": arr({"type": "string"}),
                        "wall_id": idref("W", nullable=True), "gps": GPS, "pose": POSE,
                        "width_px": {"type": "integer", "minimum": 1}, "height_px": {"type": "integer", "minimum": 1},
                        "null_reasons": EVIDENCE["null_reasons"],
                        "carried_from_visit": EVIDENCE["carried_from_visit"]}}
note = {"$schema": "https://json-schema.org/draft/2020-12/schema",
        "$id": f"https://prostruct.example/site-capture/package/v{VERSION}/note.json", "title": "notes/NOTE_nnn.json",
        "description": "One voice note: audio file, on-device transcript and tags. DRAFT until Utsav confirms.",
        "type": "object", "additionalProperties": False,
        "required": ["format_version", "id", "audio_file", "recorded_at", "recorded_by", "duration_s", "room_id",
                     "photo_id", "checklist_item_id", "transcript", "locale", "null_reasons", "carried_from_visit"],
        "properties": {"format_version": {"const": VERSION}, "id": s(NOTE_ID),
                       "audio_file": s(r"^notes/NOTE_[0-9]{3,}\.m4a$"), "recorded_at": s(TIMESTAMP),
                       "recorded_by": s(ENGINEER_ID), "duration_s": {"type": "number", "minimum": 0},
                       "room_id": idref("R", nullable=True), "photo_id": s(PHOTO_ID, nullable=True),
                       "checklist_item_id": {"type": ["string", "null"]},
                       "transcript": val({"type": ["string", "null"]}), "locale": {"type": "string"},
                       "null_reasons": EVIDENCE["null_reasons"],
                       "carried_from_visit": EVIDENCE["carried_from_visit"]}}

# Utsav's format (samples/site_answers_SAMPLE_v2.json). Kept loose where his draft may change; the validator checks
# the rules (every site-visit question closed, exact text, values match elements).
ANSWER_VALUE = {"type": ["number", "string", "boolean", "null"]}
site_answers = {"$schema": "https://json-schema.org/draft/2020-12/schema",
                "$id": "https://prostruct.example/site-capture/site-answers/0.2-draft",
                "title": "site_answers.json",
                "description": "Answers to plan gen site questions. Utsav's draft format 0.2-draft.",
                "type": "object", "additionalProperties": False,
                "required": ["format", "format_version", "project_number", "question_set_id", "visit_id", "answers"],
                "properties": {
                    "_note": {"type": "string"}, "format": {"const": "site-answers"},
                    "format_version": {"const": "0.2-draft"}, "project_number": s(PROJECT_NUMBER),
                    "question_set_id": {"type": ["string", "null"]}, "visit_id": {"type": "string"},
                    "answers": arr({"type": "object", "additionalProperties": False,
                                    "required": ["key", "question", "element_ids", "answer", "method",
                                                 "method_by_field", "photos", "answered_by", "answered_at", "note"],
                                    "properties": {
                                        "key": {"type": "string"}, "question": {"type": "string"},
                                        "element_ids": arr({"type": "string"}),
                                        "answer": {"type": ["object", "null"], "additionalProperties": ANSWER_VALUE},
                                        "null_reason": {"type": "string", "minLength": 3},
                                        "null_reasons": EVIDENCE["null_reasons"],
                                        "method": {"enum": METHODS + [None]},
                                        "method_by_field": EVIDENCE["method_by_field"],
                                        "photos": arr(s(PHOTO_ID)), "photo_null_reason": {"type": "string"},
                                        "answered_by": {"type": "string"}, "answered_at": s(TIMESTAMP),
                                        "note": {"type": ["string", "null"]},
                                        "carried_from_visit": EVIDENCE["carried_from_visit"]}})}}

# Optional file (round 3, D-PIN-1): numbered pins the engineer dropped on a downloaded drawing. Written only when the
# visit has pins. x_frac / y_frac are fractions of the page as shown, from its top-left corner; a pin is only ever where
# the engineer tapped. The drawing itself is not in the package: `drawings` names the Hub file and its version.
drawing_pins = top("drawing_pins.json", HEADER_REQ + ["drawings", "pins"], {
    **HEADER,
    "drawings": arr({"type": "object", "additionalProperties": False,
                     "required": ["file_id", "kind", "pages", "bytes", "updated_at", "null_reasons"],
                     "properties": {"file_id": {"type": "string", "minLength": 1}, "kind": {"enum": ["pdf", "image"]},
                                    "pages": {"type": ["integer", "null"], "minimum": 1},
                                    "bytes": {"type": ["integer", "null"], "minimum": 0},
                                    "updated_at": {"type": ["string", "null"]},
                                    "null_reasons": EVIDENCE["null_reasons"]}}),
    "pins": arr({"type": "object", "additionalProperties": False,
                 "required": ["id", "number", "drawing_file_id", "page", "x_frac", "y_frac", "item_id", "status",
                              "values", "reason", "photos", "element_ids", "recorded_by", "recorded_at", "note"],
                 "properties": {"id": s(PIN_ID), "number": {"type": "integer", "minimum": 1},
                                "drawing_file_id": {"type": "string", "minLength": 1},
                                "page": {"type": "integer", "minimum": 1},
                                "x_frac": {"type": "number", "minimum": 0, "maximum": 1},
                                "y_frac": {"type": "number", "minimum": 0, "maximum": 1},
                                "item_id": {"type": ["string", "null"]},
                                "status": {"enum": ["confirmed", "different", "cant_verify", None]},
                                "values": {"type": ["object", "null"], "additionalProperties": ANSWER_VALUE},
                                "reason": {"type": ["string", "null"]},
                                "photos": arr(s(PHOTO_ID)), "photo_null_reason": {"type": "string", "minLength": 3},
                                "element_ids": arr({"type": "string"}),
                                "recorded_by": s(ENGINEER_ID), "recorded_at": s(TIMESTAMP),
                                "note": {"type": ["string", "null"]},
                                "carried_from_visit": EVIDENCE["carried_from_visit"]}}),
}, "Optional. Numbered pins on downloaded drawings: confirmed as drawn, different, or can't verify.")

SCHEMAS = {"manifest": manifest, "floorplan": floorplan, "structure": structure, "site": site,
           "measurements": measurements, "checklist": checklist, "photo": photo, "note": note,
           "site_answers": site_answers, "drawing_pins": drawing_pins, "framing_plan": framing_plan}


def render(obj):
    return json.dumps(obj, indent=2, ensure_ascii=False) + "\n"


def main():
    check = "--check" in sys.argv
    stale = []
    for out in (OUT, COPY):
        out.mkdir(parents=True, exist_ok=True)
        for name, schema in SCHEMAS.items():
            path = out / f"{name}.schema.json"
            text = render(schema)
            if check:
                if not path.exists() or path.read_text() != text:
                    stale.append(str(path.relative_to(ROOT)))
            else:
                path.write_text(text)
    if stale:
        print("schemas out of date, run tools/schema/build_schemas.py:", ", ".join(stale))
        sys.exit(1)
    print("schemas", "up to date" if check else f"written to {OUT.relative_to(ROOT)}")


if __name__ == "__main__":
    main()
