import { SLACK_BOT_TOKEN, SLACK_CHANNEL_ID, SLACK_WEBHOOK, type SlackTarget } from "./monitor/slack.js";
import { GOOGLE_CLIENT_ID, type GoogleConfig } from "./auth/google.js";
import { isProduction } from "./standins.js";
import { fableFilesSettings } from "./checklist/projectFiles.js";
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
/**
 * Who may sign in. "hub_cp": any Hub CP (Hub POST /v1/cp/verify says yes), plus the optional ENGINEERS_* list
 * (e.g. office staff who have a Hub account). "allow_list": only the ENGINEERS_* list (the stand-in dev flow).
 */
export type EngineerAccess = "hub_cp" | "allow_list";
export type StorageMode = "local" | "gcs";
export type AlertMode = "log" | "smtp" | "slack";
export type FableMode = "standin" | "bedrock";
export type QuestionsMode = "sample" | "http";

export interface SmtpConfig {
  host: string;
  port: number;
  /** true = TLS from the first byte (port 465). false = STARTTLS, which is then required (port 587). */
  secure: boolean;
  user: string;
  /** Never logged, never printed. */
  password: string;
  from: string;
  to: string[];
}

export interface PostHogConfig {
  apiKey: string;
  host: string;
}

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
  /** allow_list: the only people who can sign in. hub_cp: extra people besides Hub CPs (may be empty). */
  engineers: EngineerEntry[];
  engineerAccess: EngineerAccess;
  hubAuthMode: HubMode;
  hubMode: HubMode;
  hubBaseUrl: string;
  hubTimeoutMs: number;
  /** Hosts Hub's project-file download URLs may point at (our server fetches them). */
  hubFileHosts: string[];
  /** STAND-IN hub_auth only: the sign-in code every dev engineer uses. Printed to the dev console, never logged. */
  devSigninCode: string;
  storageMode: StorageMode;
  localBucketDir: string;
  gcsBucket: string;
  gcpProjectId: string;
  dataDir: string;
  maxFileBytes: number;
  /** v2: largest file accepted through a resumable session (UPLOAD_FILE_TOO_LARGE above). */
  maxResumableFileBytes: number;
  /** v2: chunk size told to the app; a multiple of 256 KiB (GCS rule). */
  resumableChunkBytes: number;
  /** v2: how long we call a resumable session live (GCS forgets one after a week; we say 6 days). */
  resumableSessionTtlSec: number;
  sweepIntervalMs: number;
  /** Express "trust proxy": false (default: use the socket address) or the number of proxy hops in front of us. */
  trustProxy: false | number;
  /** Requests per minute per signed-in engineer on the /v1 API (uploads go straight to storage and don't count). */
  apiRateLimitPerMin: number;
  /** STAND-IN alert_email when "log". */
  alertMode: AlertMode;
  /** Product analytics (docs/ANALYTICS.md). null = off. */
  posthog: PostHogConfig | null;
  /** "Sign in with Google" (docs/GOOGLE_SIGNIN.md). null = email code only. Needs the real Hub sign-in. */
  google: GoogleConfig | null;
  smtp: SmtpConfig | null;
  /** Where Slack alerts go (ALERT_MODE=slack): the Hub's kind of bot + channel, or a webhook. Secrets: never logged. */
  slack: SlackTarget | null;
  /** STAND-IN fable_checklist when "standin". The provider reads the FABLE_* details itself (checklist/fable.ts). */
  fableMode: FableMode;
  /** STAND-IN question_source when "sample". */
  questionsMode: QuestionsMode;
  /** HUB_LINK_KEY: shared secret Design Hub sends to read GET /v1/hub/site-visits. "" = that endpoint is off. */
  hubLinkKey: string;
  /** The plan generator export after finalize (docs/PLANGEN_HANDOFF.md, D-PG-1). "off" only for tests and drills. */
  plangenExport: "on" | "off";
  /** python 3 program that runs tools/plangen_export/export.py. */
  plangenPython: string;
  /** Tries per visit, and the wait before the 2nd try (doubled after each failed try). */
  plangenAttempts: number;
  plangenRetryMs: number;
}

/** Start-up refused: every problem found, each naming the setting (never its value). */
export class ConfigError extends Error {
  constructor(readonly problems: string[]) {
    super(`settings problem${problems.length === 1 ? "" : "s"}:\n${problems.map((p) => `  - ${p}`).join("\n")}`);
    this.name = "ConfigError";
  }
}

