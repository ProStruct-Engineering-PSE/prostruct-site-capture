// "Fable once per project": Fable's items are generated once, stored, and reused until what Fable would be sent
// changes. No network, no AWS: every Fable call here goes to a fake client. Projects and scopes are made up.
import assert from "node:assert/strict";
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { test } from "node:test";
import type { Message, MessageCreateParamsNonStreaming } from "@anthropic-ai/sdk/resources/messages";
import { FakeClock, MINUTE } from "../src/clock.js";
import { fableOnceSettings, loadConfig } from "../src/config.js";
import { setLogSink } from "../src/log.js";
import { systemPrompt, type FableClient } from "../src/checklist/fable.js";
import { settingsFingerprint } from "../src/checklist/fableCache.js";
import {
  createChecklistProvider, WARM_CONCURRENCY, type ChecklistProjectInfo, type ChecklistProviderConfig, type WarmProject,
} from "../src/checklist/index.js";
import { SampleQuestionSource, type QuestionSource } from "../src/checklist/questions.js";
import { emptyData, JsonFileStore, MemoryStore, type Store, type StoreData } from "../src/store.js";
import { FakeFable, message, serverError, testConfig, validOutput } from "./checklist-fable-fake.js";
import { ENG1, ENG2, harness } from "./helpers.js";

const SCOPE = "Remove the kitchen wall and add a flush beam (made up).";
const project: ChecklistProjectInfo = {
  scope_summary: SCOPE, address_city: "Sampletown", file_kinds: ["architectural_plans", "client_photo"],
};
const ctx = { request_id: "req-once" };
const P1 = "0000000001";

/** Answers every call with a valid output for the project in the request, after an optional gate. */
class EchoFable implements FableClient {
  calls: string[] = [];
  active = 0;
  maxActive = 0;
  private gate: Promise<void> | null = null;
  private open: (() => void) | null = null;
  /** Calls wait until release(). */
  hold(): void {
    this.gate = new Promise((ok) => (this.open = ok));
  }
  release(): void {
    this.open?.();
    this.gate = null;
  }
  messages = {
    create: async (body: MessageCreateParamsNonStreaming): Promise<Message> => {
      const c = body.messages[0].content;
      const text = typeof c === "string" ? c : c.flatMap((b) => (b.type === "text" ? [b.text] : [])).join("\n");
      const pn = /"project_number": "(\d{10})"/.exec(text)![1];
      this.calls.push(pn);
      this.active++;
      this.maxActive = Math.max(this.maxActive, this.active);
      try {
        if (this.gate) await this.gate;
        return message(JSON.stringify(validOutput(pn)));
      } finally {
        this.active--;
      }
    },
  };
}

function logs(): Array<Record<string, any>> & { raw: string[] } {
  const lines = Object.assign([] as Array<Record<string, any>>, { raw: [] as string[] });
  setLogSink((l) => {
    lines.raw.push(l);
    lines.push(JSON.parse(l));
  });
  return lines;
}

const noQuestions: QuestionSource = { name: "none", standin: false, fetch: async () => null };

function provider(fake: FableClient | null, over: Partial<ChecklistProviderConfig> = {}) {
  const store = (over.store ?? new MemoryStore()) as Store;
  const clock = (over.clock ?? new FakeClock()) as FakeClock;
  const p = createChecklistProvider({ questionSource: noQuestions, fableClient: fake, fable: testConfig(), env: {}, ...over, store, clock });
  return { p, store, clock };
}
const cacheOf = (store: Store) => store.read((d) => structuredClone(d.fableCache));
const fableIds = (body: { items: { id: string; source: string }[] }) => body.items.filter((i) => i.source === "fable").map((i) => i.id);
const ok = () => message(JSON.stringify(validOutput(P1)));

