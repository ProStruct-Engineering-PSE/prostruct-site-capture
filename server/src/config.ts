import { isProduction } from "./standins.js";
// Server configuration. Everything comes from environment variables (see server/README.md and server/.env.example).
// No secrets in the repo: dev defaults are random per start or obviously fake.
import { randomBytes, randomInt } from "node:crypto";
import { readFileSync } from "node:fs";
import { resolve } from "node:path";
import { repoRoot } from "./contracts.js";

export interface EngineerEntry {
  /** Lower-case email; used only to match sign-in. Never logged, never sent to the app. */
  email: string;
  engineer_id: string;
  name: string;
}

export type HubMode = "standin" | "http";
export type StorageMode = "local" | "gcs";

export interface Config {
  nodeEnv: string;
  version: string;
  host: string;
  port: number;
  /** Base URL the app reaches this server at (used for local signed URLs), e.g. http://192.168.1.20:8080 */
  publicBaseUrl: string;
  /** HS256 key for our own access tokens and our own signed URLs. */
  sessionSecret: Buffer;
  accessTtlSec: number;
  refreshTtlSec: number;
  signedUrlTtlSec: number;
  engineers: EngineerEntry[];
  hubAuthMode: HubMode;
  hubMode: HubMode;
  hubBaseUrl: string;
  hubTimeoutMs: number;
  /** STAND-IN hub_auth only: the sign-in code every dev engineer uses. Printed to the dev console, never logged. */
  devSigninCode: string;
  storageMode: StorageMode;
  localBucketDir: string;
  gcsBucket: string;
  gcpProjectId: string;
  dataDir: string;
  maxFileBytes: number;
  sweepIntervalMs: number;
}

const ENGINEER_ID = /^ENG-[0-9A-Z]{4,}$/;

export function parseEngineers(raw: string): EngineerEntry[] {
  const list = JSON.parse(raw) as unknown;
  if (!Array.isArray(list)) throw new Error("engineer allow-list must be a JSON array");
  return list.map((e, i) => {
    const o = e as Record<string, unknown>;
    if (typeof o.email !== "string" || !o.email.includes("@")) throw new Error(`engineer ${i}: email missing`);
    if (typeof o.engineer_id !== "string" || !ENGINEER_ID.test(o.engineer_id)) {
      throw new Error(`engineer ${i}: engineer_id must match ${ENGINEER_ID}`);
    }
    if (typeof o.name !== "string" || !o.name.trim()) throw new Error(`engineer ${i}: name missing`);
    return { email: o.email.trim().toLowerCase(), engineer_id: o.engineer_id, name: o.name.trim() };
  });
}

function int(env: NodeJS.ProcessEnv, key: string, dflt: number): number {
  const v = env[key];
  if (v === undefined || v === "") return dflt;
  const n = Number(v);
  if (!Number.isFinite(n) || n < 0) throw new Error(`${key} must be a non-negative number`);
  return n;
}

function mode<T extends string>(env: NodeJS.ProcessEnv, key: string, allowed: readonly T[], dflt: T): T {
  const v = (env[key] ?? "").trim() || dflt;
  if (!allowed.includes(v as T)) throw new Error(`${key} must be one of ${allowed.join(", ")}`);
  return v as T;
}

/** The dev allow-list used when none is configured: one made-up engineer (the sample package's engineer). */
export const DEV_ENGINEERS: EngineerEntry[] = [
  { email: "dev.engineer@example.invalid", engineer_id: "ENG-0007", name: "Sample Engineer (fictional)" },
];

