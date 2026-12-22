// The standard checklists (shared/checklists/standard-v0.1.json): the single source for app and server.
// DRAFT until Aakash and a US engineer approve them (Q-07).
import { readFileSync } from "node:fs";
import { resolve } from "node:path";
import { repoRoot } from "../contracts.js";
import { JOB_TYPES, type ChecklistItem, type ItemHow, type JobType } from "./types.js";

/**
 * Which plan generator field a package field feeds (round 3). Kept with the checklist item that asks for the field.
 * Never sent to the app or to Fable: `standardItemsFor` leaves it out. The export to the plan generator reads it.
 */
export interface PlanGenMapEntry {
  /** "<file>.<list>", one of the item's records. */
  record: string;
  /** The package field name, one of the item's values. */
  field: string;
  /** The plan generator's field path, or null when only words are known (`hint`). */
  path: string | null;
  hint?: string;
}

/** The only plan generator paths known so far. `chimneys[].<field>`: the export fills in the chimney's index. */
export const PLANGEN_PATHS: readonly string[] = [
  "finishes.exterior_wall", "materials.sill_species", "existing_footings.width_in", "existing_footings.depth_in",
  "existing_footings.bars", "materials.concrete_fc_existing_psi",
];
export const isKnownPlanGenPath = (p: string): boolean => PLANGEN_PATHS.includes(p) || /^chimneys\[\]\.[a-z0-9_]+$/.test(p);

export interface StandardItemDef {
  id: string;
  section: string;
  title: string;
  how: ItemHow;
  required: boolean;
  required_if_present: boolean;
  values: string[];
  records: string[];
  why: string;
  help: string;
  plangen_map?: PlanGenMapEntry[];
}

export interface StandardChecklistFile {
  format: string;
  version: string;
  approved: boolean;
  job_types: JobType[];
  items: StandardItemDef[];
  extras: Partial<Record<JobType, StandardItemDef[]>>;
  /** D-JT-2: a job type that also gets other job types' extras (addition_remodel = addition + remodel). Optional. */
  extras_from?: Partial<Record<JobType, JobType[]>>;
}

export const STANDARD_LIST_PATH = resolve(repoRoot, "shared/checklists/standard-v0.1.json");
const HOWS: ItemHow[] = ["scan", "photo", "measurement", "note", "form", "auto"];

/** Read and check a standard checklist file. Throws on a broken file (the server must not serve one). */
export function parseStandardFile(text: string): StandardChecklistFile {
  const f = JSON.parse(text) as StandardChecklistFile;
  if (f.format !== "standard-checklist") throw new Error(`standard list: format ${f.format}`);
  const seen = new Set<string>();
  for (const item of [...f.items, ...Object.values(f.extras).flat()] as StandardItemDef[]) {
    if (seen.has(item.id)) throw new Error(`standard list: item ${item.id} appears twice`);
    seen.add(item.id);
    if (!HOWS.includes(item.how)) throw new Error(`standard list: ${item.id} has how ${item.how}`);
    for (const m of item.plangen_map ?? []) {
      if (!item.records.includes(m.record) || !item.values.includes(m.field)) {
        throw new Error(`standard list: ${item.id} plangen_map names ${m.record}.${m.field}, which the item does not ask for`);
      }
      if (m.path === null || m.path === undefined) {
        if (!m.hint?.trim()) throw new Error(`standard list: ${item.id} plangen_map for ${m.field} needs a path or a hint`);
      } else if (!isKnownPlanGenPath(m.path)) {
        throw new Error(`standard list: ${item.id} plangen_map path ${m.path} is not a known plan generator path`);
      }
    }
  }
  for (const k of Object.keys(f.extras)) {
    if (!(JOB_TYPES as readonly string[]).includes(k)) throw new Error(`standard list: extras for unknown job type ${k}`);
  }
  for (const [k, from] of Object.entries(f.extras_from ?? {})) {
    if (!(JOB_TYPES as readonly string[]).includes(k)) throw new Error(`standard list: extras_from for unknown job type ${k}`);
    for (const src of from ?? []) {
      if (!(JOB_TYPES as readonly string[]).includes(src)) throw new Error(`standard list: ${k} takes extras from unknown job type ${src}`);
      if (f.extras_from?.[src]) throw new Error(`standard list: ${k} takes extras from ${src}, which takes them from others`);
    }
  }
  for (const jt of JOB_TYPES) if (!f.job_types.includes(jt)) throw new Error(`standard list: no list for ${jt}`);
  return f;
}

let cached: StandardChecklistFile | null = null;
export function loadStandardFile(path = STANDARD_LIST_PATH): StandardChecklistFile {
  if (path !== STANDARD_LIST_PATH) return parseStandardFile(readFileSync(path, "utf8"));
  cached ??= parseStandardFile(readFileSync(path, "utf8"));
  return cached;
}

/** Every plan generator mapping in the file, with the item that carries it. */
export function planGenMap(file: StandardChecklistFile): Array<PlanGenMapEntry & { item_id: string }> {
  return ([...file.items, ...Object.values(file.extras).flat()] as StandardItemDef[])
    .flatMap((i) => (i.plangen_map ?? []).map((m) => ({ ...m, item_id: i.id })));
}

/** Standard items then that job type's extras, in file order. */
export function standardDefsFor(file: StandardChecklistFile, jobType: JobType): StandardItemDef[] {
  return [...file.items, ...extrasFor(file, jobType)];
}

/** A job type's extras: its own, then those of each job type in `extras_from`, each item once (D-JT-2). */
export function extrasFor(file: StandardChecklistFile, jobType: JobType): StandardItemDef[] {
  const all = [...(file.extras[jobType] ?? []), ...(file.extras_from?.[jobType] ?? []).flatMap((s) => file.extras[s] ?? [])];
  const seen = new Set<string>();
  return all.filter((i) => !seen.has(i.id) && !!seen.add(i.id));
}

/** The standard list for a job type as Checklist items. */
export function standardItemsFor(file: StandardChecklistFile, jobType: JobType): ChecklistItem[] {
  return standardDefsFor(file, jobType).map((d) => ({
    id: d.id, source: "standard", section: d.section, title: d.title, where: null, how: d.how,
    values: [...d.values], why: d.why, required: d.required, also_asked_by: [],
  }));
}
