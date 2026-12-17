// B4: the real connections, each behind a setting with the stand-in as default, tested with fake HTTP servers and
// injected clients. Nothing here reaches Hub, Google, AWS or a mail server.
import assert from "node:assert/strict";
import { execFile } from "node:child_process";
import { generateKeyPairSync } from "node:crypto";
import { createServer, type IncomingMessage, type Server, type ServerResponse } from "node:http";
import type { AddressInfo } from "node:net";
import { resolve as resolvePath } from "node:path";
import { promisify } from "node:util";
import { test } from "node:test";
import { Storage, type Bucket } from "@google-cloud/storage";
import { createChecklistProvider } from "../src/checklist/index.js";
import { HttpQuestionSource, loadQuestions } from "../src/checklist/questions.js";
import { loadConfig, testConfig } from "../src/config.js";
import { repoRoot } from "../src/contracts.js";
import { HubHttpClient, hubEndpointAllowed } from "../src/hub/http.js";
import { HubUnavailableError } from "../src/hub/types.js";
import { EmailAlertSink, formatAlert, smtpTransportOptions, type MailMessage, type MailTransport } from "../src/monitor/email.js";
import { GcsStorage, READY_PREFIX } from "../src/storage/gcs.js";
import { StorageUnavailableError } from "../src/storage/types.js";
import { captureLogs, ENG1, harness } from "./helpers.js";

/** A tiny HTTP server for one test. */
async function fakeServer(handler: (req: IncomingMessage, body: string, res: ServerResponse) => void): Promise<{ base: string; close: () => Promise<void>; server: Server }> {
  const server = createServer((req, res) => {
    let body = "";
    req.on("data", (c) => (body += c));
    req.on("end", () => handler(req, body, res));
  });
  await new Promise<void>((ok) => server.listen(0, "127.0.0.1", ok));
  const base = `http://127.0.0.1:${(server.address() as AddressInfo).port}`;
  return {
    base,
    server,
    close: async () => {
      server.closeAllConnections();
      await new Promise<void>((ok) => server.close(() => ok()));
    },
  };
}
const json = (res: ServerResponse, status: number, body: unknown) => {
  res.writeHead(status, { "content-type": "application/json" });
  res.end(JSON.stringify(body));
};

// MARK: (1) Hub

test("Hub: only the allow-listed endpoints can be called (CP check + 4 sign-in calls, 2 project reads; never project/:id)", () => {
  for (const [m, p] of [
    ["POST", "/v1/cp/verify"],
    ["POST", "/v1/cp/otp/send"], ["POST", "/v1/cp/otp/verify"], ["GET", "/v1/cp/auth/me"], ["POST", "/v1/cp/auth/refresh"],
    ["GET", "/v1/cp/projects_v2"], ["GET", "/v1/cp/all-files/1234567890"],
  ] as const) assert.ok(hubEndpointAllowed(m, p), `${m} ${p}`);
  for (const [m, p] of [
    // project/:id reads another source than projects_v2 and can disagree with it: the project is found in projects_v2.
    ["GET", "/v1/cp/project/1234567890"], ["GET", "/v1/cp/verify"], ["POST", "/v1/cp/verify/x"],
    ["POST", "/v1/cp/projects_v2"], ["GET", "/v1/cp/otp/send"], ["DELETE", "/v1/cp/project/1"], ["GET", "/v1/cp/project/1/files"],
    ["GET", "/v1/cp/users"], ["PUT", "/v1/cp/auth/me"], ["GET", "/v1/cp/project/../users"], ["GET", "/v1/pm/files"],
  ] as const) assert.ok(!hubEndpointAllowed(m, p), `${m} ${p} must be refused`);
});

