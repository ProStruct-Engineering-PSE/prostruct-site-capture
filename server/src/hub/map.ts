// Hub records -> our API shapes. Client names, Hub file names and contact fields are never passed on.
import { hubProjectNumber, type HubFile, type HubProject } from "./types.js";

export type JobType = "adu" | "garage_conversion" | "addition" | "remodel";
export const JOB_TYPES: readonly JobType[] = ["adu", "garage_conversion", "addition", "remodel"];
export type FileKind = "architectural_plans" | "existing_drawings" | "permit" | "client_photo" | "plan_gen_draft" | "other";

/** Whether Site Capture has a checklist for this kind of Hub project. */
export type CaptureSupport = "set_up" | "not_set_up" | "unknown";

export interface ProjectSummary {
  project_number: string;
  address: string;
  job_type: JobType | null;
  job_type_source: "hub_field" | "mapped_from_service_type" | "unknown";
  scope_summary: string;
  /** Our own name for Hub's project type ("Deck/Patio/Porch"), or "" when not recognised. Never Hub's raw text. */
  hub_project_type: string;
  site_capture_support: CaptureSupport;
  /** "finished" when Hub's milestone says the project is done, cancelled or on hold (isFinishedMilestone). */
  stage: "active" | "finished";
}
export interface ProjectFile {
  file_id: string;
  kind: FileKind;
  bytes: number;
  content_type: string;
  label: string;
  /** When Hub last changed this file (ISO 8601). With file_id and bytes, the app spots a newer drawing. */
  updated_at?: string;
}
export interface ProjectDetail extends ProjectSummary {
  files: ProjectFile[];
}

/** Hub's service_type text -> our job type. Ambiguous text (e.g. "Addition/Remodel") -> null; the engineer picks. */
export function jobTypeFromServiceType(text: string | null | undefined): JobType | null {
  const t = (text ?? "").toLowerCase();
  if (!t.trim() || t === "n/a") return null;
  const hits = new Set<JobType>();
  if (/\badu\b|accessory dwelling|\bjadu\b/.test(t)) hits.add("adu");
  if (/garage/.test(t) && /conver/.test(t)) hits.add("garage_conversion");
  if (/\baddition\b/.test(t)) hits.add("addition");
  if (/remodel|renovat/.test(t)) hits.add("remodel");
  // Hub's "Load-Bearing Wall Removal(LBWR)": work inside an existing house, our remodel list (walls to be removed).
  if (/load[- ]?bearing wall|\blbwr\b/.test(t)) hits.add("remodel");
  return hits.size === 1 ? [...hits][0] : null;
}

/**
 * Hub's project types (Hub backend src/data/projectFileTypes.ts, read-only) under our own names, and whether Site
 * Capture has a checklist for them. First match wins. The app's four job types cover work on an existing building;
 * the rest (decks, retaining walls, new homes on empty lots, civil work, inspections during construction) are
 * "not_set_up": the engineer is told, and can still do a visit with the closest job type (docs/RISKS_AND_QUESTIONS.md).
 */
const HUB_PROJECT_TYPES: readonly { name: string; match: RegExp; support: CaptureSupport }[] = [
  { name: "ADU", match: /\badu\b|accessory dwelling|\bjadu\b/, support: "set_up" },
  { name: "Garage conversion", match: /garage.*conver/, support: "set_up" },
  { name: "Load-Bearing Wall Removal", match: /load[- ]?bearing wall|\blbwr\b/, support: "set_up" },
  { name: "Deck/Patio/Porch", match: /\bdeck|patio|porch|outdoor living/, support: "not_set_up" },
  { name: "Retaining wall", match: /retaining wall/, support: "not_set_up" },
  { name: "New home", match: /ground[- ]?up|new (custom )?home|new construction/, support: "not_set_up" },
  { name: "Civil engineering", match: /\bcivil\b/, support: "not_set_up" },
  { name: "Construction inspection", match: /\bose\b|special inspection/, support: "not_set_up" },
  { name: "Addition/Remodel", match: /addition|remodel|renovat/, support: "set_up" },
];
export function hubProjectType(text: string | null | undefined): { name: string; support: CaptureSupport } {
  const t = (text ?? "").toLowerCase();
  for (const k of HUB_PROJECT_TYPES) if (k.match.test(t)) return { name: k.name, support: k.support };
  return { name: "", support: "unknown" };
}

