// Slack alerts (ALERT_MODE=slack): the Hub's way (bot token + channel ID) and a webhook. Fakes only; nothing is sent.
import assert from "node:assert/strict";
import { test } from "node:test";
import { loadConfig } from "../src/config.js";
import { buildAlertSink } from "../src/index.js";
import { setLogSink } from "../src/log.js";
import { LogAlertSink } from "../src/monitor/alerts.js";
import { SLACK_POST_MESSAGE, SlackAlertSink, slackText } from "../src/monitor/slack.js";
import { captureLogs } from "./helpers.js";

const TOKEN = "xoxb-test-notarealtoken";
const CHANNEL = "C0FAKE000";
const HOOK = "https://hooks.slack.com/services/T000FAKE/B000FAKE/notarealsecret000";
const ALERT = { kind: "error" as const, code: "UPLOAD_VERIFY_FAILED", visit_id: "V20261218-K7Q2M9XA", project_number: "2026090105", reason: "md5_mismatch" };
const restore = () => setLogSink((l) => process.stdout.write(l + "\n"));
type Sent = { url: string; auth: string | undefined; body: Record<string, unknown> };
const fakeFetch = (sent: Sent[], answer: () => Response) =>
  (async (url: string, init: RequestInit) => {
    sent.push({ url, auth: (init.headers as Record<string, string>).authorization, body: JSON.parse(String(init.body)) });
    return answer();
  }) as unknown as typeof fetch;

test("slack bot (the Hub's way): chat.postMessage to the channel, ids and codes only, token never logged", async () => {
  const sent: Sent[] = [];
  const logs = captureLogs();
  try {
    await new SlackAlertSink({ kind: "bot", token: TOKEN, channel: CHANNEL }, fakeFetch(sent, () => Response.json({ ok: true }))).send(ALERT);
    assert.equal(sent.length, 1);
    assert.equal(sent[0]!.url, SLACK_POST_MESSAGE);
    assert.equal(sent[0]!.auth, `Bearer ${TOKEN}`);
    assert.equal(sent[0]!.body.channel, CHANNEL);
    const text = String(sent[0]!.body.text);
    for (const want of ["UPLOAD_VERIFY_FAILED", "V20261218-K7Q2M9XA", "2026090105", "md5_mismatch", "This message holds ids only."]) {
      assert.ok(text.includes(want), want);
    }
    assert.equal(logs.events("monitor.alert_sent").at(-1)!.channel, "slack");
    assert.ok(!logs.raw.join("\n").includes("notarealtoken"), "token never logged");
  } finally {
    restore();
  }
});

test("slack bot: Slack's ok:false (bot not in the channel), HTTP errors and outages -> alert_failed, never throws", async () => {
  const logs = captureLogs();
  try {
    const bot = { kind: "bot" as const, token: TOKEN, channel: CHANNEL };
    await new SlackAlertSink(bot, fakeFetch([], () => Response.json({ ok: false, error: "not_in_channel" }))).send(ALERT);
    await new SlackAlertSink(bot, fakeFetch([], () => new Response("x", { status: 500 }))).send(ALERT);
    await new SlackAlertSink(bot, (async () => { throw new TypeError("fetch failed"); }) as unknown as typeof fetch).send(ALERT);
    await new SlackAlertSink({ kind: "webhook", url: HOOK }, fakeFetch([], () => new Response("no", { status: 403 }))).send(ALERT);
    assert.deepEqual(logs.events("monitor.alert_failed").map((l) => l.error), ["slack_not_in_channel", "http_500", "unreachable", "http_403"]);
    assert.ok(!/notarealtoken|notarealsecret/.test(logs.raw.join("\n")));
  } finally {
    restore();
  }
});

test("slack webhook still works", async () => {
  const sent: Sent[] = [];
  const logs = captureLogs();
  try {
    await new SlackAlertSink({ kind: "webhook", url: HOOK }, fakeFetch(sent, () => new Response("ok"))).send(ALERT);
    assert.equal(sent[0]!.url, HOOK);
    assert.equal(sent[0]!.auth, undefined);
    assert.equal(sent[0]!.body.channel, undefined);
    assert.ok(String(sent[0]!.body.text).startsWith("*[Site Capture] error UPLOAD_VERIFY_FAILED"));
  } finally {
    restore();
  }
});

test("config: the Hub's SLACK_BOT_TOKEN + SLACK_CHANNEL_ID switch alerts to Slack; bad values are refused", () => {
  const dev = { NODE_ENV: "development" };
  assert.equal(loadConfig(dev).alertMode, "log");
  assert.ok(buildAlertSink(loadConfig(dev)) instanceof LogAlertSink);
  const c = loadConfig({ ...dev, SLACK_BOT_TOKEN: TOKEN, SLACK_CHANNEL_ID: CHANNEL });
  assert.equal(c.alertMode, "slack");
  assert.deepEqual(c.slack, { kind: "bot", token: TOKEN, channel: CHANNEL });
  assert.ok(buildAlertSink(c) instanceof SlackAlertSink);
  assert.deepEqual(loadConfig({ ...dev, SLACK_WEBHOOK_URL: HOOK }).slack, { kind: "webhook", url: HOOK });
  assert.throws(() => loadConfig({ ...dev, SLACK_BOT_TOKEN: TOKEN }), /set together/);
  assert.throws(() => loadConfig({ ...dev, SLACK_BOT_TOKEN: "xoxp-user-token", SLACK_CHANNEL_ID: CHANNEL }), /bot token/);
  assert.throws(() => loadConfig({ ...dev, SLACK_BOT_TOKEN: TOKEN, SLACK_CHANNEL_ID: "#site-capture" }), /channel ID/);
  assert.throws(() => loadConfig({ ...dev, SLACK_WEBHOOK_URL: "https://evil.example.invalid/hook" }), /incoming webhook/);
  assert.throws(() => loadConfig({ ...dev, ALERT_MODE: "slack" }), /needs SLACK_BOT_TOKEN/);
  try {
    loadConfig({ NODE_ENV: "production", SLACK_BOT_TOKEN: TOKEN, SLACK_CHANNEL_ID: CHANNEL });
  } catch (e) {
    assert.ok(!String((e as Error).message).includes("ALERT_MODE is log"), String(e));
  }
  assert.ok(slackText(ALERT).includes("\n"));
});
