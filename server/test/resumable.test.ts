// V-A9: v2 resumable uploads through the real endpoints and the local stand-in bucket (GCS rules: Content-Range,
// 308 + Range, chunk at the committed offset, MD5 checked at completion, only-if-absent). Made-up bytes only.
import assert from "node:assert/strict";
import { createHash } from "node:crypto";
import { existsSync, readFileSync } from "node:fs";
import { join } from "node:path";
import { test } from "node:test";
import { DAY } from "../src/clock.js";
import { log } from "../src/log.js";
import { LocalFolderStorage } from "../src/storage/local.js";
import { newUploadId, pathKind } from "../src/visits/resumable.js";
import { ENG1, ENG2, harness, type Harness } from "./helpers.js";

const VISIT = "V20261219-ABCDEFGH";
const KiB256 = 262_144;
const md5 = (b: Buffer) => createHash("md5").update(b).digest("base64");
const sha = (b: Buffer) => createHash("sha256").update(b).digest("hex");
/** Made-up bytes: every 256 KiB block different. */
function body(n: number): Buffer {
  const b = Buffer.alloc(n);
  for (let i = 0; i < n; i += 4096) b[i] = (i >> 12) & 0xff;
  return b;
}
const spec = (path: string, b: Buffer, content_type = "video/quicktime") => ({ path, bytes: b.length, sha256: sha(b), md5_base64: md5(b), content_type });

async function setup(h: Harness, token: string, filesTotal = 1) {
  const r = await h.req("POST", "/v1/visits", { token, body: { visit_id: VISIT, project_number: "0000000001", files_total: filesTotal, replaces: null } });
  assert.equal(r.status, 201, JSON.stringify(r.json));
}

async function putRange(url: string, range: string, data?: Buffer): Promise<Response> {
  return fetch(url, { method: "PUT", headers: { "Content-Range": range }, body: data ? new Uint8Array(data) : new Uint8Array(0) });
}

/** Send `b` in chunks of `chunk` bytes from `from`; returns the last response. */
async function sendAll(url: string, b: Buffer, from = 0, chunk = 2 * KiB256): Promise<Response> {
  let res: Response | null = null;
  for (let start = from; start < b.length; start += chunk) {
    const end = Math.min(start + chunk, b.length) - 1;
    res = await putRange(url, `bytes ${start}-${end}/${b.length}`, b.subarray(start, end + 1));
    if (res.status !== 308) return res;
    await res.arrayBuffer();
  }
  return res!;
}

