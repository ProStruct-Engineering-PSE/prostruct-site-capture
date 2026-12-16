// Per-request context, request logging, async handler wrapper and the JSON error handler.
import { AsyncLocalStorage } from "node:async_hooks";
import { randomUUID } from "node:crypto";
import type { ErrorRequestHandler, NextFunction, Request, RequestHandler, Response } from "express";
import type { EngineerEntry } from "./config.js";
import { AppError, sendError } from "./errors.js";
import { log, setAmbientContext, type LogContext } from "./log.js";

export const VISIT_ID = /^V[0-9]{8}-[0-9A-HJKMNP-TV-Z]{8}$/;
export const PROJECT_NUMBER = /^[0-9]{10}$/;
const APP_VERSION = /^[0-9A-Za-z.+\-_ ()]{1,40}$/;

export interface RequestContext {
  request_id: string;
  visit_id: string | null;
  project_number: string | null;
  app_version: string | null;
  engineer: EngineerEntry | null;
  error_code: string | null;
  /** Route template, set when a handler starts (req.baseUrl is reset by the time the response finishes). */
  route: string | null;
}

const current = new AsyncLocalStorage<RequestContext>();
setAmbientContext(() => {
  const c = current.getStore();
  if (!c) return undefined;
  return {
    request_id: c.request_id,
    visit_id: c.visit_id,
    project_number: c.project_number,
    app_version: c.app_version,
    ...(c.engineer ? { engineer_id: c.engineer.engineer_id } : {}),
  };
});

export function ctxOf(res: Response): RequestContext {
  return res.locals.ctx as RequestContext;
}

/** Log context for the current request (ids only; never bodies). */
export function logCtx(res: Response, extra: LogContext = {}): LogContext {
  const c = ctxOf(res);
  return {
    request_id: c.request_id,
    visit_id: c.visit_id,
    project_number: c.project_number,
    app_version: c.app_version,
    ...(c.engineer ? { engineer_id: c.engineer.engineer_id } : {}),
    ...extra,
  };
}

/** Request id, X-Visit-Id / X-App-Version into the log context, one `server.request` line per request. */
export function contextMiddleware(): RequestHandler {
  return (req, res, next) => {
    const started = process.hrtime.bigint();
    const visitHeader = req.get("X-Visit-Id") ?? "";
    const appVersion = req.get("X-App-Version") ?? "";
    const ctx: RequestContext = {
      request_id: randomUUID(),
      visit_id: VISIT_ID.test(visitHeader) ? visitHeader : null,
      project_number: null,
      app_version: APP_VERSION.test(appVersion) ? appVersion : null,
      engineer: null,
      error_code: null,
      route: null,
    };
    res.locals.ctx = ctx;
    res.setHeader("X-Request-Id", ctx.request_id);
    res.on("finish", () => {
      const ms = Number(process.hrtime.bigint() - started) / 1e6;
      const route = ctx.route ?? (req.route?.path ? `${req.baseUrl}${String(req.route.path)}` : templatePath(req.originalUrl));
      log(res.statusCode >= 500 ? "error" : "info", "server.request", logCtx(res, { code: ctx.error_code }), {
        method: req.method,
        route,
        status: res.statusCode,
        ms: Math.round(ms * 10) / 10,
      });
    });
    current.run(ctx, next);
  };
}

/** For requests that ended before a route matched (e.g. 401): the path with ids replaced, never the ids. */
export function templatePath(url: string): string {
  return url
    .split("?")[0]
    .replace(/\/V[0-9]{8}-[0-9A-HJKMNP-TV-Z]{8}(?=\/|$)/g, "/:visitId")
    .replace(/\/[0-9]{10}(?=\/|$)/g, "/:projectNumber")
    // Signed download/upload URLs and resumable session URLs carry a credential in the path: never logged.
    .replace(/\/(_files|_local-bucket\/o|_local-bucket\/resumable)\/.*$/, "/$1/:token")
    .slice(0, 120);
}

/** Express 4 does not catch rejected promises; this forwards them to the error handler. */
export function ah(fn: (req: Request, res: Response, next: NextFunction) => Promise<unknown>): RequestHandler {
  return (req, res, next) => {
    const ctx = res.locals.ctx as RequestContext | undefined;
    if (ctx && req.route?.path) ctx.route = `${req.baseUrl}${String(req.route.path)}`;
    fn(req, res, next).catch(next);
  };
}

export type ErrorObserver = (code: string, ctx: RequestContext) => void;

/** Turns any thrown error into the contract's error JSON. Unknown errors become SERVER_ERROR (details logged, scrubbed). */
export function errorHandler(observe?: ErrorObserver): ErrorRequestHandler {
  return (err: unknown, _req, res, _next) => {
    let e: AppError;
    if (err instanceof AppError) e = err;
    else if (isBodyParserError(err) || isClientError(err)) e = new AppError("BAD_REQUEST", (err as Error).message);
    else {
      e = new AppError("SERVER_ERROR");
      const x = err as Error;
      log("error", "server.error", logCtx(res, { code: "SERVER_ERROR" }), {
        error: x?.name ?? "Error",
        message: typeof x?.message === "string" ? x.message.slice(0, 300) : String(err).slice(0, 300),
      });
    }
    const ctx = ctxOf(res);
    ctx.error_code = e.code;
    if (res.headersSent) return;
    sendError(res, e, ctx.request_id);
    observe?.(e.code, ctx);
  };
}

/** Express's own 4xx errors, e.g. a malformed %-encoding in the URL (URIError, status 400). */
function isClientError(err: unknown): boolean {
  const st = (err as { status?: unknown; statusCode?: unknown })?.status ?? (err as { statusCode?: unknown })?.statusCode;
  return typeof st === "number" && st >= 400 && st < 500;
}

function isBodyParserError(err: unknown): boolean {
  const t = (err as { type?: unknown })?.type;
  return typeof t === "string" && (t === "entity.parse.failed" || t === "entity.too.large" || t.startsWith("encoding."));
}

/** Small body checks: throw BAD_REQUEST with a short reason. */
export function bad(reason: string): never {
  throw new AppError("BAD_REQUEST", reason);
}
export function str(v: unknown, what: string): string {
  if (typeof v !== "string" || !v) bad(`${what} must be a non-empty string`);
  return v;
}
export function obj(v: unknown, what: string): Record<string, unknown> {
  if (!v || typeof v !== "object" || Array.isArray(v)) bad(`${what} must be an object`);
  return v as Record<string, unknown>;
}
