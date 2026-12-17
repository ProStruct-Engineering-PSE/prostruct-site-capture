import assert from "node:assert/strict";
import { test } from "node:test";
import { BATCH_SIZE, MAX_QUEUE, PostHogForwarder, toPostHogEvent } from "../src/analytics.js";
import { loadConfig } from "../src/config.js";
import { log, logFromApp, setLogSink } from "../src/log.js";

const PH = { apiKey: "phc_test_not_a_real_key", host: "https://ph.example.invalid" };

function captureLines(fn: () => void): string[] {
  const lines: string[] = [];
  setLogSink((l) => lines.push(l));
  try {
    fn();
  } finally {
    setLogSink((l) => process.stdout.write(l + "\n"));
  }
  return lines;
}

test("analytics: a server event becomes a PostHog event for the engineer, with its fields as properties", () => {
  const [line] = captureLines(() => log("info", "visit.started", { engineer_id: "ENG-123", visit_id: "V-1", project_number: "2026090105" }, { job_type: "LBW" }));
  const e = toPostHogEvent(line!, "development")!;
  assert.equal(e.event, "visit.started");
  assert.equal(e.distinct_id, "ENG-123");
  assert.equal(e.properties.app, "site_capture");
  assert.equal(e.properties.environment, "development");
  assert.equal(e.properties.job_type, "LBW");
  assert.equal(e.properties.project_number, "2026090105");
  assert.equal(e.properties.event, undefined, "the event name is not repeated as a property");
  assert.equal(e.properties.engineer_id, undefined);
  assert.equal(e.properties.$process_person_profile, undefined);
});

test("analytics: an app event keeps the time it happened on the phone and its own fields", () => {
  const [line] = captureLines(() =>
    logFromApp({ ts: "2026-12-18T09:00:00.000Z", level: "info", event: "capture.scan_saved", fields: { walls: 6, closed: true } }, { engineer_id: "ENG-9", app_version: "1.0 (3)" }),
  );
  const e = toPostHogEvent(line!, "development")!;
  assert.equal(e.timestamp, "2026-12-18T09:00:00.000Z");
  assert.equal(e.properties.source, "app");
  assert.equal(e.properties.walls, 6);
  assert.equal(e.properties.closed, true);
  assert.equal(e.properties.app_version, "1.0 (3)");
});

test("analytics: nothing private reaches PostHog (the log scrubs it first)", () => {
  const [line] = captureLines(() =>
    logFromApp(
      { ts: "2026-12-18T09:00:00.000Z", level: "info", event: "capture.note_saved", fields: { email: "bob@example.com", gps: "37.1234, -122.1234", note: "met bob@example.com at 123 Main Street", photo_url: "https://x/y?sig=1" } },
      { engineer_id: "ENG-9" },
    ),
  );
  const e = toPostHogEvent(line!, "development")!;
  const all = JSON.stringify(e);
  for (const bad of ["bob@example.com", "37.1234", "Main Street", "https://x/y", "sig=1"]) assert.ok(!all.includes(bad), `${bad} leaked: ${all}`);
  assert.equal(e.properties.email, undefined);
});

test("analytics: noisy events and bad lines are not sent; server-only events make no person", () => {
  const lines = captureLines(() => {
    log("info", "server.request", {}, { path: "/v1/projects" });
    log("info", "server.started", {}, { port: 8080 });
  });
  assert.equal(toPostHogEvent(lines[0]!, "x"), null);
  const started = toPostHogEvent(lines[1]!, "x")!;
  assert.equal(started.distinct_id, "site-capture-server");
  assert.equal(started.properties.$process_person_profile, false);
  assert.equal(toPostHogEvent("not json", "x"), null);
  assert.equal(toPostHogEvent("{}", "x"), null);
});

test("analytics: forwarder sends batches to /batch/ with the key, and a failure never throws", async () => {
  const calls: { url: string; body: { api_key: string; batch: unknown[] } }[] = [];
  let ok = true;
  const warnings: string[] = [];
  const fwd = new PostHogForwarder(PH, "development", async (url, init) => {
    calls.push({ url, body: JSON.parse(init.body) });
    if (ok === null) throw new Error("down");
    return { ok, status: ok ? 200 : 500 };
  }, (m) => warnings.push(m));
  const lines = captureLines(() => {
    for (let i = 0; i < 3; i++) log("info", "visit.sealed", { engineer_id: "ENG-1" });
  });
  for (const l of lines) fwd.take(l);
  assert.equal(fwd.pending, 3);
  await fwd.flush();
  assert.equal(calls.length, 1);
  assert.equal(calls[0]!.url, "https://ph.example.invalid/batch/");
  assert.equal(calls[0]!.body.api_key, PH.apiKey);
  assert.equal(calls[0]!.body.batch.length, 3);

  ok = false;
  fwd.take(lines[0]!);
  await fwd.flush();
  assert.equal(fwd.dropped, 1);
  (ok as unknown) = null;
  fwd.take(lines[0]!);
  await fwd.flush();
  assert.equal(fwd.dropped, 2);
  assert.equal(warnings.length, 1, "warns once, then only counts");
  assert.ok(!warnings[0]!.includes(PH.apiKey));
});

test("analytics: big bursts go in batches and a full queue drops instead of growing", async () => {
  let sent = 0;
  let release!: () => void;
  const gate = new Promise<void>((r) => (release = r));
  const fwd = new PostHogForwarder(PH, "x", async (_u, init) => {
    await gate;
    sent += (JSON.parse(init.body) as { batch: unknown[] }).batch.length;
    return { ok: true, status: 200 };
  }, () => {});
  const [line] = captureLines(() => log("info", "visit.sealed", { engineer_id: "ENG-1" }));
  for (let i = 0; i < MAX_QUEUE + BATCH_SIZE + 5; i++) fwd.take(line!);
  assert.ok(fwd.dropped > 0);
  release();
  await fwd.flush();
  assert.equal(sent + fwd.dropped, MAX_QUEUE + BATCH_SIZE + 5);
  assert.equal(fwd.pending, 0);
});

test("config: PostHog is off by default, on with a key (US host by default), https only", () => {
  assert.equal(loadConfig({ NODE_ENV: "development" }).posthog, null);
  assert.deepEqual(loadConfig({ NODE_ENV: "development", POSTHOG_API_KEY: "phc_x" }).posthog, { apiKey: "phc_x", host: "https://us.i.posthog.com" });
  assert.equal(loadConfig({ NODE_ENV: "development", POSTHOG_API_KEY: "phc_x", POSTHOG_HOST: "https://eu.i.posthog.com/" }).posthog!.host, "https://eu.i.posthog.com");
  assert.throws(() => loadConfig({ NODE_ENV: "development", POSTHOG_API_KEY: "phc_x", POSTHOG_HOST: "http://ph.local" }), /POSTHOG_HOST must be an https/);
  assert.throws(() => loadConfig({ NODE_ENV: "development", POSTHOG_HOST: "https://us.i.posthog.com" }), /POSTHOG_API_KEY is not/);
});
