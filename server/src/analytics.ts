// Product analytics (docs/ANALYTICS.md): copies log events to PostHog. It reads the same JSON lines the server writes to
// its log, after they were scrubbed (log.ts), so PostHog never sees more than the log does: no emails, addresses, GPS,
// file names, URLs or tokens. People are the engineer_id ("ENG-" + Hub contact id), never an email or a name.
// Events from the app arrive through POST /logs, so app and server events land in one place. Sending never blocks or
// breaks the server: events wait in memory, go in batches, and are dropped (counted) if PostHog can't be reached.
import { randomUUID } from "node:crypto";
import type { PostHogConfig } from "./config.js";

/** Events that are too frequent or too technical to be useful in PostHog. They stay in the server log. */
export const NOT_SENT = new Set([
  "server.request",
  "hub.file_url_issued",
  "upload.url_issued",
  "upload.queue_status",
  "auth.refresh",
]);

/** Keys of a log line that are not copied as event properties (they become the event, person and time instead). */
const LINE_KEYS = new Set(["ts", "event", "fields", "app_ts", "engineer_id"]);

export const MAX_QUEUE = 2000;
export const BATCH_SIZE = 100;

export interface PostHogEvent {
  event: string;
  distinct_id: string;
  timestamp: string;
  uuid: string;
  properties: Record<string, unknown>;
}

type FetchFn = (url: string, init: { method: string; headers: Record<string, string>; body: string; signal?: AbortSignal }) => Promise<{ ok: boolean; status: number }>;

/** Turns one log line into a PostHog event, or null when it is not sent. Exported for tests. */
export function toPostHogEvent(line: string, environment: string): PostHogEvent | null {
  let o: Record<string, unknown>;
  try {
    o = JSON.parse(line) as Record<string, unknown>;
  } catch {
    return null;
  }
  if (!o || typeof o !== "object" || typeof o.event !== "string" || NOT_SENT.has(o.event)) return null;
  const properties: Record<string, unknown> = { app: "site_capture", environment };
  for (const [k, v] of Object.entries(o)) if (!LINE_KEYS.has(k)) properties[k] = v;
  // App lines carry their own fields in `fields`; server lines have them at the top already.
  if (o.fields && typeof o.fields === "object" && !Array.isArray(o.fields)) {
    for (const [k, v] of Object.entries(o.fields as Record<string, unknown>)) if (!(k in properties)) properties[k] = v;
  }
  const engineer = typeof o.engineer_id === "string" && o.engineer_id ? o.engineer_id : null;
  if (!engineer) properties.$process_person_profile = false; // server-only events: no person
  // For app events the time it happened on the device (often offline on site), not when it reached the server.
  const appTs = typeof o.app_ts === "string" && !Number.isNaN(Date.parse(o.app_ts)) ? o.app_ts : null;
  const ts = appTs ?? (typeof o.ts === "string" ? o.ts : new Date().toISOString());
  return { event: o.event, distinct_id: engineer ?? "site-capture-server", timestamp: ts, uuid: randomUUID(), properties };
}

export class PostHogForwarder {
  private queue: PostHogEvent[] = [];
  private sending: Promise<void> | null = null;
  /** Events dropped because the queue was full or PostHog refused or could not be reached. */
  dropped = 0;
  private warned = false;

  constructor(
    private readonly config: PostHogConfig,
    private readonly environment: string,
    private readonly fetchFn: FetchFn = fetch as unknown as FetchFn,
    private readonly warn: (msg: string) => void = (m) => process.stderr.write(m + "\n"),
  ) {}

  /** Called with every log line. Never throws. */
  take(line: string): void {
    const e = toPostHogEvent(line, this.environment);
    if (!e) return;
    if (this.queue.length >= MAX_QUEUE) {
      this.dropped++;
      return;
    }
    this.queue.push(e);
    if (this.queue.length >= BATCH_SIZE) void this.flush();
  }

  get pending(): number {
    return this.queue.length;
  }

  /** Sends everything queued, one batch at a time. Never throws; a failed batch is dropped and counted. */
  flush(): Promise<void> {
    if (this.sending) return this.sending;
    this.sending = (async () => {
      try {
        while (this.queue.length) {
          const batch = this.queue.splice(0, BATCH_SIZE);
          try {
            const res = await this.fetchFn(`${this.config.host}/batch/`, {
              method: "POST",
              headers: { "content-type": "application/json" },
              body: JSON.stringify({ api_key: this.config.apiKey, batch }),
              signal: AbortSignal.timeout(10_000),
            });
            if (!res.ok) this.fail(batch.length, `PostHog answered ${res.status}`);
          } catch (err) {
            this.fail(batch.length, `PostHog unreachable (${(err as Error).name})`);
          }
        }
      } finally {
        this.sending = null;
      }
    })();
    return this.sending;
  }

  private fail(n: number, why: string): void {
    this.dropped += n;
    // Not through log(): that would feed this forwarder again. Once per process is enough to notice.
    if (!this.warned) this.warn(`analytics: ${why}; ${n} events dropped (later failures are only counted)`);
    this.warned = true;
  }
}
