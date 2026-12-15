// Server entry point: reads the environment, builds the real or stand-in parts, starts HTTP and the monitor sweep.
import { resolve } from "node:path";
import { createApp } from "./app.js";
import { createChecklistProvider } from "./checklist/index.js";
import { unwiredChecklistProvider, type ChecklistProvider } from "./checklistProvider.js";
import { systemClock } from "./clock.js";
import { loadConfig } from "./config.js";
import { HubHttpClient } from "./hub/http.js";
import { StandInHub, StandInHubAuth } from "./hub/standin.js";
import type { HubAuth, HubClient } from "./hub/types.js";
import { log } from "./log.js";
import { LogAlertSink } from "./monitor/alerts.js";
import { assertNoRuntimeStandInsInProduction, assertNoStandInsInProduction } from "./standins.js";
import { GcsStorage } from "./storage/gcs.js";
import { LocalFolderStorage } from "./storage/local.js";
import type { StorageBackend } from "./storage/types.js";
import { JsonFileStore } from "./store.js";

async function main(): Promise<void> {
  const config = loadConfig();
  assertNoStandInsInProduction();

  const hubHttp = config.hubMode === "http" || config.hubAuthMode === "http" ? new HubHttpClient(config.hubBaseUrl, config.hubTimeoutMs) : null;
  const hubAuth: HubAuth = config.hubAuthMode === "http" ? hubHttp! : new StandInHubAuth(config.devSigninCode, config.engineers);
  const hub: HubClient = config.hubMode === "http" ? hubHttp! : new StandInHub();

  let storage: StorageBackend;
  if (config.storageMode === "gcs") {
    const { Storage } = await import("@google-cloud/storage");
    // Credentials: Application Default Credentials (service account site-capture-server, docs/HANDOFF.md §4).
    storage = new GcsStorage(new Storage(config.gcpProjectId ? { projectId: config.gcpProjectId } : {}).bucket(config.gcsBucket));
  } else {
    storage = new LocalFolderStorage(config.localBucketDir, config.publicBaseUrl, config.sessionSecret, systemClock, config.maxFileBytes);
  }

  // Agent E's provider: standard list + plan gen questions (stand-in source unless QUESTIONS_SOURCE=http) + Fable
  // (stand-in unless AWS credentials are present). Reads its settings from the environment.
  const checklist: ChecklistProvider = createChecklistProvider({ env: process.env });

  const alertSink = new LogAlertSink();
  const created = createApp({
    config,
    clock: systemClock,
    store: new JsonFileStore(resolve(config.dataDir, "state.json")),
    hubAuth,
    hub,
    storage,
    checklist,
    alertSink,
  });
  assertNoRuntimeStandInsInProduction([...created.runtimeStandIns(), alertSink.standIn]);

  const server = created.app.listen(config.port, config.host, () => {
    log("info", "server.started", {}, { host: config.host, port: config.port, version: config.version, env: config.nodeEnv });
    for (const s of created.standInsActive()) log("warn", "server.standin_active", {}, { standin: s });
    log("warn", "server.standin_active", {}, { standin: alertSink.standIn, listed_in_contract: false });
    if (hubAuth.standIn) {
      // Dev console only (stderr, not the structured log). Never printed in production (stand-ins refuse to start there).
      process.stderr.write(
        `\n  STAND-IN hub_auth: sign in with an allow-listed email and code ${config.devSigninCode}\n` +
          `  allow-listed engineers: ${config.engineers.map((e) => e.engineer_id).join(", ")} (emails: see ENGINEERS_JSON / README)\n` +
          `  app server URL: ${config.publicBaseUrl}/v1\n\n`,
      );
    }
    if (checklist === unwiredChecklistProvider) process.stderr.write("  NOTE: checklist provider not wired yet; GET /projects/{n}/checklist answers SERVER_ERROR\n\n");
  });

  const sweep = setInterval(() => {
    created.monitor.sweep().catch((e: Error) => log("error", "server.error", { code: "SERVER_ERROR" }, { where: "monitor.sweep", error: e.name }));
  }, config.sweepIntervalMs);
  sweep.unref();

  const stop = () => {
    clearInterval(sweep);
    server.close(() => process.exit(0));
  };
  process.on("SIGINT", stop);
  process.on("SIGTERM", stop);
}

main().catch((e: Error) => {
  process.stderr.write(`server failed to start: ${e.message}\n`);
  process.exit(1);
});
