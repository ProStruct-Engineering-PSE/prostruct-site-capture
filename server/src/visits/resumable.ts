// v2 resumable uploads (docs/V2_ARCHITECTURE.md §7, contracts/api/openapi.yaml 0.2.0): for files over 32 MiB the
// server starts a storage upload session; the app sends chunks straight to storage and resumes from the offset storage
// reports. Same rules as upload-urls: per-engineer ownership, path rules, SHA-256/MD5 checks, refused once the manifest
// exists, PACKAGE_INVALID for a verified path with other content. Bytes never pass through this server.
import { randomInt } from "node:crypto";
import type { Clock } from "../clock.js";
import type { Config, EngineerEntry } from "../config.js";
import { AppError } from "../errors.js";
import { log, type LogContext } from "../log.js";
import { StorageUnavailableError, type ResumableState, type StorageBackend } from "../storage/types.js";
import type { FileRecord, Store, VisitRecord } from "../store.js";
import { caseKey, own, packagePathProblem } from "./manifest.js";

const VISIT_ID = /^V[0-9]{8}-[0-9A-HJKMNP-TV-Z]{8}$/;
const SHA256 = /^[0-9a-f]{64}$/;
export const UPLOAD_ID = /^RU-[0-9A-Za-z]{20,40}$/;
const CROCKFORD = "0123456789ABCDEFGHJKMNPQRSTVWXYZ";

export interface ResumableSessionBody {
  upload_id: string;
  path: string;
  session_url: string;
  bytes: number;
  offset_bytes: number;
  chunk_bytes: number;
  state: "active" | "complete" | "expired";
  expires_at: string;
}

/** "RU-" + 26 random Crockford characters. */
export function newUploadId(): string {
  let s = "RU-";
  for (let i = 0; i < 26; i++) s += CROCKFORD[randomInt(CROCKFORD.length)];
  return s;
}

/** The kind of a package path for logs: its first segment ("video", "meshes"), never the full name. */
export function pathKind(path: string): string {
  return path.includes("/") ? path.slice(0, path.indexOf("/")) : "root";
}

async function storageCall<T>(fn: () => Promise<T>): Promise<T> {
  try {
    return await fn();
  } catch (e) {
    if (e instanceof StorageUnavailableError) throw new AppError("STORAGE_UNAVAILABLE", e.message);
    throw e;
  }
}

interface ParsedFile {
  path: string;
  bytes: number;
  sha256: string;
  md5_base64: string;
  content_type: string;
}

export class ResumableService {
  constructor(
    private readonly store: Store,
    private readonly storage: StorageBackend,
    private readonly config: Config,
    private readonly clock: Clock,
  ) {}

  private ctx(v: VisitRecord, engineer: EngineerEntry, extra: LogContext = {}): LogContext {
    return { visit_id: v.visit_id, project_number: v.project_number, engineer_id: engineer.engineer_id, ...extra };
  }

  private async owned(visitId: string, engineer: EngineerEntry): Promise<VisitRecord> {
    if (!VISIT_ID.test(visitId)) throw new AppError("BAD_REQUEST", "visit id format");
    const v = await this.store.read((d) => d.visits[visitId]);
    if (!v) throw new AppError("VISIT_NOT_FOUND");
    if (v.engineer_id !== engineer.engineer_id) throw new AppError("VISIT_WRONG_ENGINEER");
    return structuredClone(v);
  }

  private parse(body: Record<string, unknown>): ParsedFile {
    const problem = packagePathProblem(body.path);
    if (problem) throw new AppError("BAD_REQUEST", problem);
    const b = body.bytes;
    if (typeof b !== "number" || !Number.isInteger(b) || b < 1) throw new AppError("BAD_REQUEST", "bytes must be a positive integer");
    if (b > this.config.maxResumableFileBytes) throw new AppError("UPLOAD_FILE_TOO_LARGE");
    if (typeof body.sha256 !== "string" || !SHA256.test(body.sha256)) throw new AppError("BAD_REQUEST", "sha256");
    const md5 = body.md5_base64;
    if (typeof md5 !== "string" || Buffer.from(md5, "base64").length !== 16 || Buffer.from(md5, "base64").toString("base64") !== md5) {
      throw new AppError("BAD_REQUEST", "md5_base64");
    }
    if (typeof body.content_type !== "string" || !/^[\w.+-]+\/[\w.+-]+$/.test(body.content_type)) throw new AppError("BAD_REQUEST", "content_type");
    return { path: body.path as string, bytes: b, sha256: body.sha256, md5_base64: md5, content_type: body.content_type };
  }

