#!/usr/bin/env python3
"""Validate one capture package folder (format 0.1, DRAFT).

    python3 validate_package.py <package folder> [--questions site_questions.json] [--json] [--allow-missing-manifest]

Exit code 0 = valid, 1 = invalid, 2 = usage error. Python 3.10+, standard library only.

Checks: JSON schemas (contracts/package-schema/v0.1), every listed file present with the right size and SHA-256, no
unlisted files, project number and visit ID the same everywhere, null values have reasons, references point at real
elements, tape checks, wall types, removal sources, site answers (every site-visit question closed, exact text, values
equal to the elements they name), checklist review gate, visit mode (manifest visit_mode + checklist mode_scope),
drawing pins (the optional drawing_pins.json + checklist closed_by_pins), and no email addresses or phone numbers in any
text.
"""
from __future__ import annotations

import argparse
import hashlib
import json
import pathlib
import re
import sys

HERE = pathlib.Path(__file__).resolve().parent
SCHEMA_DIRS = [HERE / "schemas" / "v0.1", HERE.parents[1] / "contracts" / "package-schema" / "v0.1"]
DATA_FILES = {"floorplan.json": "floorplan", "structure.json": "structure", "site.json": "site",
              "measurements.json": "measurements", "checklist.json": "checklist", "site_answers.json": "site_answers"}
# Files a package may have. Checked like the data files when present (schema, project and visit IDs, photo IDs, text).
OPTIONAL_DATA_FILES = {"drawing_pins.json": "drawing_pins"}
EMAIL = re.compile(r"[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}")
PHONE = re.compile(r"(?<![\w.])(\+?1[\s.-]?)?\(?\d{3}\)?[\s.-]\d{3}[\s.-]\d{4}(?![\w.])")
TYPE_MAP = {"object": dict, "array": list, "string": str, "boolean": bool, "null": type(None)}


class Report:
    def __init__(self):
        self.errors: list[str] = []
        self.warnings: list[str] = []

    def err(self, where: str, msg: str):
        self.errors.append(f"{where}: {msg}")

    def warn(self, where: str, msg: str):
        self.warnings.append(f"{where}: {msg}")


# ---------------------------------------------------------------- minimal JSON Schema (the subset our schemas use)

def _is_type(value, t):
    if t == "integer":
        return isinstance(value, int) and not isinstance(value, bool)
    if t == "number":
        return isinstance(value, (int, float)) and not isinstance(value, bool)
    return isinstance(value, TYPE_MAP[t])


def check_schema(value, schema, where, rep: Report):
    if "const" in schema and value != schema["const"]:
        rep.err(where, f"must be {schema['const']!r}, got {value!r}")
        return
    if "enum" in schema and value not in schema["enum"]:
        rep.err(where, f"{value!r} is not one of {schema['enum']}")
        return
    if "anyOf" in schema:
        for option in schema["anyOf"]:
            probe = Report()
            check_schema(value, option, where, probe)
            if not probe.errors:
                break
        else:
            rep.err(where, f"{value!r} does not match any allowed form")
        return
    if "type" in schema:
        types = schema["type"] if isinstance(schema["type"], list) else [schema["type"]]
        if not any(_is_type(value, t) for t in types):
            rep.err(where, f"expected {'/'.join(types)}, got {type(value).__name__}")
            return
    if isinstance(value, str):
        if "pattern" in schema and not re.search(schema["pattern"], value):
            rep.err(where, f"{value!r} does not match {schema['pattern']}")
        if len(value) < schema.get("minLength", 0):
            rep.err(where, "text too short")
    if isinstance(value, (int, float)) and not isinstance(value, bool):
        if "minimum" in schema and value < schema["minimum"]:
            rep.err(where, f"{value} is below {schema['minimum']}")
        if "maximum" in schema and value > schema["maximum"]:
            rep.err(where, f"{value} is above {schema['maximum']}")
        if "exclusiveMaximum" in schema and value >= schema["exclusiveMaximum"]:
            rep.err(where, f"{value} must be below {schema['exclusiveMaximum']}")
    if isinstance(value, list):
        if len(value) < schema.get("minItems", 0):
            rep.err(where, f"needs at least {schema['minItems']} items")
        if "maxItems" in schema and len(value) > schema["maxItems"]:
            rep.err(where, f"at most {schema['maxItems']} items")
        if "items" in schema:
            for i, item in enumerate(value):
                check_schema(item, schema["items"], f"{where}[{i}]", rep)
    if isinstance(value, dict):
        props = schema.get("properties", {})
        for key in schema.get("required", []):
            if key not in value:
                rep.err(where, f"missing field '{key}'")
        extra = schema.get("additionalProperties", True)
        for key, item in value.items():
            if key in props:
                check_schema(item, props[key], f"{where}.{key}", rep)
            elif extra is False:
                rep.err(where, f"unknown field '{key}'")
            elif isinstance(extra, dict):
                check_schema(item, extra, f"{where}.{key}", rep)


