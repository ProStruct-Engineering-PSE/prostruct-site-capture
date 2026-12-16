// POST /auth/code/send, /auth/code/verify, /auth/refresh, plus the session middleware for everything else.
// Never logs emails, codes or tokens. Hub is only called for allow-listed emails (Hub's verify can create
// HubSpot/Firebase records for unknown emails: src/controllers/cp/otpController.ts ~100-140 in Hub).
import express, { type RequestHandler, type Router } from "express";
import { MINUTE, type Clock } from "../clock.js";
import type { Config } from "../config.js";
import { AppError } from "../errors.js";
import { ah, ctxOf, logCtx, obj } from "../http.js";
import { HubUnavailableError, type HubAuth } from "../hub/types.js";
import { log } from "../log.js";
import { RateLimiter } from "../auth/ratelimit.js";
import type { HubTokenVault, SessionService } from "../auth/sessions.js";

export interface AuthDeps {
  config: Config;
  clock: Clock;
  hubAuth: HubAuth;
  sessions: SessionService;
  vault: HubTokenVault;
  standInsActive: () => string[];
}

export const SEND_PER_EMAIL = { limit: 5, windowMs: 15 * MINUTE };
export const SEND_PER_IP = { limit: 20, windowMs: 15 * MINUTE };
export const VERIFY_PER_EMAIL = { limit: 10, windowMs: 15 * MINUTE };
export const VERIFY_PER_IP = { limit: 30, windowMs: 15 * MINUTE };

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
  const body = express.json({ limit: AUTH_BODY_LIMIT });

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
      if (engineer) {
        // Not awaited: the answer (always 202) and its timing must not depend on whether the email is allow-listed.
        const lc = logCtx(res);
        void d.hubAuth.sendCode(email).catch((e: unknown) => {
          if (e instanceof HubUnavailableError) log("error", "hub.unavailable", { ...lc, code: "HUB_UNAVAILABLE" }, { step: "otp_send" });
          else log("error", "server.error", { ...lc, code: "SERVER_ERROR" }, { where: "otp_send", error: (e as Error)?.name ?? "Error" });
        });
      }
      log("info", "auth.code_sent", logCtx(res), { allow_listed: !!engineer, ...(engineer ? { engineer_id: engineer.engineer_id } : {}) });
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
      const engineer = allowed(email);
      if (!engineer) {
        // Same answer as a wrong code, counted the same way (above): the allow-list can't be probed. Hub is never called.
        log("warn", "auth.denied", logCtx(res, { code: "AUTH_CODE_INVALID" }), { step: "verify", reason: "not_on_allow_list" });
        throw new AppError("AUTH_CODE_INVALID");
      }
      ctxOf(res).engineer = engineer;
      let tokens;
      try {
        tokens = await d.hubAuth.verifyCode(email, code);
        if (!tokens) {
          // The attempt was already counted above and stays counted.
          log("warn", "auth.denied", logCtx(res, { code: "AUTH_CODE_INVALID" }), { step: "verify", reason: "wrong_code" });
          throw new AppError("AUTH_CODE_INVALID");
        }
        const me = await d.hubAuth.me(tokens.accessToken);
        if (!me || me.email !== email) {
          log("warn", "auth.denied", logCtx(res, { code: "AUTH_NOT_ALLOWED" }), { step: "verify", reason: "hub_me_mismatch" });
          throw new AppError("AUTH_NOT_ALLOWED");
        }
        tokens = { ...tokens, hubUserId: me.userId };
      } catch (e) {
        if (e instanceof HubUnavailableError) {
          verifyEmail.release(`email:${email}`); // Hub did not judge the code: not a wrong guess
          log("error", "hub.unavailable", logCtx(res, { code: "HUB_UNAVAILABLE" }), { step: "otp_verify" });
          throw new AppError("HUB_UNAVAILABLE");
        }
        throw e;
      }
      verifyEmail.reset(`email:${email}`);
      await d.vault.put(engineer.engineer_id, tokens);
      const session = await d.sessions.issue(engineer, deviceId);
      log("info", "auth.signed_in", logCtx(res), { standin: d.hubAuth.standIn });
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
        log("warn", result.reason === "reused" ? "auth.denied" : "auth.session_expired", logCtx(res, { code: "AUTH_SESSION_EXPIRED" }), {
          step: "refresh",
          reason: result.reason === "reused" ? "refresh_token_reused_family_revoked" : result.reason,
        });
        throw new AppError("AUTH_SESSION_EXPIRED");
      }
      ctxOf(res).engineer = result.engineer;
      log("info", "auth.refresh", logCtx(res));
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