test("start: 201 new session, same file again 200 with the same upload_id and storage's offset; bad input refused", async () => {
  const h = await harness();
  try {
    const s = await h.signIn(ENG1);
    await setup(h, s.access_token);
    const b = body(3 * KiB256 + 100);
    const first = await h.req("POST", `/v1/visits/${VISIT}/resumable-uploads`, { token: s.access_token, body: spec("video/VID-1.mov", b) });
    assert.equal(first.status, 201, JSON.stringify(first.json));
    assert.match(first.json.upload_id, /^RU-[0-9A-HJKMNP-TV-Z]{26}$/);
    assert.equal(first.json.path, "video/VID-1.mov");
    assert.equal(first.json.bytes, b.length);
    assert.equal(first.json.offset_bytes, 0);
    assert.equal(first.json.chunk_bytes, 16 * 1024 * 1024);
    assert.equal(first.json.state, "active");
    assert.equal(first.json.expires_at, new Date(h.clock.now().getTime() + 6 * DAY).toISOString());
    assert.ok(first.json.session_url.startsWith(`${h.base}/v1/_local-bucket/resumable/`));

    // One chunk in, then the same POST: same session, offset from storage.
    assert.equal((await putRange(first.json.session_url, `bytes 0-${KiB256 - 1}/${b.length}`, b.subarray(0, KiB256))).status, 308);
    const again = await h.req("POST", `/v1/visits/${VISIT}/resumable-uploads`, { token: s.access_token, body: spec("video/VID-1.mov", b) });
    assert.equal(again.status, 200);
    assert.equal(again.json.upload_id, first.json.upload_id);
    assert.equal(again.json.offset_bytes, KiB256);
    assert.equal(h.logs.events("upload.resumable_started").length, 1);
    assert.equal(h.logs.events("upload.resumable_resumed").length, 1);
    assert.equal(h.logs.events("upload.resumable_started")[0].path_kind, "video");

    // The file record is registered like upload-urls does; the status answer never carries the session URL.
    const st = await h.req("GET", `/v1/visits/${VISIT}`, { token: s.access_token });
    assert.equal(st.json.files[0].state, "url_issued");
    assert.ok(!JSON.stringify(st.json).includes("resumable"));

    const bad = async (over: Record<string, unknown>) =>
      (await h.req("POST", `/v1/visits/${VISIT}/resumable-uploads`, { token: s.access_token, body: { ...spec("video/VID-2.mov", b), ...over } })).json.error.code;
    assert.equal(await bad({ path: "../x.mov" }), "BAD_REQUEST");
    assert.equal(await bad({ path: "manifest.json" }), "BAD_REQUEST");
    assert.equal(await bad({ bytes: 0 }), "BAD_REQUEST");
    assert.equal(await bad({ sha256: "nope" }), "BAD_REQUEST");
    assert.equal(await bad({ md5_base64: "nope" }), "BAD_REQUEST");
    assert.equal(await bad({ content_type: "video quicktime" }), "BAD_REQUEST");
    // Another engineer's visit.
    const other = await h.signIn(ENG2);
    const wrong = await h.req("POST", `/v1/visits/${VISIT}/resumable-uploads`, { token: other.access_token, body: spec("video/VID-1.mov", b) });
    assert.equal(wrong.status, 403);
    assert.equal(wrong.json.error.code, "VISIT_WRONG_ENGINEER");
    assert.equal((await h.req("POST", `/v1/visits/V20261219-ZZZZZZZZ/resumable-uploads`, { token: s.access_token, body: spec("video/VID-1.mov", b) })).json.error.code, "VISIT_NOT_FOUND");
  } finally {
    await h.close();
  }
});

test("over MAX_RESUMABLE_FILE_BYTES -> 413; after the manifest -> 409; verified path with other content -> PACKAGE_INVALID", async () => {
  const h = await harness({ config: { maxResumableFileBytes: 4 * KiB256 } });
  try {
    const s = await h.signIn(ENG1);
    await setup(h, s.access_token);
    const big = await h.req("POST", `/v1/visits/${VISIT}/resumable-uploads`, { token: s.access_token, body: { ...spec("video/VID-1.mov", body(10)), bytes: 4 * KiB256 + 1 } });
    assert.equal(big.status, 413);
    assert.equal(big.json.error.code, "UPLOAD_FILE_TOO_LARGE");

    // Upload one file completely, verify it, then try to start it again with other content.
    const b = body(KiB256 + 7);
    const st = await h.req("POST", `/v1/visits/${VISIT}/resumable-uploads`, { token: s.access_token, body: spec("video/VID-1.mov", b) });
    const done = await sendAll(st.json.session_url, b);
    assert.equal(done.status, 200);
    const v = await h.req("POST", `/v1/visits/${VISIT}/verify`, { token: s.access_token, body: { paths: ["video/VID-1.mov"] } });
    assert.equal(v.json.files[0].state, "verified");
    const changed = await h.req("POST", `/v1/visits/${VISIT}/resumable-uploads`, { token: s.access_token, body: spec("video/VID-1.mov", body(KiB256 + 8)) });
    assert.equal(changed.status, 422);
    assert.equal(changed.json.error.code, "PACKAGE_INVALID");
    // The same verified file again: complete, offset = bytes (go straight to verify).
    const same = await h.req("POST", `/v1/visits/${VISIT}/resumable-uploads`, { token: s.access_token, body: spec("video/VID-1.mov", b) });
    assert.equal(same.status, 200);
    assert.equal(same.json.state, "complete");
    assert.equal(same.json.offset_bytes, b.length);

    // Finalize with a manifest naming that file (schema-valid manifest from the sample, files replaced).
    const sample = JSON.parse(readFileSync(join(process.cwd(), "..", "samples/packages/0000000001/V20261218-K7Q2M9XA/manifest.json"), "utf8"));
    const manifest = { ...sample, visit_id: VISIT, files: [{ path: "video/VID-1.mov", bytes: b.length, sha256: sha(b), content_type: "video/quicktime" }] };
    const fin = await h.req("POST", `/v1/visits/${VISIT}/finalize`, { token: s.access_token, body: { manifest } });
    assert.equal(fin.status, 200, JSON.stringify(fin.json));
    const after = await h.req("POST", `/v1/visits/${VISIT}/resumable-uploads`, { token: s.access_token, body: spec("video/VID-2.mov", b) });
    assert.equal(after.status, 409);
    assert.equal(after.json.error.code, "MANIFEST_EXISTS");
    assert.equal((await h.req("DELETE", `/v1/visits/${VISIT}/resumable-uploads/${newUploadId()}`, { token: s.access_token })).json.error.code, "MANIFEST_EXISTS");
  } finally {
    await h.close();
  }
});

