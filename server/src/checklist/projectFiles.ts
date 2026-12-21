// Project files for Fable: drawings, permits and plan gen drafts as PDF document blocks, client and survey photos as
// image blocks (spec: "the app pulls the files and info ... Fable reads the project").
//
// Rules (docs/CHECKLIST.md §4a):
// - Hard caps from settings (FABLE_FILES_*), with safe defaults. A file over a cap is skipped and counted; it never
//   fails the checklist.
// - The bytes live in memory for one Fable request only. They are never written to disk or the store, and never
//   logged (only counts are logged, in checklist.fable_call).
// - A file that can't be fetched, isn't a PDF or a supported image, or is too big is skipped. Fable then runs with
//   what it has; if nothing could be fetched it runs on the text alone, exactly as before.
// - The Fable cache key includes each eligible file's identity (file id + size + updated_at): a new or changed
//   drawing makes Fable run again (fableCache.ts).
//
// Content blocks checked against the installed SDK (@anthropic-ai/sdk resources/messages/messages.d.ts):
//   DocumentBlockParam { type: "document", source: Base64PDFSource { type: "base64", media_type: "application/pdf",
//   data }, title? } and ImageBlockParam { type: "image", source: Base64ImageSource { type: "base64", media_type:
//   "image/jpeg" | "image/png" | "image/gif" | "image/webp", data } }. Citations are not turned on: they can't be
//   combined with output_config.format (structured output).
import type { ContentBlockParam } from "@anthropic-ai/sdk/resources/messages";
import type { FileKind, ProjectFile } from "../hub/map.js";
import type { FileStream } from "../hub/types.js";

/** Reads one project file's bytes (a Hub read with the engineer's Hub session). null = not found. */
export type FileFetcher = (fileId: string) => Promise<FileStream | null>;

export interface FableFilesSettings {
  /** FABLE_FILES=on|off. off = Fable gets file kinds only, as before. */
  enabled: boolean;
  /** FABLE_FILES_MAX_PDFS: most PDFs attached. */
  maxPdfs: number;
  /** FABLE_FILES_MAX_PAGES: most PDF pages over all attached PDFs. */
  maxPages: number;
  /** FABLE_FILES_MAX_IMAGES: most photos attached. */
  maxImages: number;
  /** FABLE_FILES_MAX_FILE_MB: largest PDF attached. */
  maxFileBytes: number;
  /** FABLE_FILES_MAX_IMAGE_MB: largest photo attached (the API's per-image limit is 5 MB after base64). */
  maxImageBytes: number;
  /** FABLE_FILES_MAX_TOTAL_MB: all attached files together, before base64 (which adds a third). */
  maxTotalBytes: number;
  /** FABLE_FILES_FETCH_SEC: time allowed for fetching all files; files not fetched by then are skipped. */
  fetchBudgetMs: number;
}

const MB = 1024 * 1024;
// Defaults keep the whole request well under the 32 MB Messages API request limit (15 MB raw = 20 MB base64) and the
// 600-page PDF limit, and keep the token cost of one call bounded (docs/CHECKLIST.md §4a).
export const DEFAULT_FABLE_FILES: FableFilesSettings = {
  enabled: true, maxPdfs: 6, maxPages: 60, maxImages: 12, maxFileBytes: 10 * MB, maxImageBytes: 3 * MB,
  maxTotalBytes: 15 * MB, fetchBudgetMs: 60_000,
};

export function fableFilesSettings(env: NodeJS.ProcessEnv): FableFilesSettings & { problems: string[] } {
  const problems: string[] = [];
  const d = DEFAULT_FABLE_FILES;
  const int = (key: string, dflt: number, min: number, max: number): number => {
    const v = (env[key] ?? "").trim();
    if (v === "") return dflt;
    const n = Number(v);
    if (!Number.isInteger(n) || n < min || n > max) {
      problems.push(`${key} must be a whole number from ${min} to ${max}`);
      return dflt;
    }
    return n;
  };
  const on = (env.FABLE_FILES ?? "").trim().toLowerCase() || "on";
  if (on !== "on" && on !== "off") problems.push("FABLE_FILES must be one of: on, off");
  return {
    enabled: on !== "off",
    maxPdfs: int("FABLE_FILES_MAX_PDFS", d.maxPdfs, 0, 20),
    maxPages: int("FABLE_FILES_MAX_PAGES", d.maxPages, 0, 500),
    maxImages: int("FABLE_FILES_MAX_IMAGES", d.maxImages, 0, 50),
    maxFileBytes: int("FABLE_FILES_MAX_FILE_MB", d.maxFileBytes / MB, 1, 20) * MB,
    maxImageBytes: int("FABLE_FILES_MAX_IMAGE_MB", d.maxImageBytes / MB, 1, 3) * MB,
    maxTotalBytes: int("FABLE_FILES_MAX_TOTAL_MB", d.maxTotalBytes / MB, 1, 20) * MB,
    fetchBudgetMs: int("FABLE_FILES_FETCH_SEC", d.fetchBudgetMs / 1000, 5, 300) * 1000,
    problems,
  };
}