test("Hub: a project file URL outside HUB_FILE_HOSTS (or not https) is never fetched", async () => {
  const fetched: string[] = [];
  const fake = (async (url: string | URL) => {
    const u = String(url);
    fetched.push(u);
    if (u.endsWith("/v1/cp/projects_v2")) return Response.json({ success: true, data: [{ projectId: "1234567890" }] });
    if (u.endsWith("/v1/cp/all-files/1234567890")) {
      return Response.json({ success: true, data: { files: [
        { id: "meta", classification: "As-Builts", downloadUrl: "http://169.254.169.254/latest/meta-data/" },
        { id: "plain", classification: "As-Builts", downloadUrl: "http://storage.googleapis.com/b/o" },
        { id: "other", classification: "As-Builts", downloadUrl: "https://evil.example.invalid/x" },
        { id: "good", classification: "As-Builts", downloadUrl: "https://storage.googleapis.com/hub-bucket/f?X-Goog-Signature=1" },
      ] } });
    }
    if (u.startsWith("https://storage.googleapis.com/")) return new Response("PDF");
    return new Response("no", { status: 404 });
  }) as typeof fetch;
  const c = new HubHttpClient("https://hub.example.invalid", 1000, fake);
  const t = { accessToken: "A", refreshToken: "R", hubUserId: "1" };
  for (const id of ["meta", "plain", "other"]) await assert.rejects(c.openFile(t, "1234567890", id), HubUnavailableError);
  assert.ok(!fetched.some((u) => u.includes("169.254") || u.includes("evil") || u.startsWith("http://storage")), fetched.join("\n"));
  assert.ok(await c.openFile(t, "1234567890", "good"));
});

test("Hub (HUB_AUTH_MODE=http, HUB_MODE=http) against a fake Hub server: sign-in relay, project list, no client fields, read-only", async () => {
  const seen: string[] = [];
  const hub = await fakeServer((req, body, res) => {
    seen.push(`${req.method} ${req.url}`);
    const auth = req.headers.authorization;
    if (req.url === "/v1/cp/otp/send" && req.method === "POST") return json(res, 200, { success: true });
    if (req.url === "/v1/cp/otp/verify" && req.method === "POST") {
      const b = JSON.parse(body) as { email: string; otp: string };
      if (b.otp !== "424242") return json(res, 401, { success: false });
      return json(res, 200, { success: true, data: { userId: "77", email: b.email, accessToken: "HUB-A", refreshToken: "HUB-R" } });
    }
    if (req.url === "/v1/cp/auth/me") return auth === "Bearer HUB-A" ? json(res, 200, { userId: "77", email: ENG1 }) : json(res, 401, {});
    if (req.url === "/v1/cp/projects_v2") {
      if (auth !== "Bearer HUB-A") return json(res, 401, {});
      return json(res, 200, { success: true, data: [
        { projectId: "1234567890", projectName: "Jane Client Remodel", projectAddress: "1 Made Up Lane, Faketown, CA 90000", projectType: "Remodel", clientEmail: "jane@example.invalid" },
        { projectId: "HS-1", projectName: "Not a project number" },
      ] });
    }
    json(res, 404, {});
  });
  const client = new HubHttpClient(hub.base, 2000);
  const h2 = await harness({ hub: client, hubAuth: client, config: { hubAuthMode: "http", hubMode: "http", hubBaseUrl: hub.base } });
  try {
    assert.equal((await h2.req("POST", "/v1/auth/code/send", { body: { email: ENG1 } })).status, 202);
    await new Promise((r) => setTimeout(r, 50)); // send is not awaited by the route
    const bad = await h2.req("POST", "/v1/auth/code/verify", { body: { email: ENG1, code: "000000", device_id: "d" } });
    assert.equal(bad.json.error.code, "AUTH_CODE_INVALID");
    const ok = await h2.req("POST", "/v1/auth/code/verify", { body: { email: ENG1, code: "424242", device_id: "d" } });
    assert.equal(ok.status, 200, JSON.stringify(ok.json));
    const p = await h2.req("GET", "/v1/projects", { token: ok.json.access_token });
    assert.equal(p.status, 200);
    assert.deepEqual(p.json.projects.map((x: { project_number: string }) => x.project_number), ["1234567890"]);
    const text = JSON.stringify(p.json);
    assert.ok(!text.includes("Jane") && !text.includes("@"), "client name and email never passed on");
    assert.ok(seen.every((s) => hubEndpointAllowed(s.split(" ")[0], s.split(" ")[1])), seen.join("\n"));
    assert.ok(!h2.logs.raw.join("\n").includes("HUB-A"), "Hub tokens never logged");
    // Stand-ins for Hub are gone from the runtime list.
    assert.ok(!h2.created.runtimeStandIns().includes("hub_auth") && !h2.created.runtimeStandIns().includes("hub_projects"));
  } finally {
    await h2.close();
    await hub.close();
  }
});

