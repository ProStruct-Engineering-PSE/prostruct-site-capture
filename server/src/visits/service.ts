// Visits: register, signed upload URLs, verify, finalize (manifest last, never overwritten), status.
// docs/OFFLINE_AND_UPLOAD.md §3, docs/ARCHITECTURE.md §6.
import { createHash } from "node:crypto";
import type { Clock } from "../clock.js";
import type { Config, EngineerEntry } from "../config.js";
import { AppError } from "../errors.js";
import { log, type LogContext } from "../log.js";
import type { Alerts } from "../monitor/alerts.js";
import { StorageUnavailableError, type StorageBackend } from "../storage/types.js";
import type { FileRecord, Store, VisitRecord } from "../store.js";
import { MAX_PATH_LENGTH, caseKey, manifestSchemaErrors, own, packagePathProblem } from "./manifest.js";

const VISIT_ID = /^V[0-9]{8}-[0-9A-HJKMNP-TV-Z]{8}$/;
const PROJECT_NUMBER = /^[0-9]{10}$/;
const SHA256 = /^[0-9a-f]{64}$/;
export const MAX_URL_BATCH = 50;

export type VisitState = "registered" | "uploading" | "verifying" | "finalized" | "stuck";

export interface FileStatusBody {
  path: string;
  state: FileRecord["state"];
  error_code: string | null;
  attempts: number;
}
export interface VisitStatusBody {
  visit_id: string;
  project_number: string;
  state: VisitState;
  files_total: number;
  files_verified: number;
  manifest_written_at: string | null;
  files: FileStatusBody[];
}

export function visitState(v: VisitRecord): VisitState {
  if (v.manifest_written_at) return "finalized";
  if (v.stuck.length) return "stuck";
  const files = Object.values(v.files);
  const verified = files.filter((f) => f.state === "verified").length;
  if (v.files_total > 0 && verified >= v.files_total) return "verifying";
  if (files.some((f) => f.state !== "pending")) return "uploading";
  return "registered";
}

export function statusBody(v: VisitRecord): VisitStatusBody {
  const files = Object.values(v.files).sort((a, b) => a.path.localeCompare(b.path));
  return {
    visit_id: v.visit_id,
    project_number: v.project_number,
    state: visitState(v),
    files_total: v.files_total,
    files_verified: files.filter((f) => f.state === "verified").length,
    manifest_written_at: v.manifest_written_at,
    files: files.map((f) => ({ path: f.path, state: f.state, error_code: f.error_code, attempts: f.attempts })),
  };
}

const objectPrefix = (v: { project_number: string; visit_id: string }) => `${v.project_number}/${v.visit_id}/`;
const sha256hex = (b: Buffer | string) => createHash("sha256").update(b).digest("hex");

/** The bytes the server writes as manifest.json for a manifest object. */
export function manifestBytes(manifest: unknown): Buffer {
  return Buffer.from(JSON.stringify(manifest, null, 2) + "\n", "utf8");
}

async function storageCall<T>(fn: () => Promise<T>): Promise<T> {
  try {
    return await fn();
  } catch (e) {
    if (e instanceof StorageUnavailableError) throw new AppError("STORAGE_UNAVAILABLE", e.message);
    throw e;
  }
}

export class VisitService {
  constructor(
    private readonly config: Config,
    private readonly store: Store,
    private readonly storage: StorageBackend,
    private readonly clock: Clock,
    private readonly alerts: Alerts,
    /** Can this engineer use this project? (Seen in their Hub project list, or found in Hub now.) */
    private readonly canUseProject?: (engineer: EngineerEntry, projectNumber: string) => Promise<boolean>,
    /** Hub's own id for a project in this engineer's Hub list (for the link back); null when it can't be found. */
    private readonly hubProjectId?: (engineer: EngineerEntry, projectNumber: string) => Promise<string | null>,
    /** Called once a package is complete (manifest.json written): starts the plan generator export in the
     *  background (D-PG-1). Must not throw or wait; finalize never depends on it. */
    private readonly afterFinalize?: (v: { project_number: string; visit_id: string }) => void,
  ) {}

  private ctx(v: { visit_id: string; project_number: string }, engineer: EngineerEntry, extra: LogContext = {}): LogContext {
    return { visit_id: v.visit_id, project_number: v.project_number, engineer_id: engineer.engineer_id, ...extra };
  }