/** Kinds Fable reads, in the order they are picked when a cap is reached. "other" is never sent. */
export const PDF_KINDS: readonly FileKind[] = ["architectural_plans", "existing_drawings", "plan_gen_draft", "permit"];
export const PHOTO_KINDS: readonly FileKind[] = ["client_photo"];
const ELIGIBLE = new Set<FileKind>([...PDF_KINDS, ...PHOTO_KINDS]);

/** The files Fable may read, as they identify themselves (no bytes yet). */
export const eligibleFiles = (files: readonly ProjectFile[]): ProjectFile[] => files.filter((f) => ELIGIBLE.has(f.kind));

/**
 * Identity of the eligible files: id + size + updated_at, sorted. Goes into the Fable cache fingerprint, so a new,
 * removed or changed drawing or photo makes Fable run again. Never file names.
 */
export function filesIdentity(files: readonly ProjectFile[]): string[] {
  return eligibleFiles(files).map((f) => `${f.file_id}|${f.bytes}|${f.updated_at ?? ""}`).sort();
}

export type ImageMediaType = "image/jpeg" | "image/png" | "image/gif" | "image/webp";
export interface FableAttachment {
  type: "pdf" | "image";
  /** Neutral label ("Architectural plans 1"), never Hub's file name. Fable cites it in where/why. */
  label: string;
  kind: FileKind;
  media_type: "application/pdf" | ImageMediaType;
  data: Buffer;
  /** PDFs: pages counted (or estimated) when attached. */
  pages?: number;
}

export type SkipReason = "over_cap" | "too_big" | "unsupported_type" | "fetch_failed" | "out_of_time";
export interface CollectedFiles {
  attachments: FableAttachment[];
  skipped: Record<SkipReason, number>;
}

/** What the bytes are, from their first bytes (never trusting Hub's content type). */
export function sniff(b: Buffer): "application/pdf" | ImageMediaType | null {
  if (b.length >= 5 && b.subarray(0, 5).toString("latin1") === "%PDF-") return "application/pdf";
  if (b.length >= 3 && b[0] === 0xff && b[1] === 0xd8 && b[2] === 0xff) return "image/jpeg";
  if (b.length >= 8 && b.subarray(0, 8).equals(Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]))) return "image/png";
  if (b.length >= 6 && /^GIF8[79]a$/.test(b.subarray(0, 6).toString("latin1"))) return "image/gif";
  if (b.length >= 12 && b.subarray(0, 4).toString("latin1") === "RIFF" && b.subarray(8, 12).toString("latin1") === "WEBP") return "image/webp";
  return null;
}

/**
 * Pages in a PDF, without a PDF library: the larger of the page objects counted and the largest page-tree /Count.
 * Both can be hidden in compressed object streams; then the size gives an estimate (about 100 KB a page, rounded up)
 * so a big drawing set still counts against the page cap.
 */
export function pdfPages(b: Buffer): number {
  const s = b.toString("latin1");
  const objects = (s.match(/\/Type\s*\/Page(?![a-zA-Z])/g) ?? []).length;
  let count = 0;
  for (const m of s.matchAll(/\/Type\s*\/Pages\b[^>]*?\/Count\s+(\d+)|\/Count\s+(\d+)[^>]*?\/Type\s*\/Pages\b/g)) {
    count = Math.max(count, Number(m[1] ?? m[2]));
  }
  const found = Math.max(objects, count);
  return found > 0 ? found : Math.max(1, Math.ceil(b.length / 100_000));
}

class OutOfTime extends Error {}
class TooBig extends Error {}

/** Read a stream into memory, stopping (and closing it) past `max` bytes. */
async function readCapped(body: AsyncIterable<Uint8Array>, max: number): Promise<Buffer> {
  const parts: Buffer[] = [];
  let n = 0;
  for await (const chunk of body) { // a break or throw here closes the stream
    n += chunk.length;
    if (n > max) throw new TooBig();
    parts.push(Buffer.from(chunk));
  }
  return Buffer.concat(parts, n);
}

const newestFirst = (a: ProjectFile, b: ProjectFile) => (b.updated_at ?? "").localeCompare(a.updated_at ?? "");

/**
 * Fetch and pick the files Fable reads, within the caps. Never throws: every problem becomes a skip count.
 * Order: drawings by kind (plans, existing drawings, plan gen drafts, permits), newest first; then photos, newest first.
 */