test("the second request for a project makes no Fable call and returns the same checklist", async () => {
  const lines = logs();
  const fake = new FakeFable([ok()]);
  const { p, store } = provider(fake);
  const first = await p.build(P1, "remodel", project, ctx);
  const second = await p.build(P1, "remodel", project, ctx);
  assert.equal(fake.calls.length, 1);
  assert.deepEqual(second, first, "same response, same shape");
  assert.deepEqual(first.fable, { status: "ok", schema_version: "1", error_code: null });
  assert.deepEqual(fableIds(first), ["FB-2", "FB-3"]);
  assert.deepEqual(lines.filter((l) => l.event === "checklist.built").map((l) => l.fable_from), ["call", "cache"]);
  assert.equal(lines.filter((l) => l.event === "checklist.fable_call").length, 1);

  // What is stored: Fable's items and fingerprints. Never the scope, the city or the file kinds.
  const cache = await cacheOf(store);
  assert.deepEqual(Object.keys(cache), [`${P1}|remodel`]);
  const e = cache[`${P1}|remodel`];
  assert.deepEqual(Object.keys(e).sort(), ["fingerprint", "generated_at", "items", "job_type", "list_fingerprint", "model_id",
                                            "project_number", "questions_sha256", "schema_version"]);
  assert.deepEqual(e.items, validOutput(P1).items);
  assert.equal(e.model_id, "us.anthropic.claude-fable-5-2");
  assert.equal(e.schema_version, "1");
  assert.equal(e.generated_at, "2026-12-18T17:00:00.000Z");
  for (const h of [e.fingerprint, e.list_fingerprint, e.questions_sha256]) assert.match(h, /^[0-9a-f]{64}$/);
  const stored = JSON.stringify(await store.read((d) => d));
  for (const secret of [SCOPE, "kitchen wall", "Sampletown", "architectural_plans"]) assert.ok(!stored.includes(secret), secret);
  // Logs: project number yes; scope and city never.
  const logged = lines.raw.join("\n");
  assert.ok(logged.includes(P1));
  for (const secret of [SCOPE, "kitchen wall", "Sampletown"]) assert.ok(!logged.includes(secret), secret);
});

test("a changed scope, city, file kind or job type asks Fable again; the same input in another order does not", async () => {
  const fake = new FakeFable([ok(), ok(), ok(), ok(), ok()]);
  const { p, store } = provider(fake);
  await p.build(P1, "remodel", project, ctx);
  assert.equal(fake.calls.length, 1);

  // Same file kinds in another order (Hub's file order changed), repeated kinds: nothing new for Fable.
  await p.build(P1, "remodel", { ...project, file_kinds: ["client_photo", "architectural_plans", "client_photo"] }, ctx);
  assert.equal(fake.calls.length, 1);

  const before = (await cacheOf(store))[`${P1}|remodel`];
  await p.build(P1, "remodel", { ...project, scope_summary: SCOPE + " Also a new opening in the rear wall." }, ctx);
  assert.equal(fake.calls.length, 2, "scope edited in Hub");
  const after = await cacheOf(store);
  assert.deepEqual(Object.keys(after), [`${P1}|remodel`], "the entry is replaced, not added");
  assert.notEqual(after[`${P1}|remodel`].fingerprint, before.fingerprint);

  await p.build(P1, "remodel", { ...project, file_kinds: [...project.file_kinds, "existing_drawings"] }, ctx);
  assert.equal(fake.calls.length, 3, "a new kind of file");
  await p.build(P1, "remodel", { ...project, file_kinds: [...project.file_kinds, "existing_drawings"], address_city: "Othertown" }, ctx);
  assert.equal(fake.calls.length, 4, "city");
  await p.build(P1, "addition", project, ctx);
  assert.equal(fake.calls.length, 5, "job type");
  assert.deepEqual(Object.keys(await cacheOf(store)).sort(), [`${P1}|addition`, `${P1}|remodel`]);

  // The original input is no longer what is stored for remodel: it would be a new call (no replies left = failure).
  await p.build(P1, "addition", project, ctx);
  assert.equal(fake.calls.length, 5, "addition is stored");
});

