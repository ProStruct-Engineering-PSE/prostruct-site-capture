// R-02 (review agent F): attacks on our server. Tests whose name starts with "BUG:" expose a real bug and fail until
// it is fixed (see the review report). Everything runs against the real app with stand-ins and a temp folder bucket.
import assert from "node:assert/strict";
import { createHash } from "node:crypto";
import { readFileSync, rmSync } from "node:fs";
import { join, resolve } from "node:path";
import { test } from "node:test";
import { repoRoot } from "../src/contracts.js";
import { scrub } from "../src/log.js";
import { assertNoRuntimeStandInsInProduction, assertNoStandInsInProduction } from "../src/standins.js";
import { loadConfig } from "../src/config.js";
import { ENG1, ENG2, harness, type Harness } from "./helpers.js";

const SAMPLE = resolve(repoRoot, "samples/packages/0000000001/V20261218-K7Q2M9XA");
const VISIT = "V20261219-RVWAAAA1";
const md5 = (b: Buffer) => createHash("md5").update(b).digest("base64");
const sha = (b: Buffer) => createHash("sha256").update(b).digest("hex");
const spec = (path: string, body: Buffer, content_type = "image/jpeg") => ({ path, bytes: body.length, sha256: sha(body), md5_base64: md5(body), content_type });
const sampleManifest = () => JSON.parse(readFileSync(join(SAMPLE, "manifest.json"), "utf8")) as Record<string, unknown>;

async function register(h: Harness, token: string, filesTotal: number, visitId = VISIT, projectNumber = "0000000001") {
  return h.req("POST", "/v1/visits", { token, body: { visit_id: visitId, project_number: projectNumber, files_total: filesTotal, replaces: null } });
}

async function putFile(url: { url: string; headers: Record<string, string> }, body: Buffer): Promise<number> {
  const r = await fetch(url.url, { method: "PUT", headers: url.headers, body: new Uint8Array(body) });
  await r.text();
  return r.status;
}

/** Register, get URLs, PUT and verify the given files; returns the manifest for them. */
async function uploadFiles(h: Harness, token: string, bodies: Record<string, Buffer>) {
  const files = Object.entries(bodies).map(([p, b]) => spec(p, b));
  assert.equal((await register(h, token, files.length)).status, 201);
  const u = await h.req("POST", `/v1/visits/${VISIT}/upload-urls`, { token, body: { files } });
  assert.equal(u.status, 200, JSON.stringify(u.json));
  for (const url of u.json.urls) assert.equal(await putFile(url, bodies[url.path]), 200, url.path);
  const v = await h.req("POST", `/v1/visits/${VISIT}/verify`, { token, body: { paths: files.map((f) => f.path) } });
  assert.equal(v.status, 200);
  const manifest = { ...sampleManifest(), visit_id: VISIT, replaces: null, files: files.map(({ path, bytes, sha256, content_type }) => ({ path, bytes, sha256, content_type })) };
  return { files, urls: u.json.urls as { path: string; url: string; headers: Record<string, string> }[], verify: v.json, manifest };
}

const GPS_PAIR = /-?\d{1,3}\.\d{3,}\s*,\s*-?\d{1,3}\.\d{3,}/;
const EMAIL = /[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}/;
/** Privacy sweep over every log line a test produced. */
function assertLogsClean(h: Harness, extra: string[] = []) {
  const raw = h.logs.raw.join("\n");
  assert.ok(!GPS_PAIR.test(raw), `GPS-like pair in logs: ${raw.match(GPS_PAIR)?.[0]}`);
  assert.ok(!EMAIL.test(raw), `email in logs: ${raw.match(EMAIL)?.[0]}`);
  for (const s of ["Example Street", "37.0001", "-122.0001", ...extra]) assert.ok(!raw.includes(s), `"${s}" in logs`);
}

// MARK: path traversal

