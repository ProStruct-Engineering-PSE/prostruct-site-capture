// Real storage: our own GCS bucket (docs/HANDOFF.md §4), never Hub's. Written for the real bucket; tests use a fake
// bucket object and offline V4 signing with a throwaway key, never the network.
// Pattern copied (not called) from Hub: src/controllers/pm/fileControllersQueue.ts:491 (V4 "write" URL, 15 min).
import type { Bucket } from "@google-cloud/storage";
import { systemClock, type Clock } from "../clock.js";
import {
  GENERATION_MATCH_HEADER, StorageUnavailableError, committedFromRange, objectNameProblem, type ObjectInfo,
  type ResumableStartInfo, type ResumableState, type SignedGet, type SignedPut, type StorageBackend,
} from "./types.js";

const code = (e: unknown) => (e as { code?: unknown })?.code;

/** The prefix /ready lists (at most one object). Needs only storage.objects.list, which Object Viewer has. */
export const READY_PREFIX = "_ready-check/";

function checkName(objectName: string): void {
  if (objectNameProblem(objectName)) throw new Error("bad object name");
}

/**
 * The parts of @google-cloud/storage's Bucket we use. Injected: the real Bucket in production, a fake in tests.
 * Signing runs inside the SDK (a service-account key, or IAM signBlob with Application Default Credentials).
 */
export type GcsBucket = Pick<Bucket, "file" | "getFiles">;

/** Where GCS resumable session URIs point. Status and cancel calls go only there (never to an address from input). */
export const GCS_UPLOAD_ORIGIN = "https://storage.googleapis.com/";

export interface GcsOptions {
  /** HTTP for the session status/cancel calls (no credentials needed: the URI is the credential). Tests pass a fake. */
  fetch?: typeof fetch;
  clock?: Clock;
  /** How long we call a session live. GCS forgets one after a week; default 6 days. */
  sessionTtlSec?: number;
}

export class GcsStorage implements StorageBackend {
  readonly standIn = null;
  private readonly http: typeof fetch;
  private readonly clock: Clock;
  private readonly sessionTtlSec: number;
  constructor(private readonly bucket: GcsBucket, opts: GcsOptions = {}) {
    this.http = opts.fetch ?? fetch;
    this.clock = opts.clock ?? systemClock;
    this.sessionTtlSec = opts.sessionTtlSec ?? 6 * 24 * 3600;
  }

  async signGet(objectName: string, expiresAt: Date): Promise<SignedGet> {
    checkName(objectName);
    let url: string;
    try {
      [url] = await this.bucket.file(objectName).getSignedUrl({ version: "v4", action: "read", expires: expiresAt });
    } catch (e) {
      throw new StorageUnavailableError(`sign: ${(e as Error).name}`);
    }
    return { url, expires_at: expiresAt.toISOString() };
  }

  async check(): Promise<void> {
    try {
      await this.bucket.getFiles({ prefix: READY_PREFIX, maxResults: 1, autoPaginate: false });
    } catch (e) {
      throw new StorageUnavailableError(`check: ${(e as Error).name}${typeof code(e) === "number" ? ` HTTP ${code(e)}` : ""}`);
    }
  }

  async signPut(objectName: string, file: { contentType: string; md5Base64: string }, expiresAt: Date): Promise<SignedPut> {
    checkName(objectName);
    // contentType and contentMd5 become signed headers (content-type, content-md5) in V4; the generation-match
    // header is a signed extension header, so a client can't drop it and overwrite an object.
    let url: string;
    try {
      [url] = await this.bucket.file(objectName).getSignedUrl({
        version: "v4",
        action: "write",
        expires: expiresAt,
        contentType: file.contentType,
        contentMd5: file.md5Base64,
        extensionHeaders: { [GENERATION_MATCH_HEADER]: "0" },
      });
    } catch (e) {
      throw new StorageUnavailableError(`sign: ${(e as Error).name}`);
    }
    return {
      url,
      headers: { "Content-Type": file.contentType, "Content-MD5": file.md5Base64, [GENERATION_MATCH_HEADER]: "0" },
      expires_at: expiresAt.toISOString(),
    };
  }

  async stat(objectName: string): Promise<ObjectInfo | null> {
    checkName(objectName);
    try {
      const [m] = await this.bucket.file(objectName).getMetadata();
      return { name: objectName, bytes: Number(m.size ?? 0), md5_base64: typeof m.md5Hash === "string" ? m.md5Hash : null };
    } catch (e) {
      if (code(e) === 404) return null;
      throw new StorageUnavailableError(`stat: ${(e as Error).name}`);
    }
  }