test("a new model, effort, prompt or schema asks Fable again (same store, new settings)", async () => {
  // The prompt text and the output schema are part of every fingerprint: editing either one is a "new version".
  const base = settingsFingerprint(testConfig());
  assert.equal(settingsFingerprint(testConfig(), systemPrompt()), base);
  assert.notEqual(settingsFingerprint(testConfig(), systemPrompt() + "\nOne more rule."), base);
  assert.notEqual(settingsFingerprint(testConfig(), systemPrompt(), { type: "object" }), base);

  const store = new MemoryStore();
  const a = new FakeFable([ok()]);
  await provider(a, { store }).p.build(P1, "remodel", project, ctx);
  // A restarted server with the same settings reuses what is stored.
  const b = new FakeFable([]);
  const again = await provider(b, { store }).p.build(P1, "remodel", project, ctx);
  assert.equal(b.calls.length, 0);
  assert.equal(again.fable.status, "ok");
  // Another model ID or effort: the stored items came from different settings.
  const c = new FakeFable([ok()]);
  await provider(c, { store, fable: testConfig({ modelId: "us.anthropic.claude-fable-next" }) }).p.build(P1, "remodel", project, ctx);
  assert.equal(c.calls.length, 1);
  assert.equal((await cacheOf(store))[`${P1}|remodel`].model_id, "us.anthropic.claude-fable-next");
  const d = new FakeFable([ok()]);
  await provider(d, { store, fable: testConfig({ modelId: "us.anthropic.claude-fable-next", effort: "high" }) }).p.build(P1, "remodel", project, ctx);
  assert.equal(d.calls.length, 1);
});

test("new plan gen questions ask Fable again; a question source that is down does not throw the items away", async () => {
  let mode: "none" | "sample" | "down" = "none";
  const sample = new SampleQuestionSource();
  const source: QuestionSource = {
    name: "switch", standin: false,
    fetch: async (n, c) => {
      if (mode === "down") throw new Error("source down");
      return mode === "sample" ? sample.fetch(n) : null;
    },
  };
  const fake = new FakeFable([ok(), ok()]);
  const { p } = provider(fake, { questionSource: source });
  await p.build(P1, "remodel", project, ctx);
  mode = "sample";
  const withQuestions = await p.build(P1, "remodel", project, ctx);
  assert.equal(fake.calls.length, 2, "Fable has to know the new questions so it doesn't repeat them");
  assert.ok(String(fake.calls[1].body.messages[0].content).includes("stage1:Q1"));
  await p.build(P1, "remodel", project, ctx);
  assert.equal(fake.calls.length, 2);
  mode = "down";
  const down = await p.build(P1, "remodel", project, ctx);
  assert.equal(fake.calls.length, 2, "no call just because the questions can't be read");
  assert.equal(down.fable.status, "ok");
  assert.deepEqual(fableIds(down), fableIds(withQuestions));
  assert.equal(down.questions, null);
});

test("a failed call is not stored, is not repeated for 5 minutes, then is tried again", async () => {
  const lines = logs();
  const fake = new FakeFable([message("", "refusal"), serverError(502), serverError(502), ok()]);
  const { p, store, clock } = provider(fake);
  const failed = await p.build(P1, "remodel", project, ctx);
  assert.deepEqual(failed.fable, { status: "failed", schema_version: null, error_code: "FABLE_FAILED" });
  assert.deepEqual(await cacheOf(store), {}, "a failure is never stored");
  assert.equal(fake.calls.length, 1);

  // Inside the wait: no call, same "failed" answer, standard list still there.
  clock.advance(4 * MINUTE);
  const waiting = await p.build(P1, "remodel", project, ctx);
  assert.equal(fake.calls.length, 1);
  assert.deepEqual(waiting.fable, failed.fable);
  assert.deepEqual(waiting.items, failed.items);
  assert.equal(lines.filter((l) => l.event === "checklist.fable_failed").at(-1)!.reason, "backoff");
  // The wait is per project: another project is asked.
  await p.build("0000000002", "remodel", project, ctx);
  assert.equal(fake.calls.length, 3, "one call + one retry for the 502");

  clock.advance(MINUTE);
  const retried = await p.build(P1, "remodel", project, ctx);
  assert.equal(fake.calls.length, 4);
  assert.equal(retried.fable.status, "ok");
  assert.deepEqual(Object.keys(await cacheOf(store)), [`${P1}|remodel`]);
  await p.build(P1, "remodel", project, ctx);
  assert.equal(fake.calls.length, 4);
});

