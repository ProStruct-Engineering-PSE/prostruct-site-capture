// The checklist endpoint's dependency. Agent E implements it in server/src/checklist/ and exports
// `createChecklistProvider(config): ChecklistProvider`; the lead wires it in src/index.ts (see WIRING POINT there).
import { AppError } from "./errors.js";
import type { JobType, ProjectFile } from "./hub/map.js";
import type { FileStream } from "./hub/types.js";

/** Reads one project file (a Hub read with the engineer's Hub session); null = not found. */
export type ProjectFileFetcher = (fileId: string) => Promise<FileStream | null>;

/** Body of GET /projects/{n}/checklist: the contract's Checklist schema (contracts/api/openapi.yaml). */
export interface ChecklistResponseBody {
  project_number: string;
  job_type: JobType;
  standard_list_version: string;
  items: {
    id: string;
    source: "standard" | "plan_gen" | "fable";
    section: string;
    title: string;
    where?: string | null;
    how: "scan" | "photo" | "measurement" | "note" | "form" | "auto";
    values?: string[];
    why: string | null;
    required: boolean;
    also_asked_by?: ("plan_gen" | "fable")[];
  }[];
  questions: Record<string, unknown> | null;
  question_set_id: string | null;
  fable: { status: "ok" | "failed" | "standin"; schema_version: string | null; error_code?: string | null };
}

export interface ChecklistProvider {
  build(
    projectNumber: string,
    jobType: JobType,
    project: {
      scope_summary: string; address_city?: string; file_kinds: string[];
      /** Hub's client notes (request H-7), when Hub sends them. */
      client_notes?: string;
      /** The project's files and a reader: Fable reads the drawings and photos (checklist/projectFiles.ts). */
      files?: ProjectFile[]; fetchFile?: ProjectFileFetcher;
    },
    ctx: { request_id: string },
  ): Promise<ChecklistResponseBody>;
  /**
   * Optional warm-up, called when a project list is loaded: start generating the Fable items in the background for
   * projects that have none stored for their current scope, city and job type. Returns at once; never throws.
   * `fileKinds` reads one project's files (a Hub read with the engineer's Hub session): the file kinds, or the files
   * and a reader so Fable can read the drawings and photos.
   */
  warm?(
    projects: { project_number: string; job_type: JobType; scope_summary: string; address_city?: string; client_notes?: string }[],
    fileKinds: (projectNumber: string) => Promise<string[] | { files: ProjectFile[]; fetchFile: ProjectFileFetcher }>,
    ctx: { request_id: string },
  ): void;
  /** Optional: stand-ins this provider is using right now (e.g. question_source, fable_checklist), for /health. */
  standIns?(): string[];
}

/** Used until the lead wires Agent E's provider: the endpoint answers SERVER_ERROR instead of pretending. */
export const unwiredChecklistProvider: ChecklistProvider = {
  async build() {
    throw new AppError("SERVER_ERROR", "checklist provider not wired yet (Agent E's createChecklistProvider)");
  },
};
