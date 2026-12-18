// "Sign in with Google", the same way Delivery Hub does it (docs/GOOGLE_SIGNIN.md):
//   1. The app opens Google's sign-in page (OAuth with PKCE, Google's iOS client of the Hub's Firebase project) and
//      sends us the one-time code it gets back.
//   2. We swap that code at Google for an ID token. It comes straight from Google over https, so its claims can be read
//      without checking the signature (OpenID Connect Core 3.1.3.7); we still check the audience, issuer and expiry.
//   3. Firebase (the Hub's project, pse-affiliate-dashboard) turns the Google ID token into a Firebase ID token: what
//      Delivery Hub's popup produces.
//   4. Hub's POST /v1/cp/auth/verify takes that token and gives Hub tokens (routes/auth.ts).
// Neither the code, the tokens nor the Firebase key are ever logged. Errors carry the step name only.
import type { FetchFn } from "../hub/http.js";

export interface GoogleConfig {
  /** Google's iOS OAuth client of the Hub's Firebase project, e.g. 1234-abc.apps.googleusercontent.com */
  iosClientId: string;
  /** The Hub's Firebase web API key (public by design; still kept out of the repository). */
  firebaseApiKey: string;
}

export const GOOGLE_CLIENT_ID = /^[0-9]+-[a-z0-9]+\.apps\.googleusercontent\.com$/;
export const GOOGLE_AUTH_URL = "https://accounts.google.com/o/oauth2/v2/auth";
const TOKEN_URL = "https://oauth2.googleapis.com/token";
const FIREBASE_IDP_URL = "https://identitytoolkit.googleapis.com/v1/accounts:signInWithIdp";
const ISSUERS = new Set(["accounts.google.com", "https://accounts.google.com"]);

/** Google or Firebase is down, timed out or answered 5xx. Routes turn this into HUB_UNAVAILABLE ("try again"). */
export class GoogleUnavailableError extends Error {
  constructor(step: string) {
    super(`google sign-in unavailable at ${step}`);
    this.name = "GoogleUnavailableError";
  }
}

/** Where Google sends the browser back to: the app's own URL scheme, which Google derives from the iOS client ID. */
export function googleRedirect(clientId: string): { callbackScheme: string; redirectUri: string } {
  const callbackScheme = `com.googleusercontent.apps.${clientId.replace(/\.apps\.googleusercontent\.com$/, "")}`;
  return { callbackScheme, redirectUri: `${callbackScheme}:/oauth2redirect` };
}

/** What the app needs to open Google's page (no secrets: the client ID is public). */
export function googleAppConfig(cfg: GoogleConfig): { client_id: string; auth_url: string; redirect_uri: string; callback_scheme: string } {
  const r = googleRedirect(cfg.iosClientId);
  return { client_id: cfg.iosClientId, auth_url: GOOGLE_AUTH_URL, redirect_uri: r.redirectUri, callback_scheme: r.callbackScheme };
}

/** The claims of a JWT, without checking its signature (only for a token received straight from Google). */
export function jwtClaims(token: string): Record<string, unknown> | null {
  const parts = token.split(".");
  if (parts.length !== 3) return null;
  try {
    const o = JSON.parse(Buffer.from(parts[1]!, "base64url").toString("utf8")) as unknown;
    return o && typeof o === "object" && !Array.isArray(o) ? (o as Record<string, unknown>) : null;
  } catch {
    return null;
  }
}

export class GoogleSignIn {
  constructor(
    private readonly cfg: GoogleConfig,
    private readonly fetchFn: FetchFn = fetch,
    private readonly timeoutMs = 15_000,
    private readonly now: () => number = Date.now,
  ) {}

  private async post(step: string, url: string, init: { headers: Record<string, string>; body: string }): Promise<{ status: number; json: unknown }> {
    let res: Response;
    try {
      res = await this.fetchFn(url, { method: "POST", ...init, redirect: "error", signal: AbortSignal.timeout(this.timeoutMs) });
    } catch {
      throw new GoogleUnavailableError(step);
    }
    if (res.status >= 500) throw new GoogleUnavailableError(step);
    let json: unknown = null;
    try {
      json = await res.json();
    } catch {
      json = null;
    }
    return { status: res.status, json };
  }

  /**
   * Swaps the app's one-time code for Google's ID token. null = Google refused the code (used, expired, wrong
   * verifier) or the token is not for our client.
   */
  async exchangeCode(code: string, codeVerifier: string): Promise<{ idToken: string; email: string; emailVerified: boolean } | null> {
    const form = new URLSearchParams({
      client_id: this.cfg.iosClientId,
      code,
      code_verifier: codeVerifier,
      grant_type: "authorization_code",
      redirect_uri: googleRedirect(this.cfg.iosClientId).redirectUri,
    });
    const r = await this.post("google_token", TOKEN_URL, { headers: { "content-type": "application/x-www-form-urlencoded", accept: "application/json" }, body: form.toString() });
    if (r.status !== 200) return null;
    const idToken = (r.json as { id_token?: unknown } | null)?.id_token;
    if (typeof idToken !== "string") return null;
    const c = jwtClaims(idToken);
    if (!c) return null;
    const aud = Array.isArray(c.aud) ? c.aud : [c.aud];
    if (!aud.includes(this.cfg.iosClientId) || !ISSUERS.has(String(c.iss)) || typeof c.exp !== "number" || c.exp * 1000 <= this.now()) return null;
    if (typeof c.email !== "string" || !c.email) return null;
    return { idToken, email: c.email.toLowerCase().trim(), emailVerified: c.email_verified === true || c.email_verified === "true" };
  }

  /** Google ID token -> Firebase ID token of the Hub's project (what Delivery Hub's Google popup gives). null = refused. */
  async firebaseIdToken(googleIdToken: string): Promise<{ idToken: string; email: string } | null> {
    const r = await this.post("firebase_idp", `${FIREBASE_IDP_URL}?key=${encodeURIComponent(this.cfg.firebaseApiKey)}`, {
      headers: { "content-type": "application/json", accept: "application/json" },
      body: JSON.stringify({
        postBody: new URLSearchParams({ id_token: googleIdToken, providerId: "google.com" }).toString(),
        requestUri: "http://localhost",
        returnSecureToken: true,
      }),
    });
    if (r.status !== 200) return null;
    const d = r.json as { idToken?: unknown; email?: unknown } | null;
    if (typeof d?.idToken !== "string" || typeof d?.email !== "string") return null;
    return { idToken: d.idToken, email: d.email.toLowerCase().trim() };
  }
}