test("a failure after a scope change does not serve the items made for the old scope", async () => {
  const fake = new FakeFable([ok(), message("{not json")]);
  const { p, store } = provider(fake);
  await p.build(P1, "remodel", project, ctx);
  const body = await p.build(P1, "remodel", { ...project, scope_summary: "A different job (made up)." }, ctx);
  assert.equal(body.fable.status, "failed");
  assert.deepEqual(fableIds(body), []);
  assert.equal(Object.keys(await cacheOf(store)).length, 1, "the old entry stays until a new answer replaces it");
});

test("the stand-in is never stored, never warmed, and stored items are not served while it is active", async () => {
  const store = new MemoryStore();
  await provider(new FakeFable([ok()]), { store }).p.build(P1, "remodel", project, ctx);
  const before = await cacheOf(store);

  const lines = logs();
  const { p } = provider(null, { store });
  const body = await p.build(P1, "remodel", project, ctx);
  assert.deepEqual(body.fable, { status: "standin", schema_version: null, error_code: "FABLE_STANDIN" });
  assert.deepEqual(fableIds(body), []);
  await p.build("0000000002", "adu", project, ctx);
  let asked = 0;
  p.warm([{ project_number: "0000000003", job_type: "adu", scope_summary: SCOPE }], async () => (asked++, []), ctx);
  await p.whenIdle();
  assert.equal(asked, 0, "no Hub read for a warm-up that can't run");
  assert.deepEqual(await cacheOf(store), before, "nothing written by the stand-in");
  assert.ok(!lines.some((l) => l.event === "checklist.fable_call"));
});

test("two requests at the same time make one Fable call", async () => {
  const lines = logs();
  const fake = new EchoFable();
  fake.hold();
  const { p } = provider(fake);
  const both = Promise.all([p.build(P1, "remodel", project, ctx), p.build(P1, "remodel", project, { request_id: "req-other" })]);
  await new Promise((r) => setTimeout(r, 20));
  assert.equal(fake.calls.length, 1);
  fake.release();
  const [a, b] = await both;
  assert.equal(fake.calls.length, 1);
  assert.deepEqual(a, b);
  assert.equal(a.fable.status, "ok");
  assert.deepEqual(lines.filter((l) => l.event === "checklist.built").map((l) => l.fable_from).sort(), ["call", "joined"]);

  // A shared failure is a failure for both, and still one call.
  const bad = new FakeFable([message("", "refusal")]);
  const q = provider(bad).p;
  const [x, y] = await Promise.all([q.build(P1, "remodel", project, ctx), q.build(P1, "remodel", project, ctx)]);
  assert.equal(bad.calls.length, 1);
  assert.equal(x.fable.status, "failed");
  assert.equal(y.fable.status, "failed");
});

test("the store keeps at most FABLE_CACHE_MAX projects: the oldest is dropped", async () => {
  const fake = new EchoFable();
  const { p, store, clock } = provider(fake, { once: { cacheMax: 2 } });
  for (const n of ["0000000001", "0000000002", "0000000003"]) {
    await p.build(n, "remodel", project, ctx);
    clock.advance(MINUTE);
  }
  assert.deepEqual(Object.keys(await cacheOf(store)).sort(), ["0000000002|remodel", "0000000003|remodel"]);
  await p.build("0000000003", "remodel", project, ctx);
  await p.build("0000000002", "remodel", project, ctx);
  assert.equal(fake.calls.length, 3, "the two kept are reused");
  await p.build("0000000001", "remodel", project, ctx);
  assert.equal(fake.calls.length, 4, "the dropped one is generated again");
  assert.deepEqual(Object.keys(await cacheOf(store)).sort(), ["0000000001|remodel", "0000000003|remodel"]);
});

