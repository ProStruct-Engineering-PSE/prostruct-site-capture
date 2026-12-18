// "Sign in with Google" (docs/GOOGLE_SIGNIN.md) with a fake Google, a fake Firebase and a fake Hub. Everything here is
// made up: example.invalid emails, fake client id, fake keys and tokens.
import assert from "node:assert/strict";
import { test } from "node:test";
import { GoogleSignIn, googleAppConfig, googleRedirect, jwtClaims, type GoogleConfig } from "../src/auth/google.js";
import { loadConfig } from "../src/config.js";
import { HubHttpClient } from "../src/hub/http.js";
import type { HubAuth, HubTokens } from "../src/hub/types.js";
import { HubUnavailableError } from "../src/hub/types.js";
import { harness } from "./helpers.js";

const CP = "jane.doe@example.invalid";
const CP_HUB_ID = "58734311753";
const STRANGER = "not.a.cp@example.invalid";
const CLIENT = "123456789012-abcdefghijklmnop.apps.googleusercontent.com";
const FB_KEY = "fake-firebase-web-key-not-real";
const GCFG: GoogleConfig = { iosClientId: CLIENT, firebaseApiKey: FB_KEY };
const VERIFIER = "v".repeat(43);
const GOOD_CODE = "4/fake-google-code";
const NOW = Date.parse("2026-12-18T19:00:00Z");

function idToken(claims: Record<string, unknown>): string {
  const b = (o: unknown) => Buffer.from(JSON.stringify(o)).toString("base64url");
  return `${b({ alg: "RS256" })}.${b({ iss: "https://accounts.google.com", aud: CLIENT, exp: NOW / 1000 + 3600, email_verified: true, ...claims })}.sig`;
}

/** Fake Google token endpoint + Firebase signInWithIdp. Records which steps ran. */
class FakeGoogle {
  steps: string[] = [];
  googleEmail = CP;
  claims: Record<string, unknown> = {};
  down: "" | "google" | "firebase" = "";
  bodies: string[] = [];
  fetch = (async (url: string | URL, init?: RequestInit) => {
    const u = String(url);
    this.bodies.push(String(init?.body ?? ""));
    if (u.startsWith("https://oauth2.googleapis.com/token")) {
      this.steps.push("google");
      if (this.down === "google") throw new TypeError("fetch failed");
      const form = new URLSearchParams(String(init?.body));
      if (form.get("code") !== GOOD_CODE || form.get("code_verifier") !== VERIFIER || form.get("client_id") !== CLIENT) {
        return Response.json({ error: "invalid_grant" }, { status: 400 });
      }
      assert.equal(form.get("redirect_uri"), googleRedirect(CLIENT).redirectUri);
      return Response.json({ id_token: idToken({ email: this.googleEmail, ...this.claims }), access_token: "fake-google-access" });
    }
    if (u.startsWith("https://identitytoolkit.googleapis.com/v1/accounts:signInWithIdp?key=")) {
      this.steps.push("firebase");
      if (this.down === "firebase") return new Response("x", { status: 503 });
      const body = JSON.parse(String(init?.body)) as { postBody: string };
      const gid = new URLSearchParams(body.postBody).get("id_token")!;
      return Response.json({ idToken: `fb-${jwtClaims(gid)!.email}`, email: jwtClaims(gid)!.email, localId: "fb-uid" });
    }
    throw new Error(`unexpected ${u}`);
  }) as typeof fetch;
  signIn = () => new GoogleSignIn(GCFG, this.fetch, 1000, () => NOW);
}

/** Fake Hub: CP list, Google Workspace detection, Firebase token check. */
class FakeHub implements HubAuth {
  readonly standIn = null;
  calls: string[] = [];
  cps = new Set([CP]);
  google = new Set([CP, STRANGER]);
  cpDown = false;
  async isCp(email: string) {
    this.calls.push(`isCp ${email}`);
    if (this.cpDown) throw new HubUnavailableError("down");
    return this.cps.has(email);
  }
  async sendCode(email: string) {
    this.calls.push(`send ${email}`);
  }
  async verifyCode(): Promise<HubTokens | null> {
    return null;
  }
  async me(token: string) {
    const email = token.replace("hub-access-", "");
    return { userId: CP_HUB_ID, email };
  }
  async refresh() {
    return null;
  }
  async emailProvider(email: string): Promise<"google" | "code"> {
    return this.google.has(email) ? "google" : "code";
  }
  async verifyFirebase(fbToken: string) {
    this.calls.push(`verifyFirebase`);
    const email = fbToken.replace("fb-", "");
    return { accessToken: `hub-access-${email}`, refreshToken: `hub-refresh-${email}` };
  }
}

