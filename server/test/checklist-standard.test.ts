import assert from "node:assert/strict";
import { readFileSync, readdirSync } from "node:fs";
import { resolve } from "node:path";
import { test } from "node:test";
import { repoRoot } from "../src/contracts.js";
import { loadStandardFile, parseStandardFile, standardItemsFor } from "../src/checklist/standard.js";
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
  }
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
