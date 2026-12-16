#!/usr/bin/env python3
"""Validate one capture package folder (format 0.1, DRAFT).

    python3 validate_package.py <package folder> [--questions site_questions.json] [--json] [--allow-missing-manifest]

Exit code 0 = valid, 1 = invalid, 2 = usage error. Python 3.10+, standard library only.

Checks: JSON schemas (contracts/package-schema/v0.1), every listed file present with the right size and SHA-256, no
unlisted files, project number and visit ID the same everywhere, null values have reasons, references point at real
elements, tape checks, wall types, removal sources, site answers (every site-visit question closed, exact text, values
equal to the elements they name), checklist review gate, and no email addresses or phone numbers in any text.

Optional v2 additions (docs/PACKAGE_SCHEMA.md §7, D-30), only in NEW files, so every v0.1 file stays exactly v0.1
(schemas in schemas/v2-additions): capture_v2.json's capture_features matches the files in the package; mesh scans
come as .json + .usdz + .ply whose header matches the counts, says metres and whose body matches the header; video
pose logs have one well-formed row per frame, in order, with rising times; scan frames are tied to a building by a
level, rigid transform; photo and note positions (in capture_v2.json) agree with their pose and frame; every null has
a reason. A package with none of them is checked exactly as before.
"""
from __future__ import annotations

import argparse
import hashlib
import json
import math
import pathlib
import re
import sys

HERE = pathlib.Path(__file__).resolve().parent
SCHEMA_DIRS = [HERE / "schemas", HERE.parents[1] / "contracts" / "package-schema"]
V01_DIR, V2_DIR = "v0.1", "v2-additions"
DATA_FILES = {"floorplan.json": "floorplan", "structure.json": "structure", "site.json": "site",
              "measurements.json": "measurements", "checklist.json": "checklist", "site_answers.json": "site_answers"}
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
    """v0.1 schemas (exactly what a v0.1 reader has) plus the schemas of the v2-only files."""
    for d in SCHEMA_DIRS:
        if (d / V01_DIR / "manifest.schema.json").exists() and (d / V2_DIR / "capture_v2.schema.json").exists():
            return {p.name.removesuffix(".schema.json"): json.loads(p.read_text())
                    for sub in (V01_DIR, V2_DIR) for p in (d / sub).glob("*.schema.json")}
    sys.exit("schemas not found next to the validator or in contracts/package-schema (v0.1 and v2-additions)")


# ---------------------------------------------------------------- helpers

def value_fields(schema_for_record) -> list[str]:
    return [k for k, v in schema_for_record.get("properties", {}).items()
            if v.get("x-value") or v.get("x-needs-reason")]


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
    required = set(rec_schema.get("required", []))
    # Optional value fields (v2 additions) that are absent are not part of this record: no reason needed.
    nulls = [f for f in vf if rec.get(f) is None and (f in rec or f in required)]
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
    v2 = check_v2(folder, manifest, data, photos, notes, schemas, rep)
    for name, obj in v2.items():
        if isinstance(obj, dict) and "project_number" in obj and project and obj["project_number"] != project:
            rep.err(name, f"project_number {obj['project_number']} differs from {project} (never mix projects)")
        if isinstance(obj, dict) and "visit_id" in obj and visit and obj["visit_id"] != visit:
            rep.err(name, f"visit_id {obj['visit_id']} differs from {visit}")
        scan_text(obj, name, rep)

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

    for b in buildings.values():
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
    for key in ("members", "foundations", "sheathing", "hardware", "chimneys", "roofing"):
        for rec in st.get(key, []):
            where = f"{key} {rec.get('id')}"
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
    for it in items:
        where = f"checklist.json {it.get('id')}"
        if it.get("required") and it.get("status") == "not_done":
            rep.err(where, "required item not done and no reason: the review gate should have blocked this")
        if it.get("status") == "closed_with_reason" and not it.get("reason"):
            rep.err(where, "closed_with_reason without a reason")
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


# ---------------------------------------------------------------- v2 additions (optional)

