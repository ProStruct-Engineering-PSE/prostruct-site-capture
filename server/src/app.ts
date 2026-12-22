// App factory: every external thing is injected (Hub, storage, store, clock, checklist provider, alert sink, config),
// so tests run the real HTTP endpoints against fakes and stand-ins.
import type { GoogleSignIn } from "./auth/google.js";
import express, { type Express } from "express";
import type { Clock } from "./clock.js";
import type { Config } from "./config.js";
import { errorCodes } from "./contracts.js";
import type { ChecklistProvider } from "./checklistProvider.js";
import { contextMiddleware, errorHandler } from "./http.js";
import { HubTokenVault, SessionService } from "./auth/sessions.js";
import { RateLimiter } from "./auth/ratelimit.js";
import { MINUTE } from "./clock.js";
import { ctxOf, ah } from "./http.js";
import { readiness } from "./ready.js";
import { AppError } from "./errors.js";
import { HubUnavailableError } from "./hub/types.js";
import type { HubAuth, HubClient } from "./hub/types.js";
import { Alerts, type AlertSink } from "./monitor/alerts.js";
import { Monitor } from "./monitor/sweep.js";
import { PlangenExporter, type ExportRunner } from "./plangen/exporter.js";
import { authRoutes, requireSession } from "./routes/auth.js";
import { logRoutes } from "./routes/logs.js";
import { downloadRoute, projectRoutes } from "./routes/projects.js";
import { resumableRoutes } from "./routes/resumable.js";
import { hubLinkRoutes } from "./routes/hubLink.js";
import { visitRoutes } from "./routes/visits.js";
import { standInsInUse } from "./standins.js";
import type { StorageBackend } from "./storage/types.js";
import type { Store } from "./store.js";
import { ResumableService } from "./visits/resumable.js";
import { VisitService } from "./visits/service.js";

export interface AppDeps {
  config: Config;
  clock: Clock;
  store: Store;
  hubAuth: HubAuth;
  hub: HubClient;
  storage: StorageBackend;
  checklist: ChecklistProvider;
  alertSink: AlertSink;
  /** Google sign-in; by default built from config.google (docs/GOOGLE_SIGNIN.md). Tests pass a fake. */
  google?: GoogleSignIn | null;
  /** Tests only: how the plan generator export is run (default: python3 tools/plangen_export/export.py). */
  plangenRunner?: ExportRunner;
}

export interface CreatedApp {
  app: Express;
  monitor: Monitor;
  alerts: Alerts;
  sessions: SessionService;
  visits: VisitService;
  /** v2 resumable upload sessions. */
  resumable: ResumableService;
  /** The plan generator export after finalize; null when PLANGEN_EXPORT=off. */
  plangen: PlangenExporter | null;
  /** Stand-ins shown in /health and in each session (contract list + what this server runs). */
  standInsActive: () => string[];
  /** Stand-ins this server's own parts run (for the production guard). */
  runtimeStandIns: () => string[];
}

