// Slack alerts (ALERT_MODE=slack). Fake webhook only; nothing is sent to Slack.
import assert from "node:assert/strict";
import { test } from "node:test";
import { loadConfig } from "../src/config.js";
import { buildAlertSink } from "../src/index.js";
import { LogAlertSink } from "../src/monitor/alerts.js";
import { SlackAlertSink, slackText } from "../src/monitor/slack.js";
import { setLogSink } from "../src/log.js";
import { captureLogs } from "./helpers.js";

const HOOK = "https://hooks.slack.com/services/T000FAKE/B000FAKE/notarealsecret000";
const ALERT = { kind: "error" as const, code: "UPLOAD_VERIFY_FAILED", visit_id: "V20261218-K7Q2M9XA", project_number: "2026090105", reason: "md5_mismatch" };

test("slack: one message per alert with ids and codes only; the webhook address is never logged", async () => {
  const sent: { url: string; body: string }[] = [];
  const logs = captureLogs();
  try {
    const sink = new SlackAlertSink(HOOK, (async (url: string, init: RequestInit) => {
      sent.push({ url, body: String(init.body) });
      return new Response("ok", { status: 200 });
    }) as unknown as typeof fetch);
    await sink.send(ALERT);
    assert.equal(sent.length, 1);
    assert.equal(sent[0]!.url, HOOK);
    const text = (JSON.parse(sent[0]!.body) as { text: string }).text;
    for (const want of ["UPLOAD_VERIFY_FAILED", "V20261218-K7Q2M9XA", "2026090105", "md5_mismatch"]) assert.ok(text.includes(want), want);
    assert.ok(text.startsWith("*[Site Capture] error UPLOAD_VERIFY_FAILED"), text);
    assert.ok(text.includes("This message holds ids only."));
    const line = logs.events("monitor.alert_sent").at(-1)!;
    assert.equal(line.channel, "slack");
    assert.ok(!logs.raw.join("\n").includes("notarealsecret"), "webhook never logged");
  } finally {
    setLogSink((l) => process.stdout.write(l + "\n"));
  }
});

test("slack: Slack down or refusing -> alert_failed with the status only, never throws", async () => {
  const logs = captureLogs();
  try {
    await new SlackAlertSink(HOOK, (async () => new Response("invalid_token", { status: 403 })) as unknown as typeof fetch).send(ALERT);
    await new SlackAlertSink(HOOK, (async () => { throw new TypeError("fetch failed"); }) as unknown as typeof fetch).send(ALERT);
    const failed = logs.events("monitor.alert_failed");
    assert.deepEqual(failed.map((l) => l.error), ["http_403", "unreachable"]);
    assert.ok(!logs.raw.join("\n").includes("notarealsecret"));
  } finally {
    setLogSink((l) => process.stdout.write(l + "\n"));
  }
});

test("config: a Slack webhook switches alerts to Slack; only Slack webhook addresses; production accepts it", () => {
  assert.equal(loadConfig({ NODE_ENV: "development" }).alertMode, "log");
  const c = loadConfig({ NODE_ENV: "development", SLACK_WEBHOOK_URL: HOOK });
  assert.equal(c.alertMode, "slack");
  assert.equal(c.slackWebhookUrl, HOOK);
  assert.ok(buildAlertSink(c) instanceof SlackAlertSink);
  assert.ok(buildAlertSink(loadConfig({ NODE_ENV: "development" })) instanceof LogAlertSink);
  assert.throws(() => loadConfig({ NODE_ENV: "development", ALERT_MODE: "slack" }), /SLACK_WEBHOOK_URL is required/);
  assert.throws(() => loadConfig({ NODE_ENV: "development", SLACK_WEBHOOK_URL: "https://evil.example.invalid/hook" }), /Slack incoming webhook/);
  // In production, log-only alerts are refused but Slack is fine (other stand-ins may still stop the start).
  try {
    loadConfig({ NODE_ENV: "production", SLACK_WEBHOOK_URL: HOOK });
  } catch (e) {
    assert.ok(!String((e as Error).message).includes("ALERT_MODE is log"), String(e));
  }
  assert.equal(slackText(ALERT).includes("\n"), true);
});