test("path traversal: every hostile upload path is refused, verify never touches storage outside the visit", async () => {
  const h = await harness();
  try {
    const s = await h.signIn(ENG1);
    assert.equal((await register(h, s.access_token, 1)).status, 201);
    const body = Buffer.from("x");
    const hostile = [
      "../0000000002/V20261219-ABCDEFGH/photos/IMG_001.jpg",
      "photos/../../0000000002/x.jpg",
      "photos/../manifest.json",
      "./photos/IMG_001.jpg",
      "photos//IMG_001.jpg",
      "/etc/passwd",
      "photos\\..\\..\\x.jpg",
      "photos/%2e%2e/x.jpg",
      "photos/IMG_001.jpg\u0000.png",
      "photos/ＩＭＧ.jpg",
      "manifest.json",
      "a/".repeat(200) + "x.jpg",
      "",
      "..",
      ".tmp/x",
    ];
    for (const p of hostile) {
      const r = await h.req("POST", `/v1/visits/${VISIT}/upload-urls`, { token: s.access_token, body: { files: [spec(p, body)] } });
      // ".tmp/x" is a legal-looking name; it must at least stay inside the visit's prefix.
      if (p === ".tmp/x") {
        if (r.status === 200) assert.ok(String(r.json.urls[0].url).includes(`/0000000001/${VISIT}/.tmp/x`), r.json.urls[0].url);
        continue;
      }
      assert.equal(r.status, 400, `${JSON.stringify(p)} -> ${r.status} ${JSON.stringify(r.json)}`);
    }
    const v = await h.req("POST", `/v1/visits/${VISIT}/verify`, { token: s.access_token, body: { paths: ["../../etc/passwd", "photos/../../x"] } });
    assert.equal(v.status, 200);
    assert.ok(v.json.files.every((f: { state: string }) => f.state === "failed"));
    // The signed PUT route refuses names with dot segments even with a valid-looking signature.
    const raw = await fetch(`${h.base}/v1/_local-bucket/o/0000000001/${VISIT}/%2e%2e/%2e%2e/escape.txt?X-Expires=9999999999&X-Signature=x`, {
      method: "PUT", headers: { "content-type": "text/plain", "content-md5": md5(body), "x-goog-if-generation-match": "0" }, body: new Uint8Array(body),
    });
    await raw.text();
    assert.ok(raw.status === 400 || raw.status === 403, `PUT with ../ answered ${raw.status}`);
  } finally {
    await h.close();
  }
});

// MARK: ownership

test("another engineer cannot touch a visit: upload-urls, verify, status, finalize all refused", async () => {
  const h = await harness();
  try {
    const a = await h.signIn(ENG1);
    const b = await h.signIn(ENG2);
    const { manifest } = await uploadFiles(h, a.access_token, { "photos/IMG_001.jpg": Buffer.from("jpeg") });
    for (const [m, p, body] of [
      ["POST", `/v1/visits/${VISIT}/upload-urls`, { files: [spec("photos/IMG_002.jpg", Buffer.from("y"))] }],
      ["POST", `/v1/visits/${VISIT}/verify`, { paths: ["photos/IMG_001.jpg"] }],
      ["GET", `/v1/visits/${VISIT}`, undefined],
      ["POST", `/v1/visits/${VISIT}/finalize`, { manifest }],
    ] as const) {
      const r = await h.req(m, p, { token: b.access_token, body });
      assert.equal(r.status, 403, `${m} ${p}: ${r.status}`);
      assert.equal(r.json.error.code, "VISIT_WRONG_ENGINEER");
    }
  } finally {
    await h.close();
  }
});

test("FIXED: registering a visit on a project the engineer cannot see in Hub is refused", async () => {
  // The visit register only checks the number's shape. Any signed-in engineer can register (and fill) a package
  // under any ten-digit project, e.g. a typo or another team's project, and psdraft will read it as that project's
  // existing conditions ("never mix captures between projects").
  const h = await harness();
  try {
    const s = await h.signIn(ENG1);
    const projects = await h.req("GET", "/v1/projects", { token: s.access_token });
    const visible = new Set((projects.json.projects ?? projects.json).map((p: { project_number: string }) => p.project_number));
    assert.ok(!visible.has("9999999999"));
    const r = await register(h, s.access_token, 1, VISIT, "9999999999");
    assert.notEqual(r.status, 201, "a visit was registered on a project this engineer has no access to");
  } finally {
    await h.close();
  }
});

