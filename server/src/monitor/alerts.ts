// Alerts without noise (docs/OBSERVABILITY.md §8): one alert per (code, visit) per 24 h; more than 5 in an hour are
// held and sent as one digest. Error codes alert per contracts/errors.json (`alert`, `alert_after`).
import { DAY, HOUR, MINUTE, type Clock } from "../clock.js";
import { errorCodes } from "../contracts.js";
import { log } from "../log.js";
import type { Store } from "../store.js";

export interface Alert {
  /** "error" = an error code crossed its alert threshold; "visit_stuck" = monitor sweep; "digest" = grouped alerts */
  kind: "error" | "visit_stuck" | "digest";
  code: string | null;
  visit_id: string | null;
  project_number: string | null;
  reason?: string;
  /** digest only */
  items?: { code: string; visit_id: string | null }[];
}

/** Where alerts go. STAND-IN now: a log line (monitor.alert_sent). Email to Talha later. */
export interface AlertSink {
  readonly standIn: string | null;
  send(alert: Alert): Promise<void>;
}

/** Stand-in sink: writes `monitor.alert_sent`. Not yet listed in contracts/standins.json (requested). */
export class LogAlertSink implements AlertSink {
  readonly standIn = "alert_email";
  async send(a: Alert): Promise<void> {
    log("warn", "monitor.alert_sent", { visit_id: a.visit_id, project_number: a.project_number, code: a.code }, {
      kind: a.kind,
      reason: a.reason ?? null,
      items: a.items ?? null,
      channel: "log (stand-in for email)",
    });
  }
}

const DEDUPE_MS = DAY;
const DIGEST_WINDOW_MS = HOUR;
const DIGEST_LIMIT = 5;

/** "3/24h" -> {count: 3, windowMs}; "15m" -> {sustainMs}; null -> immediate. */
export function parseAlertAfter(s: string | null): { count: number; windowMs: number } | { sustainMs: number } | null {
  if (!s) return null;
  const dur = (t: string): number => {
    const m = /^(\d+)(m|h|d)$/.exec(t);
    if (!m) throw new Error(`bad alert_after ${s}`);
    return Number(m[1]) * (m[2] === "m" ? MINUTE : m[2] === "h" ? HOUR : DAY);
  };
  const m = /^(\d+)\/(.+)$/.exec(s);
  if (m) return { count: Number(m[1]), windowMs: dur(m[2]) };
  return { sustainMs: dur(s) };
}

export class Alerts {
  constructor(
    private readonly store: Store,
    private readonly sink: AlertSink,
    private readonly clock: Clock,
  ) {}

  private key(a: Alert): string {
    const what = a.kind === "visit_stuck" ? `stuck:${a.reason ?? ""}` : (a.code ?? a.kind);
    return `${what}|${a.visit_id ?? "-"}`;
  }

  /** Send unless deduped; hold for the digest when more than 5 were sent in the last hour. */
  async raise(a: Alert): Promise<"sent" | "deduped" | "held"> {
    const now = this.clock.now();
    const key = this.key(a);
    const decision = await this.store.update((d): "sent" | "deduped" | "held" => {
      const last = d.alerts.sent[key];
      if (last && now.getTime() - new Date(last).getTime() < DEDUPE_MS) return "deduped";
      d.alerts.sent[key] = now.toISOString();
      d.alerts.recent = d.alerts.recent.filter((t) => now.getTime() - new Date(t).getTime() < DIGEST_WINDOW_MS);
      if (d.alerts.recent.length >= DIGEST_LIMIT) {
        d.alerts.digest.push({ key, code: a.code ?? a.kind, visit_id: a.visit_id, at: now.toISOString() });
        return "held";
      }
      d.alerts.recent.push(now.toISOString());
      // Housekeeping: forget dedupe entries older than the window.
      for (const [k, t] of Object.entries(d.alerts.sent)) if (now.getTime() - new Date(t).getTime() >= DEDUPE_MS) delete d.alerts.sent[k];
      return "sent";
    });
    if (decision === "sent") await this.sink.send(a);
    else {
      log("info", "monitor.alert_suppressed", { visit_id: a.visit_id, project_number: a.project_number, code: a.code }, {
        kind: a.kind,
        reason: a.reason ?? null,
        why: decision === "deduped" ? "same alert in the last 24 h" : "more than 5 alerts in the last hour: held for digest",
      });
    }
    return decision;
  }

  /** Send the held alerts as one digest once the hour that held them has passed. */
  async flushDigest(): Promise<number> {
    const now = this.clock.now();
    const items = await this.store.update((d) => {
      if (!d.alerts.digest.length) return [];
      const oldest = Math.min(...d.alerts.digest.map((x) => new Date(x.at).getTime()));
      if (now.getTime() - oldest < DIGEST_WINDOW_MS) return [];
      const held = d.alerts.digest;
      d.alerts.digest = [];
      d.alerts.recent = [now.toISOString()];
      return held;
    });
    if (!items.length) return 0;
    await this.sink.send({
      kind: "digest",
      code: null,
      visit_id: null,
      project_number: null,
      reason: `${items.length} alerts held in the last hour`,
      items: items.map((i) => ({ code: i.code, visit_id: i.visit_id })),
    });
    return items.length;
  }

  /**
   * Count one occurrence of an error code (for a visit, or globally) and raise an alert when the code's
   * alert_after threshold is crossed. Codes with alert "none" are ignored.
   */
  async recordError(code: string, visitId: string | null, projectNumber: string | null): Promise<boolean> {
    const spec = errorCodes[code];
    if (!spec || spec.alert === "none") return false;
    const rule = parseAlertAfter(spec.alert_after);
    const now = this.clock.now().getTime();
    const key = `${code}|${visitId ?? "-"}`;
    const fire = await this.store.update((d) => {
      const list = (d.alerts.occurrences[key] ?? []).map((t) => new Date(t).getTime()).filter((t) => now - t < 2 * DAY);
      list.push(now);
      d.alerts.occurrences[key] = list.map((t) => new Date(t).toISOString());
      if (!rule) return true;
      if ("count" in rule) return list.filter((t) => now - t < rule.windowMs).length >= rule.count;
      // Sustained: the current run of occurrences (gaps shorter than the duration) has lasted the duration.
      let start = now;
      for (let i = list.length - 2; i >= 0; i--) {
        if (start - list[i] >= rule.sustainMs) break;
        start = list[i];
      }
      return now - start >= rule.sustainMs;
    });
    if (!fire) return false;
    await this.raise({ kind: "error", code, visit_id: visitId, project_number: projectNumber, reason: spec.alert_after ? `threshold ${spec.alert_after}` : undefined });
    return true;
  }
}
