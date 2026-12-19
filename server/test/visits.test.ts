// D-04 + D-05: visits, signed uploads against the local folder bucket (GCS rules), verify, finalize (manifest last).
import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import { createHash } from "node:crypto";
import { existsSync, readFileSync, readdirSync } from "node:fs";
import { join, resolve } from "node:path";
import { test } from "node:test";
import { repoRoot } from "../src/contracts.js";
import { packagePathProblem } from "../src/visits/manifest.js";
import { ENG1, ENG2, harness, type Harness } from "./helpers.js";

const SAMPLE = resolve(repoRoot, "samples/packages/0000000001/V20261218-K7Q2M9XA");
const CORRECTION = resolve(repoRoot, "samples/packages/0000000001/V20261222-P3R8T2WC");
/** A structure-only visit (manifest `visit_mode`, checklist `mode_scope`): no room scans, no tape checks. */
const STRUCTURE_ONLY = resolve(repoRoot, "samples/packages/0000000001/V20261229-S5N4H8ZD");
const PINNED = resolve(repoRoot, "samples/packages/0000000001/V20270105-D7W3K9PB");
const QUESTIONS = resolve(repoRoot, "samples/site_questions_SAMPLE_v2.json");
const VISIT = "V20261218-K7Q2M9XA";
const OTHER = "V20261219-ABCDEFGH";

const md5 = (b: Buffer) => createHash("md5").update(b).digest("base64");
const sha = (b: Buffer) => createHash("sha256").update(b).digest("hex");
const fileSpec = (path: string, body: Buffer, contentType = "application/octet-stream") => ({
  path,
  bytes: body.length,
  sha256: sha(body),
  md5_base64: md5(body),
  content_type: contentType,
});

interface Manifest {
  project_number: string;
  visit_id: string;
  replaces: string | null;
  files: { path: string; bytes: number; sha256: string; content_type: string }[];
  [k: string]: unknown;
}
const loadManifest = (dir: string) => JSON.parse(readFileSync(join(dir, "manifest.json"), "utf8")) as Manifest;

async function put(url: string, headers: Record<string, string>, body: Buffer): Promise<Response> {
  return fetch(url, { method: "PUT", headers, body: new Uint8Array(body) });
}

/** register -> upload-urls (batches of 50) -> PUT -> verify -> finalize, through the real endpoints. */
async function uploadPackage(h: Harness, token: string, dir: string): Promise<{ finalize: { status: number; json: any }; manifest: Manifest }> {
  const manifest = loadManifest(dir);
  const reg = await h.req("POST", "/v1/visits", {
    token,
    body: { visit_id: manifest.visit_id, project_number: manifest.project_number, files_total: manifest.files.length, replaces: manifest.replaces },
  });
  assert.equal(reg.status, 201, JSON.stringify(reg.json));
  const bodies = new Map(manifest.files.map((f) => [f.path, readFileSync(join(dir, f.path))]));
  for (let i = 0; i < manifest.files.length; i += 50) {
    const batch = manifest.files.slice(i, i + 50).map((f) => fileSpec(f.path, bodies.get(f.path)!, f.content_type));
    const u = await h.req("POST", `/v1/visits/${manifest.visit_id}/upload-urls`, { token, body: { files: batch } });
    assert.equal(u.status, 200, JSON.stringify(u.json));
    for (const url of u.json.urls) {
      assert.equal(url.method, "PUT");
      assert.equal(url.headers["x-goog-if-generation-match"], "0");
      const r = await put(url.url, url.headers, bodies.get(url.path)!);
      assert.equal(r.status, 200, `${url.path}: ${await r.text()}`);
    }
  }
  const v = await h.req("POST", `/v1/visits/${manifest.visit_id}/verify`, { token, body: { paths: manifest.files.map((f) => f.path) } });
  assert.equal(v.status, 200);
  assert.ok(v.json.files.every((f: { state: string }) => f.state === "verified"), JSON.stringify(v.json.files.filter((f: { state: string }) => f.state !== "verified")));
  const finalize = await h.req("POST", `/v1/visits/${manifest.visit_id}/finalize`, { token, body: { manifest } });
  return { finalize, manifest };
}