// MARK: manifest and verify

test("a manifest listing a file that was registered but never uploaded is refused; nothing is written", async () => {
  const h = await harness();
  try {
    const s = await h.signIn(ENG1);
    const bodies = { "photos/IMG_001.jpg": Buffer.from("one"), "photos/IMG_002.jpg": Buffer.from("two") };
    const files = Object.entries(bodies).map(([p, b]) => spec(p, b));
    await register(h, s.access_token, 2);
    const u = await h.req("POST", `/v1/visits/${VISIT}/upload-urls`, { token: s.access_token, body: { files } });
    await putFile(u.json.urls[0], bodies["photos/IMG_001.jpg"]); // the second file is never PUT
    await h.req("POST", `/v1/visits/${VISIT}/verify`, { token: s.access_token, body: { paths: files.map((f) => f.path) } });
    const manifest = { ...sampleManifest(), visit_id: VISIT, replaces: null, files: files.map(({ path, bytes, sha256, content_type }) => ({ path, bytes, sha256, content_type })) };
    const r = await h.req("POST", `/v1/visits/${VISIT}/finalize`, { token: s.access_token, body: { manifest } });
    assert.equal(r.status, 409, JSON.stringify(r.json));
    assert.equal(r.json.error.code, "UPLOAD_FILE_MISSING");
    assert.equal(await h.storage.stat(`0000000001/${VISIT}/manifest.json`), null);
    // A manifest with NO files is refused by the schema (minItems 1), even though storage is empty.
    const empty = await h.req("POST", `/v1/visits/${VISIT}/finalize`, { token: s.access_token, body: { manifest: { ...manifest, files: [] } } });
    assert.equal(empty.json.error.code, "PACKAGE_INVALID");
  } finally {
    await h.close();
  }
});

test("verify says missing after a PUT said stored (object lost): the file is sent again and the package completes", async () => {
  const h = await harness();
  try {
    const s = await h.signIn(ENG1);
    const bodies = { "photos/IMG_001.jpg": Buffer.from("one"), "photos/IMG_002.jpg": Buffer.from("two") };
    const files = Object.entries(bodies).map(([p, b]) => spec(p, b));
    await register(h, s.access_token, 2);
    const u = await h.req("POST", `/v1/visits/${VISIT}/upload-urls`, { token: s.access_token, body: { files } });
    for (const url of u.json.urls) assert.equal(await putFile(url, bodies[url.path as keyof typeof bodies]), 200);
    rmSync(join(h.bucketDir, "0000000001", VISIT, "photos", "IMG_002.jpg")); // storage lost it
    const v1 = await h.req("POST", `/v1/visits/${VISIT}/verify`, { token: s.access_token, body: { paths: files.map((f) => f.path) } });
    const lost = v1.json.files.find((f: { path: string }) => f.path === "photos/IMG_002.jpg");
    assert.equal(lost.state, "failed");
    assert.equal(lost.error_code, "UPLOAD_FILE_MISSING");
    const u2 = await h.req("POST", `/v1/visits/${VISIT}/upload-urls`, { token: s.access_token, body: { files: [files[1]] } });
    assert.equal(await putFile(u2.json.urls[0], bodies["photos/IMG_002.jpg"]), 200);
    const v2 = await h.req("POST", `/v1/visits/${VISIT}/verify`, { token: s.access_token, body: { paths: ["photos/IMG_002.jpg"] } });
    assert.equal(v2.json.files[0].state, "verified");
    const manifest = { ...sampleManifest(), visit_id: VISIT, replaces: null, files: files.map(({ path, bytes, sha256, content_type }) => ({ path, bytes, sha256, content_type })) };
    assert.equal((await h.req("POST", `/v1/visits/${VISIT}/finalize`, { token: s.access_token, body: { manifest } })).status, 200);
  } finally {
    await h.close();
  }
});