export function loadConfig(env: NodeJS.ProcessEnv = process.env): Config {
  const nodeEnv = (env.NODE_ENV ?? "").trim().toLowerCase() || "production";
  const production = isProduction(env);
  const serverDir = resolve(repoRoot, "server");
  const host = env.HOST || "127.0.0.1";
  const port = int(env, "PORT", 8080);

  let sessionSecret: Buffer;
  if (env.SESSION_SECRET) {
    if (env.SESSION_SECRET.length < 32) throw new Error("SESSION_SECRET must be at least 32 characters");
    sessionSecret = Buffer.from(env.SESSION_SECRET, "utf8");
  } else if (production) {
    throw new Error("SESSION_SECRET is required in production");
  } else {
    sessionSecret = randomBytes(32); // dev: sessions end when the server restarts; refresh tokens still work
  }

  let engineers: EngineerEntry[];
  if (env.ENGINEERS_FILE) engineers = parseEngineers(readFileSync(env.ENGINEERS_FILE, "utf8"));
  else if (env.ENGINEERS_JSON) engineers = parseEngineers(env.ENGINEERS_JSON);
  else if (production) throw new Error("ENGINEERS_FILE or ENGINEERS_JSON is required in production");
  else engineers = DEV_ENGINEERS;

  const hubAuthMode = mode(env, "HUB_AUTH_MODE", ["standin", "http"] as const, "standin");
  const hubMode = mode(env, "HUB_MODE", ["standin", "http"] as const, "standin");
  const hubBaseUrl = (env.HUB_BASE_URL ?? "").replace(/\/+$/, "");
  if ((hubAuthMode === "http" || hubMode === "http") && !hubBaseUrl) throw new Error("HUB_BASE_URL is required");

  const storageMode = mode(env, "STORAGE_MODE", ["local", "gcs"] as const, "local");
  const gcsBucket = env.CAPTURE_BUCKET ?? "";
  if (storageMode === "gcs" && !gcsBucket) throw new Error("CAPTURE_BUCKET is required when STORAGE_MODE=gcs");

  const devSigninCode = env.DEV_SIGNIN_CODE || String(randomInt(100000, 1000000));
  if (!/^[0-9]{6}$/.test(devSigninCode)) throw new Error("DEV_SIGNIN_CODE must be 6 digits");

  const dataDir = resolve(env.DATA_DIR || resolve(serverDir, ".data"));
  return {
    nodeEnv,
    version: readServerVersion(serverDir),
    host,
    port,
    publicBaseUrl: (env.PUBLIC_BASE_URL || `http://${host === "0.0.0.0" ? "127.0.0.1" : host}:${port}`).replace(/\/+$/, ""),
    sessionSecret,
    accessTtlSec: int(env, "ACCESS_TTL_SEC", 3600),
    refreshTtlSec: int(env, "REFRESH_TTL_SEC", 30 * 24 * 3600),
    signedUrlTtlSec: int(env, "SIGNED_URL_TTL_SEC", 15 * 60),
    engineers,
    hubAuthMode,
    hubMode,
    hubBaseUrl,
    hubTimeoutMs: int(env, "HUB_TIMEOUT_MS", 10_000),
    devSigninCode,
    storageMode,
    localBucketDir: resolve(env.LOCAL_BUCKET_DIR || resolve(dataDir, "bucket")),
    gcsBucket,
    gcpProjectId: env.GCP_PROJECT_ID ?? "",
    dataDir,
    maxFileBytes: int(env, "MAX_FILE_BYTES", 1024 * 1024 * 1024),
    sweepIntervalMs: int(env, "SWEEP_INTERVAL_MS", 10 * 60_000),
  };
}

function readServerVersion(serverDir: string): string {
  try {
    return (JSON.parse(readFileSync(resolve(serverDir, "package.json"), "utf8")) as { version: string }).version;
  } catch {
    return "0.0.0";
  }
}

/** A config for tests: no env, fixed secrets, temp dirs given by the caller. */
export function testConfig(over: Partial<Config> = {}): Config {
  return {
    nodeEnv: "test",
    version: "0.1.0-test",
    host: "127.0.0.1",
    port: 0,
    publicBaseUrl: "http://127.0.0.1:0",
    sessionSecret: Buffer.from("test-session-secret-not-real-0123456789", "utf8"),
    accessTtlSec: 3600,
    refreshTtlSec: 30 * 24 * 3600,
    signedUrlTtlSec: 900,
    engineers: [
      { email: "eng.one@example.invalid", engineer_id: "ENG-0007", name: "Sample Engineer (fictional)" },
      { email: "eng.two@example.invalid", engineer_id: "ENG-0008", name: "Second Engineer (fictional)" },
    ],
    hubAuthMode: "standin",
    hubMode: "standin",
    hubBaseUrl: "",
    hubTimeoutMs: 2000,
    devSigninCode: "246810",
    storageMode: "local",
    localBucketDir: "/nonexistent",
    gcsBucket: "",
    gcpProjectId: "",
    dataDir: "/nonexistent",
    maxFileBytes: 50 * 1024 * 1024,
    sweepIntervalMs: 600_000,
    ...over,
  };
}
