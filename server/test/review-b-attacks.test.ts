// Independent Part B review: failing tests for problems found (not fixed here). Each test describes the attack.
import assert from "node:assert/strict";
import { createHash } from "node:crypto";
import { readdirSync, existsSync } from "node:fs";
import { request } from "node:http";
import { join } from "node:path";
import { test } from "node:test";
import { loadConfig } from "../src/config.js";
import { questionSourceFromEnv } from "../src/checklist/index.js";
import { StandInHubAuth } from "../src/hub/standin.js";
import type { HubAuth } from "../src/hub/types.js";
import { scrub } from "../src/log.js";
import { VERIFY_PER_EMAIL } from "../src/routes/auth.js";
import { packagePathProblem } from "../src/visits/manifest.js";
import { ENG1, harness } from "./helpers.js";

const md5 = (b: Buffer) => createHash("md5").update(b).digest("base64");
const sha = (b: Buffer) => createHash("sha256").update(b).digest("hex");

// 1. The per-email limit on wrong sign-in codes is checked (blocked()) before the Hub call and counted (hit()) only
//    after it returns. Parallel requests all pass the check before any is counted, so the 10-per-15-minutes limit
//    does not hold: 25 parallel guesses from one address all reach Hub (more with several addresses).
test("REVIEW-B: parallel wrong codes for one email are capped by the per-email limit", async () => {
  let calls = 0;
  const inner = (cfg: { devSigninCode: string; engineers: any }) => new StandInHubAuth(cfg.devSigninCode, cfg.engineers);
  let real: StandInHubAuth | null = null;
  const slow: HubAuth = {
    standIn: "hub_auth",
    sendCode: async () => undefined,
    verifyCode: async () => {
      calls++;
      await new Promise((r) => setTimeout(r, 100)); // Hub answering in 100 ms
      return null;
    },
    me: async (t: string) => real!.me(t),
    refresh: async (t: string) => real!.refresh(t),
  } as unknown as HubAuth;
  const h = await harness({ hubAuth: slow });
  real = inner(h.config);
  try {
    const guesses = Array.from({ length: 25 }, (_, i) =>
      h.req("POST", "/v1/auth/code/verify", { body: { email: ENG1, code: String(200000 + i), device_id: "d1" } }));
    await Promise.all(guesses);
    assert.ok(calls <= VERIFY_PER_EMAIL.limit, `${calls} guesses reached Hub; the per-email limit is ${VERIFY_PER_EMAIL.limit}`);
  } finally {
    await h.close();
  }
});

// 2. On a case-insensitive disk (APFS default on the Mac the dev server runs on) "MANIFEST.json" is the same file as
//    "manifest.json". The engineer gets a signed PUT for it, uploads any bytes, and finalize then finds "a manifest
//    already in storage" and marks the visit finalized without validating it.
test("REVIEW-B: package path rule refuses manifest.json in any letter case", () => {
  for (const p of ["MANIFEST.json", "Manifest.json", "manifest.JSON"]) {
    assert.notEqual(packagePathProblem(p), null, `${p} accepted`);
  }
});

// 3. A PUT to the local bucket that is cut off mid-body (phone loses signal) leaves its temp file in .tmp forever.
test("REVIEW-B: an interrupted PUT to the local bucket leaves no temp file behind", async () => {
  const h = await harness();
  try {
    const s = await h.signIn();
    const visit = "V20261219-REVBAAA1";
    const body = Buffer.alloc(200_000, 7);
    const r1 = await h.req("POST", "/v1/visits", { token: s.access_token, body: { visit_id: visit, project_number: "0000000001", files_total: 1, replaces: null } });
    assert.equal(r1.status, 201);
    const u = await h.req("POST", `/v1/visits/${visit}/upload-urls`, { token: s.access_token, body: { files: [{ path: "photos/IMG_001.jpg", bytes: body.length, sha256: sha(body), md5_base64: md5(body), content_type: "image/jpeg" }] } });
    assert.equal(u.status, 200, JSON.stringify(u.json));
    const { url, headers } = u.json.urls[0];
    await new Promise<void>((done) => {
      const req = request(url, { method: "PUT", headers: { ...headers, "content-length": String(body.length) } });
      req.on("error", () => done());
      req.write(body.subarray(0, 50_000));
      setTimeout(() => { req.destroy(); done(); }, 150);
    });
    await new Promise((r) => setTimeout(r, 300));
    const tmp = join(h.bucketDir, ".tmp");
    const left = existsSync(tmp) ? readdirSync(tmp) : [];
    assert.deepEqual(left, [], "temp file of the cut-off upload is still on disk");
  } finally {
    await h.close();
  }
});

// 4. POST /logs: any signed-in engineer can file queue reports for any visit id, including another engineer's visit
//    (the report is re-attributed to them) and made-up ids (each one is kept in state.json for good and alerted
//    "on_device_48h" two days later). 500 per request, 600 requests a minute.
test("REVIEW-B: app queue reports for another engineer's visit are ignored", async () => {
  const h = await harness();
  try {
    const a = await h.signIn(ENG1);
    const b = await h.signIn("eng.two@example.invalid");
    const visit = "V20261219-REVBAAA2";
    const r = await h.req("POST", "/v1/visits", { token: a.access_token, body: { visit_id: visit, project_number: "0000000001", files_total: 1, replaces: null } });
    assert.equal(r.status, 201);
    const entry = { ts: "2026-12-18T19:00:00Z", level: "info", event: "upload.queue_status", visit_id: visit, fields: { phase: "uploading" } };
    await h.req("POST", "/v1/logs", { token: a.access_token, body: { entries: [entry] } });
    await h.req("POST", "/v1/logs", { token: b.access_token, body: { entries: [entry] } });
    const q = await h.store.read((d) => d.appQueue[visit]);
    assert.equal(q?.engineer_id, "ENG-0007", "engineer B's report replaced engineer A's queue record");
  } finally {
    await h.close();
  }
});

// 5. The server's scrubber is documented as "same rules as the app's LogScrubber", but the app masks web addresses
//    (signed URLs carry their signature) and key=secret text; the server does not. Unknown errors log their message
//    (errorHandler), and POST /logs from any client passes text through this scrubber.
test("REVIEW-B: server scrubber masks signed URLs and key=secret text like the app does", () => {
  const out = String(scrub("PUT failed: https://storage.googleapis.com/bkt/0000000001/V1/photos/a.jpg?X-Goog-Signature=deadbeef01 refresh_token=abc123"));
  assert.ok(!out.includes("deadbeef01"), out);
  assert.ok(!out.includes("abc123"), out);
});

// 6. Settings with a stray space: loadConfig trims QUESTIONS_SOURCE ("http " is accepted as http and passes the
//    production stand-in check), but the provider compares untrimmed and silently uses the sample stand-in.
test("REVIEW-B: QUESTIONS_SOURCE is read the same way by the settings check and the provider", () => {
  const env = { NODE_ENV: "development", QUESTIONS_SOURCE: "http ", QUESTIONS_URL_TEMPLATE: "https://q.example.invalid/{project_number}" };
  const cfg = loadConfig(env);
  assert.equal(cfg.questionsMode, "http");
  assert.equal(questionSourceFromEnv(env).standin, false, "settings say http, the provider uses the sample stand-in");
});
