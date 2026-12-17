// D-02: sign-in relay with allow-list, our own sessions, rotating refresh with reuse detection, rate limits.
import assert from "node:assert/strict";
import { test } from "node:test";
import { signJwt, verifyJwt } from "../src/auth/jwt.js";
import { HubHttpClient } from "../src/hub/http.js";
import type { HubAuth, HubTokens } from "../src/hub/types.js";
import { HubUnavailableError } from "../src/hub/types.js";
import { SEND_PER_EMAIL, VERIFY_PER_EMAIL } from "../src/routes/auth.js";
import { ENG1, ENG2, harness } from "./helpers.js";

/** A Hub auth fake that records which emails reached "Hub". */
class RecordingHubAuth implements HubAuth {
  readonly standIn = null;
  sent: string[] = [];
  verified: string[] = [];
  down = false;
  meEmail: string | null = null;
  cpChecks = 0;
  async isCp(_email: string) {
    this.cpChecks++; // allow_list mode (these tests) never asks
    return true;
  }
  async sendCode(email: string) {
    if (this.down) throw new HubUnavailableError("down");
    this.sent.push(email);
  }
  async verifyCode(email: string, code: string): Promise<HubTokens | null> {
    if (this.down) throw new HubUnavailableError("down");
    this.verified.push(email);
    return code === "135790" ? { accessToken: `hub-access-${email}`, refreshToken: "hub-refresh", hubUserId: "" } : null;
  }
  async me(token: string) {
    return { userId: "12345", email: this.meEmail ?? token.replace("hub-access-", "") };
  }
  async refresh() {
    return null;
  }
}

test("code/send answers 202 for allow-listed and unknown emails alike; only allow-listed emails reach Hub", async () => {
  const hubAuth = new RecordingHubAuth();
  const h = await harness({ hubAuth });
  try {
    const a = await h.req("POST", "/v1/auth/code/send", { body: { email: "  Eng.One@Example.Invalid " } });
    const b = await h.req("POST", "/v1/auth/code/send", { body: { email: "stranger@example.invalid" } });
    assert.equal(a.status, 202);
    assert.equal(b.status, 202);
    assert.deepEqual(a.json, b.json);
    assert.deepEqual(hubAuth.sent, [ENG1]);
    assert.equal(hubAuth.cpChecks, 0, "allow_list mode never asks Hub whether an email is a CP");
    hubAuth.down = true;
    const c = await h.req("POST", "/v1/auth/code/send", { body: { email: ENG1 } });
    assert.equal(c.status, 202, "Hub down still answers 202 (no probing)");
    assert.equal(h.logs.events("hub.unavailable").length, 1);
    assert.ok(!h.logs.raw.join("\n").includes("example.invalid"), "no email in logs");
  } finally {
    await h.close();
  }
});

test("code/send is rate limited per email and per address", async () => {
  const h = await harness();
  try {
    for (let i = 0; i < SEND_PER_EMAIL.limit; i++) assert.equal((await h.req("POST", "/v1/auth/code/send", { body: { email: ENG1 } })).status, 202);
    const r = await h.req("POST", "/v1/auth/code/send", { body: { email: ENG1 } });
    assert.equal(r.status, 429);
    assert.equal(r.json.error.code, "AUTH_RATE_LIMITED");
    // Other emails from the same address still work until the per-address limit.
    assert.equal((await h.req("POST", "/v1/auth/code/send", { body: { email: ENG2 } })).status, 202);
    let last = 0;
    for (let i = 0; i < 30; i++) last = (await h.req("POST", "/v1/auth/code/send", { body: { email: `x${i}@example.invalid` } })).status;
    assert.equal(last, 429, "per-address limit");
    h.clock.advance(SEND_PER_EMAIL.windowMs + 1000);
    assert.equal((await h.req("POST", "/v1/auth/code/send", { body: { email: ENG1 } })).status, 202, "window passes");
  } finally {
    await h.close();
  }
});

