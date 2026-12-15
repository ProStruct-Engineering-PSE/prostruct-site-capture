// Hub records -> our API shapes. Client names, Hub file names and contact fields are never passed on.
import type { HubFile, HubProject } from "./types.js";

export type JobType = "adu" | "garage_conversion" | "addition" | "remodel";
export const JOB_TYPES: readonly JobType[] = ["adu", "garage_conversion", "addition", "remodel"];
export type FileKind = "architectural_plans" | "existing_drawings" | "permit" | "client_photo" | "plan_gen_draft" | "other";

export interface ProjectSummary {
  project_number: string;
  address: string;
  job_type: JobType | null;
  job_type_source: "hub_field" | "mapped_from_service_type" | "unknown";
  scope_summary: string;
}
export interface ProjectFile {
  file_id: string;
  kind: FileKind;
  bytes: number;
  content_type: string;
  label: string;
}
export interface ProjectDetail extends ProjectSummary {
  files: ProjectFile[];
}

const PROJECT_NUMBER = /^[0-9]{10}$/;

/** Hub's service_type text -> our job type. Ambiguous text (e.g. "Addition/Remodel") -> null; the engineer picks. */
export function jobTypeFromServiceType(text: string | null | undefined): JobType | null {
  const t = (text ?? "").toLowerCase();
  if (!t.trim() || t === "n/a") return null;
  const hits = new Set<JobType>();
  if (/\badu\b|accessory dwelling|\bjadu\b/.test(t)) hits.add("adu");
  if (/garage/.test(t) && /conver/.test(t)) hits.add("garage_conversion");
  if (/\baddition\b/.test(t)) hits.add("addition");
  if (/remodel|renovat/.test(t)) hits.add("remodel");
  return hits.size === 1 ? [...hits][0] : null;
}

function normalizeJobType(v: unknown): JobType | null {
  if (typeof v !== "string") return null;
  const k = v.trim().toLowerCase().replace(/[\s-]+/g, "_");
  return (JOB_TYPES as readonly string[]).includes(k) ? (k as JobType) : null;
}

/** null when Hub's project id is not a 10-digit project number (the project is then not offered). */
export function toSummary(p: HubProject): ProjectSummary | null {
  const projectNumber = String(p.projectId ?? "").trim();
  if (!PROJECT_NUMBER.test(projectNumber)) return null;
  const hubJob = normalizeJobType(p.jobType);
  const mapped = hubJob ? null : jobTypeFromServiceType(p.projectType);
  const address = typeof p.projectAddress === "string" && p.projectAddress !== "N/A" ? p.projectAddress.trim() : "";
  return {
    project_number: projectNumber,
    address,
    job_type: hubJob ?? mapped,
    job_type_source: hubJob ? "hub_field" : mapped ? "mapped_from_service_type" : "unknown",
    scope_summary: typeof p.serviceScope === "string" ? p.serviceScope.trim() : "",
  };
}

// Hub classifications (getShortCodeForClassification in Hub) -> our kinds.
const KIND_BY_CLASSIFICATION: Record<string, FileKind> = {
  "pdf architectural plans": "architectural_plans",
  "design plan": "architectural_plans",
  "floor plans": "architectural_plans",
  "elevation drawings": "architectural_plans",
  "site plan": "architectural_plans",
  "window schedules": "architectural_plans",
  "as-builts": "existing_drawings",
  "pdf structural plans": "existing_drawings",
  "hand rough drawing": "existing_drawings",
  "cad files": "existing_drawings",
  "topo survey": "existing_drawings",
  "plan check documents": "permit",
  "city forms": "permit",
  "red markings": "permit",
  "response to markup": "permit",
  "survey photos": "client_photo",
  "aesthetic preference": "client_photo",
};
// Never offered, even if Hub returns them.
const NEVER = [/client contract/i, /scope of work/i, /\bsow\b/i];

const LABEL: Record<FileKind, string> = {
  architectural_plans: "Architectural plans",
  existing_drawings: "Existing drawings",
  permit: "Permit document",
  client_photo: "Client photo",
  plan_gen_draft: "Plan gen draft",
  other: "Other file",
};

/** Hub file list -> our file list with neutral labels ("Architectural plans 1"). Hub file names are dropped. */
export function toFiles(files: HubFile[]): ProjectFile[] {
  const counters = new Map<FileKind, number>();
  const out: ProjectFile[] = [];
  for (const f of files) {
    const cls = String(f.classification ?? "").trim();
    if (NEVER.some((r) => r.test(cls))) continue;
    if (typeof f.id !== "string" || !f.id) continue;
    const kind = KIND_BY_CLASSIFICATION[cls.toLowerCase()] ?? "other";
    const n = (counters.get(kind) ?? 0) + 1;
    counters.set(kind, n);
    out.push({
      file_id: f.id,
      kind,
      bytes: typeof f.size === "number" && f.size >= 0 ? Math.floor(f.size) : 0,
      content_type: typeof f.mimeType === "string" && f.mimeType ? f.mimeType : "application/octet-stream",
      label: `${LABEL[kind]} ${n}`,
    });
  }
  return out;
}

/** City only, for the checklist provider (never the street address). Expects "street, city, ST zip" shapes. */
export function cityOf(address: string): string | undefined {
  const parts = address.split(",").map((s) => s.trim()).filter(Boolean);
  return parts.length >= 3 ? parts[parts.length - 2] : undefined;
}