V2_FEATURES = ("mesh", "video", "scan_frame")
METRES_PER_FOOT = 0.3048
POSITION_TOL_FT = 0.1
HEADING_TOL_DEG = 1.0
MAX_ROW_ERRORS = 10


def _col(m, j):
    return m[4 * j], m[4 * j + 1], m[4 * j + 2]


def _dot(a, b):
    return sum(x * y for x, y in zip(a, b))


def rigid_problem(m, level=False):
    """Why a 4x4 column-major matrix is not a rigid transform (rotation + shift, no scale), or None.
    level=True also requires the vertical (y in an ARKit frame) to map onto the building's z, so only a turn about the
    vertical is allowed: ARKit frames are level (gravity aligned)."""
    if not isinstance(m, list) or len(m) != 16 or not all(isinstance(x, (int, float)) for x in m):
        return "needs 16 numbers"
    if any(abs(m[i] - v) > 1e-6 for i, v in ((3, 0), (7, 0), (11, 0), (15, 1))):
        return "bottom row must be 0, 0, 0, 1"
    c = [_col(m, j) for j in range(3)]
    for i in range(3):
        for j in range(3):
            if abs(_dot(c[i], c[j]) - (1 if i == j else 0)) > 1e-3:
                return "rotation part is not orthonormal (scaled or skewed)"
    a, b, d = c
    det = (a[0] * (b[1] * d[2] - b[2] * d[1]) - b[0] * (a[1] * d[2] - a[2] * d[1])
           + d[0] * (a[1] * b[2] - a[2] * b[1]))
    if abs(det - 1) > 1e-3:
        return "rotation part is a mirror (determinant is not +1)"
    if level and (abs(b[0]) > 1e-4 or abs(b[1]) > 1e-4 or abs(b[2] - 1) > 1e-4 or abs(a[2]) > 1e-4):
        return "must only turn about the vertical (frame y maps to building z)"
    return None


def _apply(m, p):
    return tuple(m[r] * p[0] + m[4 + r] * p[1] + m[8 + r] * p[2] + m[12 + r] for r in range(3))


def _rotate(m, v):
    return tuple(m[r] * v[0] + m[4 + r] * v[1] + m[8 + r] * v[2] for r in range(3))


def expected_position(tie, pose):
    """Camera position (x_ft, y_ft, z_ft) and heading (degrees, or None when looking nearly straight up or down) in the
    building frame, from a frame-to-building tie and a camera-to-frame pose (both metres, column-major)."""
    x, y, z = _apply(tie, (pose[12], pose[13], pose[14]))
    fwd = _rotate(tie, (-pose[8], -pose[9], -pose[10]))  # the camera looks along its -z axis
    heading = None
    if math.hypot(fwd[0], fwd[1]) >= 0.2:
        heading = math.degrees(math.atan2(fwd[1], fwd[0])) % 360
    return x / METRES_PER_FOOT, y / METRES_PER_FOOT, z / METRES_PER_FOOT, heading


PLY_TYPES = {"char": ("b", 1), "int8": ("b", 1), "uchar": ("B", 1), "uint8": ("B", 1), "short": ("h", 2),
             "int16": ("h", 2), "ushort": ("H", 2), "uint16": ("H", 2), "int": ("i", 4), "int32": ("i", 4),
             "uint": ("I", 4), "uint32": ("I", 4), "float": ("f", 4), "float32": ("f", 4), "double": ("d", 8),
             "float64": ("d", 8)}


def ply_header(path: pathlib.Path):
    """(format, {element: count}, [comments]) from a PLY file's header, or a problem string."""
    head = ply_structure(path)
    if isinstance(head, str):
        return head
    fmt, elements, comments, _ = head
    return fmt, {name: count for name, count, _ in elements}, comments