test("store data written before the cache existed loads, and the cache survives a restart", async () => {
  const dir = mkdtempSync(join(tmpdir(), "sc-fable-once-"));
  try {
    const file = join(dir, "state.json");
    const { fableCache: _dropped, ...older } = emptyData();
    writeFileSync(file, JSON.stringify(older));
    const store = new JsonFileStore(file);
    assert.deepEqual(await store.read((d) => d.fableCache), {});
    const a = new FakeFable([ok()]);
    const first = await provider(a, { store }).p.build(P1, "remodel", project, ctx);
    assert.equal(a.calls.length, 1);
    assert.ok(!readFileSync(file, "utf8").includes("kitchen wall"), "no scope text in the state file");

    // Restart: a new store object reading the same file, a new provider.
    const b = new FakeFable([]);
    const second = await provider(b, { store: new JsonFileStore(file) }).p.build(P1, "remodel", project, ctx);
    assert.equal(b.calls.length, 0);
    assert.deepEqual(second, first);
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }

  // An in-memory store handed older data (no fableCache field at all).
  const { fableCache: _gone, ...old } = emptyData();
  const mem = new MemoryStore(old as StoreData);
  const c = new FakeFable([ok()]);
  const p = provider(c, { store: mem }).p;
  assert.equal((await p.build(P1, "remodel", project, ctx)).fable.status, "ok");
  await p.build(P1, "remodel", project, ctx);
  assert.equal(c.calls.length, 1);
});

test("a stored entry that no longer passes the output schema is ignored and replaced", async () => {
  const store = new MemoryStore();
  await provider(new FakeFable([ok()]), { store }).p.build(P1, "remodel", project, ctx);
  await store.update((d) => {
    (d.fableCache[`${P1}|remodel`].items[0] as Record<string, unknown>).how = "telepathy";
  });
  const fake = new FakeFable([ok()]);
  const body = await provider(fake, { store }).p.build(P1, "remodel", project, ctx);
  assert.equal(fake.calls.length, 1);
  assert.equal(body.fable.status, "ok");
  assert.equal((await cacheOf(store))[`${P1}|remodel`].items[0].how, "photo");
});

test("a store that can't be written still answers with Fable's items (logged, not stored)", async () => {
  const lines = logs();
  class ReadOnlyStore extends MemoryStore {
    protected override persist(): void {
      throw new Error("disk full");
    }
  }
  const fake = new FakeFable([ok()]);
  const body = await provider(fake, { store: new ReadOnlyStore() }).p.build(P1, "remodel", project, ctx);
  assert.equal(body.fable.status, "ok");
  assert.deepEqual(fableIds(body), ["FB-2", "FB-3"]);
  assert.equal(lines.find((l) => l.event === "server.error")!.where, "fable_cache.put");
});

// ---- warm-up ----

const warmList = (n: number): WarmProject[] =>
  Array.from({ length: n }, (_, i) => ({ project_number: String(i + 1).padStart(10, "0"), job_type: "remodel" as const,
                                         scope_summary: SCOPE, address_city: "Sampletown" }));
const kinds = async () => [...project.file_kinds];

