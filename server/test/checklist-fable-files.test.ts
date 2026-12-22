// Fable reads the whole project: drawings as PDF document blocks, photos as image blocks, client notes (scrubbed).
// No network, no AWS, no Hub: files come from a fake reader, Fable is a fake client. Everything here is made up.
import assert from "node:assert/strict";
import { test } from "node:test";
import type { MessageCreateParamsNonStreaming } from "@anthropic-ai/sdk/resources/messages";
import { FakeClock } from "../src/clock.js";
import { loadConfig } from "../src/config.js";
import { setLogSink } from "../src/log.js";
import { buildRequest, type FableClient } from "../src/checklist/fable.js";
import { createChecklistProvider, type ChecklistProjectInfo } from "../src/checklist/index.js";
import {
  attachmentBlocks, collectAttachments, DEFAULT_FABLE_FILES, fableFilesSettings, filesIdentity, pdfPages, sniff,
  type FableFilesSettings, type FileFetcher,
} from "../src/checklist/projectFiles.js";
import { SampleQuestionSource } from "../src/checklist/questions.js";
import { clientNotesOf, toFiles, type ProjectFile } from "../src/hub/map.js";
import { standInPdf } from "../src/hub/standin.js";
import type { HubProject } from "../src/hub/types.js";
import { MemoryStore } from "../src/store.js";
import { message, testConfig, validOutput } from "./checklist-fable-fake.js";

const P1 = "0000000001";
const ctx = { request_id: "req-files" };
const JPEG = Buffer.concat([Buffer.from([0xff, 0xd8, 0xff, 0xe0]), Buffer.from("made-up photo bytes UNIQUEPHOTO")]);
const pdf = (title: string) => standInPdf(title);

/** Made-up project files with the reader that serves their bytes; counts reads. */
function project(over: Partial<Record<string, Buffer | Error>> = {}) {
  const bytes: Record<string, Buffer | Error> = {
    "f-plan": pdf("Plans UNIQUEPLAN"), "f-asbuilt": pdf("As built"), "f-permit": pdf("Permit"), "f-photo": JPEG,
    "f-other": pdf("Contract"), ...over,
  };
  const hubFiles = [
    { id: "f-plan", classification: "PDF Architectural Plans", updatedAt: "2026-12-01T00:00:00Z" },
    { id: "f-asbuilt", classification: "As-Builts", updatedAt: "2026-11-01T00:00:00Z" },
    { id: "f-permit", classification: "Plan Check Documents", updatedAt: "2026-10-01T00:00:00Z" },
    { id: "f-photo", classification: "Survey Photos", updatedAt: "2026-12-02T00:00:00Z" },
    { id: "f-other", classification: "Something else", updatedAt: "2026-12-02T00:00:00Z" },
  ].map((f) => ({ ...f, size: (bytes[f.id] as Buffer)?.length ?? 10, mimeType: "application/pdf", originalName: `Client Name ${f.id}.pdf` }));
  const reads: string[] = [];
  const fetchFile: FileFetcher = async (id) => {
    reads.push(id);
    const b = bytes[id];
    if (b instanceof Error) throw b;
    if (!b) return null;
    return { contentType: "application/octet-stream", bytes: b.length, body: (async function* () { yield b; })() };
  };
  return { files: toFiles(hubFiles), fetchFile, reads };
}

class CaptureFable implements FableClient {
  bodies: MessageCreateParamsNonStreaming[] = [];
  constructor(private fail = false) {}
  messages = {
    create: async (body: MessageCreateParamsNonStreaming) => {
      this.bodies.push(body);
      if (this.fail) throw new Error("fable down");
      return message(JSON.stringify(validOutput(P1)));
    },
  };
}

function logLines(): string[] {
  const raw: string[] = [];
  setLogSink((l) => raw.push(l));
  return raw;
}

const settings = (over: Partial<FableFilesSettings> = {}): FableFilesSettings => ({ ...DEFAULT_FABLE_FILES, ...over });
const base: ChecklistProjectInfo = { scope_summary: "Remove the kitchen wall (made up).", address_city: "Sampletown", file_kinds: ["architectural_plans"] };

function provider(fable: FableClient, files?: Partial<FableFilesSettings>) {
  return createChecklistProvider({
    questionSource: new SampleQuestionSource(), fableClient: fable, fable: testConfig(), env: {},
    store: new MemoryStore(), clock: new FakeClock("2026-12-21T10:00:00Z"), once: { retryAfterMs: 0 }, files,
  });
}

// ---- picking files ----