  async list(prefix: string): Promise<ObjectInfo[]> {
    try {
      const [files] = await this.bucket.getFiles({ prefix, autoPaginate: true });
      return files.map((f) => ({
        name: f.name,
        bytes: Number(f.metadata?.size ?? 0),
        md5_base64: typeof f.metadata?.md5Hash === "string" ? f.metadata.md5Hash : null,
      }));
    } catch (e) {
      throw new StorageUnavailableError(`list: ${(e as Error).name}`);
    }
  }

  async createIfAbsent(objectName: string, body: Buffer, contentType: string): Promise<"created" | "exists"> {
    checkName(objectName);
    try {
      await this.bucket.file(objectName).save(body, {
        contentType,
        resumable: false,
        validation: "md5",
        preconditionOpts: { ifGenerationMatch: 0 },
      });
      return "created";
    } catch (e) {
      if (code(e) === 412) return "exists";
      throw new StorageUnavailableError(`write: ${(e as Error).name}`);
    }
  }

  async read(objectName: string): Promise<Buffer | null> {
    checkName(objectName);
    try {
      const [buf] = await this.bucket.file(objectName).download();
      return buf;
    } catch (e) {
      if (code(e) === 404) return null;
      throw new StorageUnavailableError(`read: ${(e as Error).name}`);
    }
  }

  // ---- v2 resumable sessions (docs/V2_ARCHITECTURE.md §7.2). NEEDS LIVE CHECK: tested with fakes only.

  async startResumable(objectName: string, file: { contentType: string; md5Base64: string; bytes: number }): Promise<ResumableStartInfo> {
    checkName(objectName);
    let uri: string;
    try {
      // GCS checks the MD5 of the finished object and refuses to create it if it already exists.
      [uri] = await this.bucket.file(objectName).createResumableUpload({
        metadata: { contentType: file.contentType, md5Hash: file.md5Base64 },
        preconditionOpts: { ifGenerationMatch: 0 },
      });
    } catch (e) {
      throw new StorageUnavailableError(`resumable start: ${(e as Error).name}${typeof code(e) === "number" ? ` HTTP ${code(e)}` : ""}`);
    }
    if (typeof uri !== "string" || !uri.startsWith(GCS_UPLOAD_ORIGIN)) throw new StorageUnavailableError("resumable start: unexpected session URI");
    return { sessionUrl: uri, expiresAt: new Date(this.clock.now().getTime() + this.sessionTtlSec * 1000).toISOString() };
  }

  /** PUT the session URI with "Content-Range: bytes * /N" and an empty body: 308 (+ Range) = active, 200/201 =
   *  complete, 404/410 = expired. */
  async resumableState(sessionUrl: string, bytes: number): Promise<ResumableState> {
    if (!sessionUrl.startsWith(GCS_UPLOAD_ORIGIN)) return { state: "expired", committedBytes: 0 };
    let res: Response;
    try {
      res = await this.http(sessionUrl, {
        method: "PUT",
        headers: { "Content-Range": `bytes */${bytes}`, "Content-Length": "0" },
        redirect: "manual",
        signal: AbortSignal.timeout(15_000),
      });
      await res.arrayBuffer().catch(() => undefined);
    } catch (e) {
      throw new StorageUnavailableError(`resumable status: ${(e as Error).name}`);
    }
    if (res.status === 308) return { state: "active", committedBytes: committedFromRange(res.headers.get("range")) };
    if (res.status === 200 || res.status === 201) return { state: "complete", committedBytes: bytes };
    if (res.status === 404 || res.status === 410) return { state: "expired", committedBytes: 0 };
    throw new StorageUnavailableError(`resumable status: HTTP ${res.status}`);
  }

  /** DELETE the session URI. GCS answers 499 when it cancelled; 404/410 when it was already gone. */
  async cancelResumable(sessionUrl: string): Promise<void> {
    if (!sessionUrl.startsWith(GCS_UPLOAD_ORIGIN)) return;
    let res: Response;
    try {
      res = await this.http(sessionUrl, { method: "DELETE", redirect: "manual", signal: AbortSignal.timeout(15_000) });
      await res.arrayBuffer().catch(() => undefined);
    } catch (e) {
      throw new StorageUnavailableError(`resumable cancel: ${(e as Error).name}`);
    }
    if (res.status >= 500) throw new StorageUnavailableError(`resumable cancel: HTTP ${res.status}`);
  }
}