def load_schemas():
    for d in SCHEMA_DIRS:
        if (d / "manifest.schema.json").exists():
            return {p.name.removesuffix(".schema.json"): json.loads(p.read_text()) for p in d.glob("*.schema.json")}
    sys.exit("schemas not found next to the validator or in contracts/package-schema/v0.1")


# ---------------------------------------------------------------- helpers

def value_fields(schema_for_record) -> list[str]:
    return [k for k, v in schema_for_record.get("properties", {}).items() if v.get("x-value")]


def record_schemas(schema):
    """Yield (list field, item schema) for every array of records in a top-level schema."""
    for key, prop in schema.get("properties", {}).items():
        if prop.get("type") == "array" and isinstance(prop.get("items"), dict) and "properties" in prop["items"]:
            yield key, prop["items"]


def check_evidence(rec, rec_schema, where, rep: Report):
    vf = value_fields(rec_schema)
    if not vf:
        return
    reasons = rec.get("null_reasons", {}) or {}
    # A value field that is not in the record at all is one of the optional additions (the schema check has already
    # reported a missing required field): nothing was recorded, so no reason is needed. Present and null needs one.
    nulls = [f for f in vf if f in rec and rec[f] is None]
    # Links that may be null with a reason (x-null-reason): the wall a site distance was taped from, with no scan.
    nulls += [k for k, v in rec_schema.get("properties", {}).items() if v.get("x-null-reason") and k in rec and rec[k] is None]
    for f in nulls:
        if f not in reasons:
            rep.err(where, f"'{f}' is null without a reason in null_reasons (never a guess)")
        elif len(str(reasons[f]).strip()) < 3:
            rep.err(where, f"the reason for '{f}' is blank or too short (at least 3 characters)")
    for f in reasons:
        if f not in rec:
            rep.err(where, f"null_reasons names unknown field '{f}'")
        elif rec.get(f) is not None:
            rep.err(where, f"null_reasons gives a reason for '{f}' but it has a value")
    if "method" in rec_schema.get("properties", {}):
        has_value = any(rec.get(f) is not None for f in vf)
        if has_value and rec.get("method") is None:
            rep.err(where, "has values but no method")
        mbf = rec.get("method_by_field", {}) or {}
        for f, m in mbf.items():
            if f not in vf:
                rep.err(where, f"method_by_field names '{f}', which is not a value field")
            elif m == rec.get("method"):
                rep.err(where, f"method_by_field['{f}'] repeats the main method; list only fields that differ")
            elif rec.get(f) is None:
                rep.err(where, f"method_by_field['{f}'] given for a null value")


def scan_text(obj, where, rep: Report):
    if isinstance(obj, dict):
        for k, v in obj.items():
            scan_text(v, f"{where}.{k}", rep)
    elif isinstance(obj, list):
        for i, v in enumerate(obj):
            scan_text(v, f"{where}[{i}]", rep)
    elif isinstance(obj, str):
        if EMAIL.search(obj):
            rep.err(where, "looks like an email address (no client names, phones or emails in a package)")
        if PHONE.search(obj):
            rep.err(where, "looks like a phone number (no client names, phones or emails in a package)")