test("sniff and page count: PDFs and the four image types by their first bytes; pages from the page tree", () => {
  assert.equal(sniff(pdf("x")), "application/pdf");
  assert.equal(sniff(JPEG), "image/jpeg");
  assert.equal(sniff(Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, 0])), "image/png");
  assert.equal(sniff(Buffer.from("GIF89a....")), "image/gif");
  assert.equal(sniff(Buffer.from("RIFF0000WEBPVP8 ")), "image/webp");
  assert.equal(sniff(Buffer.from("....ftypheic")), null, "HEIC is not sent");
  assert.equal(pdfPages(pdf("x")), 1);
  assert.equal(pdfPages(Buffer.from("%PDF-1.7 << /Type /Pages /Kids [] /Count 14 >>")), 14);
  assert.equal(pdfPages(Buffer.concat([Buffer.from("%PDF-1.7 compressed"), Buffer.alloc(250_000)])), 3, "estimate from size");
});

test("collectAttachments: drawings first (plans, existing, permit), photos after, 'other' never; labels only", async () => {
  const p = project();
  const got = await collectAttachments(p.files, p.fetchFile, settings());
  assert.deepEqual(got.attachments.map((a) => [a.type, a.label]), [
    ["pdf", "Architectural plans 1"], ["pdf", "Existing drawings 1"], ["pdf", "Permit document 1"], ["image", "Client photo 1"],
  ]);
  assert.ok(!p.reads.includes("f-other"));
  assert.equal(Object.values(got.skipped).reduce((a, b) => a + b, 0), 0);
});

test("collectAttachments: caps on PDFs, pages, photos, per-file and total size; problems are skipped, never thrown", async () => {
  const p = project();
  let got = await collectAttachments(p.files, p.fetchFile, settings({ maxPdfs: 1, maxImages: 0 }));
  assert.deepEqual(got.attachments.map((a) => a.label), ["Architectural plans 1"]);
  assert.equal(got.skipped.over_cap, 3);

  got = await collectAttachments(p.files, p.fetchFile, settings({ maxPages: 2 }));
  assert.equal(got.attachments.filter((a) => a.type === "pdf").length, 2, "third one-page PDF is over the page cap");

  const big = project({ "f-plan": Buffer.concat([pdf("big"), Buffer.alloc(2 * 1024 * 1024)]) });
  got = await collectAttachments(big.files, big.fetchFile, settings({ maxFileBytes: 1024 * 1024 }));
  assert.equal(got.skipped.too_big, 1);
  assert.ok(!big.reads.includes("f-plan"), "too big by Hub's size: not even fetched");

  got = await collectAttachments(p.files, p.fetchFile, settings({ maxTotalBytes: pdf("Plans UNIQUEPLAN").length + 10 }));
  assert.equal(got.attachments.length, 1);
  assert.ok(got.skipped.over_cap >= 1);

  const broken = project({ "f-plan": new Error("hub down"), "f-asbuilt": Buffer.from("not a pdf at all") });
  got = await collectAttachments(broken.files, broken.fetchFile, settings());
  assert.equal(got.skipped.fetch_failed, 1);
  assert.equal(got.skipped.unsupported_type, 1);
  assert.deepEqual(got.attachments.map((a) => a.label), ["Permit document 1", "Client photo 1"]);

  const off = await collectAttachments(p.files, p.fetchFile, settings({ enabled: false }));
  assert.equal(off.attachments.length, 0);
});

test("collectAttachments: a file that never arrives is skipped when the fetch time is up", async () => {
  const p = project();
  let t = 0;
  const hang: FileFetcher = async (id) => (id === "f-plan" ? new Promise(() => {}) : p.fetchFile(id));
  const got = await collectAttachments(p.files, hang, settings({ fetchBudgetMs: 30 }), () => t);
  // The plan hangs until the 30 ms budget is gone; time then counts as used up for the rest.
  t = 1000;
  assert.equal(got.skipped.out_of_time >= 1, true);
});

test("a stream longer than Hub said is cut at the cap and the file skipped", async () => {
  const p = project();
  const lying: FileFetcher = async () => ({ contentType: "application/pdf", bytes: null,
    body: (async function* () { yield pdf("a"); yield Buffer.alloc(3 * 1024 * 1024); })() });
  const got = await collectAttachments(p.files.slice(0, 1), lying, settings({ maxFileBytes: 1024 * 1024 }));
  assert.equal(got.skipped.too_big, 1);
});

// ---- the request ----

