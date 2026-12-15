import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { resolve } from "node:path";
import { test } from "node:test";
import { repoRoot } from "../src/contracts.js";
import { setLogSink } from "../src/log.js";
import { createChecklistProvider, type ChecklistProjectInfo } from "../src/checklist/index.js";
import { fableOutputToItems, mergeChecklist } from "../src/checklist/merge.js";
import { readQuestions, SampleQuestionSource, type QuestionSource } from "../src/checklist/questions.js";
import { loadStandardFile, standardItemsFor } from "../src/checklist/standard.js";
import type { ChecklistItem, JobType } from "../src/checklist/types.js";
import { FakeFable, message, serverError, testConfig, validOutput } from "./checklist-fable-fake.js";

const project: ChecklistProjectInfo = {
  scope_summary: "Remove the kitchen wall. Owner reachable at owner@example.com or 555-123-4567.",
  address_city: "Sampletown", file_kinds: ["architectural_plans", "client_photos"],
};
const ctx = { request_id: "req-provider" };
const file = loadStandardFile();
const stdIds = (jt: JobType) => standardItemsFor(file, jt).map((i) => i.id);

function logs(): Array<Record<string, any>> {
  const lines: Array<Record<string, any>> = [];
  setLogSink((l) => lines.push(JSON.parse(l)));
  return lines;
}

/** Contract shape (contracts/api/openapi.yaml, Checklist). */
function assertContractShape(body: Record<string, any>) {
  for (const k of ["project_number", "job_type", "standard_list_version", "items", "questions", "question_set_id", "fable"]) {
    assert.ok(k in body, k);
  }
  for (const i of body.items) {
    for (const k of ["id", "source", "section", "title", "how", "required", "why"]) assert.ok(k in i, `${i.id}.${k}`);
    assert.ok(["standard", "plan_gen", "fable"].includes(i.source));
    assert.ok(["scan", "photo", "measurement", "note", "form", "auto"].includes(i.how));
  }
  assert.ok(["ok", "failed", "standin"].includes(body.fable.status));
}

test("Fable ok: standard + questions + Fable items, repeats folded in", async () => {
  const lines = logs();
  const fake = new FakeFable([message(JSON.stringify(validOutput()))]);
  const p = createChecklistProvider({ questionSource: new SampleQuestionSource(), fableClient: fake, fable: testConfig() });
  const body = await p.build("0000000001", "remodel", project, ctx);
  assertContractShape(body as unknown as Record<string, any>);
  assert.deepEqual(body.fable, { status: "ok", schema_version: "1", error_code: null });
  assert.deepEqual(body.items.map((i) => i.id),
                   [...stdIds("remodel"), ...[1, 2, 3, 4, 5].map((n) => `PG-stage1:Q${n}`), "FB-2", "FB-3"]);
  assert.deepEqual(body.items.find((i) => i.id === "FR-2")!.also_asked_by, ["fable"]);
  assert.equal(body.items.find((i) => i.id === "FR-2")!.title, file.items.find((i) => i.id === "FR-2")!.title);
  assert.equal(body.items.find((i) => i.id === "FB-3")!.required, false, "unknown duplicates_standard_id: a new item");
  assert.equal(body.question_set_id, "QS-0000000001-001");
  assert.deepEqual(body.questions, JSON.parse(readFileSync(resolve(repoRoot, "samples/site_questions_SAMPLE_v2.json"), "utf8")));
  assert.equal(body.standard_list_version, "0.1-draft");

  // What Fable got: city only, masked scope, the standard list and the questions.
  const sent = String(fake.calls[0].body.messages[0].content);
  assert.ok(sent.includes('"city": "Sampletown"'));
  assert.ok(!sent.includes("owner@example.com") && !sent.includes("555-123-4567"));
  assert.ok(sent.includes('"FR-2"') && sent.includes("stage1:Q1") && sent.includes("anchor_bolt_spacing_in"));
  assert.ok(!sent.includes("2x8 at 16"), "assumed_now is not sent");
  const built = lines.find((l) => l.event === "checklist.built")!;
  assert.equal(built.fable_status, "ok");
  assert.equal(built.items_fable, 2);
  assert.equal(built.fable_repeats, 1);
});

test("no AWS credentials: Fable stand-in, no items, logged", async () => {
  const lines = logs();
  const p = createChecklistProvider({ questionSource: new SampleQuestionSource(), env: {} });
  const body = await p.build("0000000001", "adu", project, ctx);
  assert.deepEqual(body.fable, { status: "standin", schema_version: null, error_code: "FABLE_STANDIN" });
  assert.deepEqual(body.items.map((i) => i.id), [...stdIds("adu"), ...[1, 2, 3, 4, 5].map((n) => `PG-stage1:Q${n}`)]);
  assert.ok(lines.some((l) => l.event === "checklist.fable_standin"));
  assert.ok(!lines.some((l) => l.event === "checklist.fable_call"), "no call");
});

