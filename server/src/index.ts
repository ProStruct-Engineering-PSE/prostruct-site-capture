// Server entry point: reads the environment, builds the real or stand-in parts, starts HTTP and the monitor sweep.
import { resolve } from "node:path";
import { createApp } from "./app.js";
import { createChecklistProvider } from "./checklist/index.js";
import { fableCredentialsPresent } from "./checklist/fable.js";
import type { ChecklistProvider } from "./checklistProvider.js";
import { systemClock } from "./clock.js";
import { ConfigError, loadConfig, type Config } from "./config.js";
import { HubHttpClient } from "./hub/http.js";
import { StandInHub, StandInHubAuth } from "./hub/standin.js";
import type { HubAuth, HubClient } from "./hub/types.js";
import { PostHogForwarder } from "./analytics.js";
import { log, setLogSink } from "./log.js";
import { LogAlertSink, type AlertSink } from "./monitor/alerts.js";
import { EmailAlertSink, smtpTransport } from "./monitor/email.js";
import { SlackAlertSink } from "./monitor/slack.js";
import { activeStandIns, isProduction } from "./standins.js";
import { GcsStorage } from "./storage/gcs.js";
import { LocalFolderStorage } from "./storage/local.js";
import type { StorageBackend } from "./storage/types.js";
import { JsonFileStore } from "./store.js";

/** Settings, then (in production) the contract's stand-in list. Every problem is reported in one plain message. */
function loadOrExplain(): Config {
  const problems: string[] = [];
  let config: Config | null = null;
  try {
    config = loadConfig();
  } catch (e) {
    if (e instanceof ConfigError) problems.push(...e.problems);
    else problems.push((e as Error).message);
  }
  if (isProduction() && activeStandIns().length) {
    problems.push(`contracts/standins.json still marks stand-ins active: ${activeStandIns().join(", ")} (the lead switches them off once the real ones are confirmed)`);
  }
  if (problems.length || !config) {
    throw new Error(`the server cannot start (${isProduction() ? "production" : "development"} mode). Fix these settings:\n${problems.map((p) => `  - ${p}`).join("\n")}\nSee docs/DEPLOY.md and docs/HANDOFF.md section 6.`);
  }
  return config;
}

export async function buildStorage(config: Config): Promise<StorageBackend> {
  if (config.storageMode === "gcs") {
    const { Storage } = await import("@google-cloud/storage");
    // Credentials: Application Default Credentials (service account site-capture-server, docs/HANDOFF.md section 4).
    return new GcsStorage(new Storage(config.gcpProjectId ? { projectId: config.gcpProjectId } : {}).bucket(config.gcsBucket),
      { sessionTtlSec: config.resumableSessionTtlSec });
  }
  return new LocalFolderStorage(config.localBucketDir, config.publicBaseUrl, config.sessionSecret, systemClock, config.maxFileBytes,
    config.resumableSessionTtlSec);
}

export function buildAlertSink(config: Config): AlertSink {
  if (config.alertMode === "slack" && config.slack) return new SlackAlertSink(config.slack);
  return config.alertMode === "smtp" && config.smtp ? new EmailAlertSink(smtpTransport(config.smtp), config.smtp.from, config.smtp.to) : new LogAlertSink();
}

