// Real storage: our own GCS bucket (docs/HANDOFF.md §4), never Hub's. Written for the real bucket; tests use a fake
// bucket object and offline V4 signing with a throwaway key, never the network.
// Pattern copied (not called) from Hub: src/controllers/pm/fileControllersQueue.ts:491 (V4 "write" URL, 15 min).
import type { Bucket } from "@google-cloud/storage";
import { GENERATION_MATCH_HEADER, StorageUnavailableError, type ObjectInfo, type SignedPut, type StorageBackend } from "./types.js";

const code = (e: unknown) => (e as { code?: unknown })?.code;

export class GcsStorage implements StorageBackend {
  readonly standIn = null;
  constructor(private readonly bucket: Bucket) {}

  async signPut(objectName: string, file: { contentType: string; md5Base64: string }, expiresAt: Date): Promise<SignedPut> {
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
    try {
      const [buf] = await this.bucket.file(objectName).download();
      return buf;
    } catch (e) {
      if (code(e) === 404) return null;
      throw new StorageUnavailableError(`read: ${(e as Error).name}`);
    }
  }
}
