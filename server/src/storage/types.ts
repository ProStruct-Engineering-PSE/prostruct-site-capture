// Where packages are stored. Object name = <project number>/<visit id>/<path inside the package>.
import type { Router } from "express";

export interface ObjectInfo {
  /** Full object name */
  name: string;
  bytes: number;
  /** base64 MD5 as GCS reports it (md5Hash); null when the store doesn't know it */
  md5_base64: string | null;
}

export interface SignedPut {
  url: string;
  /** Headers the client must send exactly: Content-Type, Content-MD5, x-goog-if-generation-match: 0 */
  headers: Record<string, string>;
  expires_at: string;
}

export interface SignedGet {
  url: string;
  expires_at: string;
}

export interface StorageBackend {
  /** "storage_bucket" when this is the stand-in, else null. */
  readonly standIn: string | null;
  /** A signed PUT URL that only accepts this exact body (Content-MD5) and only if the object doesn't exist yet. */
  signPut(objectName: string, file: { contentType: string; md5Base64: string }, expiresAt: Date): Promise<SignedPut>;
  /** A signed GET URL for one object (read-only, short-lived). */
  signGet(objectName: string, expiresAt: Date): Promise<SignedGet>;
  /** Cheap reachability check for /ready (one small read). Throws StorageUnavailableError when not reachable. */
  check(): Promise<void>;
  stat(objectName: string): Promise<ObjectInfo | null>;
  list(prefix: string): Promise<ObjectInfo[]>;
  /** Write only if absent (generation-match 0). Used for manifest.json, written last by the server. */
  createIfAbsent(objectName: string, body: Buffer, contentType: string): Promise<"created" | "exists">;
  read(objectName: string): Promise<Buffer | null>;
  /** Extra HTTP routes (the local stand-in serves its own signed URLs). Mounted before any body parser. */
  routes?(): Router;
}

/** Storage could not be reached. Routes turn this into STORAGE_UNAVAILABLE. */
export class StorageUnavailableError extends Error {
  constructor(detail: string) {
    super(detail);
    this.name = "StorageUnavailableError";
  }
}

export const GENERATION_MATCH_HEADER = "x-goog-if-generation-match";

/** Object names this server ever signs or reads: <project number>/<visit id>/<package path>, plain characters only,
 *  no empty, "." or ".." segments, at most 1024 bytes (the GCS limit). Checked again in each backend. */
const OBJECT_NAME = /^[A-Za-z0-9_\-.]+(\/[A-Za-z0-9_\-.]+)*$/;
export function objectNameProblem(name: string): string | null {
  if (typeof name !== "string" || !name || name.length > 1024) return "bad length";
  if (!OBJECT_NAME.test(name)) return "bad characters";
  if (name.split("/").some((s) => s === "." || s === "..")) return "dot segment";
  return null;
}