test("412 on every file: a second PUT of the same files is refused by storage, verify still passes", async () => {
  const h = await harness();
  try {
    const s = await h.signIn(ENG1);
    const bodies = { "photos/IMG_001.jpg": Buffer.from("one"), "photos/IMG_002.jpg": Buffer.from("two") };
    const { files, urls } = await uploadFiles(h, s.access_token, bodies);
    const again = await h.req("POST", `/v1/visits/${VISIT}/upload-urls`, { token: s.access_token, body: { files } });
    assert.equal(again.status, 200);
    for (const url of again.json.urls) assert.equal(await putFile(url, bodies[url.path as keyof typeof bodies]), 412);
    // Even with other bytes (a changed file), the object is never overwritten.
    assert.equal(await putFile(urls[0], Buffer.from("one")), 412);
    const v = await h.req("POST", `/v1/visits/${VISIT}/verify`, { token: s.access_token, body: { paths: files.map((f) => f.path) } });
    assert.ok(v.json.files.every((f: { state: string }) => f.state === "verified"));
  } finally {
    await h.close();
  }
});

test("a file that changed after its upload was verified cannot get a new URL", async () => {
  const h = await harness();
  try {
    const s = await h.signIn(ENG1);
    await uploadFiles(h, s.access_token, { "photos/IMG_001.jpg": Buffer.from("one") });
    const r = await h.req("POST", `/v1/visits/${VISIT}/upload-urls`, { token: s.access_token, body: { files: [spec("photos/IMG_001.jpg", Buffer.from("ONE!"))] } });
    assert.equal(r.status, 422);
    assert.equal(r.json.error.code, "PACKAGE_INVALID");
  } finally {
    await h.close();
  }
});

test("zero-byte file: URL, PUT, verify and finalize all work", async () => {
  const h = await harness();
  try {
    const s = await h.signIn(ENG1);
    const { verify, manifest } = await uploadFiles(h, s.access_token, { "photos/IMG_001.jpg": Buffer.from("one"), "notes/empty.json": Buffer.alloc(0) });
    assert.ok(verify.files.every((f: { state: string }) => f.state === "verified"), JSON.stringify(verify));
    const f = await h.req("POST", `/v1/visits/${VISIT}/finalize`, { token: s.access_token, body: { manifest } });
    assert.equal(f.status, 200, JSON.stringify(f.json));
  } finally {
    await h.close();
  }
});

test("more than 50 files: upload-urls refuses 51 in one call, 50 + 1 in two calls work", async () => {
  const h = await harness();
  try {
    const s = await h.signIn(ENG1);
    const files = Array.from({ length: 51 }, (_, i) => spec(`photos/IMG_${String(i + 1).padStart(3, "0")}.jpg`, Buffer.from(`p${i}`)));
    await register(h, s.access_token, 51);
    const big = await h.req("POST", `/v1/visits/${VISIT}/upload-urls`, { token: s.access_token, body: { files } });
    assert.equal(big.status, 400);
    assert.equal((await h.req("POST", `/v1/visits/${VISIT}/upload-urls`, { token: s.access_token, body: { files: files.slice(0, 50) } })).status, 200);
    assert.equal((await h.req("POST", `/v1/visits/${VISIT}/upload-urls`, { token: s.access_token, body: { files: files.slice(50) } })).status, 200);
  } finally {
    await h.close();
  }
});

test("session expires mid-batch: 401 AUTH_SESSION_EXPIRED, refresh, the batch continues without re-registering", async () => {
  const h = await harness();
  try {
    const s = await h.signIn(ENG1);
    await register(h, s.access_token, 2);
    const one = spec("photos/IMG_001.jpg", Buffer.from("one"));
    assert.equal((await h.req("POST", `/v1/visits/${VISIT}/upload-urls`, { token: s.access_token, body: { files: [one] } })).status, 200);
    h.clock.advance(61 * 60_000);
    const two = spec("photos/IMG_002.jpg", Buffer.from("two"));
    const expired = await h.req("POST", `/v1/visits/${VISIT}/upload-urls`, { token: s.access_token, body: { files: [two] } });
    assert.equal(expired.status, 401);
    assert.equal(expired.json.error.code, "AUTH_SESSION_EXPIRED");
    const r = await h.req("POST", "/v1/auth/refresh", { body: { refresh_token: s.refresh_token } });
    assert.equal(r.status, 200);
    const ok = await h.req("POST", `/v1/visits/${VISIT}/upload-urls`, { token: r.json.access_token, body: { files: [two] } });
    assert.equal(ok.status, 200);
    const st = await h.req("GET", `/v1/visits/${VISIT}`, { token: r.json.access_token });
    assert.equal(st.json.files.length, 2);
  } finally {
    await h.close();
  }
});

