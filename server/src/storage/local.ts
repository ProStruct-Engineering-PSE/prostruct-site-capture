// STAND-IN storage_bucket: a folder on this server (default server/.data/bucket/) that behaves like our GCS bucket
// for the app: the server hands out its own HMAC-signed PUT URLs (15 min), and the PUT handler enforces the same
// rules GCS does: signed headers must match (Content-Type, Content-MD5, x-goog-if-generation-match: 0), the body's
// MD5 must equal Content-MD5 (400 BadDigest), and an existing object is never overwritten (412 PreconditionFailed).
// So the app's real upload code runs against it unchanged.
import { createHash, createHmac, randomBytes, timingSafeEqual } from "node:crypto";
import { createReadStream, createWriteStream, readdirSync, rmSync, statSync, type WriteStream } from "node:fs";
import { access, constants, link, mkdir, readdir, readFile, rename, rm, stat, truncate, unlink, writeFile } from "node:fs/promises";
import { dirname, join, relative, resolve, sep } from "node:path";
import { randomUUID } from "node:crypto";
import express, { type Request, type Response, type Router } from "express";
import type { Clock } from "../clock.js";
import {
  GENERATION_MATCH_HEADER, RESUMABLE_CHUNK_UNIT, StorageUnavailableError, type ObjectInfo, type ResumableStartInfo,
  type ResumableState, type SignedGet, type SignedPut, type StorageBackend,
} from "./types.js";

const OBJECT_NAME = /^[A-Za-z0-9_\-.]+(\/[A-Za-z0-9_\-.]+)*$/;
export const LOCAL_BUCKET_ROUTE = "/v1/_local-bucket/o";
/** v2: the stand-in's resumable session URLs: <public base>/v1/_local-bucket/resumable/<token>. */
export const LOCAL_RESUMABLE_ROUTE = "/v1/_local-bucket/resumable";
const TOKEN = /^[A-Za-z0-9_-]{43}$/;

/** One stand-in resumable session, kept on disk next to its part file so it survives a server restart. */
interface LocalSession {
  objectName: string;
  contentType: string;
  md5Base64: string;
  bytes: number;
  expiresAt: string;
  complete: boolean;
}
/** A temp file not written to for this long belongs to no upload in progress (writes keep its time fresh). */
export const STALE_TMP_MS = 60 * 60 * 1000;

export class LocalFolderStorage implements StorageBackend {
  readonly standIn = "storage_bucket";
  private readonly tmpDir: string;
  constructor(
    private readonly root: string,
    private readonly publicBaseUrl: string,
    private readonly secret: Buffer,
    private readonly clock: Clock,
    private readonly maxBytes: number,
    /** v2: how long a resumable session lives (GCS: a week; we say 6 days). */
    private readonly sessionTtlSec: number = 6 * 24 * 3600,
  ) {
    this.root = resolve(root);
    this.tmpDir = join(this.root, ".tmp");
    this.sessionDir = join(this.tmpDir, "resumable");
    this.sweepStaleTemp();
  }

  /** Remove temp files left by uploads cut off before this fix or by a crash. Runs at start; never throws. */
  sweepStaleTemp(now = Date.now()): number {
    let removed = 0;
    let names: string[];
    try {
      names = readdirSync(this.tmpDir);
    } catch {
      return 0;
    }
    for (const name of names) {
      const full = join(this.tmpDir, name);
      try {
        if (now - statSync(full).mtimeMs >= STALE_TMP_MS) {
          rmSync(full, { force: true });
          removed++;
        }
      } catch {
        // gone already or unreadable: skip
      }
    }
    return removed;
  }
  private readonly sessionDir: string;
  /** One request at a time per session (chunks are appended in order). */
  private readonly sessionLocks = new Map<string, Promise<unknown>>();

