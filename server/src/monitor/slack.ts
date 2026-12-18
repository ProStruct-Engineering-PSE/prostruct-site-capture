// Alerts to a Slack channel (ALERT_MODE=slack, or SLACK_WEBHOOK_URL set): one message per alert through a Slack
// incoming webhook (docs/OBSERVABILITY.md). Replaces the STAND-IN alert_email (alerts as log lines). Same content as
// the email: ids and codes only (visit ID, project number, error code, reason), never an address, GPS, name, token or
// transcript. The webhook address is a secret: never logged. A Slack failure never breaks the server: it is logged as
// monitor.alert_failed with the HTTP status only.
import type { FetchFn } from "../hub/http.js";
import { log } from "../log.js";
import type { Alert, AlertSink } from "./alerts.js";
import { formatAlert } from "./email.js";

/** Slack's incoming-webhook addresses. Anything else is refused at start (an alert must not go somewhere else). */
export const SLACK_WEBHOOK = /^https:\/\/hooks\.slack\.com\/services\/[A-Za-z0-9/_-]+$/;

/** The Slack message: the email's subject in bold, then its lines. */
export function slackText(a: Alert): string {
  const { subject, text } = formatAlert(a, "message");
  return `*${subject}*\n${text}`;
}

export class SlackAlertSink implements AlertSink {
  readonly standIn = null;
  constructor(
    private readonly webhookUrl: string,
    private readonly fetchFn: FetchFn = fetch,
    private readonly timeoutMs = 10_000,
  ) {}

  async send(a: Alert): Promise<void> {
    const ctx = { visit_id: a.visit_id, project_number: a.project_number, code: a.code };
    const fields = { kind: a.kind, reason: a.reason ?? null, items: a.items ?? null };
    let status = 0;
    try {
      const res = await this.fetchFn(this.webhookUrl, {
        method: "POST",
        headers: { "content-type": "application/json" },
        body: JSON.stringify({ text: slackText(a) }),
        redirect: "error",
        signal: AbortSignal.timeout(this.timeoutMs),
      });
      status = res.status;
      if (res.ok) {
        log("warn", "monitor.alert_sent", ctx, { ...fields, channel: "slack" });
        return;
      }
    } catch {
      status = 0;
    }
    // The alert itself stays in the log (same fields), so nothing is lost when Slack is down.
    log("error", "monitor.alert_failed", ctx, { ...fields, channel: "slack", error: status ? `http_${status}` : "unreachable" });
  }
}
