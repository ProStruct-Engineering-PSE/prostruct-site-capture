// Alert emails (ALERT_MODE=smtp). Provider-neutral: plain SMTP with STARTTLS (or TLS on 465) through nodemailer, so
// any mail service that offers SMTP works (Google Workspace, Microsoft 365, SES, Postmark, SendGrid, ...). Replaces
// the STAND-IN alert_email (alerts as log lines). The email carries ids and codes only: visit ID, project number,
// error code, reason. Never an address, GPS, name, token or transcript. A mail failure never breaks the server: it is
// logged as monitor.alert_failed (without the mail server's error text, which can hold addresses).
import nodemailer from "nodemailer";
import type { SmtpConfig } from "../config.js";
import { errorCodes } from "../contracts.js";
import { log } from "../log.js";
import type { Alert, AlertSink } from "./alerts.js";

export interface MailMessage {
  from: string;
  to: string[];
  subject: string;
  text: string;
}

/** What we need from a mail transport. nodemailer's SMTP transport satisfies it; tests pass a fake. */
export interface MailTransport {
  sendMail(m: MailMessage): Promise<unknown>;
  /** Connects, starts TLS and signs in, then hangs up. Sends nothing. Used by `npm run check:email`. */
  verify(): Promise<unknown>;
}

export interface SmtpTransportOptions {
  host: string;
  port: number;
  secure: boolean;
  requireTLS: boolean;
  auth?: { user: string; pass: string };
  connectionTimeout: number;
  greetingTimeout: number;
  socketTimeout: number;
}

export function smtpTransportOptions(c: SmtpConfig): SmtpTransportOptions {
  return {
    host: c.host,
    port: c.port,
    secure: c.secure,
    // Without TLS from the first byte, STARTTLS is required: the password and the alert never go in clear text.
    requireTLS: !c.secure,
    ...(c.user ? { auth: { user: c.user, pass: c.password } } : {}),
    connectionTimeout: 10_000,
    greetingTimeout: 10_000,
    socketTimeout: 20_000,
  };
}

export function smtpTransport(c: SmtpConfig): MailTransport {
  return nodemailer.createTransport(smtpTransportOptions(c)) as unknown as MailTransport;
}

/** Subject and plain-text body. Ids and codes only. */
export function formatAlert(a: Alert, medium: "email" | "message" = "email"): { subject: string; text: string } {
  const what = a.kind === "digest" ? "digest" : a.kind === "visit_stuck" ? "visit stuck" : "error";
  const subject = `[Site Capture] ${what}${a.code ? ` ${a.code}` : ""}${a.visit_id ? ` ${a.visit_id}` : ""}`;
  const lines = [
    `Kind: ${a.kind}`,
    ...(a.code ? [`Code: ${a.code}`] : []),
    ...(a.code && errorCodes[a.code]?.user_message ? [`Engineer sees: ${errorCodes[a.code].user_message}`] : []),
    ...(a.visit_id ? [`Visit: ${a.visit_id}`] : []),
    ...(a.project_number ? [`Project: ${a.project_number}`] : []),
    ...(a.reason ? [`Reason: ${a.reason}`] : []),
    ...(a.items?.length ? ["", "Held alerts:", ...a.items.map((i) => `- ${i.code} ${i.visit_id ?? "-"}`)] : []),
    "",
    `Find the details in the server logs by visit ID (docs/OBSERVABILITY.md). This ${medium} holds ids only.`,
  ];
  return { subject: subject.slice(0, 200), text: lines.join("\n") };
}

export class EmailAlertSink implements AlertSink {
  readonly standIn = null;
  constructor(
    private readonly transport: MailTransport,
    private readonly from: string,
    private readonly to: string[],
  ) {}

  async send(a: Alert): Promise<void> {
    const ctx = { visit_id: a.visit_id, project_number: a.project_number, code: a.code };
    const fields = { kind: a.kind, reason: a.reason ?? null, items: a.items ?? null };
    try {
      await this.transport.sendMail({ from: this.from, to: this.to, ...formatAlert(a) });
      log("warn", "monitor.alert_sent", ctx, { ...fields, channel: "email" });
    } catch (e) {
      // The alert itself stays in the log (same fields), so nothing is lost when mail is down.
      const errCode = (e as { code?: unknown })?.code;
      log("error", "monitor.alert_failed", ctx, { ...fields, channel: "email", error: typeof errCode === "string" ? errCode.slice(0, 40) : "send_failed" });
    }
  }
}