const cfg = { engineerAccess: "hub_cp" as const, engineers: [], google: GCFG };
const signIn = (h: Awaited<ReturnType<typeof harness>>, email: string, code = GOOD_CODE, verifier = VERIFIER) =>
  h.req("POST", "/v1/auth/google", { body: { email, code, code_verifier: verifier, device_id: "dev-1" } });

test("google: the app is told to use Google for a Google email, and gets what it needs to open Google's page", async () => {
  const g = new FakeGoogle();
  const hub = new FakeHub();
  const h = await harness({ hubAuth: hub, config: cfg, google: g.signIn() });
  try {
    const r = await h.req("POST", "/v1/auth/method", { body: { email: CP } });
    assert.equal(r.status, 200);
    assert.deepEqual(r.json, {
      method: "google",
      google: {
        client_id: CLIENT,
        auth_url: "https://accounts.google.com/o/oauth2/v2/auth",
        redirect_uri: "com.googleusercontent.apps.123456789012-abcdefghijklmnop:/oauth2redirect",
        callback_scheme: "com.googleusercontent.apps.123456789012-abcdefghijklmnop",
      },
    });
    assert.ok(!JSON.stringify(r.json).includes(FB_KEY), "the Firebase key never goes to the app");
    assert.deepEqual((await h.req("POST", "/v1/auth/method", { body: { email: "someone@outlook.example.invalid" } })).json, { method: "code" });
    assert.deepEqual(hub.calls, [], "asking how to sign in checks nothing about the person and sends no email");
  } finally {
    await h.close();
  }
});

test("google: without the settings (or with the stand-in Hub), every email uses the email code", async () => {
  const h = await harness({ hubAuth: new FakeHub(), config: { ...cfg, google: null } });
  try {
    assert.deepEqual((await h.req("POST", "/v1/auth/method", { body: { email: CP } })).json, { method: "code" });
    const r = await signIn(h, CP);
    assert.equal(r.status, 403);
    assert.equal(r.json.error.code, "AUTH_NOT_ALLOWED");
  } finally {
    await h.close();
  }
  const s = await harness({ config: { google: GCFG } }); // stand-in Hub sign-in
  try {
    assert.deepEqual((await s.req("POST", "/v1/auth/method", { body: { email: CP } })).json, { method: "code" });
  } finally {
    await s.close();
  }
});

test("google: a Hub CP signs in with Google, gets the same engineer as with a code, and no email is sent", async () => {
  const g = new FakeGoogle();
  const hub = new FakeHub();
  const h = await harness({ hubAuth: hub, config: cfg, google: g.signIn() });
  try {
    const r = await signIn(h, CP);
    assert.equal(r.status, 200, JSON.stringify(r.json));
    assert.equal(r.json.engineer.engineer_id, `ENG-${CP_HUB_ID}`);
    assert.equal(typeof r.json.access_token, "string");
    assert.deepEqual(g.steps, ["google", "firebase"]);
    assert.deepEqual(hub.calls, [`isCp ${CP}`, "verifyFirebase"], "CP check before Firebase and Hub; no email code sent");
    const projects = await h.req("GET", "/v1/projects", { token: r.json.access_token });
    assert.equal(projects.status, 200);
    const signedIn = h.logs.events("auth.signed_in");
    assert.equal(signedIn.at(-1)!.method, "google");
    const all = h.logs.raw.join("\n");
    // Not the bare "fb-": random request IDs (UUIDs) can contain it by chance. The Firebase token is `fb-<email>`,
    // so checking the email and the Firebase user ID covers it.
    for (const secret of [GOOD_CODE, VERIFIER, FB_KEY, "fb-uid", `fb-${CP}`, "hub-access-", CP]) assert.ok(!all.includes(secret), `${secret} must not be logged`);
  } finally {
    await h.close();
  }
});