// MARK: (2) GCS

test("GCS: V4 signed GET (read-only, host-only signed headers, expiry) offline with a throwaway key", async () => {
  const { privateKey } = generateKeyPairSync("rsa", { modulusLength: 2048 });
  const storage = new Storage({ projectId: "made-up-project", credentials: { client_email: "made-up@made-up-project.iam.gserviceaccount.com", private_key: privateKey.export({ type: "pkcs8", format: "pem" }).toString() } });
  const gcs = new GcsStorage(storage.bucket("prostruct-site-capture-dev"));
  const exp = new Date(Date.now() + 600_000);
  const g = await gcs.signGet("0000000001/V20261218-K7Q2M9XA/manifest.json", exp);
  const u = new URL(g.url);
  assert.equal(u.host, "storage.googleapis.com");
  assert.equal(u.pathname, "/prostruct-site-capture-dev/0000000001/V20261218-K7Q2M9XA/manifest.json");
  assert.equal(u.searchParams.get("X-Goog-SignedHeaders"), "host");
  assert.equal(u.searchParams.get("X-Goog-Expires"), "600");
  assert.equal(g.expires_at, exp.toISOString());
  for (const bad of ["../x", "a/../b", "/abs", "a\\b", "a/./b", "x\u0000y", "a".repeat(1025), "a//b"]) {
    await assert.rejects(gcs.signGet(bad, exp), `object name ${JSON.stringify(bad.slice(0, 20))} must be refused`);
    await assert.rejects(gcs.signPut(bad, { contentType: "image/jpeg", md5Base64: "1B2M2Y8AsgTpgAmY7PhCfg==" }, exp));
  }
});

test("GCS: check() lists at most one object under the ready prefix (Object Viewer is enough); failures -> StorageUnavailableError", async () => {
  const calls: unknown[] = [];
  let fail = false;
  const bucket = {
    file() {
      throw new Error("not used");
    },
    async getFiles(q: unknown) {
      calls.push(q);
      if (fail) throw Object.assign(new Error("Forbidden"), { code: 403 });
      return [[]];
    },
  } as unknown as Bucket;
  const gcs = new GcsStorage(bucket);
  await gcs.check();
  assert.deepEqual(calls[0], { prefix: READY_PREFIX, maxResults: 1, autoPaginate: false });
  fail = true;
  await assert.rejects(gcs.check(), (e: unknown) => e instanceof StorageUnavailableError && /403/.test((e as Error).message));
});

test("GCS: signed PUT needs Content-MD5 and generation-match 0; createIfAbsent never overwrites (from the injected bucket)", async () => {
  const saved: { name: string; opts: unknown }[] = [];
  const signed: unknown[] = [];
  const bucket = {
    file(name: string) {
      return {
        async getSignedUrl(o: unknown) {
          signed.push(o);
          return [`https://storage.googleapis.com/b/${name}?sig`];
        },
        async save(_b: Buffer, opts: unknown) {
          saved.push({ name, opts });
          if (saved.length > 1) throw Object.assign(new Error("Precondition"), { code: 412 });
        },
      };
    },
  } as unknown as Bucket;
  const gcs = new GcsStorage(bucket);
  const exp = new Date(Date.now() + 900_000);
  const p = await gcs.signPut("0000000001/V20261218-K7Q2M9XA/photos/IMG_001.jpg", { contentType: "image/jpeg", md5Base64: "1B2M2Y8AsgTpgAmY7PhCfg==" }, exp);
  assert.deepEqual(signed[0], { version: "v4", action: "write", expires: exp, contentType: "image/jpeg", contentMd5: "1B2M2Y8AsgTpgAmY7PhCfg==", extensionHeaders: { "x-goog-if-generation-match": "0" } });
  assert.equal(p.headers["x-goog-if-generation-match"], "0");
  assert.equal(await gcs.createIfAbsent("0000000001/V20261218-K7Q2M9XA/manifest.json", Buffer.from("{}"), "application/json"), "created");
  assert.equal(await gcs.createIfAbsent("0000000001/V20261218-K7Q2M9XA/manifest.json", Buffer.from("{}"), "application/json"), "exists");
  assert.deepEqual((saved[0].opts as { preconditionOpts: unknown }).preconditionOpts, { ifGenerationMatch: 0 });
});

