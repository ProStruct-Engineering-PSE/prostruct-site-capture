// Independent review C (v2): failing tests for real bugs found by attacking the resumable endpoints. Made-up bytes.
import assert from "node:assert/strict";
import { createHash } from "node:crypto";
import { test } from "node:test";
import { ENG1, harness, type Harness } from "./helpers.js";

const VISIT = "V20261219-ABCDEFGH";
const md5 = (b: Buffer) => createHash("md5").update(b).digest("base64");
const sha = (b: Buffer) => createHash("sha256").update(b).digest("hex");
const spec = (path: string, b: Buffer, content_type = "video/quicktime") => ({ path, bytes: b.length, sha256: sha(b), md5_base64: md5(b), content_type });

async function setup(h: Harness, token: string) {
  const r = await h.req("POST", "/v1/visits", { token, body: { visit_id: VISIT, project_number: "0000000001", files_total: 2, replaces: null } });
  assert.equal(r.status, 201, JSON.stringify(r.json));
}

test("REVIEW-C: a non-PUT request to a resumable session URL must not log the session token in server.request route", async () => {
  const h = await harness();
  try {
    const s = await h.signIn(ENG1);
    await setup(h, s.access_token);
    const b = Buffer.alloc(1000, 7);
    const a = await h.req("POST", `/v1/visits/${VISIT}/resumable-uploads`, { token: s.access_token, body: spec("video/VID-1.mov", b) });
    assert.equal(a.status, 201);
    const token = String(a.json.session_url).split("/").pop()!;
    // A browser, a proxy, a curious engineer or a scanner hits the session URL with GET or POST.
    await (await fetch(a.json.session_url, { method: "GET" })).arrayBuffer();
    await (await fetch(a.json.session_url, { method: "POST", body: "x" })).arrayBuffer();
    // templatePath() masks /_files/ and /_local-bucket/o/ but not /_local-bucket/resumable/<token> (server/src/http.ts).
    assert.ok(!h.logs.raw.some((l) => l.includes(token)), "session token (a credential) appears in a server.request log line");
  } finally {
    await h.close();
  }
});

test("REVIEW-C: resumable start must refuse a path that differs only by letter case from one already in the visit", async () => {
  const h = await harness();
  try {
    const s = await h.signIn(ENG1);
    await setup(h, s.access_token);
    const small = Buffer.alloc(10, 1);
    const big = Buffer.alloc(2000, 2);
    const u = await h.req("POST", `/v1/visits/${VISIT}/upload-urls`, { token: s.access_token, body: { files: [spec("video/VID-1.mov", small)] } });
    assert.equal(u.status, 200, JSON.stringify(u.json));
    // upload-urls refuses this case-only clash (Part B fix); resumable start does not check it at all.
    const r = await h.req("POST", `/v1/visits/${VISIT}/resumable-uploads`, { token: s.access_token, body: spec("video/vid-1.MOV", big) });
    assert.equal(r.status, 400, `expected BAD_REQUEST for a case-only path clash, got ${r.status} ${JSON.stringify(r.json)}`);
  } finally {
    await h.close();
  }
});