function validate(folder: string): { status: number | null; out: string } {
  const r = spawnSync("python3", [resolve(repoRoot, "tools/validator/validate_package.py"), folder, "--questions", QUESTIONS], { encoding: "utf8" });
  return { status: r.status, out: `${r.stdout}\n${r.stderr}` };
}

test("integration: the sample package goes through the real endpoints into the local bucket and passes the validator", async () => {
  const h = await harness();
  try {
    const s = await h.signIn(ENG1);
    const { finalize, manifest } = await uploadPackage(h, s.access_token, SAMPLE);
    assert.equal(finalize.status, 200, JSON.stringify(finalize.json));
    assert.equal(finalize.json.state, "finalized");
    assert.equal(finalize.json.files_verified, manifest.files.length);
    assert.ok(finalize.json.manifest_written_at);
    const folder = join(h.bucketDir, "0000000001", VISIT);
    assert.ok(existsSync(join(folder, "manifest.json")));
    const v = validate(folder);
    assert.equal(v.status, 0, v.out);
    assert.equal(h.logs.events("upload.finalized").length, 1);
    // Framing on the plan: the optional file framing_plan.json is uploaded and stored like any other package file.
    assert.ok(manifest.files.some((f) => f.path === "framing_plan.json"), "the sample lists framing_plan.json");
    assert.ok(existsSync(join(folder, "framing_plan.json")));

    // The correction (replaces the first visit) goes through too and validates.
    const c = await uploadPackage(h, s.access_token, CORRECTION);
    assert.equal(c.finalize.status, 200, JSON.stringify(c.finalize.json));
    const v2 = validate(join(h.bucketDir, "0000000001", c.manifest.visit_id));
    assert.equal(v2.status, 0, v2.out);
    // Visit modes: a structure-only package (optional manifest field visit_mode) is accepted and validates.
    const so = await uploadPackage(h, s.access_token, STRUCTURE_ONLY);
    assert.equal(so.manifest.visit_mode, "structure_only");
    assert.equal(so.finalize.status, 200, JSON.stringify(so.finalize.json));
    const stored = loadManifest(join(h.bucketDir, "0000000001", so.manifest.visit_id));
    assert.equal(stored.visit_mode, "structure_only", "stored as sent");
    const v3 = validate(join(h.bucketDir, "0000000001", so.manifest.visit_id));
    assert.equal(v3.status, 0, v3.out);
    // Drawing pins: the optional file drawing_pins.json is uploaded and listed like any other file; nothing in the
    // server names package files, so no allow-list had to change.
    const dp = await uploadPackage(h, s.access_token, PINNED);
    assert.equal(dp.manifest.visit_mode, "verify_drawings");
    assert.ok(dp.manifest.files.some((f) => f.path === "drawing_pins.json"));
    assert.equal(dp.finalize.status, 200, JSON.stringify(dp.finalize.json));
    assert.ok(existsSync(join(h.bucketDir, "0000000001", dp.manifest.visit_id, "drawing_pins.json")));
    const v4 = validate(join(h.bucketDir, "0000000001", dp.manifest.visit_id));
    assert.equal(v4.status, 0, v4.out);
    // No temp files or extras next to the packages.
    assert.deepEqual(readdirSync(h.bucketDir).filter((n) => n !== ".tmp"), ["0000000001"]);
  } finally {
    await h.close();
  }
});

async function registered(h: Harness, token: string, visitId = OTHER, filesTotal = 2) {
  const r = await h.req("POST", "/v1/visits", { token, body: { visit_id: visitId, project_number: "0000000001", files_total: filesTotal, replaces: null } });
  assert.ok(r.status === 201 || r.status === 200, JSON.stringify(r.json));
  return r;
}

