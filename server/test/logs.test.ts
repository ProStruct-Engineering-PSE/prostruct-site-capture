// D-07: POST /logs: up to 500 entries, unknown events counted not fatal, scrubbed again, tagged source=app.
import assert from "node:assert/strict";
import { test } from "node:test";
import { harness } from "./helpers.js";

const entry = (over: Record<string, unknown> = {}) => ({
  ts: "2026-12-18T18:00:00Z",
  level: "info",
  event: "capture.photo_saved",
  visit_id: "V20261218-K7Q2M9XA",
  project_number: "0000000001",
  code: null,
  fields: { count: 3 },
  ...over,
});

test("accepted entries become source=app log lines with the session's engineer and the app's timestamp", async () => {
  const h = await harness();
  try {
    const s = await h.signIn();
    const r = await h.req("POST", "/v1/logs", { token: s.access_token, body: { entries: [entry(), entry({ level: "error", event: "upload.file_failed", code: "UPLOAD_NETWORK" })] } });
    assert.equal(r.status, 202);
    assert.deepEqual(r.json, { accepted: 2, rejected_unknown_event: 0, rejected_invalid: 0 });
    const lines = h.logs.lines.filter((l) => l.source === "app");
    assert.equal(lines.length, 2);
    assert.equal(lines[0].event, "capture.photo_saved");
    assert.equal(lines[0].app_ts, "2026-12-18T18:00:00Z");
    assert.equal(lines[0].engineer_id, "ENG-0007");
    assert.equal(lines[0].visit_id, "V20261218-K7Q2M9XA");
    assert.deepEqual(lines[0].fields, { count: 3 });
    assert.equal(lines[1].level, "error");
    assert.equal(lines[1].code, "UPLOAD_NETWORK");
  } finally {
    await h.close();
  }
});

test("unknown events and malformed entries are counted, not fatal; the rest of the batch is kept", async () => {
  const h = await harness();
  try {
    const s = await h.signIn();
    const r = await h.req("POST", "/v1/logs", {
      token: s.access_token,
      body: { entries: [entry({ event: "made.up_event" }), entry(), "junk", entry({ level: "loud" }), entry({ ts: 5 }), null] },
    });
    assert.equal(r.status, 202);
    assert.deepEqual(r.json, { accepted: 1, rejected_unknown_event: 1, rejected_invalid: 4 });
  } finally {
    await h.close();
  }
});

test("server-side scrub: never-log fields dropped, emails/phones masked, bad ids and non-contract codes dropped", async () => {
  const h = await harness();
  try {
    const s = await h.signIn();
    await h.req("POST", "/v1/logs", {
      token: s.access_token,
      body: {
        entries: [
          entry({
            visit_id: "../etc/passwd",
            project_number: "12",
            code: "482913",
            fields: { gps: { lat: 37.1, lon: -122.1 }, address: "100 Example Street", transcript: "words", token: "t", note: "call 555-123-4567 or someone@example.invalid", nested: [{ email: "a@b.example", ok: true }] },
          }),
        ],
      },
    });
    const line = h.logs.lines.find((l) => l.source === "app")!;
    assert.equal(line.visit_id, null);
    assert.equal(line.project_number, null);
    assert.equal(line.code, undefined);
    assert.deepEqual(line.fields, { note: "call [phone] or [email]", nested: [{ ok: true }] });
    const raw = h.logs.raw.join("\n");
    for (const bad of ["37.1", "Example Street", "words", "someone@", "482913", "555-123"]) assert.ok(!raw.includes(bad), bad);
  } finally {
    await h.close();
  }
});

test("batch limit 500, session required", async () => {
  const h = await harness();
  try {
    const s = await h.signIn();
    const ok = await h.req("POST", "/v1/logs", { token: s.access_token, body: { entries: Array.from({ length: 500 }, () => entry()) } });
    assert.equal(ok.status, 202);
    assert.equal(ok.json.accepted, 500);
    const tooMany = await h.req("POST", "/v1/logs", { token: s.access_token, body: { entries: Array.from({ length: 501 }, () => entry()) } });
    assert.equal(tooMany.status, 400);
    assert.equal(tooMany.json.error.code, "BAD_REQUEST");
    assert.equal((await h.req("POST", "/v1/logs", { body: { entries: [] } })).status, 401);
    assert.equal((await h.req("POST", "/v1/logs", { token: s.access_token, body: { entries: "x" } })).status, 400);
  } finally {
    await h.close();
  }
});