  private body(f: { path: string; bytes: number }, r: { upload_id: string; session_url: string; expires_at: string },
    state: ResumableState): ResumableSessionBody {
    return {
      upload_id: r.upload_id,
      path: f.path,
      session_url: r.session_url,
      bytes: f.bytes,
      offset_bytes: state.state === "complete" ? f.bytes : Math.max(0, Math.min(state.committedBytes, f.bytes)),
      chunk_bytes: this.config.resumableChunkBytes,
      state: state.state,
      expires_at: r.expires_at,
    };
  }

  /** Start, or return the live, session for one file. created = a new session (201); else 200. */
  async start(engineer: EngineerEntry, visitId: string, body: Record<string, unknown>): Promise<{ created: boolean; session: ResumableSessionBody }> {
    const v = await this.owned(visitId, engineer);
    if (v.manifest_written_at) throw new AppError("MANIFEST_EXISTS", "visit is finalized");
    const f = this.parse(body);
    const now = this.clock.now();
    const objectName = `${v.project_number}/${v.visit_id}/${f.path}`;

    // Register the file first (as upload-urls does), so a changed file after verification is refused.
    const rec = await this.store.update((d) => {
      const r = d.visits[visitId];
      if (r.manifest_written_at) throw new AppError("MANIFEST_EXISTS", "visit is finalized");
      // Same rule as upload-urls: two paths that differ only by letter case are one file on a case-insensitive disk.
      const clash = Object.keys(r.files).find((k) => k !== f.path && caseKey(k) === caseKey(f.path));
      if (clash !== undefined) throw new AppError("BAD_REQUEST", `${f.path} differs only by letter case from a path already in this visit`);
      const old = own(r.files, f.path);
      const same = !!old && old.bytes === f.bytes && old.sha256 === f.sha256 && old.md5_base64 === f.md5_base64 && old.content_type === f.content_type;
      if (old && !same && old.state === "verified") throw new AppError("PACKAGE_INVALID", `${f.path} was verified with other content`);
      if (old && same) {
        if (old.state === "pending" || old.state === "failed") old.state = "url_issued";
        old.updated_at = now.toISOString();
      } else {
        r.files[f.path] = { ...f, state: "url_issued", attempts: old?.attempts ?? 0, failures: old?.failures ?? 0, error_code: null, updated_at: now.toISOString() };
      }
      r.last_progress_at = now.toISOString();
      r.stuck = [];
      return structuredClone(own(r.files, f.path)!);
    });

    // Already verified, or already complete in storage: nothing to send.
    const complete: ResumableState = { state: "complete", committedBytes: f.bytes };
    if (rec.state === "verified") {
      return { created: false, session: this.body(f, rec.resumable ?? { upload_id: newUploadId(), session_url: "", expires_at: now.toISOString() }, complete) };
    }
    const existing = await storageCall(() => this.storage.stat(objectName));
    if (existing) {
      if (existing.bytes !== f.bytes || (existing.md5_base64 !== null && existing.md5_base64 !== f.md5_base64)) {
        throw new AppError("PACKAGE_INVALID", `${f.path} is already stored with other content`);
      }
      const r = rec.resumable ?? { upload_id: newUploadId(), session_url: "", expires_at: now.toISOString() };
      return { created: false, session: this.body(f, r, complete) };
    }

    // A live session for the same file: return it with the offset storage reports now.
    if (rec.resumable && new Date(rec.resumable.expires_at).getTime() > now.getTime()) {
      const state = await storageCall(() => this.storage.resumableState(rec.resumable!.session_url, f.bytes));
      if (state.state !== "expired") {
        log("info", "upload.resumable_resumed", this.ctx(v, engineer), { path_kind: pathKind(f.path), bytes: f.bytes, offset_bytes: state.committedBytes });
        return { created: false, session: this.body(f, rec.resumable, state) };
      }
      log("info", "upload.resumable_session_expired", this.ctx(v, engineer, { code: "UPLOAD_SESSION_EXPIRED" }), { path_kind: pathKind(f.path), bytes: f.bytes });
    }

    // A new session.
    const started = await storageCall(() => this.storage.startResumable(objectName, { contentType: f.content_type, md5Base64: f.md5_base64, bytes: f.bytes }));
    const session = { upload_id: newUploadId(), session_url: started.sessionUrl, expires_at: started.expiresAt };
    await this.store.update((d) => {
      const r = d.visits[visitId];
      if (r.manifest_written_at) throw new AppError("MANIFEST_EXISTS", "visit is finalized");
      const cur = own(r.files, f.path);
      if (!cur || cur.sha256 !== f.sha256 || cur.md5_base64 !== f.md5_base64 || cur.bytes !== f.bytes) {
        throw new AppError("PACKAGE_INVALID", `${f.path} changed while its session started`);
      }
      cur.resumable = session;
      cur.updated_at = this.clock.now().toISOString();
    });
    log("info", "upload.resumable_started", this.ctx(v, engineer), { path_kind: pathKind(f.path), bytes: f.bytes });
    return { created: true, session: this.body(f, session, { state: "active", committedBytes: 0 }) };
  }