test("POST /visits is idempotent per engineer; another engineer gets VISIT_WRONG_ENGINEER; no project -> VISIT_NOT_LINKED", async () => {
  const h = await harness();
  try {
    const a = await h.signIn(ENG1);
    const b = await h.signIn(ENG2);
    const first = await registered(h, a.access_token);
    assert.equal(first.status, 201);
    assert.equal(first.json.state, "registered");
    const again = await registered(h, a.access_token);
    assert.equal(again.status, 200);
    assert.deepEqual(again.json, first.json);
    const other = await h.req("POST", "/v1/visits", { token: b.access_token, body: { visit_id: OTHER, project_number: "0000000001", files_total: 2, replaces: null } });
    assert.equal(other.status, 403);
    assert.equal(other.json.error.code, "VISIT_WRONG_ENGINEER");
    assert.equal((await h.req("GET", `/v1/visits/${OTHER}`, { token: b.access_token })).json.error.code, "VISIT_WRONG_ENGINEER");
    assert.equal((await h.req("POST", `/v1/visits/${OTHER}/upload-urls`, { token: b.access_token, body: { files: [] } })).json.error.code, "VISIT_WRONG_ENGINEER");
    const unlinked = await h.req("POST", "/v1/visits", { token: a.access_token, body: { visit_id: "V20261219-ABCDEFGJ", project_number: null, files_total: 1, replaces: null } });
    assert.equal(unlinked.status, 409);
    assert.equal(unlinked.json.error.code, "VISIT_NOT_LINKED");
    const moved = await h.req("POST", "/v1/visits", { token: a.access_token, body: { visit_id: OTHER, project_number: "0000000002", files_total: 2, replaces: null } });
    assert.equal(moved.json.error.code, "PACKAGE_INVALID");
    assert.equal((await h.req("GET", "/v1/visits/V20261219-ZZZZZZZZ", { token: a.access_token })).json.error.code, "VISIT_NOT_FOUND");
    assert.equal((await h.req("POST", "/v1/visits", { token: a.access_token, body: { visit_id: "nope", project_number: "0000000001", files_total: 1, replaces: null } })).status, 400);
  } finally {
    await h.close();
  }
});

test("replaces must name an existing finalized visit of the same project", async () => {
  const h = await harness();
  try {
    const a = await h.signIn(ENG1);
    await registered(h, a.access_token); // OTHER, registered but not finalized
    const body = (replaces: string | null, project = "0000000001") => ({ visit_id: "V20261222-P3R8T2WC", project_number: project, files_total: 1, replaces });
    for (const replaces of ["V20261201-AAAAAAAA", OTHER]) {
      const r = await h.req("POST", "/v1/visits", { token: a.access_token, body: body(replaces) });
      assert.equal(r.status, 422, replaces);
      assert.equal(r.json.error.code, "PACKAGE_INVALID");
    }
    assert.equal((await h.req("POST", "/v1/visits", { token: a.access_token, body: body("not-a-visit") })).status, 400);
  } finally {
    await h.close();
  }
});