def ply_structure(path: pathlib.Path):
    """(format, [(element, count, [(property, type, list count type or None)])], [comments], body offset), or a
    problem string."""
    with path.open("rb") as f:
        head = f.read(4096)
    end = head.find(b"end_header\n")
    if not head.startswith(b"ply\n") or end < 0:
        return "not a PLY file (needs 'ply' first and 'end_header' within 4 KB)"
    fmt, elements, comments = None, [], []
    for line in head[:end].decode("ascii", "replace").splitlines()[1:]:
        parts = line.split()
        if not parts:
            continue
        if parts[0] == "format":
            fmt = " ".join(parts[1:])
        elif parts[0] == "element" and len(parts) == 3 and parts[2].isdigit():
            elements.append((parts[1], int(parts[2]), []))
        elif parts[0] == "property" and elements:
            if len(parts) == 5 and parts[1] == "list" and parts[2] in PLY_TYPES and parts[3] in PLY_TYPES:
                elements[-1][2].append((parts[4], parts[3], parts[2]))
            elif len(parts) == 3 and parts[1] in PLY_TYPES:
                elements[-1][2].append((parts[2], parts[1], None))
            else:
                return f"PLY property line not understood: '{line.strip()}'"
        elif parts[0] == "comment":
            comments.append(" ".join(parts[1:]))
    if fmt not in ("ascii 1.0", "binary_little_endian 1.0"):
        return f"PLY format '{fmt}' (use binary_little_endian 1.0 or ascii 1.0)"
    return fmt, elements, comments, end + len(b"end_header\n")


def ply_body_problem(path: pathlib.Path, structure):
    """Why the PLY body does not hold exactly what the header says (a torn or truncated write), or None. ascii: one
    line per element with the right number of values; binary_little_endian: the bytes add up to the end of the file.
    Face indices must name existing vertices."""
    import struct
    fmt, elements, _, offset = structure
    body = path.read_bytes()[offset:]
    vertices = next((count for name, count, _ in elements if name == "vertex"), 0)
    if fmt == "ascii 1.0":
        lines = [ln for ln in body.decode("ascii", "replace").split("\n") if ln.strip()]
        want = sum(count for _, count, _ in elements)
        if len(lines) != want:
            return f"body has {len(lines)} data lines, the header says {want} (vertices + faces)"
        n = 0
        for name, count, props in elements:
            for _ in range(count):
                vals = lines[n].split()
                n += 1
                k = 0
                for prop, _, list_type in props:
                    if k >= len(vals):
                        return f"{name} line {n}: fewer values than the header's properties"
                    if list_type is None:
                        k += 1
                        continue
                    try:
                        items = int(vals[k])
                    except ValueError:
                        return f"{name} line {n}: list length '{vals[k]}' is not a number"
                    idx = vals[k + 1:k + 1 + items]
                    if len(idx) != items:
                        return f"{name} line {n}: {prop} says {items} values but has {len(idx)}"
                    if prop == "vertex_indices" and any(not v.isdigit() or int(v) >= vertices for v in idx):
                        return f"{name} line {n}: vertex index out of range (0..{vertices - 1})"
                    k += 1 + items
                if k != len(vals):
                    return f"{name} line {n}: {len(vals)} values, the header's properties need {k}"
        return None
    pos = 0
    for name, count, props in elements:
        if all(list_type is None for _, _, list_type in props):
            size = sum(PLY_TYPES[ty][1] for _, ty, _ in props) * count
            if pos + size > len(body):
                return f"body ends inside the {name} data ({len(body)} bytes, needs at least {pos + size})"
            pos += size
            continue
        for i in range(count):
            for prop, ty, list_type in props:
                if list_type is None:
                    pos += PLY_TYPES[ty][1]
                    continue
                code, size = PLY_TYPES[list_type]
                if pos + size > len(body):
                    return f"body ends inside {name} {i} ({len(body)} bytes)"
                items = struct.unpack_from("<" + code, body, pos)[0]
                pos += size
                icode, isize = PLY_TYPES[ty]
                if pos + items * isize > len(body):
                    return f"body ends inside {name} {i} ({len(body)} bytes)"
                if prop == "vertex_indices" and items:
                    idx = struct.unpack_from(f"<{items}{icode}", body, pos)
                    if any(v < 0 or v >= vertices for v in idx):
                        return f"{name} {i}: vertex index out of range (0..{vertices - 1})"
                pos += items * isize
            if pos > len(body):
                return f"body ends inside {name} {i} ({len(body)} bytes)"
    if pos != len(body):
        return f"body is {len(body)} bytes, the header's counts need {pos}"
    return None