// MARK: (3) Fable

test("Fable: FABLE_MODE decides, not the presence of AWS credentials; the provider reports its stand-ins", () => {
  const withKeys = { AWS_ACCESS_KEY_ID: "AKIAEXAMPLEONLY", AWS_SECRET_ACCESS_KEY: "not-a-real-secret" };
  const p1 = createChecklistProvider({ env: { ...withKeys } });
  assert.deepEqual(p1.standIns?.(), ["fable_checklist", "question_source"]);
  const p2 = createChecklistProvider({ env: { FABLE_MODE: "bedrock", ...withKeys } });
  assert.deepEqual(p2.standIns?.(), ["question_source"]);
  assert.throws(() => loadConfig({ NODE_ENV: "test", FABLE_MODE: "on" }), /FABLE_MODE/);
});

// MARK: (4) Utsav's question export

const QSET = (pn: string) => ({
  format: "site-questions", format_version: "0.2-draft", project_number: pn, question_set_id: "QS-made-up-1",
  questions: [{ key: "beam_size", question: "What size is the ridge beam? (made up)", who_can_answer: "site visit", answer_type: "member", answer_fields: ["width_in", "depth_in"], photo_required: true }],
});

test("question export (QUESTIONS_SOURCE=http) against a fake server: 0.2-draft ok, bearer sent, 404 none, 5xx/redirect/oversize unavailable", async () => {
  const seen: { url?: string; auth?: string }[] = [];
  const srv = await fakeServer((req, _b, res) => {
    seen.push({ url: req.url, auth: req.headers.authorization });
    if (req.url === "/q/1234567890.json") return json(res, 200, QSET("1234567890"));
    if (req.url === "/q/0000000002.json") return json(res, 404, {});
    if (req.url === "/q/0000000003.json") return json(res, 500, {});
    if (req.url === "/q/0000000004.json") {
      res.writeHead(302, { location: "http://169.254.169.254/" });
      return res.end();
    }
    if (req.url === "/q/0000000005.json") return json(res, 200, { ...QSET("0000000005"), pad: "x".repeat(3 * 1024 * 1024) });
    if (req.url === "/q/0000000006.json") return json(res, 200, { ...QSET("0000000006"), format_version: "0.3" });
    json(res, 404, {});
  });
  try {
    const logs = captureLogs();
    const src = new HttpQuestionSource({ urlTemplate: `${srv.base}/q/{project_number}.json`, bearerToken: "made-up-token", timeoutMs: 2000 });
    const ctx = { request_id: "r1" };
    const ok = await loadQuestions(src, "1234567890", ctx);
    assert.equal(ok.status, "ok");
    assert.equal(seen[0].auth, "Bearer made-up-token");
    assert.equal((await loadQuestions(src, "0000000002", ctx)).status, "unavailable");
    assert.equal((await loadQuestions(src, "0000000003", ctx)).status, "unavailable");
    assert.equal((await loadQuestions(src, "0000000004", ctx)).status, "unavailable");
    assert.equal(seen.filter((s) => s.url === "/").length, 0, "redirect not followed");
    assert.equal((await loadQuestions(src, "0000000005", ctx)).status, "unavailable");
    assert.equal((await loadQuestions(src, "0000000006", ctx)).status, "format");
    assert.ok(!logs.raw.join("\n").includes("made-up-token"), "token never logged");
    const p = createChecklistProvider({ env: { QUESTIONS_SOURCE: "http", QUESTIONS_URL_TEMPLATE: `${srv.base}/q/{project_number}.json` } });
    assert.deepEqual(p.standIns?.(), ["fable_checklist"]);
  } finally {
    await srv.close();
  }
});

// MARK: (5) Alert emails

