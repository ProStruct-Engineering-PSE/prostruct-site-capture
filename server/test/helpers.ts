// Test harness: the real app on a random local port, with stand-ins, a FakeClock and a temp folder bucket.
import type { GoogleSignIn } from "../src/auth/google.js";
import { createServer, type Server } from "node:http";
import { mkdtempSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import type { AddressInfo } from "node:net";
import { createApp, type CreatedApp } from "../src/app.js";
import type { ChecklistProvider, ChecklistResponseBody } from "../src/checklistProvider.js";
import { FakeClock } from "../src/clock.js";
import { testConfig, type Config } from "../src/config.js";
import { StandInHub, StandInHubAuth } from "../src/hub/standin.js";
import type { HubAuth, HubClient } from "../src/hub/types.js";
import { setLogSink } from "../src/log.js";
import type { ExportRunner } from "../src/plangen/exporter.js";
import type { Alert, AlertSink } from "../src/monitor/alerts.js";
import { LocalFolderStorage } from "../src/storage/local.js";
import type { StorageBackend } from "../src/storage/types.js";
import { MemoryStore, type Store } from "../src/store.js";

export const ENG1 = "eng.one@example.invalid";
export const ENG2 = "eng.two@example.invalid";

/** Collects log lines (parsed) instead of printing them. */
export function captureLogs(): { lines: Record<string, unknown>[]; raw: string[]; events: (name: string) => Record<string, unknown>[] } {
  const raw: string[] = [];
  const lines: Record<string, unknown>[] = [];
  setLogSink((l) => {
    raw.push(l);
    lines.push(JSON.parse(l) as Record<string, unknown>);
  });
  return { lines, raw, events: (name) => lines.filter((l) => l.event === name) };
}

export class MemoryAlertSink implements AlertSink {
  readonly standIn = null;
  sent: Alert[] = [];
  async send(a: Alert): Promise<void> {
    this.sent.push(a);
  }
}

export class FakeChecklist implements ChecklistProvider {
  calls: unknown[][] = [];
  async build(...args: Parameters<ChecklistProvider["build"]>): Promise<ChecklistResponseBody> {
    this.calls.push(args);
    return {
      project_number: args[0],
      job_type: args[1],
      standard_list_version: "test-1",
      items: [],
      questions: null,
      question_set_id: null,
      fable: { status: "standin", schema_version: null, error_code: null },
    };
  }
}

export interface Harness {
  base: string;
  clock: FakeClock;
  config: Config;
  store: Store;
  storage: StorageBackend;
  bucketDir: string;
  hub: HubClient;
  hubAuth: HubAuth;
  alerts: MemoryAlertSink;
  checklist: FakeChecklist;
  created: CreatedApp;
  logs: ReturnType<typeof captureLogs>;
  close(): Promise<void>;
  req(method: string, path: string, opts?: { body?: unknown; token?: string; headers?: Record<string, string> }): Promise<{ status: number; json: any; headers: Headers }>;
  signIn(email?: string): Promise<{ access_token: string; refresh_token: string; [k: string]: unknown }>;
}

export async function harness(over: {
  config?: Partial<Config>; hub?: HubClient; hubAuth?: HubAuth;
  storage?: (base: string, h: { clock: FakeClock; bucketDir: string; config: Config }) => StorageBackend;
  /** A real checklist provider instead of FakeChecklist (it gets the harness store and clock). */
  checklistProvider?: (h: { store: Store; clock: FakeClock }) => ChecklistProvider;
  /** Google sign-in with a fake Google (test/google.test.ts). */
  google?: GoogleSignIn | null;
  /** How the plan generator export runs (test/plangen.test.ts); needs config.plangenExport "on". */
  plangenRunner?: ExportRunner;
} = {}): Promise<Harness> {
  const logs = captureLogs();
  const server: Server = createServer();
  await new Promise<void>((ok) => server.listen(0, "127.0.0.1", ok));
  const port = (server.address() as AddressInfo).port;
  const base = `http://127.0.0.1:${port}`;
  const bucketDir = mkdtempSync(join(tmpdir(), "sc-bucket-"));
  const config = testConfig({ publicBaseUrl: base, localBucketDir: bucketDir, ...over.config });
  const clock = new FakeClock("2026-12-18T19:00:00Z");
  const store = new MemoryStore();
  const storage = over.storage
    ? over.storage(base, { clock, bucketDir, config })
    : new LocalFolderStorage(bucketDir, base, config.sessionSecret, clock, config.maxFileBytes);
  const hub = over.hub ?? new StandInHub();
  const hubAuth = over.hubAuth ?? new StandInHubAuth(config.devSigninCode, config.engineers);
  const alerts = new MemoryAlertSink();
  const checklist = new FakeChecklist();
  const created = createApp({ config, clock, store, hubAuth, hub, storage, checklist: over.checklistProvider?.({ store, clock }) ?? checklist, alertSink: alerts, ...(over.google !== undefined ? { google: over.google } : {}), ...(over.plangenRunner ? { plangenRunner: over.plangenRunner } : {}) });
  server.on("request", created.app);

  const req: Harness["req"] = async (method, path, opts = {}) => {
    const res = await fetch(base + path, {
      method,
      headers: {
        ...(opts.body !== undefined ? { "content-type": "application/json" } : {}),
        ...(opts.token ? { authorization: `Bearer ${opts.token}` } : {}),
        ...opts.headers,
      },
      body: opts.body !== undefined ? JSON.stringify(opts.body) : undefined,
    });
    const text = await res.text();
    let json: any = null;
    try {
      json = text ? JSON.parse(text) : null;
    } catch {
      json = text;
    }
    return { status: res.status, json, headers: res.headers };
  };

  return {
    base,
    clock,
    config,
    store,
    storage,
    bucketDir,
    hub,
    hubAuth,
    alerts,
    checklist,
    created,
    logs,
    req,
    async signIn(email = ENG1) {
      const r = await req("POST", "/v1/auth/code/verify", { body: { email, code: config.devSigninCode, device_id: "test-device-1" } });
      if (r.status !== 200) throw new Error(`sign-in failed: ${r.status} ${JSON.stringify(r.json)}`);
      return r.json;
    },
    async close() {
      server.closeAllConnections();
      await new Promise<void>((ok) => server.close(() => ok()));
      rmSync(bucketDir, { recursive: true, force: true });
    },
  };
}