test("buildRequest: documents and photos before the JSON; JSON lists attached files and client notes; no file ids", async () => {
  const p = project();
  const { attachments } = await collectAttachments(p.files, p.fetchFile, settings());
  const body = buildRequest({
    project_number: P1, job_type: "remodel", city: "Sampletown", scope_summary: "Scope", client_notes: "Wants an open kitchen",
    file_kinds: ["architectural_plans"], files_identity: ["f-plan|1|x"], plan_gen_site_questions: [], standard_items: [],
    package_value_fields: [],
  }, testConfig(), attachments);
  const content = body.messages[0].content as Array<Record<string, any>>;
  assert.deepEqual(content.map((b) => b.type), ["document", "document", "document", "text", "image", "text"]);
  assert.equal(content[0].title, "Architectural plans 1");
  assert.equal(content[0].source.type, "base64");
  assert.equal(content[0].source.media_type, "application/pdf");
  assert.equal(content[0].citations, undefined, "citations can't be combined with structured output");
  assert.equal(content[3].text, "Photo: Client photo 1");
  assert.equal(content[4].source.media_type, "image/jpeg");
  const json = JSON.parse(content[5].text.slice(content[5].text.indexOf("{")));
  assert.equal(json.client_notes, "Wants an open kitchen");
  assert.deepEqual(json.attached_files.map((f: { label: string }) => f.label),
                   ["Architectural plans 1", "Existing drawings 1", "Permit document 1", "Client photo 1"]);
  assert.equal(json.files_identity, undefined, "file ids stay on our server");
  assert.ok(!JSON.stringify(body).includes("Client Name"), "Hub file names never sent");

  const plain = buildRequest({ project_number: P1, job_type: "remodel", city: null, scope_summary: "S", client_notes: null,
    file_kinds: [], files_identity: [], plan_gen_site_questions: [], standard_items: [], package_value_fields: [] }, testConfig());
  assert.equal(typeof plain.messages[0].content, "string", "no files: the request is text only, as before");
  assert.equal(attachmentBlocks([]).length, 0);
});

// ---- through the provider ----

test("build: Fable gets the files; logs carry counts only, never bytes, labels or file names", async () => {
  const raw = logLines();
  try {
    const fable = new CaptureFable();
    const p = project();
    const out = await provider(fable).build(P1, "remodel", { ...base, files: p.files, fetchFile: p.fetchFile }, ctx);
    assert.equal(out.fable.status, "ok");
    const content = fable.bodies[0].messages[0].content as Array<{ type: string }>;
    assert.equal(content.filter((b) => b.type === "document").length, 3);
    assert.equal(content.filter((b) => b.type === "image").length, 1);
    const call = raw.map((l) => JSON.parse(l)).find((l) => l.event === "checklist.fable_call");
    assert.equal(call.files_pdfs, 3);
    assert.equal(call.files_pages, 3);
    assert.equal(call.files_images, 1);
    assert.equal(call.files_skipped, 0);
    const all = raw.join("\n");
    for (const bad of ["UNIQUEPLAN", "UNIQUEPHOTO", JPEG.toString("base64").slice(0, 12), "Architectural plans 1", "Client Name"]) {
      assert.ok(!all.includes(bad), `log must not contain ${bad}`);
    }
  } finally {
    setLogSink(() => undefined);
  }
});

test("build: a new or changed drawing re-runs Fable; unchanged files reuse the stored items without reading files", async () => {
  const fable = new CaptureFable();
  const prov = provider(fable);
  const p = project();
  await prov.build(P1, "remodel", { ...base, files: p.files, fetchFile: p.fetchFile }, ctx);
  const readsAfterFirst = p.reads.length;
  await prov.build(P1, "remodel", { ...base, files: p.files, fetchFile: p.fetchFile }, ctx);
  assert.equal(fable.bodies.length, 1, "same files: stored items");
  assert.equal(p.reads.length, readsAfterFirst, "a cache hit reads no files");

  const changed = p.files.map((f) => (f.file_id === "f-plan" ? { ...f, updated_at: "2026-12-20T00:00:00.000Z" } : f));
  await prov.build(P1, "remodel", { ...base, files: changed, fetchFile: p.fetchFile }, ctx);
  assert.equal(fable.bodies.length, 2, "newer drawing: Fable runs again");

  const added = [...changed, { file_id: "f-new", kind: "existing_drawings" as const, bytes: 5, content_type: "application/pdf", label: "Existing drawings 2" }];
  await prov.build(P1, "remodel", { ...base, files: added, fetchFile: p.fetchFile }, ctx);
  assert.equal(fable.bodies.length, 3, "new drawing: Fable runs again");

  const other = [...added, { file_id: "f-x", kind: "other" as const, bytes: 5, content_type: "application/pdf", label: "Other file 1" }];
  await prov.build(P1, "remodel", { ...base, files: other, fetchFile: p.fetchFile }, ctx);
  assert.equal(fable.bodies.length, 3, "a file Fable never reads doesn't change the key");
  assert.deepEqual(filesIdentity(other), filesIdentity(added));
});

