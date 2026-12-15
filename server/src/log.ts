import { logEvents, neverLogFields } from "./contracts.js";

const EMAIL = /[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}/g;
const PHONE = /(\+?1[\s.-]?)?\(?\d{3}\)?[\s.-]\d{3}[\s.-]\d{4}/g;

export type Level = "debug" | "info" | "warn" | "error";
export interface LogContext {
  visit_id?: string | null;
  project_number?: string | null;
  request_id?: string;
  engineer_id?: string;
  code?: string | null;
}

/** Drop never-log fields (any depth) and mask email/phone patterns. */
export function scrub(value: unknown): unknown {
  if (typeof value === "string") return value.replace(EMAIL, "[email]").replace(PHONE, "[phone]");
  if (Array.isArray(value)) return value.map(scrub);
  if (value && typeof value === "object") {
    const out: Record<string, unknown> = {};
    for (const [k, v] of Object.entries(value)) {
      if (neverLogFields.has(k.toLowerCase())) continue;
      out[k] = scrub(v);
    }
    return out;
  }
  return value;
}

export type Sink = (line: string) => void;
let sink: Sink = (line) => process.stdout.write(line + "\n");
export function setLogSink(s: Sink): void {
  sink = s;
}

/** One JSON line per event. Event names must be in contracts/log-events.json. */
export function log(level: Level, event: string, ctx: LogContext = {}, fields: Record<string, unknown> = {}): void {
  if (!logEvents.has(event)) throw new Error(`log event ${event} is not in contracts/log-events.json`);
  const entry = { ts: new Date().toISOString(), level, event, ...(scrub(ctx) as object), ...(scrub(fields) as object) };
  sink(JSON.stringify(entry));
}
