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
 * Hub sign-in (email code). Real: POST /v1/cp/verify, POST /v1/cp/otp/send, POST /v1/cp/otp/verify,
 * GET /v1/cp/auth/me, POST /v1/cp/auth/refresh. Callers must only pass sendCode/verifyCode an email that is on our
 * list or that isCp said yes to (Hub's verify can create HubSpot/Firebase records otherwise).
 */
export interface HubAuth {
  /** "hub_auth" when this is the stand-in, else null. */
  readonly standIn: string | null;
  /**
   * Is this email a CP in Hub? Hub's own delivery-hub login gate (POST /v1/cp/verify, no auth, read-only).
   * Throws HubUnavailableError when Hub can't answer.
   */
  isCp(email: string): Promise<boolean>;
  sendCode(email: string): Promise<void>;
  /** null = wrong or expired code */
  verifyCode(email: string, code: string): Promise<HubTokens | null>;
  /** null = token not accepted */
  me(accessToken: string): Promise<{ userId: string; email: string } | null>;
  /** null = refresh token not accepted */
  refresh(refreshToken: string): Promise<{ accessToken: string; refreshToken: string } | null>;
  /**
   * Google sign-in (docs/GOOGLE_SIGNIN.md), real Hub only; without these, sign-in is by email code only.
   * Which kind of email this is, as Delivery Hub decides it (POST /v1/email/detect: a Google mail server gives
   * "google"). Never throws: anything unexpected is "code", which always works.
   */
  emailProvider?(email: string): Promise<"google" | "code">;
  /**
   * Hub's POST /v1/cp/auth/verify: a Firebase ID token of the Hub's project -> Hub tokens, as Delivery Hub's Google
   * button does. null = Hub refused it. Only for an email that is on our list or that isCp said yes to: for others,
   * Hub may create a HubSpot contact.
   */
  verifyFirebase?(firebaseIdToken: string): Promise<{ accessToken: string; refreshToken: string } | null>;
}

/** One project as Hub's projects_v2 returns it. Only the fields we read are typed. */
export interface HubProject {
  /** HubSpot's record ID (11 digits or so). Hub's all-files takes this one. NOT the project number. */
  projectId: string;
  /** The 10-digit project number (HubSpot property `address`), or null. Missing only in the stand-in's records. */
  recordId?: string | null;
  projectAddress?: string | null;
  projectType?: string | null; // Hub's service_type text
  serviceScope?: string | null;
  /** HubSpot milestone ("Completed/Done", "Design Phase" ...). Only used to tell finished projects apart. */
  milestone?: string | null;
  /** Future Hub field: HubSpot's project_description (the client notes), request H-7. Sent to Fable (scrubbed) when
   *  present; never to the app, a package or a log. */
  projectDescription?: string | null;
  /** Future Hub field for the job type (request H-3). Used when present. */
  jobType?: string | null;
  [k: string]: unknown;
}

/**
 * The 10-digit project number the app, the packages and psdraft use, or null when Hub has none (or a malformed one).
 * When Hub sends `recordId`, only that counts: its own ID is never used as a project number.
 */
export function hubProjectNumber(p: HubProject): string | null {
  const n = String((p.recordId !== undefined ? p.recordId : p.projectId) ?? "").trim();
  return /^[0-9]{10}$/.test(n) ? n : null;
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

/**
 * Hub project reads (GET only). The engineer's projects are exactly listProjects(): a project that is not in it is
 * "not found" for every other method, and its files are never asked for.
 */
export interface HubClient {
  /** "hub_projects" when this is the stand-in, else null. */
  readonly standIn: string | null;
  listProjects(t: HubTokens): Promise<HubProject[]>;
  /** The project from listProjects() with this 10-digit number; null = not one of this engineer's projects. */
  getProject(t: HubTokens, projectNumber: string): Promise<HubProject | null>;
  /** [] when the project is not one of this engineer's projects (Hub is then not asked for its files). */
  listFiles(t: HubTokens, projectNumber: string): Promise<HubFile[]>;
  /** The bytes of one project file; null = not found (or not this engineer's project). Throws HubUnavailableError when it can't be fetched. */
  openFile(t: HubTokens, projectNumber: string, fileId: string): Promise<FileStream | null>;
}