test("warm-up generates in the background, two at a time; the checklist request then makes no call", async () => {
  const fake = new EchoFable();
  fake.hold();
  const { p, store } = provider(fake);
  p.warm(warmList(5), kinds, ctx); // returns at once
  assert.equal(fake.calls.length, 0);
  await new Promise((r) => setTimeout(r, 30));
  assert.equal(fake.calls.length, WARM_CONCURRENCY, "bounded");
  fake.release();
  await p.whenIdle();
  assert.equal(fake.calls.length, 5);
  assert.ok(fake.maxActive <= WARM_CONCURRENCY);
  assert.equal(Object.keys(await cacheOf(store)).length, 5);

  const body = await p.build("0000000003", "remodel", project, ctx);
  assert.equal(fake.calls.length, 5, "ready before the download");
  assert.equal(body.fable.status, "ok");
  assert.deepEqual(fableIds(body), ["FB-2", "FB-3"]);

  // Loading the list again starts nothing; an edited scope starts that one project only.
  let hubReads = 0;
  p.warm(warmList(5), async () => (hubReads++, kinds()), ctx);
  await p.whenIdle();
  assert.equal(fake.calls.length, 5);
  assert.equal(hubReads, 0, "no Hub file read for a project that is already stored");
  const edited = warmList(5);
  edited[1].scope_summary = SCOPE + " Plus a new stair opening.";
  p.warm(edited, async () => (hubReads++, kinds()), ctx);
  await p.whenIdle();
  assert.deepEqual(fake.calls.slice(5), ["0000000002"]);
  assert.equal(hubReads, 1);
});

test("warm-up and a download of the same project at the same time share one call", async () => {
  const fake = new EchoFable();
  fake.hold();
  const { p } = provider(fake);
  p.warm(warmList(1), kinds, ctx);
  await new Promise((r) => setTimeout(r, 20));
  const building = p.build(P1, "remodel", project, ctx);
  await new Promise((r) => setTimeout(r, 20));
  fake.release();
  assert.equal((await building).fable.status, "ok");
  await p.whenIdle();
  assert.equal(fake.calls.length, 1);
});

test("warm-up limits: FABLE_WARMUP=off, FABLE_WARMUP_MAX per list load, unknown job types skipped", async () => {
  const off = new EchoFable();
  const a = provider(off, { once: { warmup: false } }).p;
  a.warm(warmList(3), kinds, ctx);
  await a.whenIdle();
  assert.equal(off.calls.length, 0);

  const capped = new EchoFable();
  const b = provider(capped, { once: { warmupMax: 2 } }).p;
  b.warm(warmList(5), kinds, ctx);
  await b.whenIdle();
  assert.deepEqual(capped.calls.sort(), ["0000000001", "0000000002"]);
  b.warm(warmList(5), kinds, ctx); // the next list load goes on with the next two
  await b.whenIdle();
  assert.deepEqual(capped.calls.sort(), ["0000000001", "0000000002", "0000000003", "0000000004"]);

  const odd = new EchoFable();
  const c = provider(odd).p;
  c.warm([{ ...warmList(1)[0], job_type: "castle" as never }, { ...warmList(2)[1], job_type: null as never }], kinds, ctx);
  await c.whenIdle();
  assert.equal(odd.calls.length, 0);

  const viaEnv = new EchoFable();
  const d = createChecklistProvider({ questionSource: noQuestions, fableClient: viaEnv, fable: testConfig(), env: { FABLE_WARMUP: "off" } });
  d.warm(warmList(2), kinds, ctx);
  await d.whenIdle();
  assert.equal(viaEnv.calls.length, 0);
});

test("a warm-up that fails is not stored, is logged, and the project waits before the next try", async () => {
  const lines = logs();
  const fake = new FakeFable([message("", "refusal"), ok()]);
  const { p, store, clock } = provider(fake);
  p.warm(warmList(1), kinds, { request_id: "req-list" });
  await p.whenIdle();
  assert.equal(fake.calls.length, 1);
  assert.deepEqual(await cacheOf(store), {});
  const failed = lines.filter((l) => l.event === "checklist.fable_failed");
  assert.equal(failed.length, 1);
  assert.deepEqual([failed[0].reason, failed[0].warmup, failed[0].project_number, failed[0].request_id], ["refusal", true, P1, "req-list"]);

  // Next list load and next download inside the wait: no call.
  p.warm(warmList(1), kinds, ctx);
  await p.whenIdle();
  assert.equal((await p.build(P1, "remodel", project, ctx)).fable.status, "failed");
  assert.equal(fake.calls.length, 1);
  clock.advance(5 * MINUTE);
  p.warm(warmList(1), kinds, ctx);
  await p.whenIdle();
  assert.equal(fake.calls.length, 2);
  assert.equal(Object.keys(await cacheOf(store)).length, 1);
});

