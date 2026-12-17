// D-01: app skeleton: health, request ids, log context, request logs without bodies, error shape, guards, config.
import assert from "node:assert/strict";
import { test } from "node:test";
import { loadConfig, parseEngineers } from "../src/config.js";
import { log } from "../src/log.js";
import { assertNoRuntimeStandInsInProduction, standInsInUse } from "../src/standins.js";
import { templatePath } from "../src/http.js";
import { harness } from "./helpers.js";

test("GET /v1/health lists the stand-ins in use (contract + this server's parts)", async () => {
  const h = await harness();
  try {
    const r = await h.req("GET", "/v1/health");
    assert.equal(r.status, 200);
    assert.equal(r.json.ok, true);
    assert.equal(r.json.version, "0.1.0-test");
    for (const s of ["hub_auth", "hub_projects", "storage_bucket"]) assert.ok(r.json.standins_active.includes(s), s);
    assert.ok(r.headers.get("x-request-id"));
  } finally {
    await h.close();
  }
});

test("standInsInUse adds runtime stand-ins to the contract list without duplicates", () => {
  const list = standInsInUse(["hub_auth", null, "hub_auth", "something_new"]);
  assert.equal(list.filter((s) => s === "hub_auth").length, 1);
  assert.ok(list.includes("something_new"));
});

test("production refuses to start while this server runs a stand-in", () => {
  assert.throws(() => assertNoRuntimeStandInsInProduction(["storage_bucket"], { NODE_ENV: "production" }), /storage_bucket/);
  assert.doesNotThrow(() => assertNoRuntimeStandInsInProduction([null], { NODE_ENV: "production" }));
  assert.doesNotThrow(() => assertNoRuntimeStandInsInProduction(["storage_bucket"], { NODE_ENV: "development" }));
});

test("errors use the contract shape with the request id; server.request logs carry visit id and app version, no bodies", async () => {
  const h = await harness();
  try {
    const r = await h.req("POST", "/v1/auth/code/verify", {
      body: { email: "eng.one@example.invalid", code: "000000", device_id: "d1" },
      headers: { "X-Visit-Id": "V20261218-K7Q2M9XA", "X-App-Version": "0.1.0 (1)" },
    });
    assert.equal(r.status, 401);
    assert.deepEqual(Object.keys(r.json.error).sort(), ["code", "message", "request_id", "retry"]);
    assert.equal(r.json.error.code, "AUTH_CODE_INVALID");
    assert.equal(r.json.error.request_id, r.headers.get("x-request-id"));
    await new Promise((ok) => setTimeout(ok, 20));
    const reqLog = h.logs.events("server.request").at(-1)!;
    assert.equal(reqLog.route, "/v1/auth/code/verify");
    assert.equal(reqLog.status, 401);
    assert.equal(reqLog.visit_id, "V20261218-K7Q2M9XA");
    assert.equal(reqLog.app_version, "0.1.0 (1)");
    assert.equal(reqLog.code, "AUTH_CODE_INVALID");
    assert.equal(typeof reqLog.ms, "number");
    const all = h.logs.raw.join("\n");
    assert.ok(!all.includes("eng.one@example.invalid"), "email never logged");
    assert.ok(!all.includes("000000"), "code never logged");
  } finally {
    await h.close();
  }
});

test("a bad X-Visit-Id is not put into logs; unknown routes answer 404 in the error shape", async () => {
  const h = await harness();
  try {
    const r = await h.req("GET", "/nope", { headers: { "X-Visit-Id": "not-a-visit <script>" } });
    assert.equal(r.status, 404);
    assert.equal(r.json.error.code, "NOT_FOUND");
    await new Promise((ok) => setTimeout(ok, 20));
    assert.equal(h.logs.events("server.request").at(-1)!.visit_id, null);
  } finally {
    await h.close();
  }
});

test("malformed JSON is BAD_REQUEST, not a server error", async () => {
  const h = await harness();
  try {
    const res = await fetch(`${h.base}/v1/auth/code/send`, { method: "POST", headers: { "content-type": "application/json" }, body: "{oops" });
    assert.equal(res.status, 400);
    assert.equal(((await res.json()) as { error: { code: string } }).error.code, "BAD_REQUEST");
  } finally {
    await h.close();
  }
});