class FakeTransport implements MailTransport {
  sent: MailMessage[] = [];
  fail = false;
  async sendMail(m: MailMessage) {
    if (this.fail) throw Object.assign(new Error("connect ECONNREFUSED 10.0.0.1:587 user=alerts@example.invalid"), { code: "ECONNREFUSED" });
    this.sent.push(m);
    return {};
  }
  async verify() {
    return true;
  }
}

test("alert email (ALERT_MODE=smtp): one plain email per alert, ids only; a mail failure is logged, never thrown", async () => {
  const logs = captureLogs();
  const t = new FakeTransport();
  const sink = new EmailAlertSink(t, "alerts@example.invalid", ["talha@example.invalid"]);
  assert.equal(sink.standIn, null);
  await sink.send({ kind: "visit_stuck", code: "VISIT_STUCK", visit_id: "V20261218-K7Q2M9XA", project_number: "0000000001", reason: "no_progress_6h" });
  assert.equal(t.sent.length, 1);
  assert.deepEqual(t.sent[0].to, ["talha@example.invalid"]);
  assert.match(t.sent[0].subject, /VISIT_STUCK/);
  assert.match(t.sent[0].text, /V20261218-K7Q2M9XA/);
  assert.match(t.sent[0].text, /0000000001/);
  assert.equal(logs.events("monitor.alert_sent").at(-1)?.channel, "email");
  t.fail = true;
  await sink.send({ kind: "error", code: "PACKAGE_INVALID", visit_id: null, project_number: null });
  const failed = logs.events("monitor.alert_failed");
  assert.equal(failed.length, 1);
  assert.ok(!logs.raw.join("\n").includes("alerts@example.invalid") && !logs.raw.join("\n").includes("10.0.0.1"), "no addresses in logs");
  // Digest content lists items, still no personal data.
  const d = formatAlert({ kind: "digest", code: null, visit_id: null, project_number: null, reason: "6 alerts", items: [{ code: "VISIT_STUCK", visit_id: "V20261218-K7Q2M9XA" }] });
  assert.match(d.text, /VISIT_STUCK V20261218-K7Q2M9XA/);
});

test("alert email: SMTP options require TLS (STARTTLS on 587), time out, and come from config only", () => {
  const cfg = loadConfig({ NODE_ENV: "test", ALERT_MODE: "smtp", SMTP_HOST: "smtp.example.invalid", SMTP_USER: "u", SMTP_PASSWORD: "p", ALERT_EMAIL_FROM: "a@example.invalid", ALERT_EMAIL_TO: "t@example.invalid, u@example.invalid" });
  assert.deepEqual(cfg.smtp!.to, ["t@example.invalid", "u@example.invalid"]);
  const o = smtpTransportOptions(cfg.smtp!);
  assert.equal(o.port, 587);
  assert.equal(o.secure, false);
  assert.equal(o.requireTLS, true);
  assert.deepEqual(o.auth, { user: "u", pass: "p" });
  assert.ok((o.connectionTimeout ?? 0) > 0 && (o.socketTimeout ?? 0) > 0);
  assert.throws(() => loadConfig({ NODE_ENV: "test", ALERT_MODE: "smtp" }), (e: Error) => /SMTP_HOST/.test(e.message) && /ALERT_EMAIL_FROM/.test(e.message) && /ALERT_EMAIL_TO/.test(e.message));
  assert.throws(() => loadConfig({ NODE_ENV: "test", ALERT_MODE: "smtp", SMTP_HOST: "h", SMTP_USER: "u", ALERT_EMAIL_FROM: "a@x.invalid", ALERT_EMAIL_TO: "b@x.invalid" }), /SMTP_PASSWORD/);
});

// MARK: production start