  private fsPath(objectName: string): string {
    if (!OBJECT_NAME.test(objectName) || objectName.split("/").some((s) => s === "." || s === "..")) {
      throw new Error("bad object name");
    }
    const p = resolve(this.root, ...objectName.split("/"));
    if (!p.startsWith(this.root + sep)) throw new Error("bad object name");
    return p;
  }

  private sign(objectName: string, exp: number, contentType: string, md5: string): string {
    return createHmac("sha256", this.secret)
      .update(["PUT", objectName, String(exp), contentType, md5, "0"].join("\n"))
      .digest("base64url");
  }

  private signRead(objectName: string, exp: number): string {
    return createHmac("sha256", this.secret).update(["GET", objectName, String(exp)].join("\n")).digest("base64url");
  }

  async signGet(objectName: string, expiresAt: Date): Promise<SignedGet> {
    this.fsPath(objectName);
    const exp = Math.floor(expiresAt.getTime() / 1000);
    const path = objectName.split("/").map(encodeURIComponent).join("/");
    return {
      url: `${this.publicBaseUrl}${LOCAL_BUCKET_ROUTE}/${path}?X-Expires=${exp}&X-Signature=${this.signRead(objectName, exp)}`,
      expires_at: new Date(exp * 1000).toISOString(),
    };
  }

  /** The bucket folder exists (or can be made) and is writable. */
  async check(): Promise<void> {
    try {
      await mkdir(this.root, { recursive: true });
      await access(this.root, constants.W_OK | constants.R_OK);
    } catch (e) {
      throw new StorageUnavailableError(`check: ${(e as NodeJS.ErrnoException).code ?? "error"}`);
    }
  }

  async signPut(objectName: string, file: { contentType: string; md5Base64: string }, expiresAt: Date): Promise<SignedPut> {
    this.fsPath(objectName);
    const exp = Math.floor(expiresAt.getTime() / 1000);
    const sig = this.sign(objectName, exp, file.contentType, file.md5Base64);
    const path = objectName.split("/").map(encodeURIComponent).join("/");
    return {
      url: `${this.publicBaseUrl}${LOCAL_BUCKET_ROUTE}/${path}?X-Expires=${exp}&X-Signature=${sig}`,
      headers: { "Content-Type": file.contentType, "Content-MD5": file.md5Base64, [GENERATION_MATCH_HEADER]: "0" },
      expires_at: new Date(exp * 1000).toISOString(),
    };
  }

  async stat(objectName: string): Promise<ObjectInfo | null> {
    const p = this.fsPath(objectName);
    try {
      const s = await stat(p);
      if (!s.isFile()) return null;
      return { name: objectName, bytes: s.size, md5_base64: await md5File(p) };
    } catch (e) {
      if ((e as NodeJS.ErrnoException).code === "ENOENT") return null;
      throw e;
    }
  }

  async list(prefix: string): Promise<ObjectInfo[]> {
    const out: ObjectInfo[] = [];
    const walk = async (dir: string): Promise<void> => {
      let entries;
      try {
        entries = await readdir(dir, { withFileTypes: true });
      } catch (e) {
        if ((e as NodeJS.ErrnoException).code === "ENOENT") return;
        throw e;
      }
      for (const ent of entries) {
        const full = join(dir, ent.name);
        if (full === this.tmpDir) continue;
        if (ent.isDirectory()) await walk(full);
        else if (ent.isFile()) {
          const name = relative(this.root, full).split(sep).join("/");
          if (name.startsWith(prefix)) out.push({ name, bytes: (await stat(full)).size, md5_base64: await md5File(full) });
        }
      }
    };
    // Walk only the prefix's folder part.
    const folder = prefix.includes("/") ? prefix.slice(0, prefix.lastIndexOf("/")) : "";
    await walk(folder ? resolve(this.root, ...folder.split("/")) : this.root);
    return out.sort((a, b) => a.name.localeCompare(b.name));
  }

