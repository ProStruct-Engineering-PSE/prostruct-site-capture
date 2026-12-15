// App factory: every external thing is injected (Hub, storage, store, clock, checklist provider, alert sink, config),
// so tests run the real HTTP endpoints against fakes and stand-ins.
import express, { type Express } from "express";
import type { Clock } from "./clock.js";
import type { Config } from "./config.js";
import { errorCodes } from "./contracts.js";
import type { ChecklistProvider } from "./checklistProvider.js";
import { contextMiddleware, errorHandler } from "./http.js";
import { HubTokenVault, SessionService } from "./auth/sessions.js";
import { AppError } from "./errors.js";
import { HubUnavailableError } from "./hub/types.js";
import type { HubAuth, HubClient } from "./hub/types.js";
import { Alerts, type AlertSink } from "./monitor/alerts.js";
import { Monitor } from "./monitor/sweep.js";
import { authRoutes, requireSession } from "./routes/auth.js";
import { logRoutes } from "./routes/logs.js";
import { downloadRoute, projectRoutes } from "./routes/projects.js";
import { visitRoutes } from "./routes/visits.js";
import { standInsInUse } from "./standins.js";
import type { StorageBackend } from "./storage/types.js";
import type { Store } from "./store.js";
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
}

export interface CreatedApp {
  app: Express;
  monitor: Monitor;
  alerts: Alerts;
  sessions: SessionService;
  visits: VisitService;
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

  const sessions = new SessionService(config, store, clock);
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
  const visits = new VisitService(config, store, deps.storage, clock, alerts, canUseProject);
  const projectDeps = { config, clock, hub: deps.hub, hubAuth: deps.hubAuth, vault, checklist: deps.checklist, remember };

  const app = express();
  app.disable("x-powered-by");
  app.set("trust proxy", "loopback");
  app.use(contextMiddleware());

  // Routes that carry their own signature (no session), mounted before the JSON parser so PUT bodies stay raw.
  if (deps.storage.routes) app.use(deps.storage.routes());
  app.use(downloadRoute(projectDeps));

  app.use(express.json({ limit: "5mb" }));

  app.get("/v1/health", (_req, res) => {
    res.json({ ok: true, version: config.version, standins_active: standInsActive() });
  });
  app.use("/v1", authRoutes({ config, clock, hubAuth: deps.hubAuth, sessions, vault, standInsActive }));

  const authed = express.Router();
  authed.use(requireSession(sessions));
  authed.use(projectRoutes(projectDeps));
  authed.use(visitRoutes(visits));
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

  return { app, monitor, alerts, sessions, visits, standInsActive, runtimeStandIns };
}