  /** The visit, owned by this engineer. VISIT_NOT_FOUND / VISIT_WRONG_ENGINEER otherwise. */
  async owned(visitId: string, engineer: EngineerEntry): Promise<VisitRecord> {
    if (!VISIT_ID.test(visitId)) throw new AppError("BAD_REQUEST", "visit id format");
    const v = await this.store.read((d) => d.visits[visitId]);
    if (!v) throw new AppError("VISIT_NOT_FOUND");
    if (v.engineer_id !== engineer.engineer_id) throw new AppError("VISIT_WRONG_ENGINEER");
    return structuredClone(v);
  }

  async register(engineer: EngineerEntry, body: Record<string, unknown>): Promise<{ created: boolean; status: VisitStatusBody }> {
    const visitId = body.visit_id;
    const projectNumber = body.project_number;
    const filesTotal = body.files_total;
    const replaces = body.replaces;
    if (typeof visitId !== "string" || !VISIT_ID.test(visitId)) throw new AppError("BAD_REQUEST", "visit_id format");
    if (projectNumber === null || projectNumber === undefined || projectNumber === "") throw new AppError("VISIT_NOT_LINKED");
    if (typeof projectNumber !== "string" || !PROJECT_NUMBER.test(projectNumber)) throw new AppError("BAD_REQUEST", "project_number format");
    if (typeof filesTotal !== "number" || !Number.isInteger(filesTotal) || filesTotal < 1 || filesTotal > 100_000) {
      throw new AppError("BAD_REQUEST", "files_total must be a positive integer");
    }
    if (replaces !== null && (typeof replaces !== "string" || !VISIT_ID.test(replaces))) {
      throw new AppError("BAD_REQUEST", "replaces must be a visit id or null");
    }
    if (replaces === visitId) throw new AppError("PACKAGE_INVALID", "a visit cannot replace itself");
    // Never mix captures between projects: only a project this engineer can see in Hub.
    if (this.canUseProject && !(await this.canUseProject(engineer, projectNumber))) {
      throw new AppError("HUB_PROJECT_NOT_FOUND", "project not in this engineer's Hub projects");
    }
    const now = this.clock.now().toISOString();
    const result = await this.store.update((d) => {
      const existing = d.visits[visitId];
      if (existing) {
        if (existing.engineer_id !== engineer.engineer_id) throw new AppError("VISIT_WRONG_ENGINEER");
        if (existing.project_number !== projectNumber || existing.replaces !== replaces) {
          throw new AppError("PACKAGE_INVALID", "visit already registered with a different project or replaces");
        }
        if (existing.files_total !== filesTotal && !existing.manifest_written_at) existing.files_total = filesTotal;
        return { created: false, v: existing };
      }
      if (replaces) {
        const old = d.visits[replaces];
        if (!old || !old.manifest_written_at || old.project_number !== projectNumber) {
          throw new AppError("PACKAGE_INVALID", "replaces must name a finalized visit of the same project");
        }
      }
      const v: VisitRecord = {
        visit_id: visitId,
        project_number: projectNumber,
        engineer_id: engineer.engineer_id,
        files_total: filesTotal,
        replaces: (replaces as string | null) ?? null,
        registered_at: now,
        last_progress_at: now,
        manifest_written_at: null,
        manifest_sha256: null,
        stuck: [],
        files: {},
      };
      d.visits[visitId] = v;
      return { created: true, v };
    });
    if (result.created) {
      log("info", "upload.visit_registered", this.ctx(result.v, engineer), { files_total: filesTotal, is_correction: !!replaces });
    }
    return { created: result.created, status: statusBody(result.v) };
  }