test("upload-urls: path rules, batch limit, size limit, headers and 15-minute expiry", async () => {
  const h = await harness({ config: { maxFileBytes: 1000 } });
  try {
    const a = await h.signIn(ENG1);
    await registered(h, a.access_token);
    const ok = fileSpec("photos/IMG_001.jpg", Buffer.from("jpeg bytes"), "image/jpeg");
    const urls = async (files: unknown[]) => h.req("POST", `/v1/visits/${OTHER}/upload-urls`, { token: a.access_token, body: { files } });
    for (const path of ["manifest.json", "../x.json", "/abs.json", "photos/../../x", "photos//x.jpg", "a b.jpg", "./x.json", "photos/"]) {
      const r = await urls([{ ...ok, path }]);
      assert.equal(r.status, 400, path);
      assert.equal(r.json.error.code, "BAD_REQUEST", path);
    }
    assert.equal((await urls(Array.from({ length: 51 }, (_, i) => ({ ...ok, path: `p/${i}.jpg` })))).status, 400);
    assert.equal((await urls([{ ...ok, md5_base64: "nope" }])).status, 400);
    assert.equal((await urls([{ ...ok, sha256: "ABC" }])).status, 400);
    assert.equal((await urls([ok, ok])).status, 400, "duplicate path");
    const big = await urls([{ ...ok, bytes: 1001 }]);
    assert.equal(big.status, 413);
    assert.equal(big.json.error.code, "UPLOAD_FILE_TOO_LARGE");
    const r = await urls([ok]);
    assert.equal(r.status, 200);
    const u = r.json.urls[0];
    assert.deepEqual(u.headers, { "Content-Type": "image/jpeg", "Content-MD5": ok.md5_base64, "x-goog-if-generation-match": "0" });
    assert.equal(new Date(u.expires_at).getTime() - h.clock.now().getTime(), 15 * 60_000);
    const st = await h.req("GET", `/v1/visits/${OTHER}`, { token: a.access_token });
    assert.equal(st.json.state, "uploading");
    assert.deepEqual(st.json.files, [{ path: "photos/IMG_001.jpg", state: "url_issued", error_code: null, attempts: 0 }]);
    assert.equal(packagePathProblem("scans/R-1.usdz"), null);
    assert.equal(packagePathProblem("framing_plan.json"), null);
  } finally {
    await h.close();
  }
});

test("local bucket behaves like GCS: tampered body rejected by MD5, overwrite refused (412), signed headers enforced, URL expires", async () => {
  const h = await harness();
  try {
    const a = await h.signIn(ENG1);
    await registered(h, a.access_token);
    const body = Buffer.from("the real photo bytes");
    const spec = fileSpec("photos/IMG_001.jpg", body, "image/jpeg");
    const { json } = await h.req("POST", `/v1/visits/${OTHER}/upload-urls`, { token: a.access_token, body: { files: [spec] } });
    const u = json.urls[0];

    const tampered = await put(u.url, u.headers, Buffer.from("the real photo byteZ"));
    assert.equal(tampered.status, 400);
    assert.match(await tampered.text(), /BadDigest/);
    assert.equal((await h.storage.stat(`0000000001/${OTHER}/photos/IMG_001.jpg`)), null, "nothing stored");

    const noGen = { ...u.headers };
    delete noGen["x-goog-if-generation-match"];
    assert.equal((await put(u.url, noGen, body)).status, 403, "generation-match header is signed");
    assert.equal((await put(u.url, { ...u.headers, "Content-Type": "image/png" }, body)).status, 403, "content type is signed");
    assert.equal((await put(u.url.replace("IMG_001", "IMG_002"), u.headers, body)).status, 403, "path is signed");

    assert.equal((await put(u.url, u.headers, body)).status, 200);
    const again = await put(u.url, u.headers, body);
    assert.equal(again.status, 412);
    assert.match(await again.text(), /PreconditionFailed/);

    h.clock.advance(15 * 60_000);
    const expired = await put(u.url, u.headers, body);
    assert.equal(expired.status, 400);
    assert.match(await expired.text(), /ExpiredToken/);
  } finally {
    await h.close();
  }
});

