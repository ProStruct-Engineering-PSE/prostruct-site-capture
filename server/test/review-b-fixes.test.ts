// Fixes for the independent Part B review (review-b-attacks.test.ts holds the reviewer's tests). These cover the
// parts of each fix the reviewer's tests do not reach.
import assert from "node:assert/strict";
import { mkdirSync, mkdtempSync, readFileSync, readdirSync, rmSync, utimesSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join, resolve } from "node:path";
import { test } from "node:test";
import { repoRoot } from "../src/contracts.js";
import { loadConfig } from "../src/config.js";
import { questionSourceFromEnv } from "../src/checklist/index.js";
import { StandInHubAuth } from "../src/hub/standin.js";
import { HubUnavailableError, type HubAuth } from "../src/hub/types.js";
import { isDeniedField, scrubText } from "../src/log.js";
import { MAX_UNREGISTERED_QUEUE_PER_ENGINEER } from "../src/monitor/sweep.js";
import { VERIFY_PER_EMAIL } from "../src/routes/auth.js";
import { LocalFolderStorage, STALE_TMP_MS } from "../src/storage/local.js";
import { systemClock } from "../src/clock.js";
import { packagePathProblem } from "../src/visits/manifest.js";
import { ENG1, ENG2, harness } from "./helpers.js";

test("log scrubber matches shared/logging/scrub-cases.json (the app's LogScrubber runs the same cases)", () => {
  const c = JSON.parse(readFileSync(resolve(repoRoot, "shared/logging/scrub-cases.json"), "utf8"));
  for (const k of c.denied_keys) assert.ok(isDeniedField(k), `should be dropped: ${k}`);
  for (const k of c.kept_keys) assert.ok(!isDeniedField(k), `should be kept: ${k}`);
  for (const t of c.text) assert.equal(scrubText(t.in), t.out);
  assert.ok(scrubText("x".repeat(5000)).endsWith("...[cut]"));
});

test("sign-in: a Hub outage gives the reserved attempt back (it is not a wrong guess)", async () => {
  let down = true;
  let real: StandInHubAuth | null = null;
  const flaky = {
    standIn: "hub_auth",
    sendCode: async () => undefined,
    verifyCode: async (e: string, c: string) => {
      if (down) throw new HubUnavailableError("down");
      return real!.verifyCode(e, c);
    },
    me: async (t: string) => real!.me(t),
    refresh: async (t: string) => real!.refresh(t),
  } as unknown as HubAuth;
  const h = await harness({ hubAuth: flaky });
  real = new StandInHubAuth(h.config.devSigninCode, h.config.engineers);
  try {
    for (let i = 0; i < VERIFY_PER_EMAIL.limit + 2; i++) {
      const r = await h.req("POST", "/v1/auth/code/verify", { body: { email: ENG1, code: "123456", device_id: "d1" } });
      assert.equal(r.status, 503, JSON.stringify(r.json));
    }
    down = false;
    const ok = await h.req("POST", "/v1/auth/code/verify", { body: { email: ENG1, code: h.config.devSigninCode, device_id: "d1" } });
    assert.equal(ok.status, 200, JSON.stringify(ok.json));
  } finally {
    await h.close();
  }
});

test("sign-in: wrong codes reserved before Hub still allow the right code within the limit and reset after it", async () => {
  const h = await harness();
  try {
    for (let i = 0; i < VERIFY_PER_EMAIL.limit - 1; i++) {
      const r = await h.req("POST", "/v1/auth/code/verify", { body: { email: ENG1, code: "000000", device_id: "d1" } });
      assert.equal(r.status, 401);
    }
    await h.signIn(ENG1); // the 10th attempt, right code
    for (let i = 0; i < VERIFY_PER_EMAIL.limit - 1; i++) {
      const r = await h.req("POST", "/v1/auth/code/verify", { body: { email: ENG1, code: "000000", device_id: "d1" } });
      assert.equal(r.status, 401, "the count started again after the right code");
    }
  } finally {
    await h.close();
  }
});