  async uploadUrls(engineer: EngineerEntry, visitId: string, body: Record<string, unknown>) {
    const v = await this.owned(visitId, engineer);
    if (v.manifest_written_at) throw new AppError("MANIFEST_EXISTS", "visit is finalized");
    const files = body.files;
    if (!Array.isArray(files) || files.length === 0) throw new AppError("BAD_REQUEST", "files must be a non-empty array");
    if (files.length > MAX_URL_BATCH) throw new AppError("BAD_REQUEST", `at most ${MAX_URL_BATCH} files per request`);
    const seen = new Set<string>();
    const parsed = files.map((f, i) => {
      const o = (f ?? {}) as Record<string, unknown>;
      const problem = packagePathProblem(o.path);
      if (problem) throw new AppError("BAD_REQUEST", `files[${i}]: ${problem}`);
      const path = o.path as string;
      if (seen.has(caseKey(path))) throw new AppError("BAD_REQUEST", `files[${i}]: duplicate path (paths that differ only by letter case count as the same)`);
      seen.add(caseKey(path));
      if (typeof o.bytes !== "number" || !Number.isInteger(o.bytes) || o.bytes < 0) throw new AppError("BAD_REQUEST", `files[${i}]: bytes`);
      if (o.bytes > this.config.maxFileBytes) throw new AppError("UPLOAD_FILE_TOO_LARGE");
      if (typeof o.sha256 !== "string" || !SHA256.test(o.sha256)) throw new AppError("BAD_REQUEST", `files[${i}]: sha256`);
      if (typeof o.md5_base64 !== "string" || Buffer.from(o.md5_base64, "base64").length !== 16 || Buffer.from(o.md5_base64, "base64").toString("base64") !== o.md5_base64) {
        throw new AppError("BAD_REQUEST", `files[${i}]: md5_base64`);
      }
      if (typeof o.content_type !== "string" || !/^[\w.+-]+\/[\w.+-]+$/.test(o.content_type)) throw new AppError("BAD_REQUEST", `files[${i}]: content_type`);
      return { path, bytes: o.bytes, sha256: o.sha256, md5_base64: o.md5_base64, content_type: o.content_type };
    });
    const now = this.clock.now();
    const expiresAt = new Date(now.getTime() + this.config.signedUrlTtlSec * 1000);
    // Register first (so a changed file after verification is refused before any URL is issued).
    await this.store.update((d) => {
      const rec = d.visits[visitId];
      if (rec.manifest_written_at) throw new AppError("MANIFEST_EXISTS", "visit is finalized");
      const byCase = new Map(Object.keys(rec.files).map((k) => [caseKey(k), k]));
      for (const f of parsed) {
        const other = byCase.get(caseKey(f.path));
        if (other !== undefined && other !== f.path) {
          throw new AppError("BAD_REQUEST", `${f.path} differs only by letter case from a path already in this visit`);
        }
      }
      for (const f of parsed) {
        const old = own(rec.files, f.path);
        const same = old && old.bytes === f.bytes && old.sha256 === f.sha256 && old.md5_base64 === f.md5_base64 && old.content_type === f.content_type;
        if (old && !same && old.state === "verified") throw new AppError("PACKAGE_INVALID", `${f.path} was verified with other content`);
        if (old && same) {
          if (old.state === "pending" || old.state === "failed") old.state = "url_issued";
          old.updated_at = now.toISOString();
          continue;
        }
        rec.files[f.path] = { ...f, state: "url_issued", attempts: old?.attempts ?? 0, failures: old?.failures ?? 0, error_code: null, updated_at: now.toISOString() };
      }
      rec.last_progress_at = now.toISOString();
      rec.stuck = [];
    });
    const prefix = objectPrefix(v);
    const urls = [];
    for (const f of parsed) {
      const signed = await storageCall(() => this.storage.signPut(prefix + f.path, { contentType: f.content_type, md5Base64: f.md5_base64 }, expiresAt));
      urls.push({ path: f.path, url: signed.url, method: "PUT" as const, headers: signed.headers, expires_at: signed.expires_at });
    }
    log("info", "upload.url_issued", this.ctx(v, engineer), { count: urls.length, expires_in_sec: this.config.signedUrlTtlSec });
    return { urls };
  }

