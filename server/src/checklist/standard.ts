// The standard checklists (shared/checklists/standard-v0.1.json): the single source for app and server.
// DRAFT until Aakash and a US engineer approve them (Q-07).
import { readFileSync } from "node:fs";
import { resolve } from "node:path";
import { repoRoot } from "../contracts.js";
import { JOB_TYPES, type ChecklistItem, type ItemHow, type JobType } from "./types.js";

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
}

export interface StandardChecklistFile {
  format: string;
  version: string;
  approved: boolean;
  job_types: JobType[];
  items: StandardItemDef[];
  extras: Partial<Record<JobType, StandardItemDef[]>>;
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
  }
  for (const k of Object.keys(f.extras)) {
    if (!(JOB_TYPES as readonly string[]).includes(k)) throw new Error(`standard list: extras for unknown job type ${k}`);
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

/** Standard items then that job type's extras, in file order. */
export function standardDefsFor(file: StandardChecklistFile, jobType: JobType): StandardItemDef[] {
  return [...file.items, ...(file.extras[jobType] ?? [])];
}

/** The standard list for a job type as Checklist items. */
export function standardItemsFor(file: StandardChecklistFile, jobType: JobType): ChecklistItem[] {
  return standardDefsFor(file, jobType).map((d) => ({
    id: d.id, source: "standard", section: d.section, title: d.title, where: null, how: d.how,
    values: [...d.values], why: d.why, required: d.required, also_asked_by: [],
  }));
}