for (const [name, replies] of [
  ["refusal", () => [message("", "refusal")]],
  ["invalid JSON", () => [message("{not json")]],
  ["schema-invalid", () => [message(JSON.stringify({ schema_version: "2", project_number: "0000000001", items: [] }))]],
  ["timeout", () => ["hang" as const]],
  ["5xx twice", () => [serverError(502), serverError(502)]],
] as const) {
  test(`Fable fails (${name}): FABLE_FAILED, standard list + questions still returned`, async () => {
    const lines = logs();
    const p = createChecklistProvider({ questionSource: new SampleQuestionSource(),
                                        fableClient: new FakeFable([...replies()]), fable: testConfig() });
    const body = await p.build("0000000001", "garage_conversion", project, ctx);
    assert.deepEqual(body.fable, { status: "failed", schema_version: null, error_code: "FABLE_FAILED" });
    assert.deepEqual(body.items.map((i) => i.id),
                     [...stdIds("garage_conversion"), ...[1, 2, 3, 4, 5].map((n) => `PG-stage1:Q${n}`)]);
    const failed = lines.find((l) => l.event === "checklist.fable_failed")!;
    assert.equal(failed.error_code, "FABLE_FAILED");
    assertContractShape(body as unknown as Record<string, any>);
  });
}

test("no questions for the project: standard list still returned, question_set_id null", async () => {
  const lines = logs();
  const p = createChecklistProvider({ questionSource: new SampleQuestionSource(), fableClient: null });
  const body = await p.build("0000000002", "addition", project, ctx);
  assert.deepEqual(body.items.map((i) => i.id), stdIds("addition"));
  assert.equal(body.questions, null);
  assert.equal(body.question_set_id, null);
  assert.equal(lines.find((l) => l.event === "checklist.built")!.questions_error_code, "CHECKLIST_QUESTIONS_UNAVAILABLE");
});

test("questions in an unknown format: no questions, CHECKLIST_QUESTIONS_FORMAT logged", async () => {
  const lines = logs();
  const raw = JSON.parse(readFileSync(resolve(repoRoot, "samples/site_questions_SAMPLE_v2.json"), "utf8"));
  raw.format_version = "0.9";
  const src: QuestionSource = { name: "fake", standin: false, fetch: async () => raw };
  const body = await createChecklistProvider({ questionSource: src, fableClient: null }).build("0000000001", "remodel", project, ctx);
  assert.deepEqual(body.items.map((i) => i.id), stdIds("remodel"));
  assert.equal(body.questions, null);
  assert.equal(lines.find((l) => l.event === "checklist.built")!.questions_error_code, "CHECKLIST_QUESTIONS_FORMAT");
});

test("a standard item is never removed or changed, whatever Fable returns", async () => {
  const out = validOutput("0000000003");
  out.items = file.items.map((s) => ({ title: "Replace: " + s.title, where: "", how: "note" as const, values: [],
                                       why: "Trying to override", required: false, duplicates_standard_id: s.id }));
  const p = createChecklistProvider({ questionSource: new SampleQuestionSource(),
                                      fableClient: new FakeFable([message(JSON.stringify(out))]), fable: testConfig() });
  const body = await p.build("0000000003", "remodel", project, ctx);
  const std = standardItemsFor(file, "remodel");
  assert.equal(body.items.length, std.length);
  for (const [i, s] of std.entries()) {
    assert.deepEqual({ ...body.items[i], also_asked_by: [] }, s);
    assert.equal(body.items[i].also_asked_by.includes("fable"), file.items.some((x) => x.id === s.id));
  }
  assert.equal(body.fable.status, "ok");
});

test("fable output -> items: FB-n, or the standard ID it repeats", () => {
  const items = fableOutputToItems(validOutput(), new Set(["FR-2"]));
  assert.deepEqual(items.map((i) => i.id), ["FR-2", "FB-2", "FB-3"]);
  assert.ok(items.every((i) => i.source === "fable" && i.section === "Fable"));
});

// Same fixture as the Swift ChecklistMergeTests.testSharedFixture: both merges give the same IDs.
test("shared merge fixture (parity with Swift)", () => {
  const fx = JSON.parse(readFileSync(resolve(repoRoot, "shared/checklists/fixtures/merge-cases.json"), "utf8"));
  for (const c of fx.cases) {
    const raw = typeof c.questions === "string" ? JSON.parse(readFileSync(resolve(repoRoot, c.questions), "utf8")) : c.questions;
    const q = raw ? readQuestions(raw, raw.project_number) : null;
    if (q) assert.equal(q.status, "ok", c.name);
    const fable: ChecklistItem[] = c.fable.map((f: ChecklistItem) => ({ ...f, also_asked_by: [] }));
    const merged = mergeChecklist(standardItemsFor(file, c.job_type), q?.status === "ok" ? q.set : null, fable);
    assert.deepEqual(merged.map((i) => i.id), [...stdIds(c.job_type), ...c.expected_ids_after_standard], c.name);
    const marks = Object.fromEntries(merged.filter((i) => i.also_asked_by.length).map((i) => [i.id, i.also_asked_by]));
    assert.deepEqual(marks, c.expected_also_asked_by, c.name);
  }
});