test("code/verify: unknown email is refused before Hub is called; wrong code 401; right code gives our session", async () => {
  const hubAuth = new RecordingHubAuth();
  const h = await harness({ hubAuth });
  try {
    const denied = await h.req("POST", "/v1/auth/code/verify", { body: { email: "stranger@example.invalid", code: "135790", device_id: "d" } });
    // Same answer as a wrong code (B6: the allow-list can't be probed).
    assert.equal(denied.status, 401);
    assert.equal(denied.json.error.code, "AUTH_CODE_INVALID");
    assert.deepEqual(hubAuth.verified, [], "Hub verify never called for an unknown email");
    assert.equal(hubAuth.cpChecks, 0, "allow_list mode: a Hub CP who is not on the list is refused without asking Hub");

    const wrong = await h.req("POST", "/v1/auth/code/verify", { body: { email: ENG1, code: "000000", device_id: "d" } });
    assert.equal(wrong.status, 401);
    assert.equal(wrong.json.error.code, "AUTH_CODE_INVALID");

    const ok = await h.req("POST", "/v1/auth/code/verify", { body: { email: ENG1, code: "135790", device_id: "d" } });
    assert.equal(ok.status, 200);
    assert.deepEqual(ok.json.engineer, { engineer_id: "ENG-0007", name: "Sample Engineer (fictional)" });
    assert.equal(new Date(ok.json.access_expires_at).getTime() - h.clock.now().getTime(), 3600_000);
    assert.equal(new Date(ok.json.refresh_expires_at).getTime() - h.clock.now().getTime(), 30 * 24 * 3600_000);
    assert.ok(Array.isArray(ok.json.standins_active));
    assert.ok(!JSON.stringify(ok.json).includes("hub-access"), "Hub tokens never leave the server");
    const all = h.logs.raw.join("\n");
    assert.ok(!all.includes("hub-access") && !all.includes("135790") && !all.includes(ENG1), "no tokens, codes or emails in logs");
    // Stored Hub tokens are encrypted.
    const stored = await h.store.read((d) => JSON.stringify(d.hubSessions));
    assert.ok(stored.includes("ENG-0007") && !stored.includes("hub-access"));
  } finally {
    await h.close();
  }
});

test("code/verify refuses when Hub's /auth/me names another email; Hub down -> HUB_UNAVAILABLE", async () => {
  const hubAuth = new RecordingHubAuth();
  const h = await harness({ hubAuth });
  try {
    hubAuth.meEmail = "someone.else@example.invalid";
    const r = await h.req("POST", "/v1/auth/code/verify", { body: { email: ENG1, code: "135790", device_id: "d" } });
    assert.equal(r.status, 403);
    assert.equal(r.json.error.code, "AUTH_NOT_ALLOWED");
    hubAuth.down = true;
    const d = await h.req("POST", "/v1/auth/code/verify", { body: { email: ENG1, code: "135790", device_id: "d" } });
    assert.equal(d.status, 503);
    assert.equal(d.json.error.code, "HUB_UNAVAILABLE");
  } finally {
    await h.close();
  }
});

test("code/verify: too many wrong codes for one email -> AUTH_RATE_LIMITED", async () => {
  const h = await harness();
  try {
    for (let i = 0; i < VERIFY_PER_EMAIL.limit; i++) {
      assert.equal((await h.req("POST", "/v1/auth/code/verify", { body: { email: ENG1, code: "000001", device_id: "d" } })).status, 401);
    }
    const r = await h.req("POST", "/v1/auth/code/verify", { body: { email: ENG1, code: h.config.devSigninCode, device_id: "d" } });
    assert.equal(r.status, 429);
    assert.equal(r.json.error.code, "AUTH_RATE_LIMITED");
  } finally {
    await h.close();
  }
});

test("STAND-IN hub_auth: dev code signs in allow-listed engineers only", async () => {
  const h = await harness();
  try {
    const s = await h.signIn(ENG2);
    assert.equal(s.engineer && (s.engineer as { engineer_id: string }).engineer_id, "ENG-0008");
    assert.ok((s.standins_active as string[]).includes("hub_auth"));
    assert.equal(h.logs.events("auth.signed_in").at(-1)!.standin, "hub_auth");
  } finally {
    await h.close();
  }
});

test("session middleware: missing, bad, expired tokens -> AUTH_SESSION_EXPIRED; good token passes", async () => {
  const h = await harness();
  try {
    const s = await h.signIn();
    assert.equal((await h.req("GET", "/v1/projects")).json.error.code, "AUTH_SESSION_EXPIRED");
    assert.equal((await h.req("GET", "/v1/projects", { token: s.access_token + "x" })).status, 401);
    assert.equal((await h.req("GET", "/v1/projects", { token: s.access_token })).status, 200);
    h.clock.advance(3600_000);
    const expired = await h.req("GET", "/v1/projects", { token: s.access_token });
    assert.equal(expired.status, 401);
    assert.equal(expired.json.error.code, "AUTH_SESSION_EXPIRED");
  } finally {
    await h.close();
  }
});

