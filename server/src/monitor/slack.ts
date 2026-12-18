// Alerts to a Slack channel (ALERT_MODE=slack; docs/HANDOFF.md 6.5). Replaces the STAND-IN alert_email (alerts as log
// lines). Two ways, the first like the Hub's own Slack messages:
//   - bot: SLACK_BOT_TOKEN (xoxb-...) + SLACK_CHANNEL_ID, posted with Slack's chat.postMessage. The Hub's bot can be
//     reused: invite it to the alerts channel.
//   - webhook: SLACK_WEBHOOK_URL, a Slack incoming webhook for one channel.
// Same content as the email: ids and codes only (visit ID, project number, error code, reason), never an address, GPS,
// name, token or transcript. The token and the webhook address are secrets: never logged. A Slack failure never breaks
// the server: it is logged as monitor.alert_failed with the HTTP status or Slack's error code only.
import type { FetchFn } from "../hub/http.js";
import { log } from "../log.js";
import type { Alert, AlertSink } from "./alerts.js";
import { formatAlert } from "./email.js";

/** Slack's incoming-webhook addresses. Anything else is refused at start (an alert must not go somewhere else). */
export const SLACK_WEBHOOK = /^https:\/\/hooks\.slack\.com\/services\/[A-Za-z0-9/_-]+$/;
/** A bot token, as the Hub's SLACK_BOT_TOKEN. */
export const SLACK_BOT_TOKEN = /^xoxb-[A-Za-z0-9-]+$/;
/** A channel ID (C... public, G... private), as the Hub's SLACK_CHANNEL_ID. Not a #name. */
export const SLACK_CHANNEL_ID = /^[CG][A-Z0-9]{6,}$/;
export const SLACK_POST_MESSAGE = "https://slack.com/api/chat.postMessage";

export type SlackTarget = { kind: "bot"; token: string; channel: string } | { kind: "webhook"; url: string };

/** The Slack message: the email's subject in bold, then its lines. */
export function slackText(a: Alert): string {
  const { subject, text } = formatAlert(a, "message");
  return `*${subject}*\n${text}`;
}

export class SlackAlertSink implements AlertSink {
  readonly standIn = null;
  constructor(
    private readonly target: SlackTarget,
    private readonly fetchFn: FetchFn = fetch,
    private readonly timeoutMs = 10_000,
  ) {}

  async send(a: Alert): Promise<void> {
    const ctx = { visit_id: a.visit_id, project_number: a.project_number, code: a.code };
    const fields = { kind: a.kind, reason: a.reason ?? null, items: a.items ?? null };
    const t = this.target;
    let error = "unreachable";
    try {
      const res = await this.fetchFn(t.kind === "bot" ? SLACK_POST_MESSAGE : t.url, {
        method: "POST",
        headers: {
          "content-type": "application/json; charset=utf-8",
          ...(t.kind === "bot" ? { authorization: `Bearer ${t.token}` } : {}),
        },
        body: JSON.stringify(t.kind === "bot" ? { channel: t.channel, text: slackText(a) } : { text: slackText(a) }),
        redirect: "error",
        signal: AbortSignal.timeout(this.timeoutMs),
      });
      if (t.kind === "bot") {
        // chat.postMessage answers 200 with {ok:false, error:"not_in_channel"} and the like.
        const body = (await res.json().catch(() => null)) as { ok?: unknown; error?: unknown } | null;
        if (res.ok && body?.ok === true) return sent();
        error = res.ok ? `slack_${typeof body?.error === "string" ? body.error.replace(/[^a-z_]/g, "").slice(0, 40) : "not_ok"}` : `http_${res.status}`;
      } else {
        if (res.ok) return sent();
        error = `http_${res.status}`;
      }
    } catch {
      error = "unreachable";
    }
    // The alert itself stays in the log (same fields), so nothing is lost when Slack is down.
    log("error", "monitor.alert_failed", ctx, { ...fields, channel: "slack", error });

    function sent(): void {
      log("warn", "monitor.alert_sent", ctx, { ...fields, channel: "slack" });
    }
  }
}