def _load_records(folder, pattern, schema, rep, kind):
    out = {}
    for p in sorted(folder.glob(pattern)):
        if p.name.endswith(".poses.jsonl"):
            continue
        where = p.relative_to(folder).as_posix()
        obj = load_json(p, rep)
        if obj is None:
            continue
        check_schema(obj, schema, where, rep)
        check_evidence(obj, schema, where, rep)
        rid = obj.get("id")
        if rid != p.stem:
            rep.err(where, f"id '{rid}' differs from the file name")
        if rid in out:
            rep.err(where, f"{kind} '{rid}' twice")
        out[rid] = obj
    return out


def check_v2(folder, manifest, data, photos, notes, schemas, rep: Report):
    """Checks for the optional v2 additions. Returns the loaded v2 JSON objects (for the text scan)."""
    loaded = {}
    # ---- capture_v2.json: the feature list and the photo/note v2 fields (D-30: never inside v0.1 files)
    v2file = None
    v2_path = folder / "capture_v2.json"
    if v2_path.exists():
        v2file = load_json(v2_path, rep)
        if v2file is not None:
            loaded["capture_v2.json"] = v2file
            check_schema(v2file, schemas["capture_v2"], "capture_v2.json", rep)
    features = v2file.get("capture_features") if isinstance(v2file, dict) else None
    listed = set(features) if isinstance(features, list) else set()
    if isinstance(features, list) and len(listed) != len(features):
        rep.err("capture_v2.json capture_features", "lists a feature twice")
    rooms = {r.get("id") for r in (data.get("floorplan") or {}).get("rooms", []) if isinstance(r, dict)}
    buildings = {b.get("id") for b in (data.get("floorplan") or {}).get("buildings", []) if isinstance(b, dict)}

    # ---- scan frames
    frames = {}
    frames_path = folder / "scan_frames.json"
    if frames_path.exists():
        obj = load_json(frames_path, rep)
        if obj is not None:
            loaded["scan_frames.json"] = obj
            check_schema(obj, schemas["scan_frames"], "scan_frames.json", rep)
            item_schema = schemas["scan_frames"]["properties"]["frames"]["items"]
            room_frame = {}
            reference = {}
            for i, fr in enumerate(obj.get("frames", []) or []):
                if not isinstance(fr, dict):
                    continue
                where = f"scan_frames.json frames[{i}] {fr.get('id', '')}".strip()
                check_evidence(fr, item_schema, where, rep)
                if fr.get("id") in frames:
                    rep.err(where, "frame id used twice")
                frames[fr.get("id")] = fr
                for rid in fr.get("room_ids", []) or []:
                    if rid not in rooms:
                        rep.err(where, f"room '{rid}' does not exist in this package")
                    if rid in room_frame:
                        rep.err(where, f"room '{rid}' is also in frame {room_frame[rid]} (a room scan has one frame)")
                    room_frame[rid] = fr.get("id")
            for fid, fr in frames.items():
                tie = fr.get("to_building")
                if not isinstance(tie, dict):
                    continue
                where = f"scan_frames.json {fid} to_building"
                if tie.get("building_id") not in buildings:
                    rep.err(where, f"building '{tie.get('building_id')}' does not exist in this package")
                problem = rigid_problem(tie.get("transform_m"), level=True)
                if problem:
                    rep.err(where, f"transform_m {problem}")
                method = tie.get("method")
                if method == "two_point":
                    if tie.get("residual_in") is None or tie.get("reference_point_count") is None:
                        rep.err(where, "two_point needs residual_in and reference_point_count")
                    if tie.get("via_frame_id") is not None:
                        rep.err(where, "two_point has no via_frame_id")
                elif method == "world_map":
                    via = frames.get(tie.get("via_frame_id"))
                    vtie = via.get("to_building") if isinstance(via, dict) else None
                    if tie.get("via_frame_id") == fid or not isinstance(vtie, dict):
                        rep.err(where, "world_map needs via_frame_id: another frame that is tied to the building")
                    elif not problem and isinstance(vtie.get("transform_m"), list) and len(vtie["transform_m"]) == 16:
                        # Relocalising with a saved world map puts the new session in the saved session's frame.
                        if vtie.get("building_id") != tie.get("building_id") \
                                or any(abs(a - b) > 1e-4 for a, b in zip(vtie["transform_m"], tie["transform_m"])) \
                                or vtie.get("vertical_tied") != tie.get("vertical_tied"):
                            rep.err(where, f"world_map: must equal the tie of {tie.get('via_frame_id')} (same frame)")
                elif method == "reference_frame":
                    if tie.get("via_frame_id") is not None or tie.get("reference_point_count") is not None:
                        rep.err(where, "reference_frame has no via_frame_id or reference_point_count")
                    b = tie.get("building_id")
                    if b in reference:
                        rep.err(where, f"building {b} already has reference frame {reference[b]}")
                    reference[b] = fid

    # ---- meshes
    meshes = _load_records(folder, "meshes/*.json", schemas["mesh"], rep, "mesh")
    mesh_files = set()
    for mid, m in meshes.items():
        where = f"meshes/{mid}.json"
        loaded[where] = m
        mesh_files |= {f"meshes/{mid}.json", f"meshes/{mid}.usdz", f"meshes/{mid}.ply"}
        for key, ext in (("usdz_file", "usdz"), ("ply_file", "ply")):
            want = f"meshes/{mid}.{ext}"
            if m.get(key) != want:
                rep.err(where, f"{key} must be '{want}'")
            elif not (folder / want).is_file():
                rep.err(where, f"{want} missing: a mesh scan needs both its USDZ and its PLY")
        ply = folder / f"meshes/{mid}.ply"
        if ply.is_file():
            structure = ply_structure(ply)
            if isinstance(structure, str):
                rep.err(f"meshes/{mid}.ply", structure)
            else:
                _, element_list, comments, _ = structure
                elements = {name: count for name, count, _ in element_list}
                face_props = next((props for name, _, props in element_list if name == "face"), [])
                body = ply_body_problem(ply, structure)
                if body:
                    rep.err(f"meshes/{mid}.ply", body)
                has_class = any(prop == "classification" for prop, _, _ in face_props)
                if m.get("has_classification") is True and not has_class:
                    rep.err(where, "has_classification is true but the PLY faces have no 'classification' property")
                elif m.get("has_classification") is False and has_class:
                    rep.err(where, "the PLY faces carry 'classification' but has_classification is false")
                if elements.get("vertex") != m.get("vertex_count"):
                    rep.err(where, f"vertex_count {m.get('vertex_count')} but the PLY has {elements.get('vertex')}")
                if elements.get("face", 0) != m.get("face_count"):
                    rep.err(where, f"face_count {m.get('face_count')} but the PLY has {elements.get('face', 0)}")
                if "units m" not in comments:
                    rep.err(f"meshes/{mid}.ply", "header must say 'comment units m' (real-world scale, metres)")
                frame_comments = [c.split(" ", 1)[1] for c in comments if c.startswith("frame ")]
                if frame_comments and m.get("scan_frame_id") and frame_comments[0] != m["scan_frame_id"]:
                    rep.err(f"meshes/{mid}.ply", f"says frame {frame_comments[0]}, the mesh record says "
                                                 f"{m['scan_frame_id']}")
        b = m.get("bounds_m") or {}
        if isinstance(b.get("min"), list) and isinstance(b.get("max"), list) \
                and any(lo > hi for lo, hi in zip(b["min"], b["max"])):
            rep.err(where, "bounds_m min is above max")
        _check_v2_common(m, where, frames, rooms, rep)
    for p in sorted(folder.glob("meshes/*")):
        rel = p.relative_to(folder).as_posix()
        if p.is_file() and rel not in mesh_files:
            rep.err(rel, "not part of a mesh record (each mesh is meshes/MESH-n.json + .usdz + .ply)")

    # ---- videos
    videos = _load_records(folder, "video/*.json", schemas["video"], rep, "video")
    video_files = set()
    for vid, v in videos.items():
        where = f"video/{vid}.json"
        loaded[where] = v
        video_files |= {f"video/{vid}.json", f"video/{vid}.mov", f"video/{vid}.poses.jsonl"}
        if v.get("file") != f"video/{vid}.mov":
            rep.err(where, f"file must be 'video/{vid}.mov'")
        elif not (folder / v["file"]).is_file():
            rep.err(where, f"video '{v['file']}' missing")
        if v.get("pose_log") != f"video/{vid}.poses.jsonl":
            rep.err(where, f"pose_log must be 'video/{vid}.poses.jsonl'")
        elif not (folder / v["pose_log"]).is_file():
            rep.err(where, f"pose log '{v['pose_log']}' missing")
        else:
            check_pose_log(folder / v["pose_log"], v, schemas["video_pose_row"], rep)
        fc, dur, fps = v.get("frame_count"), v.get("duration_s"), v.get("fps_nominal")
        if all(isinstance(x, (int, float)) and not isinstance(x, bool) for x in (fc, dur, fps)) and dur > 0 \
                and fc > fps * dur * 1.1 + 1:
            rep.err(where, f"{fc} frames in {dur} s is more than {fps} fps allows")
        cont = v.get("continues_video_id")
        if cont is not None:
            prev = videos.get(cont)
            if cont == vid or prev is None:
                rep.err(where, f"continues_video_id '{cont}' is not another video in this package")
            elif isinstance(prev.get("ended_at"), str) and isinstance(v.get("started_at"), str) \
                    and v["started_at"] < prev["ended_at"]:
                rep.err(where, f"starts before {cont} ended")
            elif prev.get("ended_because") == "stopped":
                rep.warn(where, f"continues {cont}, which the engineer stopped (not interrupted)")
        _check_v2_common(v, where, frames, rooms, rep)
    for p in sorted(folder.glob("video/*")):
        rel = p.relative_to(folder).as_posix()
        if p.is_file() and rel not in video_files:
            rep.err(rel, "not part of a video record (each video is video/VID-n.json + .mov + .poses.jsonl)")

    # ---- photo and note positions (capture_v2.json "photos" / "notes", keyed by ID)
    any_position_fields = False
    for kind, coll in (("photos", photos), ("notes", notes)):
        entries = v2file.get(kind) if isinstance(v2file, dict) else None
        entries = entries if isinstance(entries, dict) else {}
        any_position_fields |= bool(entries)
        for rid, entry in entries.items():
            where = f"capture_v2.json {kind}.{rid}"
            if rid not in coll:
                rep.err(where, f"no {kind[:-1]} '{rid}' in this package")
            if isinstance(entry, dict):
                _check_placement_reasons(entry, where, rep)
                _check_position(entry, where, frames, rep)
        if "scan_frame" in listed:
            for rid in sorted(set(coll) - set(entries)):
                rep.err(f"capture_v2.json {kind}", f"capture_features lists scan_frame: {rid} needs an entry "
                                                   f"(scan_pose and position, or null + reason)")

    # ---- capture_features must match what is in the package
    present = {"mesh": bool(meshes) or any(folder.glob("meshes/*")),
               "video": bool(videos) or any(folder.glob("video/*")),
               "scan_frame": frames_path.exists() or any_position_fields}
    what = {"mesh": "mesh scans (meshes/)", "video": "videos (video/)",
            "scan_frame": "scan frames (scan_frames.json, photo/note positions)"}
    for f in V2_FEATURES:
        if f in listed and not present[f]:
            rep.err("capture_v2.json capture_features", f"lists '{f}' but the package has no {what[f]}")
        if present[f] and f not in listed:
            if v2file is None:
                rep.err("capture_v2.json", f"missing: the package has {what[f]} (v2 additions need capture_v2.json "
                                           f"with capture_features)")
            else:
                rep.err("capture_v2.json capture_features", f"the package has {what[f]} but capture_features "
                                                            f"does not list '{f}'")

    # ---- checklist captures that name v2 items
    for it in (data.get("checklist") or {}).get("items", []):
        for cap in it.get("captures", []) if isinstance(it, dict) else []:
            if isinstance(cap, str) and ((cap.startswith("MESH-") and cap not in meshes)
                                         or (cap.startswith("VID-") and cap not in videos)):
                rep.err(f"checklist.json {it.get('id')}", f"capture '{cap}' does not exist in this package")
    return loaded


