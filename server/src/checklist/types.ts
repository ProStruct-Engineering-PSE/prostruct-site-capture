// Types for GET /projects/{projectNumber}/checklist (contracts/api/openapi.yaml, schema "Checklist").

// Job types (D-JT-2). The first four are the first draft's; the rest were added 2026-12-20 (labels = Hub's wording,
// docs/JOB_TYPES.md). Additive: an old package's job type stays valid.
export const JOB_TYPES = [
  "adu", "garage_conversion", "addition", "remodel", "addition_remodel", "lbwr", "deck_patio_porch", "retaining_wall",
  "legalization",
] as const;
/** The job types app builds made before 2026-12-20 can read (D-JT-7). */
export const LEGACY_JOB_TYPES = ["adu", "garage_conversion", "addition", "remodel"] as const;
export type JobType = (typeof JOB_TYPES)[number];
export const isJobType = (v: unknown): v is JobType => typeof v === "string" && (JOB_TYPES as readonly string[]).includes(v);

export type ItemSource = "standard" | "plan_gen" | "fable";
export type ItemHow = "scan" | "photo" | "measurement" | "note" | "form" | "auto";

/** One item of the Checklist body. */
export interface ChecklistItem {
  id: string;
  source: ItemSource;
  section: string;
  title: string;
  where: string | null;
  how: ItemHow;
  values: string[];
  why: string | null;
  required: boolean;
  also_asked_by: Array<"plan_gen" | "fable">;
}

export type FableStatus = "ok" | "failed" | "standin";

/** The contract's Checklist body. */
export interface ChecklistResponseBody {
  project_number: string;
  job_type: JobType;
  standard_list_version: string;
  items: ChecklistItem[];
  /** The raw site question file (format site-questions 0.2-draft), or null. */
  questions: Record<string, unknown> | null;
  question_set_id: string | null;
  fable: { status: FableStatus; schema_version: string | null; error_code: string | null };
}