test("warm-up skips a project whose files or questions can't be read; nothing is thrown", async () => {
  const fake = new EchoFable();
  const { p, store } = provider(fake);
  p.warm(warmList(2), async (n) => {
    if (n === P1) throw new Error("hub down");
    return kinds();
  }, ctx);
  await p.whenIdle();
  assert.deepEqual(fake.calls, ["0000000002"]);

  const down: QuestionSource = { name: "down", standin: false, fetch: async () => { throw new Error("down"); } };
  const other = new EchoFable();
  const q = provider(other, { questionSource: down }).p;
  q.warm(warmList(2), kinds, ctx);
  await q.whenIdle();
  assert.equal(other.calls.length, 0, "wait for the questions rather than generate without them");
  assert.equal(Object.keys(await cacheOf(store)).length, 1);
});

// ---- through the HTTP endpoints ----

test("GET /projects warms up in the background; GET checklist then makes no Fable call; two engineers get the same items", async () => {
  const fake = new EchoFable();
  let real!: ReturnType<typeof createChecklistProvider>;
  const h = await harness({
    checklistProvider: ({ store, clock }) =>
      (real = createChecklistProvider({ questionSource: new SampleQuestionSource(), fableClient: fake, fable: testConfig(), env: {}, store, clock })),
  });
  try {
    const one = await h.signIn(ENG1);
    fake.hold();
    const list = await h.req("GET", "/v1/projects", { token: one.access_token });
    assert.equal(list.status, 200, "the list answers while Fable is still working");
    assert.equal(list.json.projects.length, 4);
    fake.release();
    await real.whenIdle();
    // 0000000004 is "Addition/Remodel": job type unknown, so it is not warmed.
    assert.deepEqual([...fake.calls].sort(), ["0000000001", "0000000002", "0000000003"]);
    assert.deepEqual(Object.keys(await h.store.read((d) => d.fableCache)).sort(),
                     ["0000000001|remodel", "0000000002|adu", "0000000003|garage_conversion"]);

    const a = await h.req("GET", "/v1/projects/0000000001/checklist?jobType=remodel", { token: one.access_token });
    assert.equal(a.status, 200);
    assert.equal(fake.calls.length, 3, "download is instant: the items were ready");
    assert.deepEqual(a.json.fable, { status: "ok", schema_version: "1", error_code: null });
    assert.deepEqual(Object.keys(a.json).sort(), ["fable", "items", "job_type", "project_number", "question_set_id", "questions", "standard_list_version"]);

    // A second engineer on the same project: same items, still no call. Their list load starts nothing either.
    const two = await h.signIn(ENG2);
    await h.req("GET", "/v1/projects", { token: two.access_token });
    await real.whenIdle();
    const b = await h.req("GET", "/v1/projects/0000000001/checklist?jobType=remodel", { token: two.access_token });
    assert.equal(fake.calls.length, 3);
    assert.deepEqual(b.json, a.json);

    // The engineer picks the job type for 0000000004 at download: generated then, as before.
    const c = await h.req("GET", "/v1/projects/0000000004/checklist?jobType=addition", { token: one.access_token });
    assert.equal(c.json.fable.status, "ok");
    assert.equal(fake.calls.length, 4);

    // Nothing private in the log lines of all this.
    const logged = h.logs.raw.join("\n");
    for (const secret of ["Sampletown", "Example Street", "remove one interior wall"]) assert.ok(!logged.includes(secret), secret);
    assert.ok(h.logs.events("checklist.fable_call").every((l) => /^\d{10}$/.test(String(l.project_number))));
  } finally {
    await h.close();
  }
});