async function main(): Promise<void> {
  const config = loadOrExplain();

  // PostHog (docs/ANALYTICS.md): every scrubbed log line still goes to stdout; a copy of the useful ones goes to PostHog.
  const analytics = config.posthog ? new PostHogForwarder(config.posthog, config.nodeEnv) : null;
  if (analytics) {
    setLogSink((line) => {
      process.stdout.write(line + "\n");
      analytics.take(line);
    });
    setInterval(() => void analytics.flush(), 10_000).unref();
  }

  const hubHttp = config.hubMode === "http" || config.hubAuthMode === "http" ? new HubHttpClient(config.hubBaseUrl, config.hubTimeoutMs, fetch, config.hubFileHosts) : null;
  const hubAuth: HubAuth = config.hubAuthMode === "http" ? hubHttp! : new StandInHubAuth(config.devSigninCode, config.engineers);
  const hub: HubClient = config.hubMode === "http" ? hubHttp! : new StandInHub();
  const storage = await buildStorage(config);

  // Standard list + plan gen questions (stand-in source unless QUESTIONS_SOURCE=http) + Fable (stand-in unless
  // FABLE_MODE=bedrock). Reads its FABLE_* / QUESTIONS_* details from the environment.
  // Fable's items are kept in the store (generated once per project, reused; FABLE_CACHE_MAX, FABLE_WARMUP).
  const store = new JsonFileStore(resolve(config.dataDir, "state.json"));
  const checklist: ChecklistProvider = createChecklistProvider({ env: process.env, store, clock: systemClock });

  const alertSink = buildAlertSink(config);
  const created = createApp({
    config,
    clock: systemClock,
    store,
    hubAuth,
    hub,
    storage,
    checklist,
    alertSink,
  });
  // Belt and braces: loadConfig already refuses stand-in settings in production; this checks the parts actually built.
  const runtime = [...created.runtimeStandIns(), alertSink.standIn].filter((x): x is string => !!x);
  if (isProduction() && runtime.length) throw new Error(`refusing to start in production: this server is configured with stand-ins: ${runtime.join(", ")}`);

  const server = created.app.listen(config.port, config.host, () => {
    log("info", "server.started", {}, { host: config.host, port: config.port, version: config.version, env: config.nodeEnv, engineer_access: config.engineerAccess, listed_engineers: config.engineers.length });
    for (const s of created.standInsActive()) log("warn", "server.standin_active", {}, { standin: s });
    if (alertSink.standIn && !created.standInsActive().includes(alertSink.standIn)) log("warn", "server.standin_active", {}, { standin: alertSink.standIn });
    if (config.fableMode === "bedrock" && !fableCredentialsPresent(process.env)) {
      process.stderr.write("  NOTE: FABLE_MODE=bedrock but no AWS credentials in the environment; an instance or task role must provide them\n");
    }
    if (hubAuth.standIn) {
      // Dev console only (stderr, not the structured log). Never printed in production (stand-ins refuse to start there).
      process.stderr.write(
        `\n  STAND-IN hub_auth: sign in with an allow-listed email and code ${config.devSigninCode}\n` +
          `  allow-listed engineers: ${config.engineers.map((e) => e.engineer_id).join(", ")} (emails: see ENGINEERS_JSON / README)\n` +
          `  ENGINEER_ACCESS=${config.engineerAccess}${config.engineerAccess === "hub_cp" ? " (the stand-in counts only the allow-listed emails as CPs)" : ""}\n` +
          `  app server URL: ${config.publicBaseUrl}/v1\n\n`,
      );
    }
  });

  const sweep = setInterval(() => {
    created.monitor.sweep().catch((e: Error) => log("error", "server.error", { code: "SERVER_ERROR" }, { where: "monitor.sweep", error: e.name }));
  }, config.sweepIntervalMs);
  sweep.unref();

  const stop = () => {
    clearInterval(sweep);
    server.close(() => {
      // Send what is still queued (at most a few seconds), then exit.
      const done = analytics ? Promise.race([analytics.flush(), new Promise((r) => setTimeout(r, 5000))]) : Promise.resolve();
      void done.then(() => process.exit(0));
    });
  };
  process.on("SIGINT", stop);
  process.on("SIGTERM", stop);
}

// Only when run as the entry point (tests import buildStorage / buildAlertSink).
if (process.argv[1] && /index\.(ts|js)$/.test(process.argv[1])) {
  main().catch((e: Error) => {
    process.stderr.write(`server failed to start: ${e.message}\n`);
    process.exit(1);
  });
}