  /** Check named objects exist with the registered size and MD5. Per-file result; never fails the whole call. */
  async verify(engineer: EngineerEntry, visitId: string, body: Record<string, unknown>): Promise<{ files: FileStatusBody[] }> {
    const v = await this.owned(visitId, engineer);
    const paths = body.paths;
    if (!Array.isArray(paths) || paths.length === 0 || paths.length > 1000 || paths.some((p) => typeof p !== "string" || p.length > MAX_PATH_LENGTH)) {
      throw new AppError("BAD_REQUEST", `paths must be a non-empty array of strings (at most 1000, each at most ${MAX_PATH_LENGTH} characters)`);
    }
    const prefix = objectPrefix(v);
    const checks: { path: string; result: "verified" | "UPLOAD_FILE_MISSING" | "UPLOAD_CHECKSUM_MISMATCH" | "unregistered" }[] = [];
    for (const path of new Set(paths as string[])) {
      const rec = own(v.files, path);
      if (!rec || packagePathProblem(path)) {
        checks.push({ path, result: "unregistered" });
        continue;
      }
      const info = await storageCall(() => this.storage.stat(prefix + path));
      if (!info) checks.push({ path, result: "UPLOAD_FILE_MISSING" });
      else if (info.bytes !== rec.bytes || info.md5_base64 !== rec.md5_base64) checks.push({ path, result: "UPLOAD_CHECKSUM_MISMATCH" });
      else checks.push({ path, result: "verified" });
    }
    const now = this.clock.now().toISOString();
    const out = await this.store.update((d) => {
      const rec = d.visits[visitId];
      const res: FileStatusBody[] = [];
      for (const c of checks) {
        const f = c.result === "unregistered" ? undefined : own(rec.files, c.path);
        if (!f) {
          res.push({ path: c.path, state: "failed", error_code: "UPLOAD_FILE_MISSING", attempts: 0 });
          continue;
        }
        if (c.result === "verified") {
          if (f.state !== "verified") rec.last_progress_at = now;
          f.state = "verified";
          f.error_code = null;
        } else {
          f.state = "failed";
          f.error_code = c.result === "unregistered" ? "UPLOAD_FILE_MISSING" : c.result;
          f.attempts += 1;
          f.failures += 1;
        }
        f.updated_at = now;
        res.push({ path: f.path, state: f.state, error_code: f.error_code, attempts: f.attempts });
      }
      if (checks.some((c) => c.result === "verified")) rec.stuck = [];
      return res;
    });
    const ok = out.filter((f) => f.state === "verified").length;
    const unregistered = new Set(checks.filter((c) => c.result === "unregistered").map((c) => c.path));
    const failed = out.filter((f) => f.state !== "verified" && !unregistered.has(f.path));
    if (ok) log("info", "upload.file_verified", this.ctx(v, engineer), { count: ok });
    // Paths never registered for this visit: one summary line (their names are the caller's input, not ours).
    if (unregistered.size) log("warn", "upload.verify_failed", this.ctx(v, engineer, { code: "UPLOAD_FILE_MISSING" }), { unregistered: unregistered.size });
    for (const f of failed) {
      log("warn", "upload.verify_failed", this.ctx(v, engineer, { code: f.error_code }), { path: f.path, attempts: f.attempts });
      if (f.error_code) await this.alerts.recordError(f.error_code, v.visit_id, v.project_number);
    }
    return { files: out };
  }

  async status(engineer: EngineerEntry, visitId: string): Promise<VisitStatusBody> {
    return statusBody(await this.owned(visitId, engineer));
  }

  /**
   * Validate the manifest (schema, ids, files registered + verified with equal bytes and sha256, no extra objects),
   * then write manifest.json last with generation-match 0. A second finalize gets MANIFEST_EXISTS (409): the stored
   * manifest stays; a different manifest also raises an alert.
   */
  async finalize(engineer: EngineerEntry, visitId: string, body: Record<string, unknown>): Promise<VisitStatusBody> {
    const v = await this.owned(visitId, engineer);
    const manifest = body.manifest;
    if (!manifest || typeof manifest !== "object" || Array.isArray(manifest)) throw new AppError("BAD_REQUEST", "manifest must be an object");
    const bytes = manifestBytes(manifest);
    const manifestName = objectPrefix(v) + "manifest.json";

    const existing = v.manifest_written_at ? true : !!(await storageCall(() => this.storage.stat(manifestName)));
    if (existing) return this.alreadyFinalized(engineer, v, manifestName, bytes);

    const problems = manifestSchemaErrors(manifest);
    const m = manifest as Record<string, unknown>;
    if (!problems.length) {
      if (m.project_number !== v.project_number) problems.push("/project_number: does not match the visit");
      if (m.visit_id !== v.visit_id) problems.push("/visit_id: does not match the visit");
      if ((m.replaces ?? null) !== v.replaces) problems.push("/replaces: does not match the registered visit");
      if ((m.visited_by as { engineer_id?: unknown })?.engineer_id !== engineer.engineer_id) problems.push("/visited_by/engineer_id: not the signed-in engineer");
    }
    if (problems.length) return this.invalid(engineer, v, problems);

    const listed = m.files as { path: string; bytes: number; sha256: string }[];
    const seen = new Set<string>();
    const notVerified: string[] = [];
    for (const f of listed) {
      if (seen.has(f.path)) problems.push(`/files: duplicate path ${f.path}`);
      seen.add(f.path);
      const rec = own(v.files, f.path);
      if (!rec) {
        problems.push(`/files: ${f.path} was never registered for upload`);
        continue;
      }
      if (rec.bytes !== f.bytes) problems.push(`/files: ${f.path} bytes differ from the uploaded file`);
      if (rec.sha256 !== f.sha256) problems.push(`/files: ${f.path} sha256 differs from the uploaded file`);
      if (rec.state !== "verified") notVerified.push(f.path);
    }
    if (problems.length) return this.invalid(engineer, v, problems);
    if (notVerified.length) {
      log("warn", "upload.verify_failed", this.ctx(v, engineer, { code: "UPLOAD_FILE_MISSING" }), { stage: "finalize", not_verified: notVerified.length });
      throw new AppError("UPLOAD_FILE_MISSING", `${notVerified.length} files not verified`);
    }
    // What is really in storage: every object listed, sizes and MD5 as verified, nothing extra.
    const objects = await storageCall(() => this.storage.list(objectPrefix(v)));
    const byPath = new Map(objects.map((o) => [o.name.slice(objectPrefix(v).length), o]));
    for (const [path] of byPath) if (!seen.has(path)) problems.push(`storage: ${path} is not in the manifest`);
    if (problems.length) return this.invalid(engineer, v, problems);
    for (const f of listed) {
      const o = byPath.get(f.path);
      const rec = own(v.files, f.path)!;
      if (!o) {
        await this.markFailed(visitId, f.path, "UPLOAD_FILE_MISSING");
        throw new AppError("UPLOAD_FILE_MISSING", `${f.path} is gone from storage`);
      }
      if (o.bytes !== rec.bytes || (o.md5_base64 !== null && o.md5_base64 !== rec.md5_base64)) {
        await this.markFailed(visitId, f.path, "UPLOAD_CHECKSUM_MISMATCH");
        throw new AppError("UPLOAD_CHECKSUM_MISMATCH", `${f.path} differs in storage`);
      }
    }

    const written = await storageCall(() => this.storage.createIfAbsent(manifestName, bytes, "application/json"));
    if (written === "exists") return this.alreadyFinalized(engineer, v, manifestName, bytes);
    // Link back to Design Hub (HANDOFF H-5): Hub's id for the project and the visit type. Best effort: the package is
    // complete whatever Hub answers.
    let hubProjectId: string | null = null;
    try {
      hubProjectId = (await this.hubProjectId?.(engineer, v.project_number)) ?? null;
    } catch {
      hubProjectId = null;
    }
    const visitType = typeof m.visit_mode === "string" ? m.visit_mode : "full";
    const now = this.clock.now().toISOString();
    const rec = await this.store.update((d) => {
      const r = d.visits[visitId];
      r.manifest_written_at = now;
      r.manifest_sha256 = sha256hex(bytes);
      r.last_progress_at = now;
      r.stuck = [];
      r.hub_link = { hub_project_id: hubProjectId, visit_type: visitType };
      delete d.appQueue[visitId];
      return r;
    });
    log("info", "upload.finalized", this.ctx(v, engineer), { files: listed.length, is_correction: !!v.replaces });
    try {
      this.afterFinalize?.({ project_number: v.project_number, visit_id: v.visit_id });
    } catch {
      // never fails the upload; the exporter logs and alerts its own failures
    }
    return statusBody(rec);
  }