function normalizeJobType(v: unknown): JobType | null {
  if (typeof v !== "string") return null;
  const k = v.trim().toLowerCase().replace(/[\s-]+/g, "_");
  return (JOB_TYPES as readonly string[]).includes(k) ? (k as JobType) : null;
}

/** null when the Hub project has no 10-digit project number (the project is then not offered). */
export function toSummary(p: HubProject): ProjectSummary | null {
  const projectNumber = hubProjectNumber(p);
  if (!projectNumber) return null;
  const hubJob = normalizeJobType(p.jobType);
  const mapped = hubJob ? null : jobTypeFromServiceType(p.projectType);
  const address = typeof p.projectAddress === "string" && p.projectAddress !== "N/A" ? p.projectAddress.trim() : "";
  const kind = hubProjectType(p.projectType);
  return {
    project_number: projectNumber,
    address,
    job_type: hubJob ?? mapped,
    job_type_source: hubJob ? "hub_field" : mapped ? "mapped_from_service_type" : "unknown",
    scope_summary: typeof p.serviceScope === "string" ? p.serviceScope.trim() : "",
    hub_project_type: kind.name,
    // A job type Hub or the mapping settled on is always set up, whatever the type text says.
    site_capture_support: hubJob || mapped ? "set_up" : kind.support,
    stage: isFinishedMilestone(p.milestone) ? "finished" : "active",
  };
}

/**
 * Hub's own list of milestones where a CP's work is over (CP_WORKLOAD_COMPLETED_MILESTONES in Hub's
 * src/services/admin/cpOverdueRules.ts), plus its casing and spelling variants ("Project Completed", "Completed-Due
 * Pymnt"). Such projects are not downloaded by themselves (the engineer can still open and download one).
 */
export const FINISHED_MILESTONES = [
  "Plan Check Completed/Done",
  "Completed/Done",
  "On Hold",
  "Cancelled",
  "Completed-Due Pymnt.",
  "Completed_issue Payment",
  "Construction Support",
] as const;
export function isFinishedMilestone(m: unknown): boolean {
  if (typeof m !== "string") return false;
  const s = m.trim().toLowerCase();
  if (!s || s === "n/a") return false;
  if (FINISHED_MILESTONES.some((x) => x.toLowerCase() === s)) return true;
  return /^(project )?completed\b|^plan check completed|^cancel|^on hold|^construction support/.test(s);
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
      ...(isoTime(f.updatedAt) ? { updated_at: isoTime(f.updatedAt)! } : {}),
    });
  }
  return out;
}

/** Hub's updatedAt (ISO text or a date) as ISO 8601 UTC, or null when it isn't a real time. */
export function isoTime(v: unknown): string | null {
  if (typeof v !== "string" && !(v instanceof Date)) return null;
  const t = new Date(v).getTime();
  return Number.isFinite(t) && t > 0 ? new Date(t).toISOString() : null;
}

/** Hub's client notes (projectDescription, request H-7), raw: the checklist provider scrubs them before Fable. */
export function clientNotesOf(p: HubProject): string | undefined {
  const t = typeof p.projectDescription === "string" ? p.projectDescription.trim() : "";
  return t && t !== "N/A" ? t : undefined;
}

/** City only, for the checklist provider (never the street address). Expects "street, city, ST zip" shapes. */
export function cityOf(address: string): string | undefined {
  const parts = address.split(",").map((s) => s.trim()).filter(Boolean);
  return parts.length >= 3 ? parts[parts.length - 2] : undefined;
}
