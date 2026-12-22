// Spec "Link back: after upload, the package links to its Design Hub project". We may not change the Hub (request H-5
// in docs/HANDOFF.md). Our side is ready: per uploaded visit the server keeps the Hub project id, visit id, visit type,
// status and package link, and serves them read-only at GET /v1/hub/site-visits for the Hub to call later.
// Made-up packages and a made-up key only.
import assert from "node:assert/strict";
import { createHash } from "node:crypto";
import { readFileSync } from "node:fs";
import { join, resolve } from "node:path";
import { test } from "node:test";
import { repoRoot } from "../src/contracts.js";
import { loadConfig } from "../src/config.js";
import { ENG1, harness, type Harness } from "./helpers.js";

const SAMPLE = resolve(repoRoot, "samples/packages/0000000001/V20261218-K7Q2M9XA");
const CORRECTION = resolve(repoRoot, "samples/packages/0000000001/V20261222-P3R8T2WC");
const STRUCTURE_ONLY = resolve(repoRoot, "samples/packages/0000000001/V20261229-S5N4H8ZD");
const KEY = "made-up-hub-link-key-for-tests-0123456789";

const md5 = (b: Buffer) => createHash("md5").update(b).digest("base64");
const sha = (b: Buffer) => createHash("sha256").update(b).digest("hex");

async function upload(h: Harness, token: string, dir: string, finalize = true): Promise<string> {
  const manifest = JSON.parse(readFileSync(join(dir, "manifest.json"), "utf8"));
  const reg = await h.req("POST", "/v1/visits", { token, body: { visit_id: manifest.visit_id, project_number: manifest.project_number,
                                                                 files_total: manifest.files.length, replaces: manifest.replaces } });
  assert.equal(reg.status, 201, JSON.stringify(reg.json));
  if (!finalize) return manifest.visit_id;
  const bodies = new Map<string, Buffer>(manifest.files.map((f: { path: string }) => [f.path, readFileSync(join(dir, f.path))]));
  for (let i = 0; i < manifest.files.length; i += 50) {
    const batch = manifest.files.slice(i, i + 50).map((f: { path: string; content_type: string }) => {
      const b = bodies.get(f.path)!;
      return { path: f.path, bytes: b.length, sha256: sha(b), md5_base64: md5(b), content_type: f.content_type };
    });
    const u = await h.req("POST", `/v1/visits/${manifest.visit_id}/upload-urls`, { token, body: { files: batch } });
    for (const url of u.json.urls) {
      const r = await fetch(url.url, { method: "PUT", headers: url.headers, body: new Uint8Array(bodies.get(url.path)!) });
      assert.equal(r.status, 200);
    }
  }
  await h.req("POST", `/v1/visits/${manifest.visit_id}/verify`, { token, body: { paths: manifest.files.map((f: { path: string }) => f.path) } });
  const fin = await h.req("POST", `/v1/visits/${manifest.visit_id}/finalize`, { token, body: { manifest } });
  assert.equal(fin.status, 200, JSON.stringify(fin.json));
  return manifest.visit_id;
}

const hubGet = (h: Harness, query: string, key: string | null = KEY) =>
  h.req("GET", `/v1/hub/site-visits?${query}`, key === null ? {} : { headers: { authorization: `Bearer ${key}` } });

test("after upload the server keeps the Hub link per visit and serves it read-only to the Hub", async () => {
  const h = await harness({ config: { hubLinkKey: KEY, storageMode: "gcs", gcsBucket: "made-up-bucket" } });
  try {
    const s = await h.signIn(ENG1);
    const full = await upload(h, s.access_token, SAMPLE);
    const structure = await upload(h, s.access_token, STRUCTURE_ONLY);

    // Kept on the visit record.
    const rec = await h.store.read((d) => d.visits[full]);
    assert.equal(rec.hub_link?.hub_project_id, "0000000001", "stand-in Hub: its record id");
    assert.equal(rec.hub_link?.visit_type, "full");
    assert.equal((await h.store.read((d) => d.visits[structure])).hub_link?.visit_type, "structure_only");

    const r = await hubGet(h, "project_number=0000000001");
    assert.equal(r.status, 200, JSON.stringify(r.json));
    assert.equal(r.json.project_number, "0000000001");
    const byId = Object.fromEntries(r.json.visits.map((v: { visit_id: string }) => [v.visit_id, v]));
    assert.deepEqual(byId[full], {
      visit_id: full, project_number: "0000000001", hub_project_id: "0000000001", visit_type: "full", status: "uploaded",
      uploaded_at: rec.manifest_written_at, replaces: null, replaced_by: null,
      package_path: `0000000001/${full}/`, package_link: `gs://made-up-bucket/0000000001/${full}/manifest.json`,
    });
    assert.equal(byId[structure].visit_type, "structure_only");
    // Nothing about the engineer, the address or the files.
    assert.ok(!JSON.stringify(r.json).includes("ENG-"), "no engineer id");
    assert.ok(!JSON.stringify(r.json).includes("Example Street"), "no address");

    // The Hub can also ask by its own project id.
    const viaHub = await hubGet(h, "hub_project_id=0000000001");
    assert.equal(viaHub.status, 200);
    assert.equal(viaHub.json.visits.length, 2);
  } finally {
    await h.close();
  }
});