  private async markFailed(visitId: string, path: string, code: string): Promise<void> {
    await this.store.update((d) => {
      const files = d.visits[visitId]?.files;
      const f = files ? own(files, path) : undefined;
      if (!f) return;
      f.state = "failed";
      f.error_code = code;
      f.failures += 1;
      f.updated_at = this.clock.now().toISOString();
    });
  }

  private async invalid(engineer: EngineerEntry, v: VisitRecord, problems: string[]): Promise<never> {
    log("warn", "package.invalid", this.ctx(v, engineer, { code: "PACKAGE_INVALID" }), { stage: "finalize", problems: problems.slice(0, 20), problem_count: problems.length });
    // The error response itself counts toward the alert (app.ts error observer).
    throw new AppError("PACKAGE_INVALID", problems.slice(0, 5).join("; "));
  }

  private async alreadyFinalized(engineer: EngineerEntry, v: VisitRecord, manifestName: string, bytes: Buffer): Promise<never> {
    const stored = await storageCall(() => this.storage.read(manifestName));
    const storedSha = stored ? sha256hex(stored) : v.manifest_sha256;
    const same = storedSha === sha256hex(bytes);
    const now = this.clock.now().toISOString();
    await this.store.update((d) => {
      const r = d.visits[v.visit_id];
      if (!r.manifest_written_at) {
        r.manifest_written_at = now; // storage had it (e.g. our record was lost or a race): the package is complete
        r.manifest_sha256 = storedSha;
      }
      r.stuck = [];
    });
    log(same ? "info" : "warn", "upload.manifest_exists", this.ctx(v, engineer, { code: "MANIFEST_EXISTS" }), { identical: same });
    if (!same) {
      await this.alerts.raise({ kind: "error", code: "MANIFEST_EXISTS", visit_id: v.visit_id, project_number: v.project_number, reason: "finalize sent a different manifest; stored one kept" });
    }
    throw new AppError("MANIFEST_EXISTS", same ? "identical manifest already written" : "a different manifest is already written",
      [same ? "identical" : "different"]);
  }
}
