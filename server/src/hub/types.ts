// What our server needs from Design Hub. Hub is read-only for us (docs/ARCHITECTURE.md §4).
import type { HubTokens } from "../auth/sessions.js";

export type { HubTokens };

/** Hub is down, timed out or answered 5xx. Routes turn this into HUB_UNAVAILABLE. */
export class HubUnavailableError extends Error {
  constructor(detail: string) {
    super(detail);
    this.name = "HubUnavailableError";
  }
}
/** Hub said 401/403 for the engineer's Hub token. Routes try one Hub refresh, then AUTH_SESSION_EXPIRED. */
export class HubUnauthorizedError extends Error {
  constructor() {
    super("hub token rejected");
    this.name = "HubUnauthorizedError";
  }
}

/**
 * Hub sign-in (email code). Real: POST /v1/cp/otp/send, POST /v1/cp/otp/verify, GET /v1/cp/auth/me,
 * POST /v1/cp/auth/refresh. Callers must only pass allow-listed emails (Hub's verify can create records otherwise).
 */
export interface HubAuth {
  /** "hub_auth" when this is the stand-in, else null. */
  readonly standIn: string | null;
  sendCode(email: string): Promise<void>;
  /** null = wrong or expired code */
  verifyCode(email: string, code: string): Promise<HubTokens | null>;
  /** null = token not accepted */
  me(accessToken: string): Promise<{ userId: string; email: string } | null>;
  /** null = refresh token not accepted */
  refresh(refreshToken: string): Promise<{ accessToken: string; refreshToken: string } | null>;
}

/** One project as Hub returns it (projects_v2 / project/:id). Only the fields we read are typed. */
export interface HubProject {
  projectId: string;
  projectAddress?: string | null;
  projectType?: string | null; // Hub's service_type text
  serviceScope?: string | null;
  /** Future Hub field for the job type (request H-3). Used when present. */
  jobType?: string | null;
  [k: string]: unknown;
}

/** One file as Hub's all-files returns it. originalName is never passed on. */
export interface HubFile {
  id: string;
  classification?: string | null;
  mimeType?: string | null;
  size?: number | null;
  downloadUrl?: string | null;
  [k: string]: unknown;
}

export interface FileStream {
  contentType: string;
  bytes: number | null;
  body: AsyncIterable<Uint8Array>;
}

/** Hub project reads (GET only). */
export interface HubClient {
  /** "hub_projects" when this is the stand-in, else null. */
  readonly standIn: string | null;
  listProjects(t: HubTokens): Promise<HubProject[]>;
  /** null = not found for this engineer */
  getProject(t: HubTokens, projectId: string): Promise<HubProject | null>;
  listFiles(t: HubTokens, projectId: string): Promise<HubFile[]>;
  /** The bytes of one project file; null = not found. Throws HubUnavailableError when it can't be fetched. */
  openFile(t: HubTokens, projectId: string, fileId: string): Promise<FileStream | null>;
}