def sha256_of(path: pathlib.Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def load_json(path: pathlib.Path, rep: Report):
    try:
        return json.loads(path.read_text(encoding="utf-8"))
    except FileNotFoundError:
        rep.err(path.name, "file missing")
    except json.JSONDecodeError as e:
        rep.err(path.name, f"not valid JSON ({e})")
    return None


# ---------------------------------------------------------------- the package

def validate(folder: pathlib.Path, questions_path: pathlib.Path | None = None,
             allow_missing_manifest: bool = False) -> Report:
    rep = Report()
    schemas = load_schemas()
    if not folder.is_dir():
        rep.err(str(folder), "not a folder")
        return rep

    manifest_path = folder / "manifest.json"
    manifest = None
    if manifest_path.exists():
        manifest = load_json(manifest_path, rep)
        if manifest is not None:
            check_schema(manifest, schemas["manifest"], "manifest.json", rep)
    elif not allow_missing_manifest:
        rep.err("manifest.json", "missing: the package is not complete (manifest.json is uploaded last)")

    # files listed vs on disk
    on_disk = {p.relative_to(folder).as_posix() for p in folder.rglob("*") if p.is_file()}
    on_disk.discard("manifest.json")
    if manifest and isinstance(manifest.get("files"), list):
        listed = {}
        for i, entry in enumerate(manifest["files"]):
            path = entry.get("path") if isinstance(entry, dict) else None
            if not path:
                continue
            if path in listed:
                rep.err(f"manifest.json files[{i}]", f"'{path}' listed twice")
            listed[path] = entry
            fp = folder / path
            if not fp.is_file():
                rep.err(f"manifest.json files[{i}]", f"'{path}' is listed but missing")
                continue
            if fp.stat().st_size != entry.get("bytes"):
                rep.err(path, f"size {fp.stat().st_size} differs from manifest {entry.get('bytes')}")
            if sha256_of(fp) != entry.get("sha256"):
                rep.err(path, "SHA-256 differs from manifest")
        for path in sorted(on_disk - set(listed)):
            rep.err(path, "file is not listed in manifest.json")

    # data files
    data = {}
    for name, schema_name in DATA_FILES.items():
        obj = load_json(folder / name, rep)
        if obj is None:
            continue
        data[schema_name] = obj
        check_schema(obj, schemas[schema_name], name, rep)
        for list_key, rec_schema in record_schemas(schemas[schema_name]):
            for i, rec in enumerate(obj.get(list_key, []) or []):
                if isinstance(rec, dict):
                    check_evidence(rec, rec_schema, f"{name} {list_key}[{i}] {rec.get('id', '')}".strip(), rep)
    for name, schema_name in OPTIONAL_DATA_FILES.items():
        if (folder / name).is_file():
            obj = load_json(folder / name, rep)
            if obj is not None:
                check_schema(obj, schemas[schema_name], name, rep)
                if isinstance(obj, dict):
                    data[schema_name] = obj
    photos, notes = {}, {}
    for p in sorted(folder.glob("photos/*.json")):
        obj = load_json(p, rep)
        if obj is not None:
            check_schema(obj, schemas["photo"], f"photos/{p.name}", rep)
            check_evidence(obj, schemas["photo"], f"photos/{p.name}", rep)
            photos[obj.get("id")] = obj
            if obj.get("file") and not (folder / obj["file"]).is_file():
                rep.err(f"photos/{p.name}", f"image '{obj['file']}' missing")
    for p in sorted(folder.glob("notes/*.json")):
        obj = load_json(p, rep)
        if obj is not None:
            check_schema(obj, schemas["note"], f"notes/{p.name}", rep)
            check_evidence(obj, schemas["note"], f"notes/{p.name}", rep)
            notes[obj.get("id")] = obj
            if obj.get("audio_file") and not (folder / obj["audio_file"]).is_file():
                rep.err(f"notes/{p.name}", f"audio '{obj['audio_file']}' missing")

    # same project and visit everywhere
    project = manifest.get("project_number") if manifest else None
    visit = manifest.get("visit_id") if manifest else None
    if manifest and folder.name != visit:
        rep.err("manifest.json", f"visit_id {visit} differs from folder name {folder.name}")
    if manifest and folder.parent.name.isdigit() and folder.parent.name != project:
        rep.err("manifest.json", f"project_number {project} differs from parent folder {folder.parent.name}")
    for name, obj in list(data.items()) + [(f"photo {k}", v) for k, v in photos.items()]:
        if project is None:
            project = obj.get("project_number")
        if "project_number" in obj and obj.get("project_number") != project:
            rep.err(name, f"project_number {obj.get('project_number')} differs from {project} (never mix projects)")
        if name != "site_answers" and "visit_id" in obj and visit and obj.get("visit_id") != visit:
            rep.err(name, f"visit_id {obj.get('visit_id')} differs from {visit}")
    if "site_answers" in data and visit and data["site_answers"].get("visit_id") != visit:
        rep.err("site_answers.json", "visit_id differs from the manifest")

    if manifest and isinstance(manifest.get("started_at"), str) and isinstance(manifest.get("ended_at"), str) \
            and manifest["ended_at"] < manifest["started_at"]:
        rep.err("manifest.json", "ended_at is before started_at")
    if manifest and manifest.get("replaces") == visit:
        rep.err("manifest.json", "replaces cannot name its own visit")
    if manifest and manifest.get("gps") is None and "gps" not in (manifest.get("null_reasons") or {}):
        rep.err("manifest.json", "gps is null without a reason")

    check_references(data, photos, notes, rep, manifest)
    check_site_answers(data, questions_path, photos, rep)
    check_checklist(data, manifest, rep)
    check_drawing_pins(data, rep)

    for name, obj in data.items():
        scan_text(obj, name + ".json", rep)
    for k, obj in photos.items():
        scan_text(obj, f"photos/{k}.json", rep)
    for k, obj in notes.items():
        scan_text(obj, f"notes/{k}.json", rep)
    if manifest:
        scan_text({k: v for k, v in manifest.items() if k != "files"}, "manifest.json", rep)
    return rep


def all_elements(data):
    out = {}
    for name in ("floorplan", "structure", "site", "measurements"):
        for key, value in (data.get(name) or {}).items():
            if isinstance(value, list):
                for rec in value:
                    if isinstance(rec, dict) and "id" in rec:
                        out[str(rec["id"]) if key != "floors" else f"floor:{rec['id']}"] = rec
    return out


def check_references(data, photos, notes, rep: Report, manifest):
    fp = data.get("floorplan") or {}
    elements = all_elements(data)
    walls = {w["id"]: w for w in fp.get("walls", []) if isinstance(w, dict)}
    types = {t["id"]: t for t in fp.get("wall_types", []) if isinstance(t, dict)}
    floors = {f["id"] for f in fp.get("floors", []) if isinstance(f, dict)}
    building_floors = {(f.get("building_id"), f["id"]) for f in fp.get("floors", []) if isinstance(f, dict)}
    buildings = {b["id"]: b for b in fp.get("buildings", []) if isinstance(b, dict)}
    measures = {m["id"]: m for m in (data.get("measurements") or {}).get("measurements", []) if isinstance(m, dict)}

    def ref(where, value, pool, what):
        if value is not None and value not in pool:
            rep.err(where, f"{what} '{value}' does not exist in this package")

    # Two overall tape checks per building, unless the visit mode made them optional (checklist item BLD-3 carries
    # mode_scope). Was "minItems: 2" in the schema before visit modes.
    tape_out_of_scope = any(isinstance(i, dict) and i.get("id") == "BLD-3" and i.get("mode_scope")
                            for i in (data.get("checklist") or {}).get("items", []))
    for b in buildings.values():
        if len(b.get("tape_check_ids", [])) < 2 and not tape_out_of_scope:
            rep.err(f"building {b['id']}", f"needs at least 2 overall tape checks (has {len(b.get('tape_check_ids', []))})")
        tape = [measures.get(t) for t in b.get("tape_check_ids", [])]
        for t, m in zip(b.get("tape_check_ids", []), tape):
            if m is None:
                rep.err(f"building {b['id']}", f"tape check '{t}' not in measurements.json")
            elif m.get("kind") != "tape_check":
                rep.err(f"building {b['id']}", f"'{t}' is not a tape_check measurement")
        for fid in b.get("floor_ids", []):
            if (b["id"], fid) not in building_floors:
                rep.err(f"building {b['id']}", f"floor '{fid}' of this building not in floors")
    for f in fp.get("floors", []):
        ref(f"floor {f.get('id')}", f.get("building_id"), buildings, "building")
    for w in walls.values():
        where = f"wall {w['id']}"
        ref(where, w.get("building_id"), buildings, "building")
        if (w.get("building_id"), w.get("floor_id")) not in building_floors:
            rep.err(where, f"floor '{w.get('floor_id')}' of building '{w.get('building_id')}' does not exist in this package")
        ref(where, w.get("wall_type_id"), types, "wall type")
        if w.get("status") == "to_be_removed" and not w.get("removal_source"):
            rep.err(where, "to_be_removed needs removal_source (scope text or plan sheet)")
        if w.get("status") == "existing" and w.get("removal_source"):
            rep.err(where, "an existing wall has a removal_source")
        t = types.get(w.get("wall_type_id"))
        if t and w.get("thickness_in") != t.get("thickness_in"):
            rep.err(where, f"thickness_in {w.get('thickness_in')} differs from its type {t['id']} "
                           f"({t.get('thickness_in')})")
        if w.get("start") == w.get("end"):
            rep.err(where, "start and end are the same point")
    for t in types.values():
        ref(f"wall type {t['id']}", t.get("measured_at_wall_id"), walls, "wall")
        ref(f"wall type {t['id']}", t.get("measured_at_opening_id"), elements, "opening")
    for o in fp.get("openings", []):
        ref(f"opening {o.get('id')}", o.get("wall_id"), walls, "wall")
    for r in fp.get("rooms", []):
        ref(f"room {r.get('id')}", r.get("floor_id"), floors, "floor")
        for wid in r.get("wall_ids", []):
            ref(f"room {r.get('id')}", wid, walls, "wall")
    st = data.get("structure") or {}
    for key in ("members", "foundations", "sheathing", "hardware", "chimneys", "roofing", "post_supports"):
        for rec in st.get(key, []):
            where = f"{key} {rec.get('id')}"
            if key == "foundations":
                # Concrete strength is only ever copied from a record, and the record is named.
                psi, source = rec.get("concrete_strength_psi"), rec.get("concrete_strength_source")
                if psi is not None and len(str(source or "").strip()) < 3:
                    rep.err(where, "concrete_strength_psi needs concrete_strength_source (the record it came from)")
                if psi is None and source:
                    rep.err(where, "concrete_strength_source given without concrete_strength_psi")
            if "floor_id" in rec:
                ref(where, rec.get("floor_id"), floors, "floor")
            for k in ("room_id",):
                ref(where, rec.get(k), elements, "room")
            for k in ("wall_id",):
                ref(where, rec.get(k), walls, "wall")
            for wid in rec.get("wall_ids", []) or []:
                ref(where, wid, walls, "wall")
            if "building_id" in rec:
                ref(where, rec.get("building_id"), buildings, "building")
    site = data.get("site") or {}
    for key, field in (("ground_slopes", "near_wall_id"), ("property_lines", "from_wall_id"),
                       ("nearby_structures", "from_wall_id"), ("utilities", "wall_id")):
        for rec in site.get(key, []):
            ref(f"{key} {rec.get('id')}", rec.get(field), walls, "wall")
    for rec in (data.get("measurements") or {}).get("measurements", []):
        where = f"measurement {rec.get('id')}"
        ref(where, rec.get("wall_id"), walls, "wall")
        ref(where, rec.get("building_id"), buildings, "building")
        if rec.get("kind") == "tape_check":
            if rec.get("plan_length_ft") is None and "plan_length_ft" not in (rec.get("null_reasons") or {}):
                rep.err(where, "tape_check needs plan_length_ft (or a reason)")
            if rec.get("length_ft") is not None and rec.get("plan_length_ft") is not None:
                diff = round((rec["length_ft"] - rec["plan_length_ft"]) * 12, 2)
                if rec.get("difference_in") is None or abs(rec["difference_in"] - diff) > 0.05:
                    rep.err(where, f"difference_in should be {diff}")
                limit = max(1.0, rec["length_ft"] * 12 * 0.02)
                if abs(diff) > limit:
                    rep.warn(where, f"taped vs plan differ by {diff} in (over 1 in / 2%): check the scan scale")
    # every photo/note ID mentioned must exist
    mentioned = []
    for name, obj in data.items():
        _collect_ids(obj, name, mentioned)
    for where, pid in mentioned:
        if pid.startswith("IMG_") and pid not in photos:
            rep.err(where, f"photo '{pid}' has no photos/{pid}.json")
        if pid.startswith("NOTE_") and pid not in notes:
            rep.err(where, f"voice note '{pid}' has no notes/{pid}.json")
    if manifest and manifest.get("replaces"):
        for name, obj in data.items():
            _check_carried(obj, name, manifest["replaces"], rep)


def _collect_ids(obj, where, out):
    if isinstance(obj, dict):
        for k, v in obj.items():
            if k in ("photos", "notes") and isinstance(v, list):
                out.extend((f"{where}.{k}", x) for x in v if isinstance(x, str))
            else:
                _collect_ids(v, f"{where}.{k}", out)
    elif isinstance(obj, list):
        for i, v in enumerate(obj):
            _collect_ids(v, f"{where}[{i}]", out)


def _check_carried(obj, where, replaces, rep):
    if isinstance(obj, dict):
        c = obj.get("carried_from_visit")
        if c is not None and c != replaces:
            rep.warn(where, f"carried_from_visit {c} is not the replaced visit {replaces} (chained correction?)")
        for k, v in obj.items():
            _check_carried(v, f"{where}.{k}", replaces, rep)
    elif isinstance(obj, list):
        for i, v in enumerate(obj):
            _check_carried(v, f"{where}[{i}]", replaces, rep)


def check_site_answers(data, questions_path, photos, rep: Report):
    sa = data.get("site_answers")
    if sa is None:
        return
    elements = all_elements(data)
    cl = data.get("checklist") or {}
    if cl and sa.get("question_set_id") != cl.get("question_set_id"):
        rep.err("site_answers.json", "question_set_id differs from checklist.json")
    seen = set()
    for i, a in enumerate(sa.get("answers", [])):
        where = f"site_answers.json answers[{i}] {a.get('key')}"
        if a.get("key") in seen:
            rep.err(where, "key answered twice")
        seen.add(a.get("key"))
        ans = a.get("answer")
        if ans is None:
            if not a.get("null_reason"):
                rep.err(where, "answer is null without null_reason")
        else:
            reasons = a.get("null_reasons") or {}
            for f, v in ans.items():
                if v is None and f not in reasons:
                    rep.err(where, f"answer field '{f}' is null without a reason in null_reasons")
            for f in reasons:
                if f not in ans or ans.get(f) is not None:
                    rep.err(where, f"null_reasons['{f}'] but that field is not a null answer field")
            if a.get("method") is None and any(v is not None for v in ans.values()):
                rep.err(where, "answer has values but no method")
            for f, m in (a.get("method_by_field") or {}).items():
                if m == a.get("method"):
                    rep.err(where, f"method_by_field['{f}'] repeats the main method")
                if f not in ans:
                    rep.err(where, f"method_by_field['{f}'] names a field that is not in the answer")
                elif ans.get(f) is None:
                    rep.err(where, f"method_by_field['{f}'] given for a null answer field")
            for eid in a.get("element_ids", []):
                el = elements.get(eid)
                if el is None:
                    rep.err(where, f"element '{eid}' does not exist in this package")
                    continue
                for f, v in ans.items():
                    # Python treats True == 1, so compare the kind too (a yes/no must not match a number).
                    if f in el and (el[f] != v or isinstance(el[f], bool) != isinstance(v, bool)):
                        rep.err(where, f"'{f}' = {v!r} but element {eid} has {el[f]!r}: the two must match, "
                                       "plan gen would use neither")
        for pid in a.get("photos", []):
            if pid not in photos:
                rep.err(where, f"photo '{pid}' not in package")
    if questions_path:
        qs = json.loads(pathlib.Path(questions_path).read_text())
        if qs.get("format") != "site-questions" or not str(qs.get("format_version", "")).startswith("0.2"):
            rep.err("questions", f"unsupported questions format {qs.get('format')} {qs.get('format_version')}")
            return
        if qs.get("question_set_id") != sa.get("question_set_id"):
            rep.err("site_answers.json", "question_set_id differs from the questions file")
        if qs.get("project_number") != sa.get("project_number"):
            rep.err("site_answers.json", "project_number differs from the questions file")
        by_key = {a.get("key"): a for a in sa.get("answers", [])}
        for q in qs.get("questions", []):
            if q.get("who_can_answer") != "site visit":
                continue
            a = by_key.get(q["key"])
            where = f"site_answers.json {q['key']}"
            if a is None:
                rep.err(where, "site-visit question not answered (answer it, or null with a reason)")
                continue
            if a.get("question") != q.get("question"):
                rep.err(where, "question text is not exactly the question asked")
            if q.get("photo_required") and not a.get("photos") and not a.get("photo_null_reason"):
                rep.err(where, "photo_required: add a photo or photo_null_reason")
            if a.get("answer") is not None and q.get("assumed_now") is not None:
                if any(v == q["assumed_now"] for v in a["answer"].values()):
                    rep.warn(where, "an answer value equals assumed_now text; was it copied?")
            if isinstance(a.get("answer"), dict):
                for f in q.get("answer_fields") or []:
                    if f not in a["answer"]:
                        rep.err(where, f"answer is missing field '{f}' (use null with a reason)")
                if q.get("choices") and "value" in a["answer"] and a["answer"]["value"] is not None \
                        and a["answer"]["value"] not in q["choices"]:
                    rep.err(where, "value is not one of the choices (use null with a reason)")


def check_checklist(data, manifest, rep: Report):
    cl = data.get("checklist")
    if not cl:
        return
    items = cl.get("items", [])
    # Absent = full (every package written before visit modes). An unknown mode is a schema error on manifest.json.
    mode = (manifest or {}).get("visit_mode") or "full"
    for it in items:
        where = f"checklist.json {it.get('id')}"
        if it.get("required") and it.get("status") == "not_done":
            rep.err(where, "required item not done and no reason: the review gate should have blocked this")
        if it.get("status") == "closed_with_reason" and not it.get("reason"):
            rep.err(where, "closed_with_reason without a reason")
        # Visit modes: an item the mode made optional says so (mode_scope), is not required, and is never a silent
        # gap: done, or closed with a reason (the app writes one that names the mode).
        if it.get("mode_scope") is not None:
            if mode == "full":
                rep.err(where, "mode_scope on an item, but the visit mode is full (or not given): nothing is out of "
                               "scope in a full visit")
            if it.get("required"):
                rep.err(where, "mode_scope on a required item: an item the mode made optional has required false")
            if it.get("status") == "not_done":
                rep.err(where, "out of scope for the visit mode but not_done: close it with a reason that names "
                               "the mode, so a reader can tell 'not needed' from 'missed'")
            elif it.get("status") == "closed_with_reason" and len(str(it.get("reason") or "").strip()) < 3:
                rep.err(where, "out of scope for the visit mode but closed without a reason")
    if manifest and isinstance(manifest.get("checklist_summary"), dict):
        req = [i for i in items if i.get("required")]
        opt = [i for i in items if not i.get("required")]
        want = {"required_total": len(req), "required_done": sum(i.get("status") == "done" for i in req),
                "required_closed_with_reason": sum(i.get("status") == "closed_with_reason" for i in req),
                "optional_total": len(opt), "optional_done": sum(i.get("status") == "done" for i in opt)}
        for k, v in want.items():
            if manifest["checklist_summary"].get(k) != v:
                rep.err("manifest.json checklist_summary", f"{k} is {manifest['checklist_summary'].get(k)}, "
                                                           f"checklist.json gives {v}")


def _same(a, b):
    """Equal as JSON values (Python treats True == 1, so the kind is compared too)."""
    return a == b and isinstance(a, bool) == isinstance(b, bool)


def check_drawing_pins(data, rep: Report):
    """drawing_pins.json (optional, any visit mode) and the checklist items its pins close.

    A pin is only ever where the engineer tapped (x_frac / y_frac within 0..1 of a real page). `confirmed` carries no
    values (the drawing holds them), `different` copies values from a record of this package (the two must be equal,
    as for site answers) or says the difference in a note, `cant_verify` gives a reason. A pin with no item is a note.
    """
    dp = data.get("drawing_pins") or {}

    def rows(key):      # a wrong type is already a schema error; never crash on it
        return [x for x in dp.get(key) or [] if isinstance(x, dict)] if isinstance(dp.get(key), list) else []

    pins = rows("pins")
    drawings = {}
    for i, d in enumerate(rows("drawings")):
        where = f"drawing_pins.json drawings[{i}] {d.get('file_id')}"
        fid = d.get("file_id") if isinstance(d.get("file_id"), str) else None
        if fid in drawings:
            rep.err(where, "drawing listed twice")
        drawings[fid] = d
        reasons = d.get("null_reasons") if isinstance(d.get("null_reasons"), dict) else {}
        for f in ("pages", "bytes", "updated_at"):
            if d.get(f) is None and len(str(reasons.get(f) or "").strip()) < 3:
                rep.err(where, f"'{f}' is null without a reason in null_reasons")
        for f in reasons:
            if f not in ("pages", "bytes", "updated_at") or d.get(f) is not None:
                rep.err(where, f"null_reasons gives a reason for '{f}', which has a value or is not a field")
    items = {i.get("id"): i for i in (data.get("checklist") or {}).get("items", []) if isinstance(i, dict)}
    # Every record with an ID, floors included (floors share IDs between buildings, so there may be several).
    records = {}
    for name in ("floorplan", "structure", "site", "measurements"):
        for value in (data.get(name) or {}).values():
            if isinstance(value, list):
                for rec in value:
                    if isinstance(rec, dict) and "id" in rec:
                        records.setdefault(str(rec["id"]), []).append(rec)

    def text(v):
        return len(str(v or "").strip()) >= 3

    by_id, numbers = {}, set()
    for i, p in enumerate(pins):
        where = f"drawing_pins.json pins[{i}] {p.get('id')}"
        pid = p.get("id") if isinstance(p.get("id"), str) else None
        number = p.get("number") if isinstance(p.get("number"), int) and not isinstance(p.get("number"), bool) else None
        if pid in by_id:
            rep.err(where, "pin ID is used twice")
        by_id[pid] = p
        if number in numbers:
            rep.err(where, f"pin number {number} is used twice")
        numbers.add(number)
        if pid != f"PIN-{number}":
            rep.err(where, f"ID does not match number {p.get('number')}")
        for f in ("x_frac", "y_frac"):
            v = p.get(f)
            if not isinstance(v, (int, float)) or isinstance(v, bool) or not 0 <= v <= 1:
                rep.err(where, f"{f} must be 0 to 1: a pin is only where the engineer tapped on the page")
        page = p.get("page")
        d = drawings.get(p.get("drawing_file_id")) if isinstance(p.get("drawing_file_id"), str) else None
        if d is None:
            rep.err(where, f"drawing '{p.get('drawing_file_id')}' is not in the drawings list")
        elif isinstance(page, int) and isinstance(d.get("pages"), int) and page > d["pages"]:
            rep.err(where, f"page {page} is past the drawing's {d['pages']} page(s)")
        if not p.get("photos") and not text(p.get("photo_null_reason")):
            rep.err(where, "add a photo or photo_null_reason")
        if p.get("photos") and "photo_null_reason" in p:
            rep.err(where, "has a photo and a photo_null_reason")
        values = p.get("values") if isinstance(p.get("values"), dict) or p.get("values") is None else {}
        elements = [e for e in p.get("element_ids") or [] if isinstance(e, str)] \
            if isinstance(p.get("element_ids"), list) else []
        if p.get("item_id") is None:
            if p.get("status") is not None:
                rep.err(where, "a pin with no checklist item (a note pin) has no status")
            if not text(p.get("note")):
                rep.err(where, "a pin with no checklist item needs a note")
            if values is not None or elements or p.get("reason") is not None:
                rep.err(where, "a pin with no checklist item has no values, element_ids or reason")
            continue
        if not isinstance(p["item_id"], str) or p["item_id"] not in items:
            rep.err(where, f"checklist item '{p['item_id']}' is not in checklist.json")
        status = p.get("status")
        if status is None:
            rep.err(where, "needs a status (confirmed, different or cant_verify)")
            continue
        if status != "cant_verify" and p.get("reason") is not None:
            rep.err(where, "only a cant_verify pin has a reason")
        if status == "confirmed" and (values is not None or elements):
            rep.err(where, "a confirmed pin has no values or element_ids (the drawing holds the values)")
        if status == "cant_verify":
            if not text(p.get("reason")):
                rep.err(where, "cant_verify needs a reason")
            if values is not None or elements:
                rep.err(where, "a cant_verify pin has no values or element_ids")
        if status == "different":
            if not elements:
                if values:
                    rep.err(where, "values without element_ids: the corrected values live in a record")
                elif not text(p.get("note")):
                    rep.err(where, "different needs values with element_ids, or a note that says what differs")
            elif not values:
                rep.err(where, "different names a record (element_ids) but copies no values from it")
            for eid in elements:
                found = records.get(eid)
                if not found:
                    rep.err(where, f"element '{eid}' does not exist in this package")
                    continue
                for f, v in (values or {}).items():
                    if not any(f not in el or _same(el[f], v) for el in found):
                        rep.err(where, f"'{f}' = {v!r} differs from element {eid}: the two must match")
    # The checklist side: pins named in captures exist; an item closed by pins names its own pins.
    for iid, it in items.items():
        where = f"checklist.json {iid}"
        for c in it.get("captures") if isinstance(it.get("captures"), list) else []:
            if isinstance(c, str) and c.startswith("PIN-") and c not in by_id:
                rep.err(where, f"pin '{c}' is not in drawing_pins.json")
        if "closed_by_pins" not in it:
            continue
        if it.get("status") != "closed_with_reason":
            rep.err(where, "closed_by_pins on an item that is not closed_with_reason")
        for c in it.get("closed_by_pins") if isinstance(it.get("closed_by_pins"), list) else []:
            pin = by_id.get(c) if isinstance(c, str) else None
            if pin is None:
                rep.err(where, f"closed by pin '{c}', which is not in drawing_pins.json")
            elif pin.get("item_id") != iid:
                rep.err(where, f"closed by pin '{c}', which is about another item ({pin.get('item_id')})")


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("folder", type=pathlib.Path)
    ap.add_argument("--questions", type=pathlib.Path, help="site_questions.json the answers must close")
    ap.add_argument("--json", action="store_true", help="print the result as JSON")
    ap.add_argument("--allow-missing-manifest", action="store_true",
                    help="check a package before its manifest is written (used by the app and server)")
    args = ap.parse_args(argv)
    rep = validate(args.folder, args.questions, args.allow_missing_manifest)
    if args.json:
        print(json.dumps({"valid": not rep.errors, "errors": rep.errors, "warnings": rep.warnings}, indent=2))
    else:
        for w in rep.warnings:
            print("WARNING", w)
        for e in rep.errors:
            print("ERROR  ", e)
        print(("VALID" if not rep.errors else f"INVALID ({len(rep.errors)} errors)") + f": {args.folder}")
    return 0 if not rep.errors else 1


if __name__ == "__main__":
    sys.exit(main())