test("local stand-in: Content-Range / 308 / Range, wrong start refused, MD5 checked at completion, only-if-absent", async () => {
  const h = await harness();
  try {
    const s = await h.signIn(ENG1);
    await setup(h, s.access_token, 3);
    const b = body(3 * KiB256 + 1000);
    const start = await h.req("POST", `/v1/visits/${VISIT}/resumable-uploads`, { token: s.access_token, body: spec("video/VID-1.mov", b) });
    const url: string = start.json.session_url;
    // "How far?" with nothing committed: 308 without a Range header.
    let r = await putRange(url, `bytes */${b.length}`);
    assert.equal(r.status, 308);
    assert.equal(r.headers.get("range"), null);
    r = await putRange(url, `bytes 0-${KiB256 - 1}/${b.length}`, b.subarray(0, KiB256));
    assert.equal(r.status, 308);
    assert.equal(r.headers.get("range"), `bytes=0-${KiB256 - 1}`);
    // A chunk that does not start at the committed offset, or is not a multiple of 256 KiB, or the wrong total.
    assert.equal((await putRange(url, `bytes 0-${KiB256 - 1}/${b.length}`, b.subarray(0, KiB256))).status, 400);
    assert.equal((await putRange(url, `bytes ${2 * KiB256}-${3 * KiB256 - 1}/${b.length}`, b.subarray(2 * KiB256, 3 * KiB256))).status, 400);
    assert.equal((await putRange(url, `bytes ${KiB256}-${KiB256 + 99}/${b.length}`, b.subarray(KiB256, KiB256 + 100))).status, 400);
    assert.equal((await putRange(url, `bytes */${b.length + 1}`)).status, 400);
    // Body shorter than Content-Range says: refused, nothing kept.
    assert.equal((await putRange(url, `bytes ${KiB256}-${2 * KiB256 - 1}/${b.length}`, b.subarray(KiB256, KiB256 + 10))).status, 400);
    r = await putRange(url, `bytes */${b.length}`);
    assert.equal(r.headers.get("range"), `bytes=0-${KiB256 - 1}`);
    // GET status asks storage.
    const st = await h.req("GET", `/v1/visits/${VISIT}/resumable-uploads/${start.json.upload_id}`, { token: s.access_token });
    assert.equal(st.status, 200);
    assert.equal(st.json.offset_bytes, KiB256);
    assert.equal(st.json.state, "active");
    // The rest; the last chunk completes the object.
    const last = await sendAll(url, b, KiB256);
    assert.equal(last.status, 200);
    assert.deepEqual(readFileSync(join(h.bucketDir, "0000000001", VISIT, "video/VID-1.mov")), b);
    assert.equal((await putRange(url, `bytes */${b.length}`)).status, 200, "a finished session answers 200");
    const done = await h.req("GET", `/v1/visits/${VISIT}/resumable-uploads/${start.json.upload_id}`, { token: s.access_token });
    assert.equal(done.json.state, "complete");
    assert.equal(done.json.offset_bytes, b.length);
    assert.equal(h.logs.events("upload.resumable_done").length, 1);

    // MD5 at completion: bytes that differ from the registered file are refused and the session is dropped.
    const c = body(KiB256 + 5);
    const s2 = await h.req("POST", `/v1/visits/${VISIT}/resumable-uploads`, { token: s.access_token, body: spec("video/VID-2.mov", c) });
    const wrong = Buffer.from(c);
    wrong[KiB256 + 1] ^= 0xff;
    r = await sendAll(s2.json.session_url, wrong);
    assert.equal(r.status, 400);
    assert.match(await r.text(), /BadDigest/);
    assert.equal((await putRange(s2.json.session_url, `bytes */${c.length}`)).status, 404);
    assert.ok(!existsSync(join(h.bucketDir, "0000000001", VISIT, "video/VID-2.mov")));

    // Only if absent: the object appears while the session runs → 412 at completion; never overwritten.
    const d = body(KiB256 + 9);
    const s3 = await h.req("POST", `/v1/visits/${VISIT}/resumable-uploads`, { token: s.access_token, body: spec("meshes/MESH-1.ply", d, "application/x-ply") });
    await h.storage.createIfAbsent(`0000000001/${VISIT}/meshes/MESH-1.ply`, Buffer.from("other"), "application/x-ply");
    r = await sendAll(s3.json.session_url, d);
    assert.equal(r.status, 412);
    assert.equal(readFileSync(join(h.bucketDir, "0000000001", VISIT, "meshes/MESH-1.ply"), "utf8"), "other");
    // Unknown session token.
    assert.equal((await putRange(`${h.base}/v1/_local-bucket/resumable/${"A".repeat(43)}`, "bytes */10")).status, 404);
  } finally {
    await h.close();
  }
});

