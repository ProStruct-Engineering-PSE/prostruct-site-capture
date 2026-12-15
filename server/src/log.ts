import { errorCodes, logEvents, neverLogFields } from "./contracts.js";

// Same rules as the app's LogScrubber (CaptureCore/AppLog.swift), so POST /logs from any client is cleaned the same.
const TEXT_MASKS: [RegExp, string][] = [
  [/bearer\s+[A-Za-z0-9._~+/=-]+/gi, "[token]"],
  [/eyJ[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+(\.[A-Za-z0-9_-]+)?/g, "[token]"],
  [/[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}/g, "[email]"],
  [/-?\d{1,3}\.\d{3,}(?:\s*,\s*|\s+)-?\d{1,3}\.\d{3,}/g, "[gps]"],
  [/(\+?1[\s.-]?)?\(?\d{3}\)?[\s.-]\d{3}[\s.-]\d{4}/g, "[phone]"],
  [/\b\d{1,6}\s+(?:[A-Za-z0-9.'-]+\s+){0,5}(?:street|st|avenue|ave|road|rd|boulevard|blvd|lane|ln|drive|dr|way|court|ct|place|pl|terrace|ter|circle|cir|highway|hwy|parkway|pkwy)\b\.?/gi, "[address]"],
];
const DENIED_PARTS = new Set(["address", "gps", "lat", "lon", "lng", "latitude", "longitude", "transcript", "token", "otp",
  "email", "phone", "password", "secret", "authorization", "client", "cookie", "credential", "credentials", "street",
  "location", "coordinates", "coords"]);
// "token" alone is a name PART (access_token, idToken); as a substring it would also hit the Fable cost fields
// input_tokens / output_tokens, which are safe numbers we must keep.
const DENIED_SUBSTRINGS = ["address", "accesstoken", "refreshtoken", "idtoken", "authtoken", "bearer", "transcript",
  "email", "phone", "password", "secret", "latitude", "longitude", "apikey", "api_key"];

/** A field name that must never be logged: the contract list, any name part on the deny list, or a deny substring. */
export function isDeniedField(key: string): boolean {
  const k = key.toLowerCase();
  if (neverLogFields.has(k)) return true;
  if (k.split(/[_\-. ]|(?<=[a-z])(?=[A-Z])/).some((p) => DENIED_PARTS.has(p))) return true;
  const camel = key.replace(/([a-z])([A-Z])/g, "$1_$2").toLowerCase().split(/[_\-. ]/);
  if (camel.some((p) => DENIED_PARTS.has(p))) return true;
  return DENIED_SUBSTRINGS.some((s) => k.includes(s));
}

export type Level = "debug" | "info" | "warn" | "error";
export const LEVELS: readonly Level[] = ["debug", "info", "warn", "error"];
export interface LogContext {
  visit_id?: string | null;
  project_number?: string | null;
  request_id?: string;
  engineer_id?: string;
  app_version?: string | null;
  /** An error code from contracts/errors.json. Anything else under this key is dropped (it could be a sign-in code). */
  code?: string | null;
}

/** Drop never-log fields (any depth) and mask email/phone patterns. */
export function scrub(value: unknown): unknown {
  if (typeof value === "string") return TEXT_MASKS.reduce((s, [re, mask]) => s.replace(re, mask), value);
  if (Array.isArray(value)) return value.map(scrub);
  if (value && typeof value === "object") {
    const out: Record<string, unknown> = {};
    for (const [k, v] of Object.entries(value)) {
      if (k.toLowerCase() !== "code" && isDeniedField(k)) continue;
      // A field named `code` may only hold a contract error code; anything else (e.g. a sign-in code) is dropped.
      if (k.toLowerCase() === "code") {
        if (typeof v === "string" && errorCodes[v]) out[k] = v;
        continue;
      }
      out[k] = scrub(v);
    }
    return out;
  }
  return value;
}

/**
 * Context is scrubbed like fields. `code` is kept only when it is a key of contracts/errors.json (see scrub).
 */
function scrubContext(ctx: LogContext): Record<string, unknown> {
  const out = scrub(ctx) as Record<string, unknown>;
  if (typeof ctx.code === "string" && errorCodes[ctx.code]) out.code = ctx.code;
  return out;
}

/** Supplies the current request's context (request_id, visit_id, ...) so every line logged during a request has it. */
let ambient: () => LogContext | undefined = () => undefined;
export function setAmbientContext(fn: () => LogContext | undefined): void {
  ambient = fn;
}

export type Sink = (line: string) => void;
let sink: Sink = (line) => process.stdout.write(line + "\n");
export function setLogSink(s: Sink): void {
  sink = s;
}

function dropNulls(c: LogContext): LogContext {
  return Object.fromEntries(Object.entries(c).filter(([, v]) => v !== null && v !== undefined)) as LogContext;
}

/** One JSON line per event. Event names must be in contracts/log-events.json. */
export function log(level: Level, event: string, ctx: LogContext = {}, fields: Record<string, unknown> = {}): void {
  if (!logEvents.has(event)) throw new Error(`log event ${event} is not in contracts/log-events.json`);
  const ts = new Date().toISOString();
  // Fields and context cannot replace ts, level or event.
  const merged = { ...dropNulls(ambient() ?? {}), ...ctx };
  const entry = Object.assign({ ts, level, event }, scrub(fields) as object, scrubContext(merged), { ts, level, event });
  sink(JSON.stringify(entry));
}

/**
 * A log line forwarded from the app (POST /logs). Scrubbed again here; tagged source=app; the app's own timestamp is
 * kept as app_ts. Throws for an unknown event (the caller counts those instead of failing the batch).
 */
export function logFromApp(
  entry: { ts: string; level: Level; event: string; fields?: Record<string, unknown> },
  ctx: LogContext,
): void {
  if (!logEvents.has(entry.event)) throw new Error(`log event ${entry.event} is not in contracts/log-events.json`);
  const line = {
    ts: new Date().toISOString(),
    level: entry.level,
    event: entry.event,
    ...(scrub({ fields: entry.fields ?? {} }) as object),
    ...scrubContext(ctx),
    app_ts: scrub(entry.ts),
    source: "app",
  };
  sink(JSON.stringify(line));
}