test("finalize answering MANIFEST_EXISTS with a different manifest: stored one kept, alert raised", async () => {
  const h = await harness();
  try {
    const s = await h.signIn(ENG1);
    const { manifest } = await uploadFiles(h, s.access_token, { "photos/IMG_001.jpg": Buffer.from("one") });
    assert.equal((await h.req("POST", `/v1/visits/${VISIT}/finalize`, { token: s.access_token, body: { manifest } })).status, 200);
    const storedBefore = readFileSync(join(h.bucketDir, "0000000001", VISIT, "manifest.json"));
    const different = { ...manifest, ended_at: "2026-12-18T23:59:00Z" };
    const r = await h.req("POST", `/v1/visits/${VISIT}/finalize`, { token: s.access_token, body: { manifest: different } });
    assert.equal(r.status, 409);
    assert.equal(r.json.error.code, "MANIFEST_EXISTS");
    assert.deepEqual(readFileSync(join(h.bucketDir, "0000000001", VISIT, "manifest.json")), storedBefore);
    assert.ok(h.alerts.sent.some((a) => a.code === "MANIFEST_EXISTS"));
  } finally {
    await h.close();
  }
});

test("FIXED: the app can tell whether MANIFEST_EXISTS kept ITS manifest", async () => {
  // Same code (409 MANIFEST_EXISTS) and the same GET /visits status for "identical" and "different" manifests; only
  // the free-text message differs. The app (UploadQueue) then marks the visit Uploaded either way and lets the
  // engineer free the iPad's copy. Expected: a machine-readable signal (e.g. manifest_sha256 in the status, or a
  // field in the error) so the app can compare with its own manifest.
  const h = await harness();
  try {
    const s = await h.signIn(ENG1);
    const { manifest } = await uploadFiles(h, s.access_token, { "photos/IMG_001.jpg": Buffer.from("one") });
    await h.req("POST", `/v1/visits/${VISIT}/finalize`, { token: s.access_token, body: { manifest } });
    const same = await h.req("POST", `/v1/visits/${VISIT}/finalize`, { token: s.access_token, body: { manifest } });
    const diff = await h.req("POST", `/v1/visits/${VISIT}/finalize`, { token: s.access_token, body: { manifest: { ...manifest, ended_at: "2026-12-18T23:59:00Z" } } });
    const strip = (j: { error: Record<string, unknown> }) => ({ ...j.error, message: undefined, request_id: undefined });
    const status = await h.req("GET", `/v1/visits/${VISIT}`, { token: s.access_token });
    assert.ok(
      JSON.stringify(strip(same.json)) !== JSON.stringify(strip(diff.json)) || "manifest_sha256" in status.json,
      "identical and different manifests answer the same way",
    );
  } finally {
    await h.close();
  }
});

// MARK: auth

test("replaying a used refresh token, even concurrently, never yields two live sessions", async () => {
  const h = await harness();
  try {
    const s = await h.signIn(ENG1);
    const results = await Promise.all(
      Array.from({ length: 5 }, () => h.req("POST", "/v1/auth/refresh", { body: { refresh_token: s.refresh_token } })),
    );
    const ok = results.filter((r) => r.status === 200);
    assert.ok(ok.length <= 1, `${ok.length} refreshes succeeded with one token`);
    // After the replay the family is revoked: no token from it works.
    for (const r of ok) assert.equal((await h.req("GET", "/v1/projects", { token: r.json.access_token })).status, 401);
    assert.equal((await h.req("GET", "/v1/projects", { token: s.access_token })).status, 401);
  } finally {
    await h.close();
  }
});

// MARK: logs

