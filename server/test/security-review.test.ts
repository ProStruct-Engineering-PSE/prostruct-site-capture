// B6 server security review. Each test was written first and failed before its fix (docs/SECURITY_REVIEW.md, section
// "Server"). Everything runs against the real app with stand-ins, fakes and a temp folder bucket; no network.
import assert from "node:assert/strict";
import { createHash } from "node:crypto";
import { test } from "node:test";
import { FakeClock } from "../src/clock.js";
import { loadConfig } from "../src/config.js";
import { RateLimiter } from "../src/auth/ratelimit.js";
import { StandInHubAuth } from "../src/hub/standin.js";
import { packagePathProblem } from "../src/visits/manifest.js";
import { ENG1, harness, type Harness } from "./helpers.js";

const VISIT = "V20261219-SECAAAA1";
const md5 = (b: Buffer) => createHash("md5").update(b).digest("base64");
const sha = (b: Buffer) => createHash("sha256").update(b).digest("hex");
const spec = (path: string, body: Buffer) => ({ path, bytes: body.length, sha256: sha(body), md5_base64: md5(body), content_type: "image/jpeg" });

async function register(h: Harness, token: string) {
  const r = await h.req("POST", "/v1/visits", { token, body: { visit_id: VISIT, project_number: "0000000001", files_total: 1, replaces: null } });
  assert.equal(r.status, 201, JSON.stringify(r.json));
}

const PROTO_KEYS = ["__proto__", "constructor", "prototype", "hasOwnProperty", "toString"];
function assertPrototypeClean() {
  const probe = {} as Record<string, unknown>;
  for (const k of ["state", "error_code", "attempts", "failures", "updated_at"]) {
    assert.equal(probe[k], undefined, `Object.prototype.${k} was polluted`);
  }
}

// MARK: prototype pollution through package paths

test("FIXED: verify with paths like __proto__ does not pollute Object.prototype", async () => {
  const h = await harness();
  try {
    const s = await h.signIn(ENG1);
    await register(h, s.access_token);
    const r = await h.req("POST", `/v1/visits/${VISIT}/verify`, { token: s.access_token, body: { paths: PROTO_KEYS } });
    assert.equal(r.status, 200, JSON.stringify(r.json));
    assertPrototypeClean();
    assert.ok(r.json.files.every((f: { state: string; error_code: string }) => f.state === "failed" && f.error_code === "UPLOAD_FILE_MISSING"));
    const st = await h.req("GET", `/v1/visits/${VISIT}`, { token: s.access_token });
    assert.deepEqual(st.json.files, []);
  } finally {
    await h.close();
  }
});

test("FIXED: upload-urls refuses __proto__-like paths instead of changing the file table's prototype", async () => {
  const h = await harness();
  try {
    const s = await h.signIn(ENG1);
    await register(h, s.access_token);
    for (const p of PROTO_KEYS) {
      const r = await h.req("POST", `/v1/visits/${VISIT}/upload-urls`, { token: s.access_token, body: { files: [spec(p, Buffer.from("x"))] } });
      assert.equal(r.status, 400, `${p} -> ${r.status}`);
    }
    assertPrototypeClean();
  } finally {
    await h.close();
  }
});

test("FIXED: an app log upload.file_failed with path __proto__ does not pollute Object.prototype", async () => {
  const h = await harness();
  try {
    const s = await h.signIn(ENG1);
    await register(h, s.access_token);
    const entries = PROTO_KEYS.map((p) => ({ ts: "2026-12-18T19:00:00Z", level: "warn", event: "upload.file_failed", visit_id: VISIT, fields: { path: p } }));
    const r = await h.req("POST", "/v1/logs", { token: s.access_token, body: { entries } });
    assert.equal(r.status, 202);
    assertPrototypeClean();
  } finally {
    await h.close();
  }
});

// MARK: path names

test("FIXED: a path segment longer than 120 characters is refused (local disks cap names at 255 bytes)", async () => {
  assert.equal(packagePathProblem("photos/" + "a".repeat(120) + ".jpg") !== null, true);
  assert.equal(packagePathProblem("photos/IMG_001.jpg"), null);
  const h = await harness();
  try {
    const s = await h.signIn(ENG1);
    await register(h, s.access_token);
    const r = await h.req("POST", `/v1/visits/${VISIT}/upload-urls`, { token: s.access_token, body: { files: [spec("photos/" + "b".repeat(260), Buffer.from("x"))] } });
    assert.equal(r.status, 400, JSON.stringify(r.json));
  } finally {
    await h.close();
  }
});