/** Same pattern as the package schema's engineer_id (contracts/package-schema). */
export const ENGINEER_ID = /^ENG-[0-9A-Z]{4,}$/;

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

/** The dev allow-list used when none is configured: one made-up engineer (the sample package's engineer). */
export const DEV_ENGINEERS: EngineerEntry[] = [
  { email: "dev.engineer@example.invalid", engineer_id: "ENG-0007", name: "Sample Engineer (fictional)" },
];

const isHttps = (u: string) => {
  try {
    return new URL(u).protocol === "https:";
  } catch {
    return false;
  }
};
const isUrl = (u: string) => {
  try {
    const p = new URL(u).protocol;
    return p === "https:" || p === "http:";
  } catch {
    return false;
  }
};

/**
 * Reads every setting and checks it. Throws ConfigError listing ALL problems at once (each names the setting; values
 * are never printed). In production (anything but NODE_ENV development/test) it is strict: real secrets, an
 * allow-list, https URLs, and every connection switched from its stand-in to the real one.
 */
/**
 * QUESTIONS_* settings, read once here for both loadConfig (the settings check) and the checklist provider
 * (questionSourceFromEnv), so a stray space cannot make the two disagree.
 */
export function questionsSettings(env: NodeJS.ProcessEnv): { mode: string; urlTemplate: string; bearerToken: string; timeoutMs: number | undefined } {
  const t = (k: string) => (env[k] ?? "").trim();
  const timeout = Number(t("QUESTIONS_TIMEOUT_MS"));
  return {
    mode: t("QUESTIONS_SOURCE") || "sample",
    urlTemplate: t("QUESTIONS_URL_TEMPLATE"),
    bearerToken: t("QUESTIONS_BEARER_TOKEN"),
    timeoutMs: Number.isFinite(timeout) && timeout > 0 ? timeout : undefined,
  };
}

export const DEFAULT_FABLE_CACHE_MAX = 2000;
export const DEFAULT_FABLE_WARMUP_MAX = 20;
export const DEFAULT_FABLE_RETRY_AFTER_SEC = 300;

export interface FableOnceSettings {
  /** FABLE_CACHE_MAX: most projects whose Fable items are kept; the oldest are dropped past this. */
  cacheMax: number;
  /** FABLE_WARMUP: start Fable in the background when a project list is loaded. */
  warmup: boolean;
  /** FABLE_WARMUP_MAX: most projects one list load may start (a cost guard for long lists). */
  warmupMax: number;
  /** FABLE_RETRY_AFTER_SEC: after a failed call, wait this long before asking Fable again for that project. */
  retryAfterMs: number;
  /** Bad values, in plain words (the default is used for each). */
  problems: string[];
}

/**
 * The "Fable once per project" settings. One reader for the start-up check (loadConfig) and the checklist provider.
 */
export function fableOnceSettings(env: NodeJS.ProcessEnv): FableOnceSettings {
  const problems: string[] = [];
  const int = (key: string, dflt: number, min: number, max: number): number => {
    const v = (env[key] ?? "").trim();
    if (v === "") return dflt;
    const n = Number(v);
    if (!Number.isInteger(n) || n < min || n > max) {
      problems.push(`${key} must be a whole number from ${min} to ${max}`);
      return dflt;
    }
    return n;
  };
  const warm = (env.FABLE_WARMUP ?? "").trim().toLowerCase() || "on";
  if (warm !== "on" && warm !== "off") problems.push("FABLE_WARMUP must be one of: on, off");
  return {
    cacheMax: int("FABLE_CACHE_MAX", DEFAULT_FABLE_CACHE_MAX, 1, 20_000),
    // A bad value turns the warm-up off rather than on: it is the part that spends money without a request.
    warmup: warm === "on",
    warmupMax: int("FABLE_WARMUP_MAX", DEFAULT_FABLE_WARMUP_MAX, 0, 200),
    retryAfterMs: int("FABLE_RETRY_AFTER_SEC", DEFAULT_FABLE_RETRY_AFTER_SEC, 0, 24 * 3600) * 1000,
    problems,
  };
}