  private find(v: VisitRecord, uploadId: string): FileRecord {
    if (!UPLOAD_ID.test(uploadId)) throw new AppError("BAD_REQUEST", "upload id format");
    const f = Object.values(v.files).find((x) => x.resumable?.upload_id === uploadId);
    if (!f || !f.resumable) throw new AppError("NOT_FOUND", "no such upload session");
    return f;
  }

  /** The session with the offset storage has now. 410 UPLOAD_SESSION_EXPIRED when storage forgot it. */
  async status(engineer: EngineerEntry, visitId: string, uploadId: string): Promise<ResumableSessionBody> {
    const v = await this.owned(visitId, engineer);
    const f = this.find(v, uploadId);
    const r = f.resumable!;
    if (f.state === "verified") return this.body(f, r, { state: "complete", committedBytes: f.bytes });
    const expiredByClock = new Date(r.expires_at).getTime() <= this.clock.now().getTime();
    const state = expiredByClock ? { state: "expired" as const, committedBytes: 0 } : await storageCall(() => this.storage.resumableState(r.session_url, f.bytes));
    if (state.state === "expired") {
      log("info", "upload.resumable_session_expired", this.ctx(v, engineer, { code: "UPLOAD_SESSION_EXPIRED" }), { path_kind: pathKind(f.path), bytes: f.bytes });
      throw new AppError("UPLOAD_SESSION_EXPIRED");
    }
    if (state.state === "complete" && f.state !== "uploaded") {
      await this.store.update((d) => {
        const cur = own(d.visits[visitId].files, f.path);
        if (cur && cur.resumable?.upload_id === uploadId && cur.state !== "verified") {
          cur.state = "uploaded";
          cur.updated_at = this.clock.now().toISOString();
          d.visits[visitId].last_progress_at = cur.updated_at;
        }
      });
      log("info", "upload.resumable_done", this.ctx(v, engineer), { path_kind: pathKind(f.path), bytes: f.bytes });
    }
    return this.body(f, r, state);
  }

  /** Cancel a session (storage forgets it). The next POST starts a new one. */
  async cancel(engineer: EngineerEntry, visitId: string, uploadId: string): Promise<void> {
    const v = await this.owned(visitId, engineer);
    if (v.manifest_written_at) throw new AppError("MANIFEST_EXISTS", "visit is finalized");
    const f = this.find(v, uploadId);
    await storageCall(() => this.storage.cancelResumable(f.resumable!.session_url));
    await this.store.update((d) => {
      const cur = own(d.visits[visitId].files, f.path);
      if (!cur || cur.resumable?.upload_id !== uploadId) return;
      delete cur.resumable;
      if (cur.state !== "verified") cur.state = "pending";
      cur.updated_at = this.clock.now().toISOString();
    });
    log("info", "upload.resumable_cancelled", this.ctx(v, engineer), { path_kind: pathKind(f.path), bytes: f.bytes });
  }
}
