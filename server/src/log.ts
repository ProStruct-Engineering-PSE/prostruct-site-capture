import { errorCodes, logEvents, neverLogFields } from "./contracts.js";

// Same rules as the app's LogScrubber (CaptureCore/AppLog.swift), so POST /logs from any client is cleaned the same.
// Both sides run the same cases from shared/logging/scrub-cases.json; change the two together.
const TEXT_MASKS: [RegExp, string][] = [
  // Any web address first: signed upload and download URLs carry their signature in the query, and the path names
  // the bucket.
  [/\b(?:https?|gs|file):\/\/[^\s"'<>]+/gi, "[url]"],
  // Secrets written as key=value outside a URL ("refresh_token=...", "sig=...").
  [/\b([A-Za-z_-]*(?:token|sig|signature|secret|password|credential|apikey|api_key)[A-Za-z_-]*)=[^\s&,;"']+/gi, "$1=[secret]"],
  // File names of documents and images (Hub drawings often carry a client name or address). Our own package names
  // (IMG_001, NOTE_001) and folder paths stay.
  [/(?<![\w/.-])(?!(?:IMG|NOTE)_\d+\.)[^\s/\\]+\.(?:pdf|dwg|dxf|rvt|skp|docx?|xlsx?|zip|tiff?|png|jpe?g|heic)\b/gi, "[file]"],
  [/bearer\s+[A-Za-z0-9._~+/=-]+/gi, "[token]"],
  [/eyJ[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+(\.[A-Za-z0-9_-]+)?/gi, "[token]"],
  [/[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}/gi, "[email]"],
  [/-?\d{1,3}\.\d{3,}(?:\s*,\s*|\s+)-?\d{1,3}\.\d{3,}/gi, "[gps]"],
  [/(?<![\w.])(\+?1[\s.-]?)?\(?\d{3}\)?[\s.-]\d{3}[\s.-]\d{4}(?!\w|\.\d)/gi, "[phone]"],
  [/\b\d{1,6}\s+(?:[A-Za-z0-9.'-]+\s+){0,5}(?:street|st|avenue|ave|road|rd|boulevard|blvd|lane|ln|drive|dr|way|court|ct|place|pl|terrace|ter|circle|cir|highway|hwy|parkway|pkwy)\b\.?/gi, "[address]"],
];
export const MAX_STRING_LENGTH = 4000;
/** Name parts that mark a field as sensitive wherever they appear ("home_address", "gpsFix", "id_token"). */
const DENIED_PARTS = new Set(["address", "gps", "lat", "lon", "lng", "latitude", "longitude", "transcript", "token", "otp",
  "email", "phone", "password", "secret", "authorization", "client", "cookie", "credential", "credentials", "street",
  "location", "coordinates", "coords",
  // Signed URLs and client file names.
  "url", "uri", "href", "signature", "sig", "filename", "label"]);
/** Substrings that mark a field as sensitive even inside a longer word ("accesstoken", "emailaddress"). */
const DENIED_SUBSTRINGS = ["address", "token", "transcript", "email", "phone", "password", "secret", "latitude",
  "longitude", "apikey", "api_key", "filename", "file_name", "original_name", "signedurl", "signed_url"];
/** Safe counters that only the "token" substring would hit (Fable cost fields). Exact names only. */
const SAFE_FIELDS = new Set(["input_tokens", "output_tokens", "cache_read_tokens", "max_tokens"]);

/** "deviceLat" -> device, lat; "fileURL" -> file, url; "URLString" -> url, string; "home_address" -> home, address. */
export function nameParts(key: string): string[] {
  return key
    .replace(/([a-z0-9])([A-Z])/g, "$1_$2")
    .replace(/([A-Z]+)([A-Z][a-z])/g, "$1_$2")
    .toLowerCase()
    .split(/[_\-. ]+/)
    .filter((p) => p.length > 0);
}

/** A field name that must never be logged: the contract list, any name part on the deny list, or a deny substring. */
export function isDeniedField(key: string): boolean {
  const k = key.toLowerCase();
  if (neverLogFields.has(k)) return true;
  const parts = nameParts(key);
  if (parts.some((p) => DENIED_PARTS.has(p))) return true;
  if (SAFE_FIELDS.has(k)) return false;
  const snake = parts.join("_"); // "originalName" -> "original_name"
  return DENIED_SUBSTRINGS.some((s) => k.includes(s) || snake.includes(s));
}

export function scrubText(text: string): string {
  let s = TEXT_MASKS.reduce((acc, [re, mask]) => acc.replace(re, mask), text);
  // Counted in UTF-16 units; the app counts characters. Only long texts differ, and both are cut.
  if (s.length > MAX_STRING_LENGTH) s = s.slice(0, MAX_STRING_LENGTH) + "...[cut]";
  return s;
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

/** Drop never-log fields (any depth) and mask URLs, key=secret text, file names, tokens, email, GPS, phone, address. */
export function scrub(value: unknown): unknown {
  if (typeof value === "string") return scrubText(value);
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