test("GET /projects is never failed or slowed by a warm-up that goes wrong", async () => {
  const fake = new FakeFable([message("", "refusal"), message("{not json"), serverError(400)]);
  let real!: ReturnType<typeof createChecklistProvider>;
  const h = await harness({
    checklistProvider: ({ store, clock }) =>
      (real = createChecklistProvider({ questionSource: noQuestions, fableClient: fake, fable: testConfig(), env: {}, store, clock })),
  });
  try {
    const s = await h.signIn();
    const list = await h.req("GET", "/v1/projects", { token: s.access_token });
    assert.equal(list.status, 200);
    await real.whenIdle();
    assert.equal(fake.calls.length, 3);
    assert.deepEqual(await h.store.read((d) => d.fableCache), {});
    assert.equal(h.logs.events("checklist.fable_failed").length, 3);
    assert.equal(h.alerts.sent.length, 0);

    // A provider whose warm() throws: the list still answers.
    const broken = await harness({
      checklistProvider: () => ({
        build: async () => { throw new Error("unused"); },
        warm: () => { throw new Error("boom"); },
      }),
    });
    try {
      const t = await broken.signIn();
      assert.equal((await broken.req("GET", "/v1/projects", { token: t.access_token })).status, 200);
    } finally {
      await broken.close();
    }
  } finally {
    await h.close();
  }
});

test("with the stand-in (the default) a list load starts nothing", async () => {
  let real!: ReturnType<typeof createChecklistProvider>;
  const h = await harness({
    checklistProvider: ({ store, clock }) => (real = createChecklistProvider({ questionSource: noQuestions, env: {}, store, clock })),
  });
  try {
    const s = await h.signIn();
    await h.req("GET", "/v1/projects", { token: s.access_token });
    await real.whenIdle();
    const r = await h.req("GET", "/v1/projects/0000000001/checklist?jobType=remodel", { token: s.access_token });
    assert.equal(r.json.fable.status, "standin");
    assert.deepEqual(await h.store.read((d) => d.fableCache), {});
    assert.equal(h.logs.events("checklist.fable_call").length, 0);
  } finally {
    await h.close();
  }
});

test("settings: defaults, values from the environment, bad values reported at start-up", () => {
  assert.deepEqual(fableOnceSettings({}), { cacheMax: 2000, warmup: true, warmupMax: 20, retryAfterMs: 300_000, problems: [] });
  assert.deepEqual(fableOnceSettings({ FABLE_CACHE_MAX: "50", FABLE_WARMUP: "off", FABLE_WARMUP_MAX: "0", FABLE_RETRY_AFTER_SEC: "60" }),
                   { cacheMax: 50, warmup: false, warmupMax: 0, retryAfterMs: 60_000, problems: [] });
  const bad = fableOnceSettings({ FABLE_CACHE_MAX: "0", FABLE_WARMUP: "yes", FABLE_WARMUP_MAX: "many", FABLE_RETRY_AFTER_SEC: "-1" });
  assert.equal(bad.problems.length, 4);
  assert.equal(bad.warmup, false, "a bad FABLE_WARMUP never leaves the warm-up on");
  assert.throws(() => loadConfig({ NODE_ENV: "test", FABLE_WARMUP: "yes" }), /FABLE_WARMUP must be one of: on, off/);
  assert.throws(() => loadConfig({ NODE_ENV: "test", FABLE_CACHE_MAX: "0" }), /FABLE_CACHE_MAX/);
  assert.doesNotThrow(() => loadConfig({ NODE_ENV: "test", FABLE_WARMUP: "off", FABLE_CACHE_MAX: "100" }));
});