test("build: files that can't be fetched still give a checklist; Fable runs on the text alone", async () => {
  const fable = new CaptureFable();
  const failing: FileFetcher = async () => { throw new Error("hub down"); };
  const out = await provider(fable).build(P1, "remodel", { ...base, files: project().files, fetchFile: failing }, ctx);
  assert.equal(out.fable.status, "ok");
  assert.equal(typeof fable.bodies[0].messages[0].content, "string");
  assert.ok(out.items.length > 0);
});

test("build: Fable failing with files attached still returns the standard list exactly as today", async () => {
  const p = project();
  const withFiles = await provider(new CaptureFable(true)).build(P1, "remodel", { ...base, files: p.files, fetchFile: p.fetchFile }, ctx);
  const without = await provider(new CaptureFable(true)).build(P1, "remodel", base, ctx);
  assert.equal(withFiles.fable.status, "failed");
  assert.deepEqual(withFiles, without);
});

test("FABLE_FILES=off: Fable gets file kinds only, no files are read", async () => {
  const fable = new CaptureFable();
  const p = project();
  await provider(fable, { enabled: false }).build(P1, "remodel", { ...base, files: p.files, fetchFile: p.fetchFile }, ctx);
  assert.equal(p.reads.length, 0);
  assert.equal(typeof fable.bodies[0].messages[0].content, "string");
});

// ---- client notes (Hub request H-7) ----

test("client notes: read from Hub's projectDescription when present, scrubbed like the scope, sent to Fable", async () => {
  // Fixture: a made-up projects_v2 record as it would look once Hub adds the field.
  const hub: HubProject = {
    projectId: "12345678901", recordId: P1, projectAddress: "1 Example Street, Sampletown, CA 90000",
    projectType: "Remodel", serviceScope: "Kitchen wall removal (made up)",
    projectDescription: "Client wants an open kitchen. Call 555-123-4567 or mail someone@example.invalid (made up).",
  };
  assert.equal(clientNotesOf(hub), hub.projectDescription);
  assert.equal(clientNotesOf({ projectId: "1" }), undefined, "no field (Hub today): nothing");
  assert.equal(clientNotesOf({ projectId: "1", projectDescription: "N/A" }), undefined);

  const fable = new CaptureFable();
  const prov = provider(fable);
  await prov.build(P1, "remodel", { ...base, client_notes: clientNotesOf(hub) }, ctx);
  const sent = JSON.parse(String(fable.bodies[0].messages[0].content).replace(/^[^{]*/, ""));
  assert.match(sent.client_notes, /open kitchen/);
  assert.ok(!sent.client_notes.includes("555-123-4567"));
  assert.ok(!sent.client_notes.includes("someone@example.invalid"));

  await prov.build(P1, "remodel", { ...base, client_notes: "Different notes (made up)" }, ctx);
  assert.equal(fable.bodies.length, 2, "changed notes: Fable runs again");
  await prov.build(P1, "remodel", base, ctx);
  const third = JSON.parse(String(fable.bodies[2].messages[0].content).replace(/^[^{]*/, ""));
  assert.equal(third.client_notes, null);
});

// ---- settings ----

test("FABLE_FILES_* settings: defaults, values, and bad values reported by the start-up check", () => {
  const d = fableFilesSettings({});
  assert.deepEqual({ ...d, problems: undefined }, { ...DEFAULT_FABLE_FILES, problems: undefined });
  const s = fableFilesSettings({ FABLE_FILES: "off", FABLE_FILES_MAX_PDFS: "2", FABLE_FILES_MAX_TOTAL_MB: "8" });
  assert.equal(s.enabled, false);
  assert.equal(s.maxPdfs, 2);
  assert.equal(s.maxTotalBytes, 8 * 1024 * 1024);
  const bad = fableFilesSettings({ FABLE_FILES: "maybe", FABLE_FILES_MAX_IMAGE_MB: "9" });
  assert.equal(bad.problems.length, 2);
  assert.equal(bad.maxImageBytes, DEFAULT_FABLE_FILES.maxImageBytes);
  assert.throws(() => loadConfig({ NODE_ENV: "development", FABLE_FILES_MAX_PDFS: "-1" }), /FABLE_FILES_MAX_PDFS/);
});