test("status 410 when the session expired; cancel 204 then a new session; sessions survive a server restart", async () => {
  const h = await harness();
  try {
    const s = await h.signIn(ENG1);
    await setup(h, s.access_token);
    const b = body(2 * KiB256 + 3);
    const a = await h.req("POST", `/v1/visits/${VISIT}/resumable-uploads`, { token: s.access_token, body: spec("video/VID-1.mov", b) });
    await (await putRange(a.json.session_url, `bytes 0-${KiB256 - 1}/${b.length}`, b.subarray(0, KiB256))).arrayBuffer();

    // A restarted server (new storage object over the same folder) still knows the session and its offset.
    const restarted = new LocalFolderStorage(h.bucketDir, h.base, h.config.sessionSecret, h.clock, h.config.maxFileBytes);
    assert.deepEqual(await restarted.resumableState(a.json.session_url, b.length), { state: "active", committedBytes: KiB256 });
    assert.deepEqual(await restarted.resumableState("https://elsewhere.example/x", b.length), { state: "expired", committedBytes: 0 });

    // Cancel: 204, storage forgets it, the next POST starts a new session from 0.
    const del = await h.req("DELETE", `/v1/visits/${VISIT}/resumable-uploads/${a.json.upload_id}`, { token: s.access_token });
    assert.equal(del.status, 204);
    assert.equal((await putRange(a.json.session_url, `bytes */${b.length}`)).status, 404);
    assert.equal((await h.req("GET", `/v1/visits/${VISIT}/resumable-uploads/${a.json.upload_id}`, { token: s.access_token })).status, 404);
    assert.equal((await h.req("DELETE", `/v1/visits/${VISIT}/resumable-uploads/nope`, { token: s.access_token })).status, 400);
    assert.equal(h.logs.events("upload.resumable_cancelled").length, 1);
    const b2 = await h.req("POST", `/v1/visits/${VISIT}/resumable-uploads`, { token: s.access_token, body: spec("video/VID-1.mov", b) });
    assert.equal(b2.status, 201);
    assert.notEqual(b2.json.upload_id, a.json.upload_id);
    assert.equal(b2.json.offset_bytes, 0);

    // Past expires_at: GET says 410 UPLOAD_SESSION_EXPIRED; the session URL answers 410; POST starts a new one.
    h.clock.advance(6 * DAY + 1000);
    const s2 = await h.signIn(ENG1);  // the access token from before has expired too
    const gone = await h.req("GET", `/v1/visits/${VISIT}/resumable-uploads/${b2.json.upload_id}`, { token: s2.access_token });
    assert.equal(gone.status, 410);
    assert.equal(gone.json.error.code, "UPLOAD_SESSION_EXPIRED");
    assert.equal((await putRange(b2.json.session_url, `bytes */${b.length}`)).status, 410);
    const c = await h.req("POST", `/v1/visits/${VISIT}/resumable-uploads`, { token: s2.access_token, body: spec("video/VID-1.mov", b) });
    assert.equal(c.status, 201);
    assert.ok(h.logs.events("upload.resumable_session_expired").length >= 1);
  } finally {
    await h.close();
  }
});