test("package paths that differ only by letter case are refused (same file on a case-insensitive disk)", async () => {
  assert.equal(packagePathProblem("photos/IMG_001.jpg"), null);
  const h = await harness();
  try {
    const s = await h.signIn();
    const visit = "V20261219-REVBCAS1";
    const r = await h.req("POST", "/v1/visits", { token: s.access_token, body: { visit_id: visit, project_number: "0000000001", files_total: 2, replaces: null } });
    assert.equal(r.status, 201);
    const f = (path: string) => ({ path, bytes: 1, sha256: "a".repeat(64), md5_base64: "AAAAAAAAAAAAAAAAAAAAAA==", content_type: "image/jpeg" });
    const both = await h.req("POST", `/v1/visits/${visit}/upload-urls`, { token: s.access_token, body: { files: [f("photos/a.jpg"), f("photos/A.jpg")] } });
    assert.equal(both.status, 400, JSON.stringify(both.json));
    const first = await h.req("POST", `/v1/visits/${visit}/upload-urls`, { token: s.access_token, body: { files: [f("photos/a.jpg")] } });
    assert.equal(first.status, 200);
    const later = await h.req("POST", `/v1/visits/${visit}/upload-urls`, { token: s.access_token, body: { files: [f("Photos/a.jpg")] } });
    assert.equal(later.status, 400, JSON.stringify(later.json));
    const again = await h.req("POST", `/v1/visits/${visit}/upload-urls`, { token: s.access_token, body: { files: [f("photos/a.jpg")] } });
    assert.equal(again.status, 200, "the same path again is fine");
  } finally {
    await h.close();
  }
});

test("queue reports: made-up visit ids are capped per engineer; another engineer's report for an unknown id is not taken over", async () => {
  const h = await harness();
  try {
    const a = await h.signIn(ENG1);
    const b = await h.signIn(ENG2);
    const entry = (visit: string) => ({ ts: "2026-12-18T19:00:00Z", level: "info", event: "upload.queue_status", visit_id: visit, fields: { phase: "queued" } });
    const ids = Array.from({ length: MAX_UNREGISTERED_QUEUE_PER_ENGINEER + 15 }, (_, i) => `V20261219-Q${String(i).padStart(7, "0")}`);
    await h.req("POST", "/v1/logs", { token: b.access_token, body: { entries: ids.map(entry) } });
    const kept = await h.store.read((d) => Object.keys(d.appQueue).length);
    assert.equal(kept, MAX_UNREGISTERED_QUEUE_PER_ENGINEER);
    // Engineer A reports an id engineer B already reported: B's record stays B's.
    await h.req("POST", "/v1/logs", { token: a.access_token, body: { entries: [entry(ids[0])] } });
    const q = await h.store.read((d) => d.appQueue[ids[0]]);
    assert.notEqual(q.engineer_id, "ENG-0007");
    // Engineer A's own reports are still kept.
    await h.req("POST", "/v1/logs", { token: a.access_token, body: { entries: [entry("V20261219-AAAAAAAA")] } });
    assert.equal((await h.store.read((d) => d.appQueue["V20261219-AAAAAAAA"]))?.engineer_id, "ENG-0007");
  } finally {
    await h.close();
  }
});

test("local bucket: stale temp files are removed at start, fresh ones (an upload in progress) stay", () => {
  const dir = mkdtempSync(join(tmpdir(), "sc-bucket-sweep-"));
  const tmp = join(dir, ".tmp");
  mkdirSync(tmp, { recursive: true });
  try {
    writeFileSync(join(tmp, "old"), "x");
    writeFileSync(join(tmp, "new"), "x");
    const past = (Date.now() - STALE_TMP_MS - 60_000) / 1000;
    utimesSync(join(tmp, "old"), past, past);
    new LocalFolderStorage(dir, "http://127.0.0.1:1", Buffer.alloc(32, 1), systemClock, 1000);
    assert.deepEqual(readdirSync(tmp), ["new"]);
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});

test("QUESTIONS_SOURCE: an unknown value is refused by the settings check and not silently used by the provider", () => {
  const env = { NODE_ENV: "development", QUESTIONS_SOURCE: " sample ", QUESTIONS_URL_TEMPLATE: "" };
  assert.equal(loadConfig(env).questionsMode, "sample");
  assert.equal(questionSourceFromEnv(env).standin, true);
  assert.throws(() => loadConfig({ NODE_ENV: "development", QUESTIONS_SOURCE: "htttp" }));
});
