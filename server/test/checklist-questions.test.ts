import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { resolve } from "node:path";
import { test } from "node:test";
import { repoRoot } from "../src/contracts.js";
import { setLogSink } from "../src/log.js";
import { questionItems } from "../src/checklist/merge.js";
import {
  HttpQuestionSource, SampleQuestionSource, loadQuestions, readQuestions, type QuestionSource,
} from "../src/checklist/questions.js";

const sample = (): Record<string, any> =>
  JSON.parse(readFileSync(resolve(repoRoot, "samples/site_questions_SAMPLE_v2.json"), "utf8"));
const ctx = { request_id: "req-test" };

function captureLogs(): Array<Record<string, any>> {
  const lines: Array<Record<string, any>> = [];
  setLogSink((l) => lines.push(JSON.parse(l)));
  return lines;
}

test("stand-in source: Utsav's sample for 0000000001, nothing for other projects", async () => {
  const logs = captureLogs();
  const src = new SampleQuestionSource();
  const r = await loadQuestions(src, "0000000001", ctx);
  assert.equal(r.status, "ok");
  if (r.status !== "ok") return;
  assert.equal(r.set.question_set_id, "QS-0000000001-001");
  assert.deepEqual(r.raw, sample(), "the raw file is passed on unchanged");
  const loaded = logs.find((l) => l.event === "checklist.questions_loaded")!;
  assert.equal(loaded.site_visit_questions, 5);
  assert.equal(loaded.standin, true);

  const none = await loadQuestions(src, "0000000002", ctx);
  assert.equal(none.status, "unavailable");
  if (none.status === "unavailable") assert.equal(none.error_code, "CHECKLIST_QUESTIONS_UNAVAILABLE");
  assert.ok(logs.some((l) => l.event === "checklist.questions_unavailable" && l.error_code === "CHECKLIST_QUESTIONS_UNAVAILABLE"));
});

test("Utsav's 5 sample questions become 5 required plan gen items", async () => {
  const r = readQuestions(sample(), "0000000001");
  assert.equal(r.status, "ok");
  if (r.status !== "ok") return;
  const items = questionItems(r.set);
  assert.deepEqual(items.map((i) => i.id), ["PG-stage1:Q1", "PG-stage1:Q2", "PG-stage1:Q3", "PG-stage1:Q4", "PG-stage1:Q5"]);
  assert.ok(items.every((i) => i.source === "plan_gen" && i.required && i.how === "form" && i.section === "Plan gen questions"));
  assert.deepEqual(items[0].values, ["width_in", "depth_in", "spacing_in", "span_ft", "direction", "species_grade"]);
  assert.equal(items[0].title, sample().questions[0].question, "question text exactly");
  assert.ok(items.every((i) => !JSON.stringify(i).includes("2x8 at 16")), "assumed_now is never in an item");
});

test("unknown format or version: CHECKLIST_QUESTIONS_FORMAT and no questions", async () => {
  const cases: Array<[string, (q: Record<string, any>) => void]> = [
    ["format", (q) => { q.format = "site-questionz"; }],
    ["version", (q) => { q.format_version = "0.3-draft"; }],
    ["version missing", (q) => { delete q.format_version; }],
    ["other project", (q) => { q.project_number = "0000000009"; }],
    ["broken question", (q) => { delete q.questions[0].key; }],
    ["questions not a list", (q) => { q.questions = {}; }],
  ];
  for (const [name, mutate] of cases) {
    const raw = sample();
    mutate(raw);
    const logs = captureLogs();
    const src: QuestionSource = { name: "fake", standin: false, fetch: async () => raw };
    const r = await loadQuestions(src, "0000000001", ctx);
    assert.equal(r.status, "format", name);
    if (r.status === "format") assert.equal(r.error_code, "CHECKLIST_QUESTIONS_FORMAT");
    assert.ok(logs.some((l) => l.event === "checklist.questions_unavailable" && l.error_code === "CHECKLIST_QUESTIONS_FORMAT"), name);
  }
  assert.equal(readQuestions("not json object", "0000000001").status, "format");
});

test("unknown answer type: still an item (plain text), logged", async () => {
  const raw = sample();
  raw.questions[2].answer_type = "sketch";
  raw.questions.push({ key: "stage2:Q9", question: "Owner's preferred finish?", who_can_answer: "client",
                       answer_type: "text", answer_fields: ["value"], choices: null, assumed_now: null, photo_required: false });
  raw.questions.push({ ...raw.questions[0] }); // repeated key: kept, not dropped
  const logs = captureLogs();
  const r = await loadQuestions({ name: "fake", standin: false, fetch: async () => raw }, "0000000001", ctx);
  assert.equal(r.status, "ok");
  if (r.status !== "ok") return;
  const unknown = logs.filter((l) => l.event === "checklist.question_unknown_type");
  assert.deepEqual(unknown.map((l) => [l.question_key, l.answer_type]), [["stage1:Q3", "sketch"]]);
  const ids = questionItems(r.set).map((i) => i.id);
  assert.deepEqual(ids, ["PG-stage1:Q1", "PG-stage1:Q2", "PG-stage1:Q3", "PG-stage1:Q4", "PG-stage1:Q5", "PG-stage1:Q1-2"],
                   "client questions are not site items; a repeated key is kept");
});

test("a source that fails: unavailable, standard list still goes out (no throw)", async () => {
  const logs = captureLogs();
  const src: QuestionSource = { name: "fake", standin: false, fetch: async () => { throw new Error("down"); } };
  const r = await loadQuestions(src, "0000000001", ctx);
  assert.equal(r.status, "unavailable");
  assert.ok(logs.some((l) => l.event === "checklist.questions_unavailable" && l.reason === "source_error"));
});

test("HttpQuestionSource: read-only GET from the URL template (fake fetch, no network)", async () => {
  const calls: Array<{ url: string; method: string }> = [];
  const fakeFetch = (async (url: string, init: RequestInit) => {
    calls.push({ url, method: String(init.method) });
    if (url.includes("0000000001")) return new Response(JSON.stringify(sample()), { status: 200 });
    if (url.includes("0000000002")) return new Response("", { status: 404 });
    return new Response("", { status: 503 });
  }) as unknown as typeof fetch;
  const src = new HttpQuestionSource({ urlTemplate: "https://plangen.invalid/p/{project_number}/q", fetchImpl: fakeFetch });
  assert.equal((await loadQuestions(src, "0000000001", ctx)).status, "ok");
  assert.equal((await loadQuestions(src, "0000000002", ctx)).status, "unavailable");
  assert.equal((await loadQuestions(src, "0000000003", ctx)).status, "unavailable");
  assert.deepEqual(calls.map((c) => c.method), ["GET", "GET", "GET"]);
  assert.equal(calls[0].url, "https://plangen.invalid/p/0000000001/q");
  assert.throws(() => new HttpQuestionSource({ urlTemplate: "https://x.invalid/q" }), /project_number/);
});