export function createApp(deps: AppDeps): CreatedApp {
  const { config, clock, store } = deps;
  const runtimeStandIns = () =>
    [deps.hubAuth.standIn, deps.hub.standIn, deps.storage.standIn, ...(deps.checklist.standIns?.() ?? [])].filter((s): s is string => !!s);
  const standInsActive = () => standInsInUse(runtimeStandIns());

  const sessions = new SessionService(config, store, clock, deps.hubAuth);
  const vault = new HubTokenVault(config.sessionSecret, store, clock);
  const alerts = new Alerts(store, deps.alertSink, clock);
  const monitor = new Monitor(store, alerts, clock);
  // Projects each engineer has been shown (GET /projects, /projects/{n}). Checked first, so an upload days later does
  // not need a live Hub session; otherwise Hub is asked now with the engineer's Hub tokens.
  const seen = new Map<string, Set<string>>();
  const remember = (engineerId: string, numbers: string[]) => {
    const s = seen.get(engineerId) ?? new Set<string>();
    for (const n of numbers) s.add(n);
    seen.set(engineerId, s);
  };
  const canUseProject = async (engineer: { engineer_id: string }, n: string): Promise<boolean> => {
    if (seen.get(engineer.engineer_id)?.has(n)) return true;
    const tokens = await vault.get(engineer.engineer_id);
    if (!tokens) return false;
    try {
      const p = await deps.hub.getProject(tokens, n);
      if (p) remember(engineer.engineer_id, [n]);
      return !!p;
    } catch (e) {
      if (e instanceof HubUnavailableError) throw new AppError("HUB_UNAVAILABLE");
      return false;
    }
  };
  /** Hub's own id (HubSpot record id) for one of this engineer's projects, for the link back; null if unknown. */
  const hubProjectId = async (engineer: { engineer_id: string }, n: string): Promise<string | null> => {
    const tokens = await vault.get(engineer.engineer_id);
    if (!tokens) return null;
    try {
      const id = String((await deps.hub.getProject(tokens, n))?.projectId ?? "").trim();
      return id || null;
    } catch {
      return null;
    }
  };
  const plangen = config.plangenExport === "on"
    ? new PlangenExporter(deps.storage, alerts, { python: config.plangenPython, attempts: config.plangenAttempts, retryMs: config.plangenRetryMs },
      deps.plangenRunner)
    : null;
  const visits = new VisitService(config, store, deps.storage, clock, alerts, canUseProject, hubProjectId,
    plangen ? (v) => void plangen.schedule(v) : undefined);
  const resumable = new ResumableService(store, deps.storage, config, clock);
  const projectDeps = {
    config,
    clock,
    hub: deps.hub,
    hubAuth: deps.hubAuth,
    vault,
    checklist: deps.checklist,
    remember,
    engineerById: (id: string) => sessions.engineerById(id),
  };

  const app = express();
  app.disable("x-powered-by");
  // Off by default: req.ip is the socket address, so a client can't pick its own rate-limit bucket with
  // X-Forwarded-For. Behind a load balancer set TRUST_PROXY to the number of proxy hops (docs/DEPLOY.md).
  app.set("trust proxy", config.trustProxy);
  app.use(contextMiddleware());
  app.use((_req, res, next) => {
    // Responses carry tokens and signed URLs: never cached by a proxy or the device; never content-sniffed.
    res.setHeader("Cache-Control", "no-store");
    res.setHeader("X-Content-Type-Options", "nosniff");
    next();
  });

  // Probes for the host (no session, no body): liveness and readiness. Also under /v1 for the app and the contract.
  const ready = readiness({ storage: deps.storage, clock, standInsActive, config });
  for (const base of ["", "/v1"]) {
    app.get(`${base}/health`, (_req, res) => {
      res.json({ ok: true, version: config.version, standins_active: standInsActive() });
    });
    app.get(
      `${base}/ready`,
      ah(async (_req, res) => {
        const r = await ready();
        res.status(r.ready ? 200 : 503).json(r);
      }),
    );
  }

  // Routes that carry their own signature (no session), mounted before the JSON parser so PUT bodies stay raw.
  if (deps.storage.routes) app.use(deps.storage.routes());
  app.use(downloadRoute(projectDeps));

  // Design Hub's read-only link back (its own shared key, no engineer session; off unless HUB_LINK_KEY is set).
  app.use("/v1", hubLinkRoutes({ config, store, clock }));

  // Sign-in routes parse their own small bodies (16 KB).
  app.use("/v1", authRoutes({ config, clock, hubAuth: deps.hubAuth, sessions, vault, standInsActive, ...(deps.google !== undefined ? { google: deps.google } : {}) }));

  // Everything else: session first, then the per-engineer rate limit, and only then is the body parsed.
  const apiLimit = new RateLimiter(clock, config.apiRateLimitPerMin, MINUTE);
  const authed = express.Router();
  authed.use(requireSession(sessions));
  authed.use((_req, res, next) => {
    if (!apiLimit.hit(`eng:${ctxOf(res).engineer!.engineer_id}`)) return next(new AppError("RATE_LIMITED", "per-engineer API limit"));
    next();
  });
  authed.use(express.json({ limit: "5mb" }));
  authed.use(projectRoutes(projectDeps));
  authed.use(visitRoutes(visits));
  authed.use(resumableRoutes(resumable));
  authed.use(logRoutes(monitor));
  app.use("/v1", authed);

  // Unknown route: 404 in the contract's error shape. No alert (scanners on the LAN would be noise).
  app.use((_req, res) => {
    const ctx = res.locals.ctx as { request_id: string; error_code: string | null };
    ctx.error_code = "BAD_REQUEST";
    res.status(404).json({ error: { code: "NOT_FOUND", message: errorCodes.NOT_FOUND.user_message, retry: "never", request_id: ctx.request_id } });
  });
  app.use(
    errorHandler((code, ctx) => {
      // Error responses count toward the code's alert threshold (contracts/errors.json alert / alert_after).
      void alerts.recordError(code, ctx.visit_id, ctx.project_number).catch(() => undefined);
    }),
  );

  return { app, monitor, alerts, sessions, visits, resumable, plangen, standInsActive, runtimeStandIns };
}
