// Real Hub client. GET endpoints only, plus Hub's sign-in endpoints (CP check, otp send/verify, Google token check,
// email kind, auth refresh).
// Verified against the Hub backend (read-only clone):
//   POST /v1/cp/verify {email}         src/routes/cp/index.ts:27, src/controllers/cp/verifyController.ts; no auth,
//                                      read-only, {success: true|false} (the delivery hub's own "is this a CP?" gate)
//   GET  /v1/cp/projects_v2            src/routes/cp/projectRoutes.ts:40, response {success, data: Project[]}
//   GET  /v1/cp/all-files/:hsObjectId  src/routes/cp/projectRoutes.ts:111, response {success, data: {files: [...]}}.
//                                      Hub does NOT check that the caller is on the project, so we only call it for a
//                                      project in the caller's projects_v2 list.
// GET /v1/cp/project/:projectId is not used: it reads another source (Contact.associatedProjects) and can 404 for a
// project that projects_v2 lists. A project is looked up in projects_v2 instead.
//   POST /v1/cp/otp/send {email}       src/controllers/cp/otpController.ts:9
//   POST /v1/cp/otp/verify {email,otp} src/controllers/cp/otpController.ts:51, response {data: {userId, email, accessToken, refreshToken}}
//   GET  /v1/cp/auth/me                src/controllers/cp/authController.ts:50, response {userId, email, ...}
//   POST /v1/cp/auth/refresh {refreshToken} src/controllers/cp/authController.ts:211, response {accessToken, refreshToken}
//   POST /v1/email/detect {email}      src/controllers/emailProviderController.ts:34, no auth, read-only (an MX lookup):
//                                      {success, data: {provider: "Google Workspace" | ..., forceOtp}}
//   POST /v1/cp/auth/verify {idToken}  src/controllers/cp/authController.ts:225 (Firebase ID token, as Delivery Hub's
//                                      Google button sends it), response {valid, accessToken, refreshToken}; 401/403 refused
// Hub tokens are Bearer HS256 JWTs (src/utils/jwt.ts). They are never logged.
import { createHash } from "node:crypto";
import { Readable } from "node:stream";
import type { FileStream, HubAuth, HubClient, HubFile, HubProject, HubTokens } from "./types.js";
import { hubProjectNumber, HubUnauthorizedError, HubUnavailableError } from "./types.js";

export type FetchFn = typeof fetch;

/** The only Hub endpoints this server may call (docs/HANDOFF.md section 3, H-1/H-2/H-4). Anything else is refused
 *  before a request is made, so a coding mistake can't write to Hub. */
const HUB_ENDPOINTS: readonly [string, RegExp][] = [
  ["POST", /^\/v1\/cp\/verify$/],
  ["POST", /^\/v1\/cp\/otp\/send$/],
  ["POST", /^\/v1\/cp\/otp\/verify$/],
  ["GET", /^\/v1\/cp\/auth\/me$/],
  ["POST", /^\/v1\/cp\/auth\/refresh$/],
  ["POST", /^\/v1\/email\/detect$/],
  ["POST", /^\/v1\/cp\/auth\/verify$/],
  ["GET", /^\/v1\/cp\/projects_v2$/],
  ["GET", /^\/v1\/cp\/all-files\/[A-Za-z0-9_%-]+$/],
];
export function hubEndpointAllowed(method: string, path: string): boolean {
  return HUB_ENDPOINTS.some(([m, re]) => m === method && re.test(path));
}

/** Hosts Hub's project-file download URLs may point at (Hub signs GCS URLs). HUB_FILE_HOSTS overrides. */
export const DEFAULT_HUB_FILE_HOSTS = ["storage.googleapis.com"];

/** How long a projects_v2 answer is reused to check that a project is the engineer's before reading its files. */
export const PROJECT_LIST_REUSE_MS = 30_000;
const PROJECT_LIST_CACHE_MAX = 500;

export class HubHttpClient implements HubClient, HubAuth {
  readonly standIn = null;
  private readonly fileHosts: Set<string>;
  /** sha256(Hub access token) -> the last projects_v2 answer for it (membership checks only; GET /projects is always fresh). */
  private readonly projectLists = new Map<string, { at: number; projects: HubProject[] }>();
  constructor(
    private readonly baseUrl: string,
    private readonly timeoutMs: number,
    private readonly fetchFn: FetchFn = fetch,
    fileHosts: readonly string[] = DEFAULT_HUB_FILE_HOSTS,
    private readonly now: () => number = Date.now,
  ) {
    this.fileHosts = new Set(fileHosts.map((h) => h.trim().toLowerCase()).filter(Boolean));
  }