test("FIXED: verify refuses over-long paths and logs unregistered paths as one line, not one per path", async () => {
  const h = await harness();
  try {
    const s = await h.signIn(ENG1);
    await register(h, s.access_token);
    const long = await h.req("POST", `/v1/visits/${VISIT}/verify`, { token: s.access_token, body: { paths: ["x".repeat(5000)] } });
    assert.equal(long.status, 400);
    const junk = Array.from({ length: 1000 }, (_, i) => `photos/none_${i}.jpg`);
    const before = h.logs.events("upload.verify_failed").length;
    const r = await h.req("POST", `/v1/visits/${VISIT}/verify`, { token: s.access_token, body: { paths: junk } });
    assert.equal(r.status, 200);
    assert.equal(r.json.files.length, 1000);
    assert.ok(h.logs.events("upload.verify_failed").length - before <= 2, "one summary line for unregistered paths");
  } finally {
    await h.close();
  }
});

// MARK: sign-in

test("FIXED: code/verify does not reveal whether an email is on the allow-list", async () => {
  const h = await harness();
  try {
    const unknown = await h.req("POST", "/v1/auth/code/verify", { body: { email: "stranger@example.invalid", code: "111111", device_id: "d1" } });
    const wrong = await h.req("POST", "/v1/auth/code/verify", { body: { email: ENG1, code: "111111", device_id: "d1" } });
    assert.equal(unknown.status, wrong.status);
    assert.equal(unknown.json.error.code, wrong.json.error.code);
    assert.equal(unknown.json.error.code, "AUTH_CODE_INVALID");
    // The server log still says why (no email in it).
    assert.ok(h.logs.events("auth.denied").some((l) => l.reason === "not_on_allow_list"));
  } finally {
    await h.close();
  }
});

test("FIXED: guessing codes for an unknown email counts toward the per-email limit like a known one", async () => {
  const h = await harness();
  try {
    let last = 0;
    for (let i = 0; i < 11; i++) {
      last = (await h.req("POST", "/v1/auth/code/verify", { body: { email: "stranger@example.invalid", code: String(100000 + i), device_id: "d1" } })).status;
    }
    assert.equal(last, 429);
  } finally {
    await h.close();
  }
});

test("FIXED: code/send answers before Hub does (timing does not reveal the allow-list)", async () => {
  class SlowHubAuth extends StandInHubAuth {
    override async sendCode(): Promise<void> {
      await new Promise((r) => setTimeout(r, 400));
    }
  }
  const h2 = await harness({ hubAuth: new SlowHubAuth("246810", []) });
  try {
    const t0 = Date.now();
    const r = await h2.req("POST", "/v1/auth/code/send", { body: { email: ENG1 } });
    assert.equal(r.status, 202);
    assert.ok(Date.now() - t0 < 300, `send waited for Hub: ${Date.now() - t0} ms`);
  } finally {
    await h2.close();
  }
});

test("FIXED: a spoofed X-Forwarded-For does not reset the per-address sign-in limit (TRUST_PROXY off by default)", async () => {
  const h = await harness();
  try {
    let limited = false;
    for (let i = 0; i < 25; i++) {
      const r = await h.req("POST", "/v1/auth/code/send", { body: { email: `p${i}@example.invalid` }, headers: { "x-forwarded-for": `203.0.113.${i}` } });
      if (r.status === 429) limited = true;
    }
    assert.ok(limited, "per-address limit was bypassed with X-Forwarded-For");
  } finally {
    await h.close();
  }
});

test("TRUST_PROXY setting: off by default, hop count or false accepted, nonsense refused", () => {
  const base = { NODE_ENV: "test" };
  assert.equal(loadConfig(base).trustProxy, false);
  assert.equal(loadConfig({ ...base, TRUST_PROXY: "1" }).trustProxy, 1);
  assert.equal(loadConfig({ ...base, TRUST_PROXY: "false" }).trustProxy, false);
  assert.throws(() => loadConfig({ ...base, TRUST_PROXY: "true" }), /TRUST_PROXY/);
});

