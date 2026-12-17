// ENGINEER_ACCESS=hub_cp: any Hub CP signs in (Hub POST /v1/cp/verify), sees the projects Hub associates with them,
// and loses access when Hub stops calling them a CP. Everything here is made up (example.invalid emails, fake ids).
import assert from "node:assert/strict";
import { mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { test } from "node:test";
import { cpEngineer, engineerIdFromHubUser, nameFromEmail } from "../src/auth/engineers.js";
import { SessionService } from "../src/auth/sessions.js";
import { FakeClock } from "../src/clock.js";
import { loadConfig, testConfig } from "../src/config.js";
import { HubHttpClient } from "../src/hub/http.js";
import { StandInHubAuth } from "../src/hub/standin.js";
import type { HubAuth, HubTokens } from "../src/hub/types.js";
import { HubUnavailableError } from "../src/hub/types.js";
import { SEND_PER_EMAIL, VERIFY_PER_EMAIL } from "../src/routes/auth.js";
import { JsonFileStore, MemoryStore } from "../src/store.js";
import { harness } from "./helpers.js";

const CODE = "135790";
const CP = "jane.doe@example.invalid"; // made up
const CP_HUB_ID = "58734311753"; // made-up HubSpot contact id
const STRANGER = "not.a.cp@example.invalid";
const OFFICE = "office.person@example.invalid";

/** Fake Hub sign-in: which emails are CPs, and a record of every call (emails stay in test memory only). */
class FakeCpHub implements HubAuth {
  readonly standIn = null;
  cps = new Set<string>([CP]);
  ids = new Map<string, string>([[CP, CP_HUB_ID]]);
  calls: string[] = [];
  cpDown = false;
  /** When set, isCp waits for this before answering (to show the send answer does not wait for Hub). */
  gate: Promise<void> | null = null;
  async isCp(email: string) {
    this.calls.push(`isCp ${email}`);
    if (this.gate) await this.gate;
    if (this.cpDown) throw new HubUnavailableError("down");
    return this.cps.has(email);
  }
  async sendCode(email: string) {
    this.calls.push(`send ${email}`);
  }
  async verifyCode(email: string, code: string): Promise<HubTokens | null> {
    this.calls.push(`verify ${email}`);
    return code === CODE ? { accessToken: `hub-access-${email}`, refreshToken: `hub-refresh-${email}`, hubUserId: "" } : null;
  }
  async me(token: string) {
    const email = token.replace("hub-access-", "");
    return { userId: this.ids.get(email) ?? "1000001", email };
  }
  async refresh() {
    return null;
  }
  otpCallsFor(email: string) {
    return this.calls.filter((c) => (c.startsWith("send ") || c.startsWith("verify ")) && c.endsWith(` ${email}`));
  }
}

const hubCpConfig = { engineerAccess: "hub_cp" as const, engineers: [{ email: OFFICE, engineer_id: "ENG-0101", name: "Office Person (fictional)" }] };
const tick = () => new Promise((r) => setTimeout(r, 20));
const verify = (h: Awaited<ReturnType<typeof harness>>, email: string, code = CODE) =>
  h.req("POST", "/v1/auth/code/verify", { body: { email, code, device_id: "dev-1" } });

test("names and engineer ids for Hub CPs", () => {
  assert.equal(nameFromEmail("jane.doe@example.invalid"), "Jane Doe");
  assert.equal(nameFromEmail("j_smith-jones+site@example.invalid"), "J Smith Jones");
  assert.equal(nameFromEmail("ALEX@example.invalid"), "Alex");
  assert.equal(nameFromEmail("..@example.invalid"), "Engineer");
  assert.equal(engineerIdFromHubUser("58734311753"), "ENG-58734311753");
  for (const bad of ["", "12", "abc", "someone@example.invalid", "12 34", "../1234"]) assert.equal(engineerIdFromHubUser(bad), null, bad);
  assert.deepEqual(cpEngineer(CP, CP_HUB_ID), { engineer_id: "ENG-58734311753", email: CP, name: "Jane Doe" });
});

test("hub_cp: a Hub CP signs in automatically; engineer_id from the Hub user id; remembered; projects open", async () => {
  const hubAuth = new FakeCpHub();
  const h = await harness({ hubAuth, config: hubCpConfig });
  try {
    assert.equal((await h.req("POST", "/v1/auth/code/send", { body: { email: CP } })).status, 202);
    await tick();
    assert.deepEqual(hubAuth.calls, [`isCp ${CP}`, `send ${CP}`]);
    const ok = await verify(h, CP);
    assert.equal(ok.status, 200, JSON.stringify(ok.json));
    assert.deepEqual(ok.json.engineer, { engineer_id: "ENG-58734311753", name: "Jane Doe" });
    const rec = await h.store.read((d) => d.engineers["ENG-58734311753"]);
    assert.equal(rec.email, CP);
    assert.equal(rec.hub_user_id, CP_HUB_ID);
    assert.equal(rec.first_seen_at, h.clock.now().toISOString());
    // The session works on the rest of the API (sessions find the remembered engineer).
    const list = await h.req("GET", "/v1/projects", { token: ok.json.access_token });
    assert.equal(list.status, 200);
    // Downloads (no session, engineer from the signed URL) find the remembered engineer too.
    const detail = await h.req("GET", "/v1/projects/0000000001", { token: ok.json.access_token });
    const u = await h.req("GET", `/v1/projects/0000000001/files/${detail.json.files[0].file_id}`, { token: ok.json.access_token });
    assert.equal((await fetch(u.json.url)).status, 200);
    const all = h.logs.raw.join("\n").toLowerCase();
    assert.ok(!all.includes("jane") && !all.includes("example.invalid") && !all.includes(CODE) && !all.includes("hub-access"), "no email, name, code or token in logs");
    assert.equal(h.logs.events("auth.signed_in").at(-1)!.access, "hub_cp");
  } finally {
    await h.close();
  }
});

test("hub_cp: a non-CP gets the wrong-code answer, counted the same; Hub's otp endpoints are never called for them", async () => {
  const hubAuth = new FakeCpHub();
  const h = await harness({ hubAuth, config: hubCpConfig });
  try {
    const a = await h.req("POST", "/v1/auth/code/send", { body: { email: STRANGER } });
    const b = await h.req("POST", "/v1/auth/code/send", { body: { email: CP } });
    assert.equal(a.status, 202);
    assert.deepEqual(a.json, b.json);
    await tick();
    const wrongForCp = await verify(h, CP, "000000");
    const stranger = await verify(h, STRANGER);
    assert.equal(stranger.status, wrongForCp.status);
    assert.equal(stranger.json.error.code, "AUTH_CODE_INVALID");
    const strip = (j: { error: Record<string, unknown> }) => ({ ...j.error, request_id: null });
    assert.deepEqual(strip(stranger.json), strip(wrongForCp.json), "same answer as a wrong code");
    assert.deepEqual(hubAuth.otpCallsFor(STRANGER), [], "otp/send and otp/verify never called for a non-CP");
    // Counted like wrong codes: the per-email limit applies.
    for (let i = 1; i < VERIFY_PER_EMAIL.limit; i++) assert.equal((await verify(h, STRANGER)).status, 401);
    const limited = await verify(h, STRANGER);
    assert.equal(limited.json.error.code, "AUTH_RATE_LIMITED");
    assert.ok(h.logs.events("auth.denied").some((l) => l.reason === "not_hub_cp" && l.step === "send"));
    assert.ok(!h.logs.raw.join("\n").includes("example.invalid"));
  } finally {
    await h.close();
  }
});

test("hub_cp: code/send answers at once with the same answer while Hub's CP check is still running", async () => {
  const hubAuth = new FakeCpHub();
  let release!: () => void;
  hubAuth.gate = new Promise<void>((r) => (release = r));
  const h = await harness({ hubAuth, config: hubCpConfig });
  try {
    const [a, b] = await Promise.all([
      h.req("POST", "/v1/auth/code/send", { body: { email: STRANGER } }),
      h.req("POST", "/v1/auth/code/send", { body: { email: CP } }),
    ]);
    assert.equal(a.status, 202);
    assert.equal(b.status, 202);
    assert.deepEqual(a.json, b.json);
    assert.equal(hubAuth.calls.filter((c) => c.startsWith("send ")).length, 0, "answered before Hub's CP check finished");
    release();
    await tick();
    assert.deepEqual(hubAuth.calls.filter((c) => c.startsWith("send ")), [`send ${CP}`]);
    // Hub down during the CP check: still 202, a hub.unavailable line, no otp/send.
    hubAuth.gate = null;
    hubAuth.cpDown = true;
    assert.equal((await h.req("POST", "/v1/auth/code/send", { body: { email: "other.cp@example.invalid" } })).status, 202);
    await tick();
    assert.equal(h.logs.events("hub.unavailable").at(-1)!.step, "cp_verify");
    assert.equal(hubAuth.calls.filter((c) => c.startsWith("send ")).length, 1);
    // The per-email send limit still applies to everyone.
    for (let i = 1; i < SEND_PER_EMAIL.limit; i++) await h.req("POST", "/v1/auth/code/send", { body: { email: STRANGER } });
    assert.equal((await h.req("POST", "/v1/auth/code/send", { body: { email: STRANGER } })).status, 429);
  } finally {
    await h.close();
  }
});

test("hub_cp: Hub down at the CP check on verify -> HUB_UNAVAILABLE, and the attempt is given back", async () => {
  const hubAuth = new FakeCpHub();
  hubAuth.cpDown = true;
  const h = await harness({ hubAuth, config: hubCpConfig });
  try {
    for (let i = 0; i < VERIFY_PER_EMAIL.limit + 2; i++) assert.equal((await verify(h, CP)).json.error.code, "HUB_UNAVAILABLE");
    hubAuth.cpDown = false;
    assert.equal((await verify(h, CP)).status, 200);
    assert.deepEqual(hubAuth.otpCallsFor(CP), [`verify ${CP}`], "otp/verify only once Hub said CP");
  } finally {
    await h.close();
  }
});

test("hub_cp: a Hub user id that can't make an engineer_id is refused (AUTH_NOT_ALLOWED), as is one taken by the list", async () => {
  const hubAuth = new FakeCpHub();
  hubAuth.cps.add("admin.like@example.invalid");
  hubAuth.ids.set("admin.like@example.invalid", "admin.like@example.invalid"); // Hub can use the email as userId for admins
  hubAuth.cps.add("clash@example.invalid");
  hubAuth.ids.set("clash@example.invalid", "0101");
  const h = await harness({ hubAuth, config: hubCpConfig });
  try {
    const r = await verify(h, "admin.like@example.invalid");
    assert.equal(r.status, 403);
    assert.equal(r.json.error.code, "AUTH_NOT_ALLOWED");
    assert.ok(h.logs.events("auth.denied").some((l) => l.reason === "hub_user_id_not_usable"));
    const c = await verify(h, "clash@example.invalid");
    assert.equal(c.json.error.code, "AUTH_NOT_ALLOWED", "ENG-0101 belongs to someone on the list");
    assert.deepEqual(await h.store.read((d) => Object.keys(d.engineers)), []);
    assert.ok(!h.logs.raw.join("\n").includes("example.invalid"));
  } finally {
    await h.close();
  }
});

test("hub_cp: the optional list still signs in (office staff) without a CP check; its entry wins", async () => {
  const hubAuth = new FakeCpHub();
  const h = await harness({ hubAuth, config: hubCpConfig });
  try {
    await h.req("POST", "/v1/auth/code/send", { body: { email: OFFICE } });
    await tick();
    const ok = await verify(h, OFFICE);
    assert.deepEqual(ok.json.engineer, { engineer_id: "ENG-0101", name: "Office Person (fictional)" });
    assert.ok(!hubAuth.calls.some((c) => c.startsWith("isCp")), "listed people are not CP-checked");
    assert.deepEqual(await h.store.read((d) => Object.keys(d.engineers)), [], "list entries are not remembered");
    // ... nor on refresh.
    const r = await h.req("POST", "/v1/auth/refresh", { body: { refresh_token: ok.json.refresh_token } });
    assert.equal(r.status, 200);
    assert.ok(!hubAuth.calls.some((c) => c.startsWith("isCp")));
  } finally {
    await h.close();
  }
});

test("hub_cp refresh: re-checks Hub; Hub down -> allowed; no longer a CP -> every session of theirs ends", async () => {
  const hubAuth = new FakeCpHub();
  const h = await harness({ hubAuth, config: hubCpConfig });
  try {
    const first = (await verify(h, CP)).json;
    const other = (await h.req("POST", "/v1/auth/code/verify", { body: { email: CP, code: CODE, device_id: "dev-2" } })).json;
    h.clock.advance(3600_000);
    const r1 = await h.req("POST", "/v1/auth/refresh", { body: { refresh_token: first.refresh_token } });
    assert.equal(r1.status, 200);
    assert.equal(h.logs.events("auth.refresh").at(-1)!.hub_cp_check, "passed");
    assert.equal(await h.store.read((d) => d.engineers["ENG-58734311753"].last_seen_at), h.clock.now().toISOString());

    hubAuth.cpDown = true;
    const r2 = await h.req("POST", "/v1/auth/refresh", { body: { refresh_token: r1.json.refresh_token } });
    assert.equal(r2.status, 200, "engineers keep working while Hub is down");
    assert.equal(h.logs.events("hub.unavailable").at(-1)!.step, "refresh_cp_verify");

    hubAuth.cpDown = false;
    hubAuth.cps.delete(CP); // the CRM no longer has them on a project as a CP
    const r3 = await h.req("POST", "/v1/auth/refresh", { body: { refresh_token: r2.json.refresh_token } });
    assert.equal(r3.status, 401);
    assert.equal(r3.json.error.code, "AUTH_SESSION_EXPIRED");
    assert.ok(h.logs.events("auth.denied").some((l) => l.reason === "not_hub_cp_sessions_revoked"));
    // Both devices are out: access tokens and the other device's refresh token.
    assert.equal((await h.req("GET", "/v1/projects", { token: r2.json.access_token })).status, 401);
    assert.equal((await h.req("GET", "/v1/projects", { token: other.access_token })).status, 401);
    assert.equal((await h.req("POST", "/v1/auth/refresh", { body: { refresh_token: other.refresh_token } })).status, 401);
    assert.equal(await h.store.read((d) => d.hubSessions["ENG-58734311753"]), undefined, "their Hub tokens are dropped");
    // And they can't sign in again.
    assert.equal((await verify(h, CP)).json.error.code, "AUTH_CODE_INVALID");
    assert.ok(!h.logs.raw.join("\n").includes("example.invalid"));
  } finally {
    await h.close();
  }
});

test("hub_cp refresh: an unexpected error in the CP check does not use up the refresh token", async () => {
  const hubAuth = new FakeCpHub();
  const h = await harness({ hubAuth, config: hubCpConfig });
  try {
    const s = (await verify(h, CP)).json;
    const real = hubAuth.isCp.bind(hubAuth);
    hubAuth.isCp = async () => {
      throw new TypeError("bug");
    };
    assert.equal((await h.req("POST", "/v1/auth/refresh", { body: { refresh_token: s.refresh_token } })).status, 500);
    hubAuth.isCp = real;
    assert.equal((await h.req("POST", "/v1/auth/refresh", { body: { refresh_token: s.refresh_token } })).status, 200, "same token still works");
  } finally {
    await h.close();
  }
});

test("allow_list mode: remembered Hub CPs are not accepted; the list is the only way in", async () => {
  const store = new MemoryStore();
  const clock = new FakeClock("2026-12-18T19:00:00Z");
  const hubAuth = new FakeCpHub();
  await new SessionService(testConfig({ engineerAccess: "hub_cp" }), store, clock, hubAuth).rememberCp(cpEngineer(CP, CP_HUB_ID)!, CP_HUB_ID);
  const asHubCp = new SessionService(testConfig({ engineerAccess: "hub_cp" }), store, clock, hubAuth);
  const asList = new SessionService(testConfig({ engineerAccess: "allow_list" }), store, clock, hubAuth);
  assert.equal((await asHubCp.engineerById("ENG-58734311753"))?.name, "Jane Doe");
  assert.equal(await asList.engineerById("ENG-58734311753"), undefined);
  assert.equal((await asList.engineerById("ENG-0007"))?.engineer_id, "ENG-0007");
  // And through the API, allow_list never asks Hub.
  const h = await harness({ hubAuth });
  try {
    assert.equal((await verify(h, CP)).json.error.code, "AUTH_CODE_INVALID");
    assert.deepEqual(hubAuth.calls, []);
  } finally {
    await h.close();
  }
});

test("hub_cp: files are only read for a project in the CP's projects_v2 list; project found there, never via project/:id", async () => {
  const seen: string[] = [];
  const fake = (async (url: string | URL, init?: RequestInit) => {
    const u = String(url).replace("https://hub.example.invalid", "");
    seen.push(`${init?.method ?? "GET"} ${u}`);
    if (u === "/v1/cp/projects_v2") return Response.json({ success: true, data: [{ projectId: "1234567890", projectAddress: "1 Made Up Lane, Faketown, CA 90000", projectType: "ADU" }] });
    if (u.startsWith("/v1/cp/all-files/")) {
      return Response.json({ success: true, data: { files: [{ id: "f1", classification: "As-Builts", downloadUrl: "https://storage.googleapis.com/b/f1?sig=1", mimeType: "application/pdf", size: 3 }] } });
    }
    if (u.startsWith("/v1/cp/project/")) return Response.json({ success: false }, { status: 404 }); // must never be asked
    if (u.startsWith("/b/f1") || String(url).startsWith("https://storage.googleapis.com/b/f1")) return new Response("PDF", { headers: { "content-type": "application/pdf" } });
    return new Response("no", { status: 404 });
  }) as typeof fetch;
  const hub = new HubHttpClient("https://hub.example.invalid", 1000, fake);
  const h = await harness({ hub, hubAuth: new FakeCpHub(), config: hubCpConfig });
  try {
    const s = (await verify(h, CP)).json;
    const mine = await h.req("GET", "/v1/projects/1234567890", { token: s.access_token });
    assert.equal(mine.status, 200, "found in projects_v2 although Hub's project/:id would say 404");
    assert.equal(mine.json.files.length, 1);
    const url = await h.req("GET", "/v1/projects/1234567890/files/f1", { token: s.access_token });
    assert.equal(url.status, 200);
    assert.equal((await fetch(url.json.url)).status, 200);

    // Someone else's project: Hub's all-files would answer (it has no association check), so we must not ask it.
    assert.equal((await h.req("GET", "/v1/projects/9999999999", { token: s.access_token })).json.error.code, "HUB_PROJECT_NOT_FOUND");
    assert.equal((await h.req("GET", "/v1/projects/9999999999/files/f1", { token: s.access_token })).json.error.code, "HUB_FILE_UNAVAILABLE");
    assert.equal((await h.req("GET", "/v1/projects/9999999999/checklist?jobType=adu", { token: s.access_token })).json.error.code, "HUB_PROJECT_NOT_FOUND");
    const t = { accessToken: "hub-access-" + CP, refreshToken: "r", hubUserId: CP_HUB_ID };
    assert.deepEqual(await hub.listFiles(t, "9999999999"), []);
    assert.equal(await hub.openFile(t, "9999999999", "f1"), null);
    assert.ok(!seen.some((x) => x.includes("all-files/9999999999")), seen.join("\n"));
    assert.ok(!seen.some((x) => x.includes("/v1/cp/project/")), "project/:id never called");
  } finally {
    await h.close();
  }
});

test("HubHttpClient.isCp: POST /v1/cp/verify {email} without a token; yes/no; 5xx, timeouts and odd answers -> unavailable", async () => {
  const calls: { url: string; method: string; body: unknown; auth: string | null }[] = [];
  let answer: () => Response | Promise<Response> = () => Response.json({ success: true });
  const fake = (async (url: string | URL, init?: RequestInit) => {
    calls.push({ url: String(url), method: init?.method ?? "GET", body: init?.body ? JSON.parse(String(init.body)) : null, auth: new Headers(init?.headers).get("authorization") });
    return answer();
  }) as typeof fetch;
  const c = new HubHttpClient("https://hub.example.invalid", 1000, fake);
  assert.equal(await c.isCp(CP), true);
  assert.deepEqual(calls[0], { url: "https://hub.example.invalid/v1/cp/verify", method: "POST", body: { email: CP }, auth: null });
  answer = () => Response.json({ success: false });
  assert.equal(await c.isCp(CP), false);
  answer = () => Response.json({ success: false, message: "Invalid email address." }, { status: 400 });
  assert.equal(await c.isCp(CP), false);
  for (const bad of [
    () => Response.json({ success: false }, { status: 500 }),
    () => new Response("not json", { status: 200 }),
    () => Response.json({ ok: 1 }),
    () => new Response("no", { status: 404 }),
    () => Response.json({}, { status: 429 }),
    () => {
      throw new DOMException("timed out", "TimeoutError");
    },
  ]) {
    answer = bad;
    await assert.rejects(c.isCp(CP), HubUnavailableError);
  }
  // The stand-in counts only the dev allow-list emails as CPs.
  const s = new StandInHubAuth("246810", testConfig().engineers);
  assert.equal(await s.isCp("eng.one@example.invalid"), true);
  assert.equal(await s.isCp(CP), false);
});

test("config: ENGINEER_ACCESS defaults to hub_cp with the real Hub, allow_list otherwise; production needs no list in hub_cp", () => {
  assert.equal(loadConfig({ NODE_ENV: "test" }).engineerAccess, "allow_list");
  const real = loadConfig({ NODE_ENV: "test", HUB_AUTH_MODE: "http", HUB_BASE_URL: "https://hub.example.invalid" });
  assert.equal(real.engineerAccess, "hub_cp");
  assert.deepEqual(real.engineers, [], "no dev engineers when CPs come from the real Hub");
  assert.equal(loadConfig({ NODE_ENV: "test", HUB_AUTH_MODE: "http", HUB_BASE_URL: "https://hub.example.invalid", ENGINEER_ACCESS: "allow_list" }).engineerAccess, "allow_list");
  assert.throws(() => loadConfig({ NODE_ENV: "test", ENGINEER_ACCESS: "everyone" }), /ENGINEER_ACCESS must be one of: hub_cp, allow_list/);

  const secret = "s".repeat(40);
  const prod = {
    NODE_ENV: "production", SESSION_SECRET: secret, PUBLIC_BASE_URL: "https://capture.example.invalid",
    HUB_AUTH_MODE: "http", HUB_MODE: "http", HUB_BASE_URL: "https://hub.example.invalid",
    STORAGE_MODE: "gcs", CAPTURE_BUCKET: "prostruct-site-capture-prod",
    QUESTIONS_SOURCE: "http", QUESTIONS_URL_TEMPLATE: "https://plangen.example.invalid/p/{project_number}/site-questions",
    FABLE_MODE: "bedrock", ALERT_MODE: "smtp", SMTP_HOST: "smtp.example.invalid", SMTP_USER: "u", SMTP_PASSWORD: "p",
    ALERT_EMAIL_FROM: "a@example.invalid", ALERT_EMAIL_TO: "t@example.invalid",
  };
  const c = loadConfig(prod);
  assert.equal(c.engineerAccess, "hub_cp");
  assert.deepEqual(c.engineers, []);
  // An optional list of extra people, from a file.
  const dir = mkdtempSync(join(tmpdir(), "sc-eng-"));
  try {
    const file = join(dir, "engineers.json");
    writeFileSync(file, JSON.stringify([{ email: OFFICE, engineer_id: "ENG-0101", name: "Office Person (fictional)" }]));
    assert.equal(loadConfig({ ...prod, ENGINEERS_FILE: file }).engineers.length, 1);
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
  // allow_list in production still needs the list.
  assert.throws(() => loadConfig({ ...prod, ENGINEER_ACCESS: "allow_list" }), /ENGINEERS_FILE or ENGINEERS_JSON is required in production when ENGINEER_ACCESS=allow_list/);
});

test("store: data written before ENGINEER_ACCESS existed loads with no remembered engineers", () => {
  const dir = mkdtempSync(join(tmpdir(), "sc-store-"));
  try {
    const file = join(dir, "state.json");
    writeFileSync(file, JSON.stringify({ version: 1, visits: {}, refreshTokens: {}, families: {}, hubSessions: {}, alerts: { sent: {}, recent: [], digest: [], occurrences: {} }, appQueue: {} }));
    const s = new JsonFileStore(file);
    return s.read((d) => assert.deepEqual(d.engineers, {}));
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});
