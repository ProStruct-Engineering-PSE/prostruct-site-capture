// D-06: persistent store, stuck-visit sweep, alerts with dedupe and digest. Clock-driven.
import assert from "node:assert/strict";
import { createHash } from "node:crypto";
import { mkdtempSync, readFileSync, readdirSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { test } from "node:test";
import { FakeClock, HOUR, MINUTE } from "../src/clock.js";
import { Alerts, parseAlertAfter } from "../src/monitor/alerts.js";
import { Monitor } from "../src/monitor/sweep.js";
import { StandInHub } from "../src/hub/standin.js";
import { JsonFileStore, MemoryStore } from "../src/store.js";
import { captureLogs, ENG1, harness, MemoryAlertSink, type Harness } from "./helpers.js";

test("JsonFileStore persists atomically and reloads; a throwing update changes nothing", async () => {
  const dir = mkdtempSync(join(tmpdir(), "sc-store-"));
  try {
    const file = join(dir, "state.json");
    const s = new JsonFileStore(file);
    await s.update((d) => {
      d.families.f1 = { engineer_id: "ENG-0007", device_id: "d", created_at: "2026-12-18T00:00:00Z", revoked_at: null };
    });
    await assert.rejects(
      s.update((d) => {
        d.families.f2 = { engineer_id: "x", device_id: "d", created_at: "", revoked_at: null };
        throw new Error("boom");
      }),
    );
    const again = new JsonFileStore(file);
    assert.deepEqual(await again.read((d) => Object.keys(d.families)), ["f1"]);
    assert.deepEqual(readdirSync(dir), ["state.json"], "no temp file left behind");
    assert.equal(JSON.parse(readFileSync(file, "utf8")).version, 1);
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});

test("parseAlertAfter reads the contract's thresholds", () => {
  assert.deepEqual(parseAlertAfter("3/24h"), { count: 3, windowMs: 24 * HOUR });
  assert.deepEqual(parseAlertAfter("5/1h"), { count: 5, windowMs: HOUR });
  assert.deepEqual(parseAlertAfter("15m"), { sustainMs: 15 * MINUTE });
  assert.equal(parseAlertAfter(null), null);
});

function alertKit() {
  const clock = new FakeClock("2026-12-18T00:00:00Z");
  const store = new MemoryStore();
  const sink = new MemoryAlertSink();
  return { clock, store, sink, alerts: new Alerts(store, sink, clock) };
}

test("alerts: one per (code, visit) per 24 h", async () => {
  const { clock, sink, alerts } = alertKit();
  const logs = captureLogs();
  const a = { kind: "error" as const, code: "PACKAGE_INVALID", visit_id: "V20261218-K7Q2M9XA", project_number: "0000000001" };
  assert.equal(await alerts.raise(a), "sent");
  assert.equal(await alerts.raise(a), "deduped");
  assert.equal(await alerts.raise({ ...a, visit_id: "V20261218-AAAAAAAA" }), "sent", "other visit");
  clock.advance(24 * HOUR);
  assert.equal(await alerts.raise(a), "sent", "after 24 h");
  assert.equal(sink.sent.length, 3);
  assert.equal(logs.events("monitor.alert_suppressed").length, 1);
});

test("alerts: more than 5 in an hour are held and sent as one digest after the hour", async () => {
  const { clock, sink, alerts } = alertKit();
  captureLogs();
  const results = [];
  for (let i = 0; i < 8; i++) {
    results.push(await alerts.raise({ kind: "error", code: "PACKAGE_INVALID", visit_id: `V20261218-AAAAAAA${"ABCDEFGH"[i]}`, project_number: null }));
    clock.advance(MINUTE);
  }
  assert.deepEqual(results, ["sent", "sent", "sent", "sent", "sent", "held", "held", "held"]);
  assert.equal(await alerts.flushDigest(), 0, "not before the hour has passed");
  clock.advance(HOUR);
  assert.equal(await alerts.flushDigest(), 3);
  const digest = sink.sent.at(-1)!;
  assert.equal(digest.kind, "digest");
  assert.equal(digest.items!.length, 3);
  assert.equal(await alerts.flushDigest(), 0);
});

test("recordError follows contracts/errors.json: immediate, N per window, sustained, never", async () => {
  const { clock, sink, alerts } = alertKit();
  captureLogs();
  assert.equal(await alerts.recordError("MANIFEST_EXISTS", "V20261218-K7Q2M9XA", null), false, "alert none");
  assert.equal(await alerts.recordError("VISIT_WRONG_ENGINEER", "V20261218-K7Q2M9XA", null), true, "alert_after null = at once");
  // UPLOAD_CHECKSUM_MISMATCH: 3/24h for the same visit.
  const v = "V20261218-BBBBBBBB";
  assert.equal(await alerts.recordError("UPLOAD_CHECKSUM_MISMATCH", v, null), false);
  clock.advance(HOUR);
  assert.equal(await alerts.recordError("UPLOAD_CHECKSUM_MISMATCH", v, null), false);
  clock.advance(HOUR);
  assert.equal(await alerts.recordError("UPLOAD_CHECKSUM_MISMATCH", v, null), true);
  // HUB_UNAVAILABLE: 15 minutes of continued failure.
  assert.equal(await alerts.recordError("HUB_UNAVAILABLE", null, null), false);
  for (let i = 0; i < 3; i++) {
    clock.advance(5 * MINUTE);
    await alerts.recordError("HUB_UNAVAILABLE", null, null);
  }
  assert.equal(sink.sent.filter((a) => a.code === "HUB_UNAVAILABLE").length, 1, "alerted once 15 min in");
  // A fresh outage after a long gap starts a new run (and the 24 h dedupe still holds).
  clock.advance(2 * HOUR);
  assert.equal(await alerts.recordError("HUB_UNAVAILABLE", null, null), false);
});

/** Register a visit and issue URLs for its files (no upload). */
async function startVisit(h: Harness, token: string, visitId: string, n: number) {
  await h.req("POST", "/v1/visits", { token, body: { visit_id: visitId, project_number: "0000000001", files_total: n, replaces: null } });
  const files = Array.from({ length: n }, (_, i) => {
    const b = Buffer.from(`file ${i}`);
    return { path: `f${i}.json`, bytes: b.length, sha256: createHash("sha256").update(b).digest("hex"), md5_base64: createHash("md5").update(b).digest("base64"), content_type: "application/json", body: b };
  });
  const { json } = await h.req("POST", `/v1/visits/${visitId}/upload-urls`, { token, body: { files: files.map(({ body: _b, ...f }) => f) } });
  return { files, urls: json.urls as { path: string; url: string; headers: Record<string, string> }[] };
}

test("sweep: no progress for 6 h -> stuck once (log + alert); progress clears it", async () => {
  const h = await harness();
  try {
    const s = await h.signIn();
    await startVisit(h, s.access_token, "V20261218-CCCCCCCC", 2);
    h.clock.advance(5 * HOUR);
    assert.deepEqual(await h.created.monitor.sweep(), []);
    h.clock.advance(HOUR);
    const found = await h.created.monitor.sweep();
    assert.deepEqual(found.map((f) => f.reason), ["no_progress_6h"]);
    assert.equal((await h.req("GET", "/v1/visits/V20261218-CCCCCCCC", { token: (await h.signIn()).access_token })).json.state, "stuck");
    assert.deepEqual(await h.created.monitor.sweep(), [], "not flagged twice");
    assert.equal(h.logs.events("monitor.visit_stuck").length, 1);
    assert.equal(h.alerts.sent.filter((a) => a.kind === "visit_stuck").length, 1);
    // Progress (new URLs) clears it.
    const t = (await h.signIn()).access_token;
    await h.req("POST", "/v1/visits/V20261218-CCCCCCCC/upload-urls", { token: t, body: { files: [{ path: "g.json", bytes: 1, sha256: "a".repeat(64), md5_base64: "1B2M2Y8AsgTpgAmY7PhCfg==", content_type: "application/json" }] } });
    assert.equal((await h.req("GET", "/v1/visits/V20261218-CCCCCCCC", { token: t })).json.state, "uploading");
  } finally {
    await h.close();
  }
});

test("sweep: all verified but not finalized for 1 h -> stuck", async () => {
  const h = await harness();
  try {
    const s = await h.signIn();
    const { files, urls } = await startVisit(h, s.access_token, "V20261218-DDDDDDDD", 2);
    for (const u of urls) await fetch(u.url, { method: "PUT", headers: u.headers, body: new Uint8Array(files.find((f) => f.path === u.path)!.body) });
    await h.req("POST", "/v1/visits/V20261218-DDDDDDDD/verify", { token: s.access_token, body: { paths: files.map((f) => f.path) } });
    assert.equal((await h.req("GET", "/v1/visits/V20261218-DDDDDDDD", { token: s.access_token })).json.state, "verifying");
    h.clock.advance(59 * MINUTE);
    assert.deepEqual(await h.created.monitor.sweep(), []);
    h.clock.advance(MINUTE);
    assert.deepEqual((await h.created.monitor.sweep()).map((f) => f.reason), ["verified_not_finalized_1h"]);
  } finally {
    await h.close();
  }
});

test("sweep: the same file failing 10 times -> stuck, and checksum mismatches alert after 3 in 24 h", async () => {
  const h = await harness();
  try {
    const s = await h.signIn();
    await startVisit(h, s.access_token, "V20261218-EEEEEEEE", 1);
    for (let i = 0; i < 10; i++) {
      await h.req("POST", "/v1/visits/V20261218-EEEEEEEE/verify", { token: s.access_token, body: { paths: ["f0.json"] } });
    }
    // UPLOAD_FILE_MISSING alerts at 3/24h.
    assert.equal(h.alerts.sent.filter((a) => a.code === "UPLOAD_FILE_MISSING").length, 1);
    const found = await h.created.monitor.sweep();
    assert.deepEqual(found.map((f) => f.reason), ["file_failed_10_times"]);
  } finally {
    await h.close();
  }
});

test("app queue reports: a visit on the iPad for 48 h that never reached the server is flagged; app-reported failures count", async () => {
  const h = await harness();
  try {
    const s = await h.signIn();
    const entry = (visit: string, event: string, fields: Record<string, unknown>) => ({ ts: "2026-12-18T19:00:00Z", level: "info", event, visit_id: visit, project_number: "0000000001", fields });
    await h.req("POST", "/v1/logs", { token: s.access_token, body: { entries: [entry("V20261218-FFFFFFFF", "upload.queue_status", { state: "queued", files_pending: 40, path_secret: "/x" })] } });
    const q = await h.store.read((d) => d.appQueue["V20261218-FFFFFFFF"]);
    assert.equal(q.fields.files_pending, 40);
    assert.equal(q.fields.path_secret, undefined, "only small state fields kept");
    h.clock.advance(47 * HOUR);
    assert.deepEqual(await h.created.monitor.sweep(), []);
    h.clock.advance(HOUR);
    assert.deepEqual((await h.created.monitor.sweep()).map((f) => [f.visit_id, f.reason]), [["V20261218-FFFFFFFF", "on_device_48h"]]);
    assert.deepEqual(await h.created.monitor.sweep(), [], "once");

    // upload.file_failed from the app counts toward the 10-failure rule.
    const t = (await h.signIn()).access_token;
    await startVisit(h, t, "V20261218-GGGGGGGG", 1);
    const failures = Array.from({ length: 10 }, () => entry("V20261218-GGGGGGGG", "upload.file_failed", { path: "f0.json" }));
    await h.req("POST", "/v1/logs", { token: t, body: { entries: failures } });
    assert.ok((await h.created.monitor.sweep()).some((f) => f.visit_id === "V20261218-GGGGGGGG" && f.reason === "file_failed_10_times"));
  } finally {
    await h.close();
  }
});

test("error responses feed alerts: Hub down for 15 min via the API -> one HUB_UNAVAILABLE alert", async () => {
  const hub = new StandInHub();
  const h = await harness({ hub });
  try {
    const s = await h.signIn(ENG1);
    hub.down = true;
    for (let i = 0; i < 4; i++) {
      assert.equal((await h.req("GET", "/v1/projects", { token: s.access_token })).status, 503);
      h.clock.advance(5 * MINUTE);
    }
    await new Promise((ok) => setTimeout(ok, 30));
    assert.equal(h.alerts.sent.filter((a) => a.code === "HUB_UNAVAILABLE").length, 1);
  } finally {
    await h.close();
  }
});
