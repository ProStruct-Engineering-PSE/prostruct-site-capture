import assert from "node:assert/strict";
import { readFileSync, readdirSync } from "node:fs";
import { resolve } from "node:path";
import { test } from "node:test";
import { repoRoot } from "../src/contracts.js";
import { isKnownPlanGenPath, loadStandardFile, parseStandardFile, planGenMap, PLANGEN_PATHS, standardItemsFor }
  from "../src/checklist/standard.js";
import { JOB_TYPES } from "../src/checklist/types.js";

const schemaDir = resolve(repoRoot, "contracts/package-schema/v0.1");
type Schema = { properties?: Record<string, Schema>; items?: Schema; "x-value"?: boolean };
const schema = (file: string): Schema => JSON.parse(readFileSync(resolve(schemaDir, `${file}.schema.json`), "utf8"));

/** "<file>.<list>" -> that list's item properties; "<file>" -> the top-level properties. */
function propsOf(record: string): Record<string, Schema> {
  const [file, list] = record.split(".");
  const s = schema(file);
  return (list ? s.properties?.[list]?.items?.properties : s.properties) ?? {};
}

// Values captured automatically with each photo or voice note, not asked for by a checklist item.
const CAPTURED_WITH_EVERY_FILE = new Set(["photo.gps", "photo.pose", "note.transcript"]);

test("standard list is DRAFT and has a list per job type", () => {
  const f = loadStandardFile();
  assert.equal(f.version, "0.1-draft");
  assert.equal(f.approved, false);
  const raw = JSON.parse(readFileSync(resolve(repoRoot, "shared/checklists/standard-v0.1.json"), "utf8"));
  assert.match(raw._status, /DRAFT/);
  for (const jt of JOB_TYPES) {
    const items = standardItemsFor(f, jt);
    assert.deepEqual(items.slice(0, f.items.length).map((i) => i.id), f.items.map((i) => i.id));
    assert.ok(items.length > f.items.length, `${jt} has extras`);
    assert.ok(items.every((i) => i.source === "standard" && i.also_asked_by.length === 0));
    assert.equal(new Set(items.map((i) => i.id)).size, items.length, `${jt}: no item twice`);
  }
});

test("D-JT-2: the new job types' extras", () => {
  const f = loadStandardFile();
  const extras = (jt: (typeof JOB_TYPES)[number]) => standardItemsFor(f, jt).slice(f.items.length).map((i) => i.id);
  assert.deepEqual(extras("addition_remodel"), ["ADD-1", "ADD-2", "REM-1", "REM-2", "REM-3", "REM-4"]);
  assert.deepEqual(extras("lbwr"), ["REM-1", "REM-2", "REM-3", "REM-4"]);
  assert.deepEqual(extras("deck_patio_porch"), ["DCK-1", "DCK-2", "DCK-3", "DCK-4", "DCK-5", "DCK-6", "DCK-7"]);
  assert.deepEqual(extras("retaining_wall"), ["RW-1", "RW-2", "RW-3", "RW-4", "RW-5", "RW-6"]);
  assert.deepEqual(extras("legalization"), ["LEG-1"]);
  // Garage Conversion keeps its list unchanged (D-JT-5).
  assert.deepEqual(extras("garage_conversion"), ["GC-1", "GC-2", "GC-3", "GC-4", "GC-5", "GC-6", "GC-7"]);
  // The combined lists reuse the same items: no new IDs, nothing twice in the file.
  const raw = JSON.parse(readFileSync(resolve(repoRoot, "shared/checklists/standard-v0.1.json"), "utf8"));
  assert.deepEqual(raw.extras_from, { addition_remodel: ["addition", "remodel"], lbwr: ["remodel"] });
  assert.throws(() => parseStandardFile(JSON.stringify({ ...raw, extras_from: { lbwr: ["boat"] } })), /unknown job type boat/);
  assert.throws(() => parseStandardFile(JSON.stringify({ ...raw, extras_from: { lbwr: ["addition_remodel"], addition_remodel: ["remodel"] } })), /takes them from others/);
});

test("every value field in the package schema is asked for by a standard item", () => {
  const f = loadStandardFile();
  const all = [...f.items, ...Object.values(f.extras).flat()];
  const missing: string[] = [];
  for (const file of readdirSync(schemaDir).map((n) => n.replace(".schema.json", ""))) {
    const s = schema(file);
    for (const [key, p] of Object.entries(s.properties ?? {})) {
      if (p["x-value"]) {
        if (CAPTURED_WITH_EVERY_FILE.has(`${file}.${key}`)) continue;
        if (!all.some((i) => i.records.includes(file) && i.values.includes(key))) missing.push(`${file}.${key}`);
      }
      for (const [field, fp] of Object.entries(p.items?.properties ?? {})) {
        if (!fp["x-value"]) continue;
        const rec = `${file}.${key}`;
        if (!all.some((i) => i.records.includes(rec) && i.values.includes(field))) missing.push(`${rec}.${field}`);
      }
    }
  }
  assert.deepEqual(missing, []);
});