  async createIfAbsent(objectName: string, body: Buffer, _contentType: string): Promise<"created" | "exists"> {
    const p = this.fsPath(objectName);
    await mkdir(this.tmpDir, { recursive: true });
    const tmp = join(this.tmpDir, randomUUID());
    await writeFile(tmp, body, { flag: "wx" });
    return this.commit(tmp, p);
  }

  /** link() fails if the target exists: an atomic "create only if absent", like generation-match 0. */
  private async commit(tmp: string, target: string): Promise<"created" | "exists"> {
    await mkdir(dirname(target), { recursive: true });
    try {
      await link(tmp, target);
      return "created";
    } catch (e) {
      if ((e as NodeJS.ErrnoException).code === "EEXIST") return "exists";
      throw e;
    } finally {
      await unlink(tmp).catch(() => undefined);
    }
  }

  async read(objectName: string): Promise<Buffer | null> {
    try {
      return await readFile(this.fsPath(objectName));
    } catch (e) {
      if ((e as NodeJS.ErrnoException).code === "ENOENT") return null;
      throw e;
    }
  }

  // ---- v2 resumable sessions (same Content-Range / 308 / Range rules as GCS)

  private sessionPaths(token: string): { meta: string; part: string } {
    if (!TOKEN.test(token)) throw new Error("bad token");
    return { meta: join(this.sessionDir, `${token}.json`), part: join(this.sessionDir, `${token}.part`) };
  }

  private tokenOf(sessionUrl: string): string | null {
    const prefix = `${this.publicBaseUrl}${LOCAL_RESUMABLE_ROUTE}/`;
    if (!sessionUrl.startsWith(prefix)) return null;
    const t = sessionUrl.slice(prefix.length);
    return TOKEN.test(t) ? t : null;
  }

  private async loadSession(token: string): Promise<{ s: LocalSession; committed: number } | null> {
    const { meta, part } = this.sessionPaths(token);
    try {
      const s = JSON.parse(await readFile(meta, "utf8")) as LocalSession;
      let committed = 0;
      try {
        committed = (await stat(part)).size;
      } catch {
        committed = s.complete ? s.bytes : 0;
      }
      return { s, committed: s.complete ? s.bytes : committed };
    } catch (e) {
      if ((e as NodeJS.ErrnoException).code === "ENOENT") return null;
      throw e;
    }
  }

  private async saveSession(token: string, s: LocalSession): Promise<void> {
    const { meta } = this.sessionPaths(token);
    const tmp = `${meta}.${randomUUID()}.tmp`;
    await writeFile(tmp, JSON.stringify(s));
    await rename(tmp, meta);
  }

  private async withSession<T>(token: string, fn: () => Promise<T>): Promise<T> {
    const prev = this.sessionLocks.get(token) ?? Promise.resolve();
    const run = prev.then(fn, fn);
    const tail = run.catch(() => undefined);
    this.sessionLocks.set(token, tail);
    try {
      return await run;
    } finally {
      if (this.sessionLocks.get(token) === tail) this.sessionLocks.delete(token);
    }
  }

  async startResumable(objectName: string, file: { contentType: string; md5Base64: string; bytes: number }): Promise<ResumableStartInfo> {
    this.fsPath(objectName);
    const token = randomBytes(32).toString("base64url");
    const expiresAt = new Date(this.clock.now().getTime() + this.sessionTtlSec * 1000).toISOString();
    try {
      await mkdir(this.sessionDir, { recursive: true });
      await this.saveSession(token, { objectName, contentType: file.contentType, md5Base64: file.md5Base64, bytes: file.bytes, expiresAt, complete: false });
    } catch (e) {
      throw new StorageUnavailableError(`resumable start: ${(e as NodeJS.ErrnoException).code ?? "error"}`);
    }
    return { sessionUrl: `${this.publicBaseUrl}${LOCAL_RESUMABLE_ROUTE}/${token}`, expiresAt };
  }