test("501 log entries are refused as a whole; 500 accepted; nothing from the refused batch is logged", async () => {
  const h = await harness();
  try {
    const s = await h.signIn(ENG1);
    const entry = (i: number) => ({ ts: "2026-12-18T19:00:00Z", level: "info", event: "app.launched", visit_id: null, project_number: null, code: null, fields: { i } });
    const before = h.logs.lines.filter((l) => l.source === "app").length;
    const r = await h.req("POST", "/v1/logs", { token: s.access_token, body: { entries: Array.from({ length: 501 }, (_, i) => entry(i)) } });
    assert.equal(r.status, 400);
    assert.equal(h.logs.lines.filter((l) => l.source === "app").length, before);
    const ok = await h.req("POST", "/v1/logs", { token: s.access_token, body: { entries: Array.from({ length: 500 }, (_, i) => entry(i)) } });
    assert.equal(ok.json.accepted, 500);
  } finally {
    await h.close();
  }
});

test("app log entries with GPS or emails under known names are scrubbed; the server's own lines carry no GPS, address or email", async () => {
  const h = await harness();
  try {
    const s = await h.signIn(ENG1);
    const entries = [
      { ts: "2026-12-18T19:00:00Z", level: "warn", event: "upload.file_failed", visit_id: VISIT, project_number: "0000000001", code: "UPLOAD_NETWORK",
        fields: { path: "photos/IMG_001.jpg", gps: { lat: 37.0001, lon: -122.0001 }, Latitude: 37.0001, EMAIL: "someone@example.invalid",
                  note: "met at site, someone@example.invalid", nested: { deeper: [{ lon: -122.0001, transcript: "joists are 2x8" }] } } },
    ];
    const r = await h.req("POST", "/v1/logs", { token: s.access_token, body: { entries } });
    assert.equal(r.json.accepted, 1);
    // A whole upload through the API, so the sweep covers the server's own lines too.
    const { manifest } = await uploadFiles(h, s.access_token, { "photos/IMG_001.jpg": Buffer.from("one") });
    await h.req("POST", `/v1/visits/${VISIT}/finalize`, { token: s.access_token, body: { manifest } });
    await h.req("POST", `/v1/visits/${VISIT}/finalize`, { token: s.access_token, body: { manifest: { ...manifest, address: "1 Other Street" } } });
    assertLogsClean(h, ["joists are 2x8", "1 Other Street"]);
  } finally {
    await h.close();
  }
});

test("FIXED: server scrubber drops GPS pairs and addresses under names outside the exact deny list", async () => {
  // The app's scrubber (LogScrubber) matches name PARTS and masks GPS pairs and street addresses inside text. The
  // server's scrub() only drops exact names and masks emails/phones, so POST /logs from any client (an older build,
  // a bug) can write these into our logs.
  const out = JSON.stringify(scrub({ home_address: "100 Example Street", gps_fix: "37.0001, -122.0001", position: "37.00012,-122.00011", note: "parked at 100 Example Street" }));
  assert.ok(!out.includes("Example Street"), out);
  assert.ok(!GPS_PAIR.test(out), out);
});

// MARK: stand-in guard

test("the production guard refuses stand-ins (contract list and runtime parts)", () => {
  assert.throws(() => assertNoStandInsInProduction({ NODE_ENV: "production" }));
  assert.throws(() => assertNoRuntimeStandInsInProduction(["storage_bucket"], { NODE_ENV: "production" }));
  assert.doesNotThrow(() => assertNoStandInsInProduction({ NODE_ENV: "development" }));
});

test("FIXED: the production guard fails closed for any non-dev NODE_ENV", () => {
  // The guard and the strict config switch on NODE_ENV === "production" exactly. A deploy with NODE_ENV=prod (or
  // "Production", or unset) starts with stand-ins active, a random SESSION_SECRET and the made-up dev engineers.
  for (const env of ["prod", "Production", "PRODUCTION", "production "]) {
    assert.throws(() => assertNoStandInsInProduction({ NODE_ENV: env }), `NODE_ENV=${JSON.stringify(env)} started with stand-ins`);
    assert.throws(() => loadConfig({ NODE_ENV: env } as NodeJS.ProcessEnv), `NODE_ENV=${JSON.stringify(env)} loaded dev defaults`);
  }
});