test("verify: missing and mismatched objects fail per file; good ones verify; attempts counted", async () => {
  const h = await harness();
  try {
    const a = await h.signIn(ENG1);
    await registered(h, a.access_token, OTHER, 3);
    const good = Buffer.from("good");
    const files = [fileSpec("a.json", good, "application/json"), fileSpec("b.json", Buffer.from("never uploaded"), "application/json")];
    const { json } = await h.req("POST", `/v1/visits/${OTHER}/upload-urls`, { token: a.access_token, body: { files } });
    assert.equal((await put(json.urls[0].url, json.urls[0].headers, good)).status, 200);
    // An object whose bytes differ from what was registered (written behind the server's back).
    await h.storage.createIfAbsent(`0000000001/${OTHER}/c.json`, Buffer.from("other"), "application/json");
    await h.req("POST", `/v1/visits/${OTHER}/upload-urls`, { token: a.access_token, body: { files: [fileSpec("c.json", Buffer.from("expected"), "application/json")] } });
    const v = await h.req("POST", `/v1/visits/${OTHER}/verify`, { token: a.access_token, body: { paths: ["a.json", "b.json", "c.json", "zzz.json"] } });
    assert.equal(v.status, 200);
    const by = Object.fromEntries(v.json.files.map((f: { path: string }) => [f.path, f]));
    assert.equal(by["a.json"].state, "verified");
    assert.deepEqual([by["b.json"].state, by["b.json"].error_code, by["b.json"].attempts], ["failed", "UPLOAD_FILE_MISSING", 1]);
    assert.equal(by["c.json"].error_code, "UPLOAD_CHECKSUM_MISMATCH");
    assert.equal(by["zzz.json"].error_code, "UPLOAD_FILE_MISSING");
    assert.equal(h.logs.events("upload.verify_failed").length, 3);
    assert.equal(h.logs.events("upload.file_verified").length, 1);
  } finally {
    await h.close();
  }
});

/** A small valid package for finalize edge cases: two files, manifest built from them. */
async function smallPackage(h: Harness, token: string, visitId = OTHER) {
  const sample = loadManifest(SAMPLE);
  const bodies: Record<string, Buffer> = { "notes/NOTE_001.json": Buffer.from('{"x":1}\n'), "photos/IMG_001.jpg": Buffer.from("jpeg") };
  const files = Object.entries(bodies).map(([p, b]) => fileSpec(p, b, p.endsWith(".jpg") ? "image/jpeg" : "application/json"));
  await registered(h, token, visitId, files.length);
  const { json } = await h.req("POST", `/v1/visits/${visitId}/upload-urls`, { token, body: { files } });
  const manifest: Manifest = {
    ...sample,
    visit_id: visitId,
    replaces: null,
    files: files.map((f) => ({ path: f.path, bytes: f.bytes, sha256: f.sha256, content_type: f.content_type })),
  };
  return { bodies, urls: json.urls as { path: string; url: string; headers: Record<string, string> }[], manifest };
}

test("finalize: refused before all files are verified, then written last; second finalize -> MANIFEST_EXISTS (identical: no alert; different: alert)", async () => {
  const h = await harness();
  try {
    const a = await h.signIn(ENG1);
    const { bodies, urls, manifest } = await smallPackage(h, a.access_token);
    await put(urls[0].url, urls[0].headers, bodies[urls[0].path]);
    await h.req("POST", `/v1/visits/${OTHER}/verify`, { token: a.access_token, body: { paths: [urls[0].path] } });
    const early = await h.req("POST", `/v1/visits/${OTHER}/finalize`, { token: a.access_token, body: { manifest } });
    assert.equal(early.status, 409);
    assert.equal(early.json.error.code, "UPLOAD_FILE_MISSING");
    assert.equal(await h.storage.stat(`0000000001/${OTHER}/manifest.json`), null, "no manifest before everything is verified");

    await put(urls[1].url, urls[1].headers, bodies[urls[1].path]);
    await h.req("POST", `/v1/visits/${OTHER}/verify`, { token: a.access_token, body: { paths: [urls[1].path] } });
    const ok = await h.req("POST", `/v1/visits/${OTHER}/finalize`, { token: a.access_token, body: { manifest } });
    assert.equal(ok.status, 200, JSON.stringify(ok.json));
    assert.equal(ok.json.state, "finalized");
    const stored = await h.storage.read(`0000000001/${OTHER}/manifest.json`);

    const twice = await h.req("POST", `/v1/visits/${OTHER}/finalize`, { token: a.access_token, body: { manifest } });
    assert.equal(twice.status, 409);
    assert.equal(twice.json.error.code, "MANIFEST_EXISTS");
    assert.equal((await h.req("GET", `/v1/visits/${OTHER}`, { token: a.access_token })).json.state, "finalized");
    assert.equal(h.alerts.sent.length, 0, "identical second finalize does not alert");

    const different = await h.req("POST", `/v1/visits/${OTHER}/finalize`, { token: a.access_token, body: { manifest: { ...manifest, ended_at: "2026-12-18T19:00:00Z" } } });
    assert.equal(different.json.error.code, "MANIFEST_EXISTS");
    assert.deepEqual(await h.storage.read(`0000000001/${OTHER}/manifest.json`), stored, "never overwritten");
    assert.equal(h.alerts.sent.length, 1);
    assert.equal(h.alerts.sent[0].code, "MANIFEST_EXISTS");
    assert.deepEqual(h.logs.events("upload.manifest_exists").map((l) => l.identical), [true, false]);

    // Once finalized: no more upload URLs.
    const more = await h.req("POST", `/v1/visits/${OTHER}/upload-urls`, { token: a.access_token, body: { files: [fileSpec("x.json", Buffer.from("x"))] } });
    assert.equal(more.status, 409);
    assert.equal(more.json.error.code, "MANIFEST_EXISTS");
  } finally {
    await h.close();
  }
});