def _check_v2_common(rec, where, frames, rooms, rep):
    fid = rec.get("scan_frame_id")
    if fid is not None and fid not in frames:
        rep.err(where, f"scan frame '{fid}' is not in scan_frames.json")
    if rec.get("room_id") is not None and rec["room_id"] not in rooms:
        rep.err(where, f"room '{rec['room_id']}' does not exist in this package")
    if isinstance(rec.get("started_at"), str) and isinstance(rec.get("ended_at"), str) \
            and rec["ended_at"] < rec["started_at"]:
        rep.err(where, "ended_at is before started_at")


PLACEMENT_REASON_KEYS = ("scan_pose", "position", "position.z_ft", "position.heading_deg")


def _check_placement_reasons(entry, where, rep):
    """Null-reason rules of one capture_v2.json photo/note entry: every null (scan_pose, position, position.z_ft,
    position.heading_deg) has a reason of at least 3 characters (not blank); no reason for a value or an unknown key."""
    reasons = entry.get("null_reasons") if isinstance(entry.get("null_reasons"), dict) else {}
    pos = entry.get("position")
    value = {"scan_pose": entry.get("scan_pose"), "position": pos,
             "position.z_ft": pos.get("z_ft") if isinstance(pos, dict) else 0,
             "position.heading_deg": pos.get("heading_deg") if isinstance(pos, dict) else 0}
    for key in PLACEMENT_REASON_KEYS:
        if value[key] is None and key not in reasons:
            rep.err(where, f"'{key}' is null without a reason in null_reasons (never a guess)")
    for key, why in reasons.items():
        if key not in PLACEMENT_REASON_KEYS:
            rep.err(where, f"null_reasons names unknown field '{key}'")
        elif value[key] is not None:
            rep.err(where, f"null_reasons gives a reason for '{key}' but it has a value")
        elif len(str(why).strip()) < 3:
            rep.err(where, f"the reason for '{key}' is blank or too short (at least 3 characters)")