test("a correction marks the visit it replaces; a visit still uploading is listed as uploading", async () => {
  const h = await harness({ config: { hubLinkKey: KEY } });
  try {
    const s = await h.signIn(ENG1);
    const first = await upload(h, s.access_token, SAMPLE);
    const fix = await upload(h, s.access_token, CORRECTION);
    const r = await hubGet(h, "project_number=0000000001");
    const byId = Object.fromEntries(r.json.visits.map((v: { visit_id: string }) => [v.visit_id, v]));
    assert.equal(byId[first].status, "replaced");
    assert.equal(byId[first].replaced_by, fix);
    assert.equal(byId[fix].replaces, first);
    assert.equal(byId[fix].status, "uploaded");
    assert.equal(byId[fix].package_link, `local://0000000001/${fix}/manifest.json`, "local storage (dev): a local link");
  } finally {
    await h.close();
  }
  const h2 = await harness({ config: { hubLinkKey: KEY } });
  try {
    const s = await h2.signIn(ENG1);
    const pending = await upload(h2, s.access_token, STRUCTURE_ONLY, false);
    const r = await hubGet(h2, "project_number=0000000001");
    assert.deepEqual(r.json.visits.map((v: { visit_id: string; status: string; uploaded_at: unknown; hub_project_id: unknown }) =>
      [v.visit_id, v.status, v.uploaded_at]), [[pending, "uploading", null]]);
  } finally {
    await h2.close();
  }
});

test("the Hub endpoint: off without HUB_LINK_KEY, wrong or missing key refused, no engineer session accepted, bad query", async () => {
  const off = await harness();
  try {
    assert.equal((await hubGet(off, "project_number=0000000001")).status, 404, "off: looks like any unknown route");
  } finally {
    await off.close();
  }
  const h = await harness({ config: { hubLinkKey: KEY } });
  try {
    const s = await h.signIn(ENG1);
    assert.equal((await hubGet(h, "project_number=0000000001", null)).status, 404);
    assert.equal((await hubGet(h, "project_number=0000000001", "wrong-key-wrong-key-wrong-key-wrong-key")).status, 404);
    assert.equal((await hubGet(h, "project_number=0000000001", s.access_token)).status, 404, "an engineer's token is not the Hub's key");
    assert.equal((await hubGet(h, "project_number=12")).status, 400);
    assert.equal((await hubGet(h, "")).status, 400);
    assert.equal((await hubGet(h, "hub_project_id=../../x")).status, 400);
    const empty = await hubGet(h, "project_number=0000000009");
    assert.equal(empty.status, 200);
    assert.deepEqual(empty.json.visits, []);
    // Read-only: no other method (like any unknown /v1 route, the session gate answers first: 401).
    const post = await h.req("POST", "/v1/hub/site-visits?project_number=0000000001", { headers: { authorization: `Bearer ${KEY}` } });
    assert.equal(post.status, 401);
  } finally {
    await h.close();
  }
});

test("HUB_LINK_KEY: optional; when set it must be 32+ characters", () => {
  assert.equal(loadConfig({ NODE_ENV: "development" }).hubLinkKey, "");
  assert.equal(loadConfig({ NODE_ENV: "development", HUB_LINK_KEY: KEY }).hubLinkKey, KEY);
  assert.throws(() => loadConfig({ NODE_ENV: "development", HUB_LINK_KEY: "short" }), /HUB_LINK_KEY/);
});