export async function collectAttachments(files: readonly ProjectFile[], fetchFile: FileFetcher, s: FableFilesSettings,
                                         now: () => number = Date.now): Promise<CollectedFiles> {
  const skipped: Record<SkipReason, number> = { over_cap: 0, too_big: 0, unsupported_type: 0, fetch_failed: 0, out_of_time: 0 };
  const attachments: FableAttachment[] = [];
  if (!s.enabled) return { attachments, skipped };
  const pdfFiles = PDF_KINDS.flatMap((k) => files.filter((f) => f.kind === k).sort(newestFirst));
  const photoFiles = files.filter((f) => PHOTO_KINDS.includes(f.kind)).sort(newestFirst);
  const deadline = now() + s.fetchBudgetMs;
  let total = 0, pdfs = 0, pages = 0, images = 0;

  const fetchBytes = async (f: ProjectFile, max: number): Promise<Buffer> => {
    const left = deadline - now();
    if (left <= 0) throw new OutOfTime();
    let timer: NodeJS.Timeout | undefined;
    const timeout = new Promise<never>((_, reject) => { timer = setTimeout(() => reject(new OutOfTime()), left); });
    try {
      return await Promise.race([
        (async () => {
          const stream = await fetchFile(f.file_id);
          if (!stream) throw new Error("not found");
          if (stream.bytes !== null && stream.bytes > max) {
            await closeQuietly(stream.body);
            throw new TooBig();
          }
          return readCapped(stream.body, max);
        })(),
        timeout,
      ]);
    } finally {
      clearTimeout(timer);
    }
  };

  const take = async (f: ProjectFile): Promise<void> => {
    const drawing = PDF_KINDS.includes(f.kind);
    if (drawing ? pdfs >= s.maxPdfs : images >= s.maxImages) { skipped.over_cap++; return; }
    const perFile = drawing ? s.maxFileBytes : s.maxImageBytes;
    if (f.bytes > perFile) { skipped.too_big++; return; }
    const room = s.maxTotalBytes - total;
    if (room <= 0 || f.bytes > room) { skipped.over_cap++; return; }
    const limit = Math.min(perFile, room);
    let data: Buffer;
    try {
      data = await fetchBytes(f, limit);
    } catch (e) {
      if (e instanceof OutOfTime) skipped.out_of_time++;
      else if (e instanceof TooBig) skipped[limit === perFile ? "too_big" : "over_cap"]++;
      else skipped.fetch_failed++;
      return;
    }
    const type = sniff(data);
    if (type === null) { skipped.unsupported_type++; return; }
    if (type === "application/pdf") {
      const p = pdfPages(data);
      if (pdfs >= s.maxPdfs || pages + p > s.maxPages) { skipped.over_cap++; return; }
      pages += p;
      pdfs++;
      attachments.push({ type: "pdf", label: f.label, kind: f.kind, media_type: type, data, pages: p });
    } else {
      // A drawing saved as an image (a scan or a phone photo of a sheet) is sent as an image.
      if (images >= s.maxImages) { skipped.over_cap++; return; }
      if (data.length > s.maxImageBytes) { skipped.too_big++; return; }
      images++;
      attachments.push({ type: "image", label: f.label, kind: f.kind, media_type: type, data });
    }
    total += data.length;
  };

  for (const f of [...pdfFiles, ...photoFiles]) await take(f);
  return { attachments, skipped };
}

async function closeQuietly(body: AsyncIterable<Uint8Array>): Promise<void> {
  try {
    const it = body[Symbol.asyncIterator]();
    await it.return?.();
  } catch {
    // nothing to do
  }
}

/** The content blocks for the attachments, each preceded by a short text line naming it (Fable cites the label). */
export function attachmentBlocks(attachments: readonly FableAttachment[]): ContentBlockParam[] {
  const out: ContentBlockParam[] = [];
  for (const a of attachments) {
    if (a.type === "pdf") {
      out.push({ type: "document", title: a.label,
                 source: { type: "base64", media_type: "application/pdf", data: a.data.toString("base64") } });
    } else {
      out.push({ type: "text", text: `Photo: ${a.label}` });
      out.push({ type: "image", source: { type: "base64", media_type: a.media_type as ImageMediaType, data: a.data.toString("base64") } });
    }
  }
  return out;
}

/** What Fable is told about the attachments in its JSON input (labels and kinds only). */
export const attachedFilesInfo = (attachments: readonly FableAttachment[]) =>
  attachments.map((a) => ({ label: a.label, kind: a.kind, type: a.type, ...(a.pages ? { pages: a.pages } : {}) }));