def _check_position(obj, where, frames, rep):
    pose, pos = obj.get("scan_pose"), obj.get("position")
    if isinstance(pose, dict):
        if pose.get("frame_id") not in frames:
            rep.err(where, f"scan_pose frame '{pose.get('frame_id')}' is not in scan_frames.json")
        problem = rigid_problem(pose.get("transform_m"))
        if problem:
            rep.err(where, f"scan_pose.transform_m {problem}")
            pose = None
    if not isinstance(pos, dict):
        if isinstance(pose, dict) and isinstance((frames.get(pose.get("frame_id")) or {}).get("to_building"), dict):
            rep.warn(where, "position is null although its frame is tied to a building")
        return
    if not isinstance(obj.get("scan_pose"), dict):
        rep.err(where, "position needs a scan_pose (a position comes from a pose in a tied frame)")
        return
    if pose is None:
        return
    tie = (frames.get(pose.get("frame_id")) or {}).get("to_building")
    if not isinstance(tie, dict):
        rep.err(where, f"position given, but frame {pose.get('frame_id')} is not tied to a building")
        return
    if rigid_problem(tie.get("transform_m"), level=True):
        return
    if tie.get("building_id") != pos.get("building_id"):
        rep.err(where, f"position is in {pos.get('building_id')}, its frame is tied to {tie.get('building_id')}")
        return
    x, y, z, heading = expected_position(tie["transform_m"], pose["transform_m"])
    if not all(isinstance(pos.get(k), (int, float)) for k in ("x_ft", "y_ft")):
        return
    if abs(pos["x_ft"] - x) > POSITION_TOL_FT or abs(pos["y_ft"] - y) > POSITION_TOL_FT:
        rep.err(where, f"position ({pos['x_ft']}, {pos['y_ft']}) differs from pose and frame "
                       f"({x:.2f}, {y:.2f})")
    if tie.get("vertical_tied"):
        if isinstance(pos.get("z_ft"), (int, float)) and abs(pos["z_ft"] - z) > POSITION_TOL_FT:
            rep.err(where, f"position.z_ft {pos['z_ft']} differs from pose and frame ({z:.2f})")
    elif pos.get("z_ft") is not None:
        rep.err(where, f"position.z_ft given, but frame {pose.get('frame_id')} has no height tie (vertical_tied false)")
    if isinstance(pos.get("heading_deg"), (int, float)):
        if heading is None:
            rep.err(where, "heading_deg given, but the camera looks nearly straight up or down")
        elif abs((pos["heading_deg"] - heading + 180) % 360 - 180) > HEADING_TOL_DEG:
            rep.err(where, f"heading_deg {pos['heading_deg']} differs from pose and frame ({heading:.1f})")