test("session_url is never logged: the scrubber drops it and no log line of a full flow contains it", async () => {
  const h = await harness();
  try {
    log("info", "upload.resumable_started", {}, { session_url: "https://storage.googleapis.com/upload/x?upload_id=SECRET1", bytes: 1 });
    assert.ok(!h.logs.raw.some((l) => l.includes("SECRET1")));
    assert.equal(h.logs.events("upload.resumable_started")[0].session_url, undefined);

    const s = await h.signIn(ENG1);
    await setup(h, s.access_token);
    const b = body(KiB256 + 1);
    const a = await h.req("POST", `/v1/visits/${VISIT}/resumable-uploads`, { token: s.access_token, body: spec("video/VID-1.mov", b) });
    await sendAll(a.json.session_url, b);
    await h.req("GET", `/v1/visits/${VISIT}/resumable-uploads/${a.json.upload_id}`, { token: s.access_token });
    const token = String(a.json.session_url).split("/").pop()!;
    assert.ok(!h.logs.raw.some((l) => l.includes(token)), "the session token appears in no log line (request paths included)");
    assert.equal(pathKind("video/VID-1.mov"), "video");
  } finally {
    await h.close();
  }
});

test("settings: MAX_RESUMABLE_FILE_BYTES (4 GiB, up to 5 TiB), RESUMABLE_CHUNK_BYTES (16 MiB, multiple of 256 KiB), RESUMABLE_SESSION_TTL_SEC (6 days)", async () => {
  const { loadConfig, ConfigError } = await import("../src/config.js");
  const dev = { NODE_ENV: "development" };
  const c = loadConfig(dev);
  assert.equal(c.maxResumableFileBytes, 4 * 1024 ** 3);
  assert.equal(c.resumableChunkBytes, 16 * 1024 * 1024);
  assert.equal(c.resumableSessionTtlSec, 6 * 24 * 3600);
  assert.equal(loadConfig({ ...dev, RESUMABLE_CHUNK_BYTES: String(8 * KiB256) }).resumableChunkBytes, 8 * KiB256);
  assert.throws(() => loadConfig({ ...dev, RESUMABLE_CHUNK_BYTES: "1000000" }), (e: unknown) => e instanceof ConfigError && /multiple of 262144/.test(e.message));
  assert.throws(() => loadConfig({ ...dev, MAX_RESUMABLE_FILE_BYTES: String(6 * 1024 ** 4) }), ConfigError);
  assert.throws(() => loadConfig({ ...dev, RESUMABLE_SESSION_TTL_SEC: String(8 * 24 * 3600) }), ConfigError);
});