test("every field a standard item asks for exists in one of its records", () => {
  const f = loadStandardFile();
  for (const item of [...f.items, ...Object.values(f.extras).flat()]) {
    for (const v of item.values) {
      const found = item.records.some((r) => v in propsOf(r));
      assert.ok(found, `${item.id}: '${v}' is not a field of ${item.records.join(", ") || "(no records)"}`);
    }
  }
});

test("a broken standard list is refused", () => {
  const good = readFileSync(resolve(repoRoot, "shared/checklists/standard-v0.1.json"), "utf8");
  const doc = JSON.parse(good);
  doc.extras.adu.push({ ...doc.items[0] });
  assert.throws(() => parseStandardFile(JSON.stringify(doc)), /appears twice/);
  const bad = JSON.parse(good);
  bad.items[0].how = "video";
  assert.throws(() => parseStandardFile(JSON.stringify(bad)), /how video/);
});

// Round 3: plan generator field paths kept with the checklist items (docs/CHECKLIST.md section 7).

test("every plangen_map entry points at a real schema field of a record the item lists", () => {
  const f = loadStandardFile();
  const map = planGenMap(f);
  assert.ok(map.length > 0);
  const all = [...f.items, ...Object.values(f.extras).flat()];
  for (const m of map) {
    const item = all.find((i) => i.id === m.item_id)!;
    assert.ok(item.records.includes(m.record), `${m.item_id}: ${m.record} is not one of its records`);
    assert.ok(item.values.includes(m.field), `${m.item_id}: ${m.field} is not one of its values`);
    assert.ok(m.field in propsOf(m.record), `${m.item_id}: ${m.record}.${m.field} is not in the package schema`);
  }
});

test("plangen_map uses only the known plan generator paths; an unknown target is words only", () => {
  const map = planGenMap(loadStandardFile());
  for (const m of map) {
    if (m.path === null) assert.ok(m.hint && m.hint.length > 3, `${m.item_id} ${m.field}: no path needs a hint`);
    else assert.ok(isKnownPlanGenPath(m.path), `${m.item_id}: ${m.path}`);
  }
  const path = (item: string, field: string) => map.find((m) => m.item_id === item && m.field === field)?.path;
  assert.equal(path("BLD-4", "exterior_wall_finish"), "finishes.exterior_wall");
  assert.equal(path("FN-2", "sill_species"), "materials.sill_species");
  assert.equal(path("FN-1", "footing_width_in"), "existing_footings.width_in");
  assert.equal(path("FN-1", "footing_depth_in"), "existing_footings.depth_in");
  assert.equal(path("FN-1", "footing_bars"), "existing_footings.bars");
  assert.equal(path("FN-1", "concrete_strength_psi"), "materials.concrete_fc_existing_psi");
  assert.equal(path("RF-3", "affected_by_work"), "chimneys[].affected_by_work");
  assert.deepEqual(map.find((m) => m.item_id === "RF-1"), {
    record: "structure.roofing", field: "roof_sheathing", path: null, hint: "roof panel type", item_id: "RF-1",
  });
  const used = new Set(map.map((m) => m.path).filter((p): p is string => !!p && !p.startsWith("chimneys[].")));
  assert.deepEqual([...used].sort(), [...PLANGEN_PATHS].sort());
  assert.equal(isKnownPlanGenPath("materials.made_up"), false);
  assert.equal(isKnownPlanGenPath("chimneys[0].material"), false);
});

test("a standard list with an invented path or a stray field is refused", () => {
  const good = readFileSync(resolve(repoRoot, "shared/checklists/standard-v0.1.json"), "utf8");
  const change = (map: unknown) => {
    const doc = JSON.parse(good);
    doc.items.find((i: { id: string }) => i.id === "BLD-4").plangen_map = map;
    return JSON.stringify(doc);
  };
  const entry = { record: "floorplan.buildings", field: "exterior_wall_finish" };
  assert.throws(() => parseStandardFile(change([{ ...entry, path: "finishes.made_up" }])), /not a known plan generator path/);
  assert.throws(() => parseStandardFile(change([{ ...entry, field: "north_angle_deg", path: "finishes.exterior_wall" }])),
    /does not ask for/);
  assert.throws(() => parseStandardFile(change([{ ...entry, path: null }])), /needs a path or a hint/);
});

test("plangen_map never reaches the engineer's checklist", () => {
  const f = loadStandardFile();
  for (const jt of JOB_TYPES) {
    const text = JSON.stringify(standardItemsFor(f, jt));
    assert.ok(!text.includes("plangen"), jt);
    assert.ok(!text.includes("existing_footings"), jt);
  }
});

test("round 3 items are in the lists, required, with help", () => {
  const f = loadStandardFile();
  const all = new Map([...f.items, ...Object.values(f.extras).flat()].map((i) => [i.id, i]));
  for (const id of ["BLD-4", "FL-2", "GC-6", "GC-7", "REM-4"]) {
    const i = all.get(id);
    assert.ok(i, id);
    assert.equal(i.required, true, id);
    assert.ok(i.help.length > 60 && i.why.length > 30, id);
  }
  assert.equal(all.get("REM-4")!.required_if_present, true);
  assert.deepEqual(standardItemsFor(f, "garage_conversion").slice(-2).map((i) => i.id), ["GC-6", "GC-7"]);
  assert.equal(standardItemsFor(f, "remodel").at(-1)!.id, "REM-4");
});