test("request paths that never matched a route are logged as templates (no ids)", () => {
  assert.equal(templatePath("/v1/visits/V20261218-K7Q2M9XA/verify?x=1"), "/v1/visits/:visitId/verify");
  assert.equal(templatePath("/v1/projects/0000000001/files/abc"), "/v1/projects/:projectNumber/files/abc");
  assert.equal(templatePath("/v1/_files/eyJhbGciOi.sig"), "/v1/_files/:token");
});

test("log context keeps error codes but drops anything else under `code`", () => {
  const lines: string[] = [];
  return import("../src/log.js").then(({ setLogSink }) => {
    setLogSink((l) => lines.push(l));
    log("info", "auth.denied", { code: "AUTH_CODE_INVALID" });
    log("info", "auth.denied", { code: "123456" });
    assert.equal(JSON.parse(lines[0]).code, "AUTH_CODE_INVALID");
    assert.equal(JSON.parse(lines[1]).code, undefined);
  });
});

test("config: on Render the service's own address is used when PUBLIC_BASE_URL is not set", () => {
  const onRender = loadConfig({ NODE_ENV: "development", RENDER_EXTERNAL_URL: "https://site-capture-test.onrender.com" });
  assert.equal(onRender.publicBaseUrl, "https://site-capture-test.onrender.com");
  const typed = loadConfig({ NODE_ENV: "development", PUBLIC_BASE_URL: "https://typed.example.invalid/", RENDER_EXTERNAL_URL: "https://x.onrender.com" });
  assert.equal(typed.publicBaseUrl, "https://typed.example.invalid", "a typed address wins");
});

test("config: defaults for dev, strict for production, engineers validated", () => {
  const dev = loadConfig({ NODE_ENV: "development", HOST: "0.0.0.0", PORT: "8080", PUBLIC_BASE_URL: "http://192.168.1.20:8080/" });
  assert.equal(dev.host, "0.0.0.0");
  assert.equal(dev.publicBaseUrl, "http://192.168.1.20:8080");
  assert.equal(dev.hubAuthMode, "standin");
  assert.equal(dev.storageMode, "local");
  assert.match(dev.devSigninCode, /^[0-9]{6}$/);
  assert.throws(() => loadConfig({ NODE_ENV: "production" }), /SESSION_SECRET/);
  assert.throws(() => loadConfig({ NODE_ENV: "production", SESSION_SECRET: "x".repeat(40) }), /ENGINEERS/);
  assert.throws(() => loadConfig({ NODE_ENV: "development", HUB_MODE: "http" }), /HUB_BASE_URL/);
  assert.throws(() => loadConfig({ NODE_ENV: "development", STORAGE_MODE: "gcs" }), /CAPTURE_BUCKET/);
  assert.throws(() => loadConfig({ NODE_ENV: "development", SESSION_SECRET: "short" }), /32/);
  // Fail closed: no NODE_ENV is production.
  assert.throws(() => loadConfig({}), /SESSION_SECRET/);
  assert.throws(() => parseEngineers('[{"email":"a@b.example","engineer_id":"bad","name":"X"}]'), /engineer_id/);
  assert.deepEqual(parseEngineers('[{"email":" A@B.example ","engineer_id":"ENG-0001","name":"X"}]')[0].email, "a@b.example");
});

test("lines logged deep inside a request (services) carry its request_id, visit id and app version", async () => {
  const h = await harness();
  try {
    const s = await h.signIn();
    const r = await h.req("POST", "/v1/visits", {
      token: s.access_token,
      headers: { "X-App-Version": "0.1.0" },
      body: { visit_id: "V20261218-K7Q2M9XA", project_number: "0000000001", files_total: 1, replaces: null },
    });
    assert.equal(r.status, 201);
    const line = h.logs.events("upload.visit_registered")[0];
    assert.equal(line.request_id, r.headers.get("x-request-id"));
    assert.equal(line.app_version, "0.1.0");
    assert.equal(line.engineer_id, "ENG-0007");
    assert.equal(line.visit_id, "V20261218-K7Q2M9XA");
  } finally {
    await h.close();
  }
});