export function loadConfig(env: NodeJS.ProcessEnv = process.env): Config {
  const problems: string[] = [];
  const nodeEnv = (env.NODE_ENV ?? "").trim().toLowerCase() || "production";
  const production = isProduction(env);
  const serverDir = resolve(repoRoot, "server");

  const int = (key: string, dflt: number, min = 0, max = Number.MAX_SAFE_INTEGER): number => {
    const v = env[key];
    if (v === undefined || v.trim() === "") return dflt;
    const n = Number(v);
    if (!Number.isFinite(n) || !Number.isInteger(n) || n < min || n > max) {
      problems.push(`${key} must be a whole number from ${min} to ${max}`);
      return dflt;
    }
    return n;
  };
  const mode = <T extends string>(key: string, allowed: readonly T[], dflt: T): T => {
    const v = (env[key] ?? "").trim() || dflt;
    if (!allowed.includes(v as T)) {
      problems.push(`${key} must be one of: ${allowed.join(", ")}`);
      return dflt;
    }
    return v as T;
  };
  const text = (key: string) => (env[key] ?? "").trim();

  const host = text("HOST") || "127.0.0.1";
  const port = int("PORT", 8080, 0, 65535);

  let sessionSecret: Buffer = randomBytes(32); // dev: sessions end when the server restarts; refresh tokens still work
  if (env.SESSION_SECRET) {
    if (env.SESSION_SECRET.length < 32) problems.push("SESSION_SECRET must be at least 32 characters");
    else sessionSecret = Buffer.from(env.SESSION_SECRET, "utf8");
  } else if (production) {
    problems.push("SESSION_SECRET is required in production (32+ random characters, from the secret store)");
  }

  const hubAuthMode = mode("HUB_AUTH_MODE", ["standin", "http"] as const, "standin");
  // Real Hub sign-in: any Hub CP may sign in. Stand-in sign-in: the dev allow-list, as before.
  const engineerAccess = mode("ENGINEER_ACCESS", ["hub_cp", "allow_list"] as const, hubAuthMode === "http" ? "hub_cp" : "allow_list");

  // hub_cp with the real Hub and no list: nobody extra (CPs come from Hub). Otherwise the dev list as before.
  let engineers: EngineerEntry[] = engineerAccess === "hub_cp" && hubAuthMode === "http" ? [] : DEV_ENGINEERS;
  try {
    if (env.ENGINEERS_FILE) engineers = parseEngineers(readFileSync(env.ENGINEERS_FILE, "utf8"));
    else if (env.ENGINEERS_JSON) engineers = parseEngineers(env.ENGINEERS_JSON);
    else if (production && engineerAccess === "allow_list") {
      problems.push("ENGINEERS_FILE or ENGINEERS_JSON is required in production when ENGINEER_ACCESS=allow_list (the engineer allow-list)");
    }
  } catch (e) {
    const which = env.ENGINEERS_FILE ? "ENGINEERS_FILE" : "ENGINEERS_JSON";
    // parseEngineers' own messages name the entry index and field, never an email. A JSON syntax error message quotes
    // part of the input (it could hold an email), so only its kind is reported.
    problems.push(e instanceof SyntaxError ? `${which} is not valid JSON` : `${which} is not a valid allow-list: ${(e as Error).message}`);
  }

  const hubMode = mode("HUB_MODE", ["standin", "http"] as const, "standin");
  const hubBaseUrl = text("HUB_BASE_URL").replace(/\/+$/, "");
  if (hubAuthMode === "http" || hubMode === "http") {
    if (!hubBaseUrl) problems.push("HUB_BASE_URL is required when HUB_AUTH_MODE or HUB_MODE is http");
    else if (!isUrl(hubBaseUrl)) problems.push("HUB_BASE_URL must be an http(s) URL");
    else if (production && !isHttps(hubBaseUrl)) problems.push("HUB_BASE_URL must be https in production");
  }

  const storageMode = mode("STORAGE_MODE", ["local", "gcs"] as const, "local");
  const gcsBucket = text("CAPTURE_BUCKET");
  if (storageMode === "gcs") {
    if (!gcsBucket) problems.push("CAPTURE_BUCKET is required when STORAGE_MODE=gcs");
    else if (!/^[a-z0-9][a-z0-9._-]{1,61}[a-z0-9]$/.test(gcsBucket)) problems.push("CAPTURE_BUCKET is not a valid bucket name");
  }

  const devSigninCode = env.DEV_SIGNIN_CODE || String(randomInt(100000, 1000000));
  if (!/^[0-9]{6}$/.test(devSigninCode)) problems.push("DEV_SIGNIN_CODE must be 6 digits");

  // On Render, RENDER_EXTERNAL_URL is the service's own https address (docs/RENDER.md): no need to type it.
  const publicBaseUrl = (text("PUBLIC_BASE_URL") || text("RENDER_EXTERNAL_URL") || `http://${host === "0.0.0.0" ? "127.0.0.1" : host}:${port}`).replace(/\/+$/, "");
  if (!isUrl(publicBaseUrl)) problems.push("PUBLIC_BASE_URL must be an http(s) URL");
  else if (production && !text("PUBLIC_BASE_URL") && !text("RENDER_EXTERNAL_URL")) problems.push("PUBLIC_BASE_URL is required in production (the https address the app uses)");
  else if (production && !isHttps(publicBaseUrl)) problems.push("PUBLIC_BASE_URL must be https in production");

  let trustProxy: false | number = false;
  const tp = text("TRUST_PROXY").toLowerCase();
  if (tp && tp !== "false" && tp !== "0") {
    if (/^[1-9]$/.test(tp)) trustProxy = Number(tp);
    else problems.push("TRUST_PROXY must be false or the number of proxy hops in front of the server (1-9)");
  }

  // Slack is the default as soon as a bot token or a webhook is set (Talha, 19 Dec 2026: alerts on Slack only, the same
  // way as the Hub: its bot token + a channel ID).
  const slackSet = !!(text("SLACK_BOT_TOKEN") || text("SLACK_CHANNEL_ID") || text("SLACK_WEBHOOK_URL"));
  const alertMode = mode("ALERT_MODE", ["log", "smtp", "slack"] as const, slackSet ? "slack" : "log");
  let slack: SlackTarget | null = null;
  if (alertMode === "slack") {
    const token = text("SLACK_BOT_TOKEN"), channel = text("SLACK_CHANNEL_ID"), hook = text("SLACK_WEBHOOK_URL");
    if (token || channel) {
      if (!token || !channel) problems.push("SLACK_BOT_TOKEN and SLACK_CHANNEL_ID must be set together");
      else if (!SLACK_BOT_TOKEN.test(token)) problems.push("SLACK_BOT_TOKEN must be a bot token (xoxb-...)");
      else if (!SLACK_CHANNEL_ID.test(channel)) problems.push("SLACK_CHANNEL_ID must be a channel ID like C0123ABCD (Slack: channel name > About), not #name");
      else slack = { kind: "bot", token, channel };
    } else if (hook) {
      if (!SLACK_WEBHOOK.test(hook)) problems.push("SLACK_WEBHOOK_URL must be a Slack incoming webhook (https://hooks.slack.com/services/...)");
      else slack = { kind: "webhook", url: hook };
    } else {
      problems.push("ALERT_MODE=slack needs SLACK_BOT_TOKEN + SLACK_CHANNEL_ID (or SLACK_WEBHOOK_URL)");
    }
  }
  let smtp: SmtpConfig | null = null;
  if (alertMode === "smtp") {
    const missing = ["SMTP_HOST", "ALERT_EMAIL_FROM", "ALERT_EMAIL_TO"].filter((k) => !text(k));
    for (const k of missing) problems.push(`${k} is required when ALERT_MODE=smtp`);
    const secure = (text("SMTP_SECURE") || "false").toLowerCase();
    if (secure !== "true" && secure !== "false") problems.push("SMTP_SECURE must be true or false");
    if (!!text("SMTP_USER") !== !!env.SMTP_PASSWORD) problems.push("SMTP_USER and SMTP_PASSWORD must be set together");
    const to = text("ALERT_EMAIL_TO").split(",").map((x) => x.trim()).filter(Boolean);
    if (to.some((x) => !/^[^\s@]+@[^\s@]+$/.test(x)) || (text("ALERT_EMAIL_FROM") && !/^[^\s@]+@[^\s@]+$/.test(text("ALERT_EMAIL_FROM")))) {
      problems.push("ALERT_EMAIL_TO / ALERT_EMAIL_FROM must be email addresses (comma-separated for several recipients)");
    }
    smtp = {
      host: text("SMTP_HOST"),
      port: int("SMTP_PORT", secure === "true" ? 465 : 587, 1, 65535),
      secure: secure === "true",
      user: text("SMTP_USER"),
      password: env.SMTP_PASSWORD ?? "",
      from: text("ALERT_EMAIL_FROM"),
      to,
    };
  }

  const fableMode = mode("FABLE_MODE", ["standin", "bedrock"] as const, "standin");
  problems.push(...fableOnceSettings(env).problems);
  problems.push(...fableFilesSettings(env).problems);
  const qs = questionsSettings(env);
  let questionsMode: QuestionsMode = "sample";
  if (qs.mode === "sample" || qs.mode === "http") questionsMode = qs.mode;
  else problems.push("QUESTIONS_SOURCE must be one of: sample, http");
  if (questionsMode === "http") {
    const t = qs.urlTemplate;
    if (!t) problems.push("QUESTIONS_URL_TEMPLATE is required when QUESTIONS_SOURCE=http");
    else if (!t.includes("{project_number}")) problems.push("QUESTIONS_URL_TEMPLATE must contain {project_number}");
    else if (!isUrl(t.replace("{project_number}", "0000000001"))) problems.push("QUESTIONS_URL_TEMPLATE must be an http(s) URL");
    else if (production && !isHttps(t.replace("{project_number}", "0000000001"))) problems.push("QUESTIONS_URL_TEMPLATE must be https in production");
  }

  if (production) {
    // Every connection must be the real one (contracts/standins.json; docs/HANDOFF.md section 6).
    if (hubAuthMode !== "http") problems.push("HUB_AUTH_MODE is standin (STAND-IN hub_auth): set HUB_AUTH_MODE=http and HUB_BASE_URL");
    if (hubMode !== "http") problems.push("HUB_MODE is standin (STAND-IN hub_projects): set HUB_MODE=http and HUB_BASE_URL");
    if (storageMode !== "gcs") problems.push("STORAGE_MODE is local (STAND-IN storage_bucket): set STORAGE_MODE=gcs and CAPTURE_BUCKET");
    if (questionsMode !== "http") problems.push("QUESTIONS_SOURCE is sample (STAND-IN question_source): set QUESTIONS_SOURCE=http and QUESTIONS_URL_TEMPLATE");
    if (fableMode !== "bedrock") problems.push("FABLE_MODE is standin (STAND-IN fable_checklist): set FABLE_MODE=bedrock, FABLE_MODEL_ID, FABLE_AWS_REGION and AWS credentials");
    if (alertMode === "log") problems.push("ALERT_MODE is log (STAND-IN alert_email): set SLACK_BOT_TOKEN + SLACK_CHANNEL_ID (Slack alerts), or ALERT_MODE=smtp and the SMTP_* / ALERT_EMAIL_* settings");
    if (env.DEV_SIGNIN_CODE) problems.push("DEV_SIGNIN_CODE must not be set in production");
  }

  const resumableChunkBytes = int("RESUMABLE_CHUNK_BYTES", 16 * 1024 * 1024, 262_144, 1024 * 1024 * 1024);
  if (resumableChunkBytes % 262_144 !== 0) problems.push("RESUMABLE_CHUNK_BYTES must be a multiple of 262144 (256 KiB)");
  // PostHog (docs/ANALYTICS.md): off unless a project key is set. The key is PostHog's public project key ("phc_..."),
  // still kept out of the repository and set on the host.
  let posthog: PostHogConfig | null = null;
  if (text("POSTHOG_API_KEY")) {
    const phHost = (text("POSTHOG_HOST") || "https://us.i.posthog.com").replace(/\/+$/, "");
    if (!isHttps(phHost)) problems.push("POSTHOG_HOST must be an https address (e.g. https://us.i.posthog.com)");
    posthog = { apiKey: text("POSTHOG_API_KEY"), host: phHost };
  } else if (text("POSTHOG_HOST")) problems.push("POSTHOG_HOST is set but POSTHOG_API_KEY is not");

  // Google sign-in (docs/GOOGLE_SIGNIN.md): both settings, or neither (email code only). Only with the real Hub sign-in.
  let google: GoogleConfig | null = null;
  const gClient = text("GOOGLE_IOS_CLIENT_ID");
  const fbKey = text("FIREBASE_WEB_API_KEY");
  if (gClient || fbKey) {
    if (!gClient || !fbKey) problems.push("GOOGLE_IOS_CLIENT_ID and FIREBASE_WEB_API_KEY must be set together");
    else if (!GOOGLE_CLIENT_ID.test(gClient)) problems.push("GOOGLE_IOS_CLIENT_ID must look like 1234-abc.apps.googleusercontent.com");
    else if (hubAuthMode !== "http") problems.push("Google sign-in needs HUB_AUTH_MODE=http");
    else google = { iosClientId: gClient, firebaseApiKey: fbKey };
  }

  // Link back to Design Hub (docs/HANDOFF.md H-5): optional; a secret set on the host, never in render.yaml.
  const hubLinkKey = text("HUB_LINK_KEY");
  if (hubLinkKey && hubLinkKey.length < 32) problems.push("HUB_LINK_KEY must be at least 32 characters (or not set)");

  const dataDir = resolve(text("DATA_DIR") || resolve(serverDir, ".data"));
  const config: Config = {
    nodeEnv,
    version: readServerVersion(serverDir),
    host,
    port,
    publicBaseUrl,
    sessionSecret,
    accessTtlSec: int("ACCESS_TTL_SEC", 3600, 60, 24 * 3600),
    refreshTtlSec: int("REFRESH_TTL_SEC", 30 * 24 * 3600, 3600, 90 * 24 * 3600),
    // GCS allows up to 7 days; our upload and download URLs are short-lived by design (15 min default).
    signedUrlTtlSec: int("SIGNED_URL_TTL_SEC", 15 * 60, 60, 3600),
    engineers,
    engineerAccess,
    hubAuthMode,
    hubMode,
    hubBaseUrl,
    hubTimeoutMs: int("HUB_TIMEOUT_MS", 10_000, 100, 120_000),
    hubFileHosts: (text("HUB_FILE_HOSTS") || "storage.googleapis.com").split(",").map((h) => h.trim().toLowerCase()).filter(Boolean),
    devSigninCode,
    storageMode,
    localBucketDir: resolve(text("LOCAL_BUCKET_DIR") || resolve(dataDir, "bucket")),
    gcsBucket,
    gcpProjectId: text("GCP_PROJECT_ID"),
    dataDir,
    maxFileBytes: int("MAX_FILE_BYTES", 1024 * 1024 * 1024, 1, 5 * 1024 * 1024 * 1024),
    maxResumableFileBytes: int("MAX_RESUMABLE_FILE_BYTES", 4 * 1024 ** 3, 1, 5 * 1024 ** 4),
    resumableChunkBytes,
    resumableSessionTtlSec: int("RESUMABLE_SESSION_TTL_SEC", 6 * 24 * 3600, 3600, 7 * 24 * 3600),
    sweepIntervalMs: int("SWEEP_INTERVAL_MS", 10 * 60_000, 1000),
    trustProxy,
    apiRateLimitPerMin: int("API_RATE_LIMIT_PER_MIN", 600, 1, 100_000),
    alertMode,
    posthog,
    google,
    smtp,
    slack,
    fableMode,
    questionsMode,
    hubLinkKey,
    plangenExport: mode("PLANGEN_EXPORT", ["on", "off"] as const, "on"),
    plangenPython: text("PLANGEN_PYTHON") || "python3",
    plangenAttempts: int("PLANGEN_ATTEMPTS", 3, 1, 10),
    plangenRetryMs: int("PLANGEN_RETRY_MS", 30_000, 0, 3_600_000),
  };
  if (problems.length) throw new ConfigError(problems);
  return config;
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
    engineerAccess: "allow_list",
    hubAuthMode: "standin",
    hubMode: "standin",
    hubBaseUrl: "",
    hubTimeoutMs: 2000,
    hubFileHosts: ["storage.googleapis.com"],
    devSigninCode: "246810",
    storageMode: "local",
    localBucketDir: "/nonexistent",
    gcsBucket: "",
    gcpProjectId: "",
    dataDir: "/nonexistent",
    maxFileBytes: 50 * 1024 * 1024,
    maxResumableFileBytes: 4 * 1024 ** 3,
    resumableChunkBytes: 16 * 1024 * 1024,
    resumableSessionTtlSec: 6 * 24 * 3600,
    sweepIntervalMs: 600_000,
    trustProxy: false,
    apiRateLimitPerMin: 10_000,
    alertMode: "log",
    posthog: null,
    google: null,
    smtp: null,
    slack: null,
    fableMode: "standin",
    questionsMode: "sample",
    hubLinkKey: "",
    plangenExport: "off",
    plangenPython: "python3",
    plangenAttempts: 3,
    plangenRetryMs: 0,
    ...over,
  };
}