  private async call(method: "GET" | "POST", path: string, opts: { token?: string; body?: unknown } = {}): Promise<{ status: number; json: unknown }> {
    if (!hubEndpointAllowed(method, path)) throw new Error(`Hub endpoint not allow-listed: ${method} ${routeOf(path)}`);
    let res: Response;
    try {
      res = await this.fetchFn(`${this.baseUrl}${path}`, {
        method,
        headers: {
          accept: "application/json",
          ...(opts.body !== undefined ? { "content-type": "application/json" } : {}),
          ...(opts.token ? { authorization: `Bearer ${opts.token}` } : {}),
        },
        body: opts.body !== undefined ? JSON.stringify(opts.body) : undefined,
        signal: AbortSignal.timeout(this.timeoutMs),
        redirect: "error",
      });
    } catch (e) {
      throw new HubUnavailableError(`${method} ${routeOf(path)}: ${(e as Error).name}`);
    }
    if (res.status >= 500) throw new HubUnavailableError(`${method} ${routeOf(path)}: HTTP ${res.status}`);
    let json: unknown = null;
    try {
      json = await res.json();
    } catch {
      json = null;
    }
    return { status: res.status, json };
  }

  // ---- sign-in

  async isCp(email: string): Promise<boolean> {
    // Only {email}: Hub's "from" then defaults to "delivery hub" (the CP check, never the admin-hub list).
    const r = await this.call("POST", "/v1/cp/verify", { body: { email } });
    if (r.status === 400) return false; // Hub found the email malformed
    if (r.status !== 200) throw new HubUnavailableError(`cp/verify: HTTP ${r.status}`);
    const success = (r.json as { success?: unknown } | null)?.success;
    if (success === true) return true;
    if (success === false) return false;
    throw new HubUnavailableError("cp/verify: unexpected response");
  }

  async sendCode(email: string): Promise<void> {
    const r = await this.call("POST", "/v1/cp/otp/send", { body: { email } });
    // 404 = no Hub account for this email. We don't tell the caller (no probing); allow-listed emails should exist.
    if (r.status >= 400 && r.status !== 404) throw new HubUnavailableError(`otp/send: HTTP ${r.status}`);
  }

  async verifyCode(email: string, code: string): Promise<HubTokens | null> {
    const r = await this.call("POST", "/v1/cp/otp/verify", { body: { email, otp: code } });
    if (r.status === 401 || r.status === 404 || r.status === 400) return null;
    if (r.status !== 200) throw new HubUnavailableError(`otp/verify: HTTP ${r.status}`);
    const d = (r.json as { data?: Record<string, unknown> })?.data;
    if (!d || typeof d.accessToken !== "string" || typeof d.refreshToken !== "string") {
      throw new HubUnavailableError("otp/verify: unexpected response");
    }
    return { accessToken: d.accessToken, refreshToken: d.refreshToken, hubUserId: String(d.userId ?? "") };
  }

  async me(accessToken: string): Promise<{ userId: string; email: string } | null> {
    const r = await this.call("GET", "/v1/cp/auth/me", { token: accessToken });
    if (r.status === 401 || r.status === 403) return null;
    if (r.status !== 200) throw new HubUnavailableError(`auth/me: HTTP ${r.status}`);
    const d = r.json as { userId?: unknown; email?: unknown };
    if (typeof d?.userId !== "string" && typeof d?.userId !== "number") return null;
    return { userId: String(d.userId), email: String(d.email ?? "").toLowerCase().trim() };
  }

  async refresh(refreshToken: string): Promise<{ accessToken: string; refreshToken: string } | null> {
    const r = await this.call("POST", "/v1/cp/auth/refresh", { body: { refreshToken } });
    if (r.status !== 200) return null;
    const d = r.json as { accessToken?: unknown; refreshToken?: unknown };
    if (typeof d?.accessToken !== "string" || typeof d?.refreshToken !== "string") return null;
    return { accessToken: d.accessToken, refreshToken: d.refreshToken };
  }

  async emailProvider(email: string): Promise<"google" | "code"> {
    try {
      const r = await this.call("POST", "/v1/email/detect", { body: { email } });
      const d = (r.json as { success?: unknown; data?: { provider?: unknown; forceOtp?: unknown } } | null) ?? null;
      return r.status === 200 && d?.success === true && d.data?.provider === "Google Workspace" && d.data?.forceOtp !== true ? "google" : "code";
    } catch {
      return "code";
    }
  }

  async verifyFirebase(firebaseIdToken: string): Promise<{ accessToken: string; refreshToken: string } | null> {
    const r = await this.call("POST", "/v1/cp/auth/verify", { body: { idToken: firebaseIdToken } });
    if (r.status !== 200) return null;
    const d = r.json as { valid?: unknown; accessToken?: unknown; refreshToken?: unknown } | null;
    if (d?.valid !== true || typeof d.accessToken !== "string" || typeof d.refreshToken !== "string") return null;
    return { accessToken: d.accessToken, refreshToken: d.refreshToken };
  }

  // ---- project reads (GET only)