test("production start lists every missing or stand-in setting at once, naming settings, never values", () => {
  const secret = "s".repeat(40);
  let msg = "";
  try {
    loadConfig({ NODE_ENV: "production", SESSION_SECRET: secret, PUBLIC_BASE_URL: "http://plain.example.invalid" });
  } catch (e) {
    msg = (e as Error).message;
  }
  for (const k of ["ENGINEERS_FILE", "PUBLIC_BASE_URL must be https", "HUB_AUTH_MODE", "HUB_MODE", "STORAGE_MODE", "QUESTIONS_SOURCE", "FABLE_MODE", "ALERT_MODE"]) {
    assert.ok(msg.includes(k), `missing ${k} in:\n${msg}`);
  }
  assert.ok(!msg.includes(secret), "values never printed");
  // A complete real configuration loads.
  const full = loadConfig({
    NODE_ENV: "production", SESSION_SECRET: secret, PUBLIC_BASE_URL: "https://capture.example.invalid",
    ENGINEERS_JSON: '[{"email":"e@example.invalid","engineer_id":"ENG-0001","name":"E (fictional)"}]',
    HUB_AUTH_MODE: "http", HUB_MODE: "http", HUB_BASE_URL: "https://hub.example.invalid",
    STORAGE_MODE: "gcs", CAPTURE_BUCKET: "prostruct-site-capture-prod",
    QUESTIONS_SOURCE: "http", QUESTIONS_URL_TEMPLATE: "https://plangen.example.invalid/p/{project_number}/site-questions",
    FABLE_MODE: "bedrock", ALERT_MODE: "smtp", SMTP_HOST: "smtp.example.invalid", SMTP_USER: "u", SMTP_PASSWORD: "p",
    ALERT_EMAIL_FROM: "a@example.invalid", ALERT_EMAIL_TO: "t@example.invalid", TRUST_PROXY: "1",
  });
  assert.equal(full.storageMode, "gcs");
  assert.equal(testConfig().alertMode, "log");
});

// MARK: check scripts


async function runCheck(name: string, env: Record<string, string>, args: string[] = []): Promise<{ code: number; out: string }> {
  const serverDir = resolvePath(repoRoot, "server");
  try {
    const r = await promisify(execFile)(process.execPath, ["--import", "tsx", `scripts/check-${name}.ts`, ...args], { cwd: serverDir, env: { PATH: process.env.PATH ?? "", ...env }, timeout: 30_000 });
    return { code: 0, out: r.stdout + r.stderr };
  } catch (e) {
    const x = e as { code: number; stdout: string; stderr: string };
    return { code: x.code, out: x.stdout + x.stderr };
  }
}

test("check scripts: refuse without settings (exit 2); check:hub and check:questions pass against fake servers, read-only", async () => {
  assert.equal((await runCheck("gcs", {})).code, 2);
  assert.equal((await runCheck("email", { ALERT_MODE: "smtp" })).code, 2);
  const methods: string[] = [];
  const srv = await fakeServer((req, _b, res) => {
    methods.push(`${req.method} ${req.url}`);
    if (req.url === "/v1/cp/auth/me") return req.headers.authorization === "Bearer made-up-hub-token" ? json(res, 200, { userId: "1", email: "e@example.invalid" }) : json(res, 401, {});
    if (req.url === "/v1/cp/projects_v2") return json(res, 200, { success: true, data: [{ projectId: "1234567890", projectName: "Client Name (made up)" }, { projectId: "x" }] });
    if (req.url === "/q/1234567890.json") return json(res, 200, QSET("1234567890"));
    json(res, 404, {});
  });
  try {
    const hub = await runCheck("hub", { HUB_BASE_URL: srv.base, CHECK_HUB_ACCESS_TOKEN: "made-up-hub-token" });
    assert.equal(hub.code, 0, hub.out);
    assert.match(hub.out, /2 projects, 1 with a 10-digit project number/);
    assert.ok(!hub.out.includes("Client Name") && !hub.out.includes("made-up-hub-token"));
    const q = await runCheck("questions", { QUESTIONS_SOURCE: "http", QUESTIONS_URL_TEMPLATE: `${srv.base}/q/{project_number}.json` }, ["1234567890"]);
    assert.equal(q.code, 0, q.out);
    assert.match(q.out, /0\.2-draft/);
    assert.ok(methods.every((m) => m.startsWith("GET ")), methods.join("\n"));
    const down = await runCheck("hub", { HUB_BASE_URL: "http://127.0.0.1:1" });
    assert.equal(down.code, 1);
  } finally {
    await srv.close();
  }
});