  async resumableState(sessionUrl: string, _bytes: number): Promise<ResumableState> {
    const token = this.tokenOf(sessionUrl);
    if (!token) return { state: "expired", committedBytes: 0 };
    const found = await this.loadSession(token);
    if (!found) return { state: "expired", committedBytes: 0 };
    if (found.s.complete) return { state: "complete", committedBytes: found.s.bytes };
    if (new Date(found.s.expiresAt).getTime() <= this.clock.now().getTime()) return { state: "expired", committedBytes: 0 };
    return { state: "active", committedBytes: found.committed };
  }

  async cancelResumable(sessionUrl: string): Promise<void> {
    const token = this.tokenOf(sessionUrl);
    if (!token) return;
    const { meta, part } = this.sessionPaths(token);
    await this.withSession(token, async () => {
      await rm(part, { force: true });
      await rm(meta, { force: true });
    });
  }

  /** PUT <session URL>: "Content-Range: bytes * /N" asks how far; "bytes a-b/N" appends a chunk that must start at the
   *  committed offset. 308 + "Range: bytes=0-<last>" (none when nothing is committed) until the last byte; then the
   *  MD5 given at the start is checked (400 BadDigest) and the object committed only if absent (412), 200. */
  private async handleResumablePut(req: Request, res: Response): Promise<void> {
    const token = String(req.params.token ?? "");
    if (!TOKEN.test(token)) {
      req.resume();
      return void gcsError(res, 404, "NoSuchUpload", "The requested upload was not found.");
    }
    await this.withSession(token, async () => {
      const found = await this.loadSession(token);
      if (!found) {
        req.resume();
        return void gcsError(res, 404, "NoSuchUpload", "The requested upload was not found.");
      }
      const { s } = found;
      let committed = found.committed;
      if (!s.complete && new Date(s.expiresAt).getTime() <= this.clock.now().getTime()) {
        req.resume();
        return void gcsError(res, 410, "Gone", "The upload session has expired.");
      }
      const range = req.get("content-range") ?? "";
      const query = /^bytes \*\/(\d+)$/.exec(range);
      const chunk = /^bytes (\d+)-(\d+)\/(\d+)$/.exec(range);
      const total = Number((query ?? chunk)?.[query ? 1 : 3] ?? NaN);
      if ((!query && !chunk) || total !== s.bytes) {
        req.resume();
        return void gcsError(res, 400, "InvalidArgument", "Content-Range does not match this upload.");
      }
      const sayProgress = (n: number) => {
        if (n > 0) res.setHeader("Range", `bytes=0-${n - 1}`);
        res.status(308).end();
      };
      if (s.complete) {
        req.resume();
        return void res.status(200).end();
      }
      if (query) {
        req.resume();
        return void sayProgress(committed);
      }
      const start = Number(chunk![1]), end = Number(chunk![2]);
      const length = end - start + 1;
      const last = end + 1 === s.bytes;
      if (start !== committed || end < start || end >= s.bytes || (!last && length % RESUMABLE_CHUNK_UNIT !== 0)) {
        req.resume();
        return void gcsError(res, 400, "InvalidArgument", "The chunk must start at the committed offset and be a multiple of 256 KiB.");
      }
      const { part } = this.sessionPaths(token);
      let received = 0;
      let overflow = false;
      await new Promise<void>((ok, fail) => {
        const out = createWriteStream(part, { flags: "a" });
        req.on("data", (b: Buffer) => {
          received += b.length;
          if (received > length) {
            overflow = true;
            return;
          }
          out.write(b);
        });
        req.on("end", () => out.end());
        req.on("error", (e) => {
          out.end();
          fail(e);
        });
        out.on("finish", ok);
        out.on("error", fail);
      });
      if (overflow || received !== length) {
        // Keep what storage had before this chunk: cut the part file back.
        await truncate(part, committed);
        return void gcsError(res, 400, "InvalidArgument", "The body length does not match Content-Range.");
      }
      committed += length;
      if (!last) return void sayProgress(committed);
      if ((await md5File(part)) !== s.md5Base64) {
        await rm(part, { force: true });
        const { meta } = this.sessionPaths(token);
        await rm(meta, { force: true });
        return void gcsError(res, 400, "BadDigest", "The MD5 you specified did not match what we received.");
      }
      await mkdir(this.tmpDir, { recursive: true });
      const staged = join(this.tmpDir, randomUUID());
      await rename(part, staged);
      const result = await this.commit(staged, this.fsPath(s.objectName));
      await this.saveSession(token, { ...s, complete: result === "created" });
      if (result === "exists") {
        return void gcsError(res, 412, "PreconditionFailed", "At least one of the pre-conditions you specified did not hold.");
      }
      res.setHeader("ETag", `"${Buffer.from(s.md5Base64, "base64").toString("hex")}"`);
      res.status(200).end();
    });
  }