test("refresh rotates; reusing an old refresh token revokes the whole family", async () => {
  const h = await harness();
  try {
    const s1 = await h.signIn();
    const r1 = await h.req("POST", "/v1/auth/refresh", { body: { refresh_token: s1.refresh_token } });
    assert.equal(r1.status, 200);
    assert.notEqual(r1.json.refresh_token, s1.refresh_token);
    assert.equal((await h.req("GET", "/v1/projects", { token: r1.json.access_token })).status, 200);
    // The old token again = theft signal.
    const reuse = await h.req("POST", "/v1/auth/refresh", { body: { refresh_token: s1.refresh_token } });
    assert.equal(reuse.status, 401);
    assert.equal(reuse.json.error.code, "AUTH_SESSION_EXPIRED");
    // The whole family is gone: the newest refresh token and the access token stop working.
    assert.equal((await h.req("POST", "/v1/auth/refresh", { body: { refresh_token: r1.json.refresh_token } })).status, 401);
    assert.equal((await h.req("GET", "/v1/projects", { token: r1.json.access_token })).status, 401);
    // Another device's family is untouched.
    const other = await h.signIn();
    assert.equal((await h.req("POST", "/v1/auth/refresh", { body: { refresh_token: other.refresh_token } })).status, 200);
    // Stored hashed, never as given.
    const keys = await h.store.read((d) => Object.keys(d.refreshTokens));
    assert.ok(!keys.includes(other.refresh_token));
  } finally {
    await h.close();
  }
});

test("refresh token expires after 30 days", async () => {
  const h = await harness();
  try {
    const s = await h.signIn();
    h.clock.advance(30 * 24 * 3600_000 + 1000);
    const r = await h.req("POST", "/v1/auth/refresh", { body: { refresh_token: s.refresh_token } });
    assert.equal(r.status, 401);
    assert.equal(h.logs.events("auth.session_expired").at(-1)!.reason, "expired");
  } finally {
    await h.close();
  }
});

test("jwt: HS256 only, signature and expiry checked", () => {
  const key = Buffer.from("k".repeat(32));
  const t = signJwt({ sub: "ENG-0007", fam: "f", iat: 100, exp: 200, typ: "access" }, key);
  assert.equal(verifyJwt(t, key, 150)?.sub, "ENG-0007");
  assert.equal(verifyJwt(t, key, 200), null);
  assert.equal(verifyJwt(t, Buffer.from("x".repeat(32)), 150), null);
  const [, p, s] = t.split(".");
  const none = `${Buffer.from('{"alg":"none"}').toString("base64url")}.${p}.${s}`;
  assert.equal(verifyJwt(none, key, 150), null);
});

test("HubHttpClient sign-in calls: otp/send, otp/verify, auth/me, auth/refresh with the right shapes", async () => {
  const calls: { url: string; method: string; body: unknown; auth: string | null }[] = [];
  const fake = (async (url: string | URL, init?: RequestInit) => {
    const u = String(url);
    const headers = new Headers(init?.headers);
    calls.push({ url: u, method: init?.method ?? "GET", body: init?.body ? JSON.parse(String(init.body)) : null, auth: headers.get("authorization") });
    if (u.endsWith("/v1/cp/otp/send")) return Response.json({ success: true }, { status: 200 });
    if (u.endsWith("/v1/cp/otp/verify")) {
      const b = JSON.parse(String(init?.body)) as { otp: string };
      return b.otp === "111111"
        ? Response.json({ success: true, data: { userId: "987", email: "x@example.invalid", accessToken: "A", refreshToken: "R" } })
        : Response.json({ success: false }, { status: 401 });
    }
    if (u.endsWith("/v1/cp/auth/me")) return Response.json({ userId: "987", email: "X@example.invalid" });
    if (u.endsWith("/v1/cp/auth/refresh")) return Response.json({ accessToken: "A2", refreshToken: "R2" });
    return new Response("no", { status: 404 });
  }) as typeof fetch;
  const c = new HubHttpClient("https://hub.example.invalid", 1000, fake);
  await c.sendCode("x@example.invalid");
  assert.equal(await c.verifyCode("x@example.invalid", "222222"), null);
  assert.deepEqual(await c.verifyCode("x@example.invalid", "111111"), { accessToken: "A", refreshToken: "R", hubUserId: "987" });
  assert.deepEqual(await c.me("A"), { userId: "987", email: "x@example.invalid" });
  assert.deepEqual(await c.refresh("R"), { accessToken: "A2", refreshToken: "R2" });
  assert.deepEqual(calls[0], { url: "https://hub.example.invalid/v1/cp/otp/send", method: "POST", body: { email: "x@example.invalid" }, auth: null });
  assert.deepEqual(calls[1].body, { email: "x@example.invalid", otp: "222222" });
  assert.equal(calls[3].auth, "Bearer A");
  assert.deepEqual(calls[4].body, { refreshToken: "R" });
});