test("FIXED: sign-in responses are never cached and API answers carry nosniff", async () => {
  const h = await harness();
  try {
    const r = await h.req("POST", "/v1/auth/code/verify", { body: { email: ENG1, code: h.config.devSigninCode, device_id: "d1" } });
    assert.equal(r.status, 200);
    assert.equal(r.headers.get("cache-control"), "no-store");
    assert.equal(r.headers.get("x-content-type-options"), "nosniff");
  } finally {
    await h.close();
  }
});

// MARK: request size and parsing order

test("FIXED: unauthenticated requests are refused before their body is parsed", async () => {
  const h = await harness();
  try {
    const r = await fetch(`${h.base}/v1/visits`, { method: "POST", headers: { "content-type": "application/json" }, body: "{not json" });
    const j = (await r.json()) as { error: { code: string } };
    assert.equal(r.status, 401);
    assert.equal(j.error.code, "AUTH_SESSION_EXPIRED");
  } finally {
    await h.close();
  }
});

test("FIXED: sign-in endpoints take at most 16 KB of JSON", async () => {
  const h = await harness();
  try {
    const r = await h.req("POST", "/v1/auth/code/send", { body: { email: ENG1, pad: "x".repeat(32 * 1024) } });
    assert.equal(r.status, 400);
    assert.equal(r.json.error.code, "BAD_REQUEST");
  } finally {
    await h.close();
  }
});

test("FIXED: a malformed %-encoding in the URL is BAD_REQUEST, not a server error", async () => {
  const h = await harness();
  try {
    const s = await h.signIn(ENG1);
    const r = await h.req("GET", "/v1/visits/%E0%A4%A", { token: s.access_token });
    assert.equal(r.status, 400, JSON.stringify(r.json));
    assert.equal(r.json.error.code, "BAD_REQUEST");
    assert.equal(h.logs.events("server.error").length, 0);
  } finally {
    await h.close();
  }
});

// MARK: rate limits on the signed-in API

test("FIXED: the signed-in API is rate limited per engineer (RATE_LIMITED, 429)", async () => {
  const h = await harness({ config: { apiRateLimitPerMin: 5 } });
  try {
    const s = await h.signIn(ENG1);
    const statuses: number[] = [];
    for (let i = 0; i < 7; i++) statuses.push((await h.req("GET", `/v1/visits/${VISIT}`, { token: s.access_token })).status);
    assert.deepEqual(statuses.slice(0, 5), [404, 404, 404, 404, 404]);
    assert.equal(statuses[6], 429);
    const r = await h.req("GET", `/v1/visits/${VISIT}`, { token: s.access_token });
    assert.equal(r.json.error.code, "RATE_LIMITED");
    h.clock.advance(61_000);
    assert.equal((await h.req("GET", `/v1/visits/${VISIT}`, { token: s.access_token })).status, 404);
  } finally {
    await h.close();
  }
});

test("FIXED: the rate limiter forgets idle keys, so random emails or addresses cannot grow memory without bound", () => {
  const clock = new FakeClock("2026-12-18T19:00:00Z");
  const rl = new RateLimiter(clock, 5, 60_000);
  for (let i = 0; i < 5000; i++) rl.hit(`k${i}`);
  clock.advance(61_000);
  rl.hit("fresh");
  assert.ok(rl.size() <= 2, `still holding ${rl.size()} keys`);
});

// MARK: signed URLs

test("FIXED: SIGNED_URL_TTL_SEC is limited to 60..3600 seconds", () => {
  const base = { NODE_ENV: "test" };
  assert.equal(loadConfig({ ...base, SIGNED_URL_TTL_SEC: "900" }).signedUrlTtlSec, 900);
  assert.throws(() => loadConfig({ ...base, SIGNED_URL_TTL_SEC: "604800" }), /SIGNED_URL_TTL_SEC/);
  assert.throws(() => loadConfig({ ...base, SIGNED_URL_TTL_SEC: "5" }), /SIGNED_URL_TTL_SEC/);
});

test("FIXED: a broken ENGINEERS_JSON is reported without echoing its content (it holds emails)", () => {
  let msg = "";
  try {
    loadConfig({ NODE_ENV: "test", ENGINEERS_JSON: "private.person@example.invalid" });
  } catch (e) {
    msg = (e as Error).message;
  }
  assert.match(msg, /ENGINEERS_JSON is not valid JSON/);
  assert.ok(!msg.includes("private"), msg); // Node quotes the first 10 characters of bad JSON
});
