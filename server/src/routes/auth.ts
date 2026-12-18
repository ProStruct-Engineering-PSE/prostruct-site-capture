// POST /auth/method, /auth/code/send, /auth/code/verify, /auth/google, /auth/refresh, plus the session middleware.
// Never logs emails, names, codes or tokens.
// Who may sign in (config.engineerAccess):
//   allow_list: only the ENGINEERS_* list.
//   hub_cp:     the optional ENGINEERS_* list, or any email Hub's POST /v1/cp/verify calls a CP.
// Hub's otp/send and otp/verify are only called for an email that passed one of those (Hub's verify can create
// HubSpot/Firebase records for other emails: src/controllers/cp/otpController.ts ~85-145 in Hub).
import express, { type RequestHandler, type Router } from "express";
import { MINUTE, type Clock } from "../clock.js";
import type { Config, EngineerEntry } from "../config.js";
import { AppError } from "../errors.js";
import { ah, ctxOf, logCtx, obj } from "../http.js";
import { HubUnavailableError, type HubAuth, type HubTokens } from "../hub/types.js";
import { log } from "../log.js";
import { RateLimiter } from "../auth/ratelimit.js";
import type { HubTokenVault, SessionService } from "../auth/sessions.js";
import { cpEngineer } from "../auth/engineers.js";
import { googleAppConfig, GoogleSignIn, GoogleUnavailableError } from "../auth/google.js";

export interface AuthDeps {
  config: Config;
  clock: Clock;
  hubAuth: HubAuth;
  sessions: SessionService;
  vault: HubTokenVault;
  standInsActive: () => string[];
  /** Google sign-in (docs/GOOGLE_SIGNIN.md); built from config.google when not given (tests pass a fake). */
  google?: GoogleSignIn | null;
}

export const SEND_PER_EMAIL = { limit: 5, windowMs: 15 * MINUTE };
export const SEND_PER_IP = { limit: 20, windowMs: 15 * MINUTE };
export const VERIFY_PER_EMAIL = { limit: 10, windowMs: 15 * MINUTE };
export const VERIFY_PER_IP = { limit: 30, windowMs: 15 * MINUTE };
export const METHOD_PER_IP = { limit: 60, windowMs: 15 * MINUTE };
/** PKCE code verifier: 43-128 characters (RFC 7636 section 4.1). */
const CODE_VERIFIER = /^[A-Za-z0-9._~-]{43,128}$/;

/** Sign-in bodies are tiny; anything bigger is refused before parsing (these routes need no session). */
export const AUTH_BODY_LIMIT = "16kb";

const normEmail = (v: unknown): string => {
  if (typeof v !== "string" || v.length > 254) throw new AppError("BAD_REQUEST", "email");
  const e = v.trim().toLowerCase();
  if (!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(e)) throw new AppError("BAD_REQUEST", "email");
  return e;
};