test("google: the wrong Google account is refused before Firebase or Hub are asked", async () => {
  const g = new FakeGoogle();
  g.googleEmail = "someone.else@example.invalid";
  const hub = new FakeHub();
  const h = await harness({ hubAuth: hub, config: cfg, google: g.signIn() });
  try {
    const r = await signIn(h, CP);
    assert.equal(r.status, 403);
    assert.equal(r.json.error.code, "AUTH_NOT_ALLOWED");
    assert.deepEqual(r.json.error.details, ["google_email_mismatch"]);
    assert.deepEqual(g.steps, ["google"]);
    assert.deepEqual(hub.calls, []);
  } finally {
    await h.close();
  }
});

test("google: someone who is not a Hub CP is refused; Firebase and Hub's check never see them", async () => {
  const g = new FakeGoogle();
  g.googleEmail = STRANGER;
  const hub = new FakeHub();
  const h = await harness({ hubAuth: hub, config: cfg, google: g.signIn() });
  try {
    const r = await signIn(h, STRANGER);
    assert.equal(r.status, 403);
    assert.equal(r.json.error.code, "AUTH_NOT_ALLOWED");
    assert.deepEqual(g.steps, ["google"], "Firebase would create a user for them");
    assert.deepEqual(hub.calls, [`isCp ${STRANGER}`], "Hub's auth/verify can create a HubSpot contact");
  } finally {
    await h.close();
  }
});

test("google: an unverified Google email, a refused code or a token for another app are refused", async () => {
  const g = new FakeGoogle();
  const hub = new FakeHub();
  const h = await harness({ hubAuth: hub, config: cfg, google: g.signIn() });
  try {
    assert.equal((await signIn(h, CP, "4/wrong")).json.error.code, "AUTH_CODE_INVALID");
    g.claims = { email_verified: false };
    assert.equal((await signIn(h, CP)).json.error.code, "AUTH_NOT_ALLOWED");
    g.claims = { aud: "999-other.apps.googleusercontent.com" };
    assert.equal((await signIn(h, CP)).json.error.code, "AUTH_CODE_INVALID");
    g.claims = { exp: NOW / 1000 - 10 };
    assert.equal((await signIn(h, CP)).json.error.code, "AUTH_CODE_INVALID");
    g.claims = { iss: "https://evil.example.invalid" };
    assert.equal((await signIn(h, CP)).json.error.code, "AUTH_CODE_INVALID");
    assert.equal(hub.calls.length, 0);
  } finally {
    await h.close();
  }
});

test("google: Google, Firebase or Hub down -> 'try again' (HUB_UNAVAILABLE), and the try is not counted", async () => {
  const g = new FakeGoogle();
  const hub = new FakeHub();
  const h = await harness({ hubAuth: hub, config: cfg, google: g.signIn() });
  try {
    g.down = "google";
    for (let i = 0; i < 12; i++) assert.equal((await signIn(h, CP)).json.error.code, "HUB_UNAVAILABLE");
    g.down = "firebase";
    assert.equal((await signIn(h, CP)).json.error.code, "HUB_UNAVAILABLE");
    g.down = "";
    hub.cpDown = true;
    assert.equal((await signIn(h, CP)).json.error.code, "HUB_UNAVAILABLE");
    hub.cpDown = false;
    assert.equal((await signIn(h, CP)).status, 200, "12+ outages did not use up the 10 tries");
  } finally {
    await h.close();
  }
});

test("google: bad requests are refused before anyone is asked", async () => {
  const g = new FakeGoogle();
  const h = await harness({ hubAuth: new FakeHub(), config: cfg, google: g.signIn() });
  try {
    assert.equal((await signIn(h, CP, GOOD_CODE, "short")).status, 400);
    assert.equal((await signIn(h, CP, "")).status, 400);
    assert.equal((await h.req("POST", "/v1/auth/google", { body: { email: CP, code: GOOD_CODE, code_verifier: VERIFIER } })).status, 400);
    assert.equal((await h.req("POST", "/v1/auth/method", { body: { email: "nope" } })).status, 400);
    assert.deepEqual(g.steps, []);
  } finally {
    await h.close();
  }
});