  /** The PUT endpoint behind the signed URLs. GCS-like XML errors. */
  routes(): Router {
    const r = express.Router();
    r.put(`${LOCAL_RESUMABLE_ROUTE}/:token`, (req, res) => {
      this.handleResumablePut(req, res).catch(() => {
        if (!res.headersSent) gcsError(res, 500, "InternalError", "We encountered an internal error.");
      });
    });
    r.put(`${LOCAL_BUCKET_ROUTE}/*`, (req, res) => {
      this.handlePut(req, res).catch(() => {
        if (!res.headersSent) gcsError(res, 500, "InternalError", "We encountered an internal error.");
      });
    });
    r.get(`${LOCAL_BUCKET_ROUTE}/*`, (req, res) => {
      this.handleGet(req, res).catch(() => {
        if (!res.headersSent) gcsError(res, 500, "InternalError", "We encountered an internal error.");
      });
    });
    return r;
  }

  private async handleGet(req: Request, res: Response): Promise<void> {
    const objectName = String((req.params as Record<string, string>)[0] ?? "");
    let target: string;
    try {
      target = this.fsPath(objectName);
    } catch {
      return void gcsError(res, 400, "InvalidArgument", "Invalid object name.");
    }
    const exp = Number(req.query["X-Expires"]);
    const want = Buffer.from(this.signRead(objectName, Number.isFinite(exp) ? exp : 0));
    const got = Buffer.from(String(req.query["X-Signature"] ?? ""));
    if (!Number.isFinite(exp) || got.length !== want.length || !timingSafeEqual(got, want)) {
      return void gcsError(res, 403, "SignatureDoesNotMatch", "The request signature we calculated does not match the signature you provided.");
    }
    if (exp * 1000 <= this.clock.now().getTime()) return void gcsError(res, 400, "ExpiredToken", "Invalid argument.");
    let size: number;
    try {
      const s = await stat(target);
      if (!s.isFile()) throw new Error("not a file");
      size = s.size;
    } catch {
      return void gcsError(res, 404, "NoSuchKey", "The specified key does not exist.");
    }
    res.status(200).setHeader("Content-Type", "application/octet-stream");
    res.setHeader("Content-Length", String(size));
    createReadStream(target).on("error", () => res.destroy()).pipe(res);
  }

  /**
   * Stream the request body into `out`. `onChunk` returning false stops writing (the rest is read and dropped).
   * Resolves when the file is fully written; rejects when the client goes away before the body ends or on a disk error.
   */
  private receive(req: Request, out: WriteStream, onChunk: (c: Buffer) => boolean): Promise<void> {
    return new Promise<void>((ok, fail) => {
      let done = false;
      let stopped = false;
      const finish = (e?: unknown) => {
        if (done) return;
        done = true;
        if (e) fail(e);
        else ok();
      };
      req.on("data", (chunk: Buffer) => {
        if (stopped) return;
        if (!onChunk(chunk)) {
          stopped = true;
          req.unpipe(out);
          out.end();
          req.resume();
        }
      });
      req.on("error", (e: unknown) => finish(e ?? new Error("request error")));
      req.on("aborted", () => finish(new Error("aborted")));
      req.on("close", () => {
        if (!req.complete && !stopped) finish(new Error("aborted"));
      });
      out.on("error", (e: unknown) => finish(e));
      out.on("finish", () => {
        // pipe() ends `out` only when the body is complete; `stopped` means the caller chose to stop (too large).
        if (stopped || req.complete || req.readableEnded) finish();
        else finish(new Error("aborted"));
      });
      req.pipe(out);
    });
  }