test("finalize rejects: schema errors, wrong ids, unregistered or changed files, extra objects", async () => {
  const h = await harness();
  try {
    const a = await h.signIn(ENG1);
    const { bodies, urls, manifest } = await smallPackage(h, a.access_token);
    for (const u of urls) await put(u.url, u.headers, bodies[u.path]);
    await h.req("POST", `/v1/visits/${OTHER}/verify`, { token: a.access_token, body: { paths: urls.map((u) => u.path) } });
    const fin = (m: unknown) => h.req("POST", `/v1/visits/${OTHER}/finalize`, { token: a.access_token, body: { manifest: m } });
    const cases: [string, unknown][] = [
      ["schema: missing field", { ...manifest, device: undefined }],
      ["schema: unknown field", { ...manifest, client_name: "x" }],
      ["schema: bad format_version", { ...manifest, format_version: "9.9" }],
      ["schema: unknown visit mode", { ...manifest, visit_mode: "quick_look" }],
      ["schema: visit mode null", { ...manifest, visit_mode: null }],
      ["visit id differs", { ...manifest, visit_id: "V20261219-ABCDEFGJ" }],
      ["project differs", { ...manifest, project_number: "0000000002" }],
      ["replaces differs", { ...manifest, replaces: VISIT }],
      ["other engineer named", { ...manifest, visited_by: { engineer_id: "ENG-0008", name: "x" } }],
      ["unregistered file", { ...manifest, files: [...manifest.files, { path: "photos/IMG_999.jpg", bytes: 1, sha256: "0".repeat(64), content_type: "image/jpeg" }] }],
      ["sha256 differs", { ...manifest, files: manifest.files.map((f, i) => (i ? f : { ...f, sha256: "1".repeat(64) })) }],
      ["bytes differ", { ...manifest, files: manifest.files.map((f, i) => (i ? f : { ...f, bytes: f.bytes + 1 })) }],
      ["file left out (extra object in storage)", { ...manifest, files: manifest.files.slice(1) }],
    ];
    for (const [what, m] of cases) {
      const r = await fin(m);
      assert.equal(r.status, 422, `${what}: ${JSON.stringify(r.json)}`);
      assert.equal(r.json.error.code, "PACKAGE_INVALID", what);
    }
    assert.equal(h.logs.events("package.invalid").length, cases.length);
    const text = h.logs.events("package.invalid").map((l) => JSON.stringify(l)).join("\n");
    assert.ok(!text.includes("Example Street") && !text.includes("37.0001"), "no address or GPS in logs");
    // Still finalizable with the right manifest.
    assert.equal((await fin(manifest)).status, 200);
  } finally {
    await h.close();
  }
});