export function authRoutes(d: AuthDeps): Router {
  const r = express.Router();
  const sendEmail = new RateLimiter(d.clock, SEND_PER_EMAIL.limit, SEND_PER_EMAIL.windowMs);
  const sendIp = new RateLimiter(d.clock, SEND_PER_IP.limit, SEND_PER_IP.windowMs);
  const verifyEmail = new RateLimiter(d.clock, VERIFY_PER_EMAIL.limit, VERIFY_PER_EMAIL.windowMs);
  const verifyIp = new RateLimiter(d.clock, VERIFY_PER_IP.limit, VERIFY_PER_IP.windowMs);
  const allowed = (email: string) => d.config.engineers.find((e) => e.email === email);
  const hubCp = d.config.engineerAccess === "hub_cp";
  const body = express.json({ limit: AUTH_BODY_LIMIT });
  const methodIp = new RateLimiter(d.clock, METHOD_PER_IP.limit, METHOD_PER_IP.windowMs);
  const google = d.google !== undefined ? d.google : d.config.google ? new GoogleSignIn(d.config.google, fetch, d.config.hubTimeoutMs) : null;
  const googleOn = !!(google && d.config.google && d.hubAuth.emailProvider && d.hubAuth.verifyFirebase && !d.hubAuth.standIn);

  /**
   * The last part of every sign-in, once Hub has given tokens for `email`: Hub must agree on the email, then the
   * engineer is found (our list) or made (a Hub CP), and our session is issued. Shared by the email code and Google.
   */
  const finish = async (
    res: express.Response,
    email: string,
    listed: EngineerEntry | undefined,
    hubTokens: HubTokens,
    s: { step: "verify" | "google"; meStep: string; hubUnavailable: (step: string) => never; agreed: () => void },
  ) => {
    let tokens = hubTokens;
    try {
      const me = await d.hubAuth.me(tokens.accessToken);
      if (!me || me.email !== email) {
        log("warn", "auth.denied", logCtx(res, { code: "AUTH_NOT_ALLOWED" }), { step: s.step, reason: "hub_me_mismatch" });
        throw new AppError("AUTH_NOT_ALLOWED");
      }
      tokens = { ...tokens, hubUserId: me.userId };
    } catch (e) {
      if (e instanceof HubUnavailableError) s.hubUnavailable(s.meStep);
      throw e;
    }
    s.agreed();
    let engineer = listed;
    if (!engineer) {
      // A Hub CP: engineer_id from Hub's user id (HubSpot contact id), name from the email (Hub's /auth/me has none).
      const cpEng = cpEngineer(email, tokens.hubUserId);
      if (!cpEng) {
        log("warn", "auth.denied", logCtx(res, { code: "AUTH_NOT_ALLOWED" }), { step: s.step, reason: "hub_user_id_not_usable" });
        throw new AppError("AUTH_NOT_ALLOWED");
      }
      if (d.sessions.listed(cpEng.engineer_id)) {
        // Someone on our list already has this engineer_id: never merge two people.
        log("warn", "auth.denied", logCtx(res, { code: "AUTH_NOT_ALLOWED" }), { step: s.step, reason: "engineer_id_taken_by_list" });
        throw new AppError("AUTH_NOT_ALLOWED");
      }
      engineer = cpEng;
      ctxOf(res).engineer = engineer;
      await d.sessions.rememberCp(engineer, tokens.hubUserId);
    }
    await d.vault.put(engineer.engineer_id, tokens);
    return { engineer, tokens };
  };

  r.post(
    "/auth/method",
    body,
    ah(async (req, res) => {
      // How this email signs in, as Delivery Hub decides it: "google" for a Google mail server, else "code". Says
      // nothing about whether the email may sign in (that is only checked at the last step, the same for both).
      const email = normEmail(obj(req.body, "body").email);
      if (!methodIp.hit(`ip:${req.ip}`)) {
        log("warn", "auth.denied", logCtx(res, { code: "AUTH_RATE_LIMITED" }), { step: "method" });
        throw new AppError("AUTH_RATE_LIMITED");
      }
      const kind = googleOn ? await d.hubAuth.emailProvider!(email) : "code";
      res.status(200).json(kind === "google" && d.config.google ? { method: "google", google: googleAppConfig(d.config.google) } : { method: "code" });
    }),
  );

  r.post(
    "/auth/code/send",
    body,
    ah(async (req, res) => {
      const email = normEmail(obj(req.body, "body").email);
      if (!sendIp.hit(`ip:${req.ip}`) || !sendEmail.hit(`email:${email}`)) {
        log("warn", "auth.denied", logCtx(res, { code: "AUTH_RATE_LIMITED" }), { step: "send" });
        throw new AppError("AUTH_RATE_LIMITED");
      }
      const engineer = allowed(email);
      if (engineer || hubCp) {
        // Not awaited: the answer (always 202) and its timing must not depend on whether the email is on the list or
        // a Hub CP. The CP check and Hub's otp/send both run in here; a non-CP never reaches otp/send.
        const lc = logCtx(res);
        const failed = (step: string, e: unknown) => {
          if (e instanceof HubUnavailableError) log("error", "hub.unavailable", { ...lc, code: "HUB_UNAVAILABLE" }, { step });
          else log("error", "server.error", { ...lc, code: "SERVER_ERROR" }, { where: step, error: (e as Error)?.name ?? "Error" });
        };
        void (async () => {
          if (!engineer) {
            let cp: boolean;
            try {
              cp = await d.hubAuth.isCp(email);
            } catch (e) {
              return failed("cp_verify", e);
            }
            if (!cp) return log("warn", "auth.denied", lc, { step: "send", reason: "not_hub_cp" });
          }
          try {
            await d.hubAuth.sendCode(email);
          } catch (e) {
            failed("otp_send", e);
          }
        })().catch(() => undefined);
      }
      log("info", "auth.code_sent", logCtx(res), {
        allow_listed: !!engineer,
        ...(engineer ? { engineer_id: engineer.engineer_id } : {}),
        ...(hubCp && !engineer ? { hub_cp_check: "pending" } : {}),
      });
      res.status(202).json({});
    }),
  );

  r.post(
    "/auth/code/verify",
    body,
    ah(async (req, res) => {
      const body = obj(req.body, "body");
      const email = normEmail(body.email);
      const code = typeof body.code === "string" ? body.code.trim() : "";
      const deviceId = typeof body.device_id === "string" ? body.device_id.trim() : "";
      if (!code || code.length > 20) throw new AppError("BAD_REQUEST", "code");
      if (!deviceId || deviceId.length > 100) throw new AppError("BAD_REQUEST", "device_id");
      // The per-email attempt is counted (reserved) here, before Hub is called, so parallel guesses cannot all pass
      // the check before any is counted. A correct code resets the count; a Hub outage gives the attempt back.
      if (!verifyIp.hit(`ip:${req.ip}`) || !verifyEmail.hit(`email:${email}`)) {
        log("warn", "auth.denied", logCtx(res, { code: "AUTH_RATE_LIMITED" }), { step: "verify" });
        throw new AppError("AUTH_RATE_LIMITED");
      }
      const listed = allowed(email);
      const hubUnavailable = (step: string): never => {
        verifyEmail.release(`email:${email}`); // Hub did not judge the code: not a wrong guess
        log("error", "hub.unavailable", logCtx(res, { code: "HUB_UNAVAILABLE" }), { step });
        throw new AppError("HUB_UNAVAILABLE");
      };
      let cp = false;
      if (!listed && hubCp) {
        try {
          cp = await d.hubAuth.isCp(email);
        } catch (e) {
          if (e instanceof HubUnavailableError) hubUnavailable("cp_verify");
          throw e;
        }
      }
      if (!listed && !cp) {
        // Same answer as a wrong code, counted the same way (above): the list and Hub's CP list can't be probed.
        // Hub's otp/verify is never called for this email.
        log("warn", "auth.denied", logCtx(res, { code: "AUTH_CODE_INVALID" }), { step: "verify", reason: hubCp ? "not_hub_cp" : "not_on_allow_list" });
        throw new AppError("AUTH_CODE_INVALID");
      }
      if (listed) ctxOf(res).engineer = listed;
      let tokens: HubTokens | null;
      try {
        tokens = await d.hubAuth.verifyCode(email, code);
      } catch (e) {
        if (e instanceof HubUnavailableError) hubUnavailable("otp_verify");
        throw e;
      }
      if (!tokens) {
        // The attempt was already counted above and stays counted.
        log("warn", "auth.denied", logCtx(res, { code: "AUTH_CODE_INVALID" }), { step: "verify", reason: "wrong_code" });
        throw new AppError("AUTH_CODE_INVALID");
      }
      const { engineer } = await finish(res, email, listed, tokens, {
        step: "verify",
        meStep: "otp_verify",
        hubUnavailable,
        agreed: () => verifyEmail.reset(`email:${email}`),
      });
      const session = await d.sessions.issue(engineer, deviceId);
      log("info", "auth.signed_in", logCtx(res), { standin: d.hubAuth.standIn, access: listed ? "list" : "hub_cp", method: "code" });
      res.status(200).json({ ...session, standins_active: d.standInsActive() });
    }),
  );

  r.post(
    "/auth/google",
    body,
    ah(async (req, res) => {
      // The app's one-time code from Google's sign-in page (PKCE). Same people as the email code: our list, or a Hub CP.
      const b = obj(req.body, "body");
      const email = normEmail(b.email);
      const code = typeof b.code === "string" ? b.code.trim() : "";
      const verifier = typeof b.code_verifier === "string" ? b.code_verifier : "";
      const deviceId = typeof b.device_id === "string" ? b.device_id.trim() : "";
      if (!code || code.length > 2048) throw new AppError("BAD_REQUEST", "code");
      if (!CODE_VERIFIER.test(verifier)) throw new AppError("BAD_REQUEST", "code_verifier");
      if (!deviceId || deviceId.length > 100) throw new AppError("BAD_REQUEST", "device_id");
      if (!googleOn || !google) throw new AppError("AUTH_NOT_ALLOWED", "google sign-in is not set up on this server");
      if (!verifyIp.hit(`ip:${req.ip}`) || !verifyEmail.hit(`email:${email}`)) {
        log("warn", "auth.denied", logCtx(res, { code: "AUTH_RATE_LIMITED" }), { step: "google" });
        throw new AppError("AUTH_RATE_LIMITED");
      }
      const unavailable = (step: string): never => {
        verifyEmail.release(`email:${email}`); // nobody judged the attempt: not a wrong guess
        log("error", "hub.unavailable", logCtx(res, { code: "HUB_UNAVAILABLE" }), { step });
        throw new AppError("HUB_UNAVAILABLE");
      };
      const denied = (code: "AUTH_CODE_INVALID" | "AUTH_NOT_ALLOWED", reason: string, details?: string[]): never => {
        log("warn", "auth.denied", logCtx(res, { code }), { step: "google", reason });
        throw new AppError(code, reason, details);
      };
      // 1. Google: the code -> who this is. Only Google is asked here, so nobody new is created anywhere.
      let g;
      try {
        g = await google.exchangeCode(code, verifier);
      } catch (e) {
        if (e instanceof GoogleUnavailableError) unavailable("google_token");
        throw e;
      }
      if (!g) return denied("AUTH_CODE_INVALID", "google_code_refused");
      if (!g.emailVerified) return denied("AUTH_NOT_ALLOWED", "google_email_not_verified");
      if (g.email !== email) return denied("AUTH_NOT_ALLOWED", "google_email_mismatch", ["google_email_mismatch"]);
      // 2. On our list, or a Hub CP? Asked before Firebase and Hub's auth/verify, which can create records for others.
      const listed = allowed(email);
      let cp = false;
      if (!listed && hubCp) {
        try {
          cp = await d.hubAuth.isCp(email);
        } catch (e) {
          if (e instanceof HubUnavailableError) unavailable("cp_verify");
          throw e;
        }
      }
      if (!listed && !cp) return denied("AUTH_NOT_ALLOWED", hubCp ? "not_hub_cp" : "not_on_allow_list");
      if (listed) ctxOf(res).engineer = listed;
      // 3. Firebase (the Hub's project), then Hub's own check: exactly what Delivery Hub's Google button does.
      let fb;
      try {
        fb = await google.firebaseIdToken(g.idToken);
      } catch (e) {
        if (e instanceof GoogleUnavailableError) unavailable("firebase_idp");
        throw e;
      }
      if (!fb || fb.email !== email) return denied("AUTH_CODE_INVALID", "firebase_refused");
      let hub;
      try {
        hub = await d.hubAuth.verifyFirebase!(fb.idToken);
      } catch (e) {
        if (e instanceof HubUnavailableError) unavailable("hub_auth_verify");
        throw e;
      }
      if (!hub) return denied("AUTH_NOT_ALLOWED", "hub_refused");
      const { engineer } = await finish(res, email, listed, { ...hub, hubUserId: "" }, {
        step: "google",
        meStep: "auth_me",
        hubUnavailable: unavailable,
        agreed: () => verifyEmail.reset(`email:${email}`),
      });
      const session = await d.sessions.issue(engineer, deviceId);
      log("info", "auth.signed_in", logCtx(res), { standin: d.hubAuth.standIn, access: listed ? "list" : "hub_cp", method: "google" });
      res.status(200).json({ ...session, standins_active: d.standInsActive() });
    }),
  );

  r.post(
    "/auth/refresh",
    body,
    ah(async (req, res) => {
      const token = obj(req.body, "body").refresh_token;
      if (typeof token !== "string" || !token || token.length > 200) throw new AppError("BAD_REQUEST", "refresh_token");
      const result = await d.sessions.refresh(token);
      if (!result.ok) {
        // A Hub CP whom Hub no longer calls a CP: access follows the CRM, so every session of theirs has ended.
        // The answer stays AUTH_SESSION_EXPIRED (the only refresh error in the API contract).
        const notCp = result.detail === "not_hub_cp";
        log("warn", result.reason === "reused" || notCp ? "auth.denied" : "auth.session_expired", logCtx(res, { code: "AUTH_SESSION_EXPIRED" }), {
          step: "refresh",
          reason: result.reason === "reused" ? "refresh_token_reused_family_revoked" : notCp ? "not_hub_cp_sessions_revoked" : result.reason,
        });
        throw new AppError("AUTH_SESSION_EXPIRED");
      }
      ctxOf(res).engineer = result.engineer;
      if (result.hub_check === "hub_unavailable") {
        // Engineers keep working while Hub is down; the CP check runs again at the next refresh.
        log("warn", "hub.unavailable", logCtx(res, { code: "HUB_UNAVAILABLE" }), { step: "refresh_cp_verify", allowed: true });
      }
      log("info", "auth.refresh", logCtx(res), result.hub_check === "not_needed" ? {} : { hub_cp_check: result.hub_check });
      res.status(200).json({ ...result.session, standins_active: d.standInsActive() });
    }),
  );

  return r;
}

/** Requires our access token; puts the engineer into the request context. */
export function requireSession(sessions: SessionService): RequestHandler {
  return ah(async (req, res, next) => {
    ctxOf(res).engineer = await sessions.authenticate(req.get("authorization"));
    next();
  });
}