  private async handlePut(req: Request, res: Response): Promise<void> {
    const objectName = String((req.params as Record<string, string>)[0] ?? "");
    let target: string;
    try {
      target = this.fsPath(objectName);
    } catch {
      return void gcsError(res, 400, "InvalidArgument", "Invalid object name.");
    }
    const exp = Number(req.query["X-Expires"]);
    const sig = String(req.query["X-Signature"] ?? "");
    const contentType = req.get("content-type") ?? "";
    const md5 = req.get("content-md5") ?? "";
    const genMatch = req.get(GENERATION_MATCH_HEADER);
    const want = Buffer.from(this.sign(objectName, exp, contentType, md5));
    const got = Buffer.from(sig);
    // A missing or changed signed header changes the string-to-sign, exactly as with GCS V4.
    if (!Number.isFinite(exp) || genMatch !== "0" || got.length !== want.length || !timingSafeEqual(got, want)) {
      return void gcsError(res, 403, "SignatureDoesNotMatch", "The request signature we calculated does not match the signature you provided.");
    }
    if (exp * 1000 <= this.clock.now().getTime()) {
      return void gcsError(res, 400, "ExpiredToken", "Invalid argument.");
    }
    try {
      await stat(target);
      return void gcsError(res, 412, "PreconditionFailed", "At least one of the pre-conditions you specified did not hold.");
    } catch {
      // absent: go on
    }
    await mkdir(this.tmpDir, { recursive: true });
    const tmp = join(this.tmpDir, randomUUID());
    const hash = createHash("md5");
    let size = 0;
    let tooLarge = false;
    const out = createWriteStream(tmp, { flags: "wx" });
    try {
      await this.receive(req, out, (chunk) => {
        size += chunk.length;
        if (size > this.maxBytes) {
          tooLarge = true;
          return false;
        }
        hash.update(chunk);
        return true;
      });
    } catch {
      // Cut off mid-body (lost signal) or a disk error: the temp file must not stay behind.
      out.destroy();
      await rm(tmp, { force: true });
      if (!res.headersSent && !res.writableEnded && !req.destroyed) {
        return void gcsError(res, 400, "IncompleteBody", "The request body was not received completely.");
      }
      return;
    }
    if (tooLarge) {
      await rm(tmp, { force: true });
      return void gcsError(res, 400, "EntityTooLarge", "Your proposed upload is larger than the maximum object size specified in your Policy Document.");
    }
    const bodyMd5 = hash.digest("base64");
    if (bodyMd5 !== md5) {
      await rm(tmp, { force: true });
      return void gcsError(res, 400, "BadDigest", "The MD5 you specified did not match what we received.");
    }
    const result = await this.commit(tmp, target);
    if (result === "exists") {
      return void gcsError(res, 412, "PreconditionFailed", "At least one of the pre-conditions you specified did not hold.");
    }
    res.setHeader("ETag", `"${Buffer.from(bodyMd5, "base64").toString("hex")}"`);
    res.setHeader("x-goog-generation", String(Date.now()));
    res.status(200).end();
  }
}

function gcsError(res: Response, status: number, code: string, message: string): void {
  res.status(status).type("application/xml").send(`<?xml version='1.0' encoding='UTF-8'?><Error><Code>${code}</Code><Message>${message}</Message></Error>`);
}

async function md5File(p: string): Promise<string> {
  const h = createHash("md5");
  for await (const chunk of createReadStream(p)) h.update(chunk as Buffer);
  return h.digest("base64");
}