def check_pose_log(path, video, row_schema, rep: Report):
    where = path.name
    text = path.read_text(encoding="utf-8", errors="replace")
    lines = text.split("\n")
    if lines and lines[-1] == "":
        lines.pop()
    problems = 0

    def bad(msg):
        nonlocal problems
        problems += 1
        if problems <= MAX_ROW_ERRORS:
            rep.err(f"video/{where}", msg)

    last_t = None
    for n, line in enumerate(lines):
        try:
            row = json.loads(line)
        except json.JSONDecodeError:
            bad(f"line {n + 1} is not valid JSON (a torn last line must be dropped before sealing)")
            continue
        probe = Report()
        check_schema(row, row_schema, f"line {n + 1}", probe)
        for e in probe.errors:
            bad(e)
        if not isinstance(row, dict) or probe.errors:
            continue
        if row["i"] != n:
            bad(f"line {n + 1}: frame index {row['i']}, expected {n} (one row per frame, in order)")
        if last_t is not None and row["t_s"] <= last_t:
            bad(f"line {n + 1}: t_s {row['t_s']} does not rise (previous {last_t})")
        last_t = row["t_s"]
        if row["transform_m"] is None:
            if not row.get("null_reason"):
                bad(f"line {n + 1}: transform_m is null without a null_reason")
        else:
            if "null_reason" in row:
                bad(f"line {n + 1}: null_reason given but transform_m has a value")
            if row["tracking"] == "not_available":
                bad(f"line {n + 1}: tracking not_available but a transform is given")
            problem = rigid_problem(row["transform_m"])
            if problem:
                bad(f"line {n + 1}: transform_m {problem}")
    if problems > MAX_ROW_ERRORS:
        rep.err(f"video/{where}", f"... and {problems - MAX_ROW_ERRORS} more problems")
    fc = video.get("frame_count")
    if isinstance(fc, int) and not isinstance(fc, bool):
        tolerance = max(2, -(-fc // 100))
        if abs(len(lines) - fc) > tolerance:
            rep.err(f"video/{where}", f"{len(lines)} pose rows but the video has {fc} frames "
                                      f"(allowed difference {tolerance})")
        elif len(lines) != fc:
            rep.warn(f"video/{where}", f"{len(lines)} pose rows for {fc} frames (within tolerance)")
    dur = video.get("duration_s")
    if last_t is not None and isinstance(dur, (int, float)) and last_t > dur + 0.5:
        rep.err(f"video/{where}", f"last row at {last_t} s is after the video's end ({dur} s)")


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