  private async get(path: string, t: HubTokens): Promise<{ status: number; json: unknown }> {
    const r = await this.call("GET", path, { token: t.accessToken });
    if (r.status === 401 || r.status === 403) throw new HubUnauthorizedError();
    return r;
  }

  /** Always asks Hub (the engineer's list, as Hub has it now from the CRM associations). */
  async listProjects(t: HubTokens): Promise<HubProject[]> {
    const r = await this.get("/v1/cp/projects_v2", t);
    if (r.status !== 200) throw new HubUnavailableError(`projects_v2: HTTP ${r.status}`);
    const data = (r.json as { data?: unknown })?.data;
    const projects = Array.isArray(data) ? (data.filter((p) => p && typeof p === "object") as HubProject[]) : [];
    this.rememberList(t, projects);
    return projects;
  }

  private rememberList(t: HubTokens, projects: HubProject[]): void {
    const now = this.now();
    for (const [k, v] of this.projectLists) if (now - v.at > PROJECT_LIST_REUSE_MS) this.projectLists.delete(k);
    if (this.projectLists.size >= PROJECT_LIST_CACHE_MAX) this.projectLists.delete(this.projectLists.keys().next().value!);
    this.projectLists.set(tokenKey(t), { at: now, projects });
  }

  /** The engineer's project list, reusing an answer from the last PROJECT_LIST_REUSE_MS. */
  private async projectsFor(t: HubTokens): Promise<HubProject[]> {
    const hit = this.projectLists.get(tokenKey(t));
    if (hit && this.now() - hit.at <= PROJECT_LIST_REUSE_MS) return hit.projects;
    return this.listProjects(t);
  }

  /** Found in projects_v2 (not Hub's project/:id, which reads another source and can disagree with the list). */
  async getProject(t: HubTokens, projectNumber: string): Promise<HubProject | null> {
    const p = (await this.projectsFor(t)).find((x) => hubProjectNumber(x) === projectNumber);
    return p ? structuredClone(p) : null;
  }

  /** Hub's all-files has no check that the caller is on the project, so ours comes first: not in projects_v2 -> []. */
  async listFiles(t: HubTokens, projectNumber: string): Promise<HubFile[]> {
    const p = await this.getProject(t, projectNumber);
    const hubId = String(p?.projectId ?? "").trim(); // all-files takes HubSpot's record ID, not the project number
    if (!hubId) return [];
    const r = await this.get(`/v1/cp/all-files/${encodeURIComponent(hubId)}`, t);
    if (r.status === 404) return [];
    if (r.status !== 200) throw new HubUnavailableError(`all-files: HTTP ${r.status}`);
    const files = (r.json as { data?: { files?: unknown } })?.data?.files;
    return Array.isArray(files) ? (files as HubFile[]) : [];
  }

  /**
   * Hub's all-files gives each file a signed GCS download URL that lives about a year
   * (src/services/common/generateSignedUrls.ts:32). We never hand that URL to the app: our server fetches the bytes
   * (a plain GET) and streams them through its own 15-minute signed URL.
   */
  async openFile(t: HubTokens, projectNumber: string, fileId: string): Promise<FileStream | null> {
    const file = (await this.listFiles(t, projectNumber)).find((f) => f.id === fileId);
    if (!file) return null;
    if (typeof file.downloadUrl !== "string" || !file.downloadUrl) throw new HubUnavailableError("file has no download URL");
    // Our server fetches this URL, so it must be https on an expected host (never an internal address).
    let host = "";
    try {
      const u = new URL(file.downloadUrl);
      if (u.protocol === "https:" && !u.username && !u.password) host = u.hostname.toLowerCase();
    } catch {
      host = "";
    }
    if (!host || !this.fileHosts.has(host)) throw new HubUnavailableError("file download URL not on HUB_FILE_HOSTS");
    let res: Response;
    try {
      res = await this.fetchFn(file.downloadUrl, { method: "GET", redirect: "error", signal: AbortSignal.timeout(this.timeoutMs * 6) });
    } catch (e) {
      throw new HubUnavailableError(`file download: ${(e as Error).name}`);
    }
    if (!res.ok || !res.body) throw new HubUnavailableError(`file download: HTTP ${res.status}`);
    const len = Number(res.headers.get("content-length"));
    return {
      contentType: res.headers.get("content-type") || (typeof file.mimeType === "string" ? file.mimeType : "application/octet-stream"),
      bytes: Number.isFinite(len) && len >= 0 ? len : null,
      body: Readable.fromWeb(res.body as import("node:stream/web").ReadableStream<Uint8Array>),
    };
  }
}

const tokenKey = (t: HubTokens): string => createHash("sha256").update(t.accessToken).digest("hex");

/** Path without ids, for error messages that may be logged. */
function routeOf(path: string): string {
  return path.replace(/\/[0-9a-f]{6,}|\/\d+/gi, "/:id");
}