test("google: Hub client asks Hub's email check and Google token check, and reads their answers safely", async () => {
  const seen: string[] = [];
  let detect: unknown = { success: true, data: { provider: "Google Workspace", forceOtp: false } };
  let verify: { status: number; body: unknown } = { status: 200, body: { valid: true, accessToken: "a", refreshToken: "r" } };
  const fakeFetch = (async (url: string | URL, init?: RequestInit) => {
    const path = new URL(String(url)).pathname;
    seen.push(`${init?.method} ${path} ${init?.body}`);
    if (path === "/v1/email/detect") return Response.json(detect);
    if (path === "/v1/cp/auth/verify") return Response.json(verify.body, { status: verify.status });
    throw new Error(path);
  }) as typeof fetch;
  const hub = new HubHttpClient("https://hub.example.invalid", 1000, fakeFetch);
  assert.equal(await hub.emailProvider("a@example.invalid"), "google");
  detect = { success: true, data: { provider: "Google Workspace", forceOtp: true } };
  assert.equal(await hub.emailProvider("a@example.invalid"), "code");
  detect = { success: true, data: { provider: "Microsoft 365" } };
  assert.equal(await hub.emailProvider("a@example.invalid"), "code");
  detect = "not json at all";
  assert.equal(await hub.emailProvider("a@example.invalid"), "code");
  assert.deepEqual(await hub.verifyFirebase("fb-token"), { accessToken: "a", refreshToken: "r" });
  assert.equal(seen.at(-1), 'POST /v1/cp/auth/verify {"idToken":"fb-token"}', "only idToken: Delivery Hub's CP behaviour");
  verify = { status: 403, body: { error: "Access denied" } };
  assert.equal(await hub.verifyFirebase("fb-token"), null);
  verify = { status: 200, body: { valid: false } };
  assert.equal(await hub.verifyFirebase("fb-token"), null);
  verify = { status: 502, body: {} };
  await assert.rejects(hub.verifyFirebase("fb-token"), HubUnavailableError);
});

test("google: the redirect comes from the client id, and the Firebase key goes only to Firebase", async () => {
  assert.deepEqual(googleRedirect(CLIENT), {
    callbackScheme: "com.googleusercontent.apps.123456789012-abcdefghijklmnop",
    redirectUri: "com.googleusercontent.apps.123456789012-abcdefghijklmnop:/oauth2redirect",
  });
  assert.equal(googleAppConfig(GCFG).client_id, CLIENT);
  const g = new FakeGoogle();
  const s = g.signIn();
  const t = await s.exchangeCode(GOOD_CODE, VERIFIER);
  assert.equal(t!.email, CP);
  assert.ok(!g.bodies[0]!.includes(FB_KEY));
  assert.deepEqual(await s.firebaseIdToken(t!.idToken), { idToken: `fb-${CP}`, email: CP });
});

test("config: Google sign-in needs both settings, a real client id, and the real Hub sign-in", () => {
  const base = { NODE_ENV: "development", HUB_AUTH_MODE: "http", HUB_MODE: "http", HUB_BASE_URL: "https://hub.example.invalid" };
  assert.equal(loadConfig(base).google, null);
  assert.deepEqual(loadConfig({ ...base, GOOGLE_IOS_CLIENT_ID: CLIENT, FIREBASE_WEB_API_KEY: FB_KEY }).google, GCFG);
  assert.throws(() => loadConfig({ ...base, GOOGLE_IOS_CLIENT_ID: CLIENT }), /set together/);
  assert.throws(() => loadConfig({ ...base, GOOGLE_IOS_CLIENT_ID: "nope", FIREBASE_WEB_API_KEY: FB_KEY }), /must look like/);
  assert.throws(() => loadConfig({ NODE_ENV: "development", GOOGLE_IOS_CLIENT_ID: CLIENT, FIREBASE_WEB_API_KEY: FB_KEY }), /HUB_AUTH_MODE=http/);
});
