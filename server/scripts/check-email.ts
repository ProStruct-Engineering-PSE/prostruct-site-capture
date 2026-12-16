// npm run check:email — the SMTP connection for alert emails: connects, starts TLS, signs in, then hangs up.
// SENDS NO EMAIL.
import { ConfigError, loadConfig } from "../src/config.js";
import { smtpTransport } from "../src/monitor/email.js";
import { done, errKind, fail, info, ok, requireSettings } from "./lib.js";

const C = "check:email";
const env = process.env;
requireSettings(C, env, ["SMTP_HOST", "ALERT_EMAIL_FROM", "ALERT_EMAIL_TO"], env.ALERT_MODE === "smtp" ? [] : ["ALERT_MODE must be smtp"]);
const only = Object.fromEntries(Object.entries(env).filter(([k]) => k.startsWith("SMTP_") || k.startsWith("ALERT_")));
let smtp;
try {
  smtp = loadConfig({ ...only, NODE_ENV: "test" }).smtp!;
} catch (e) {
  if (e instanceof ConfigError) requireSettings(C, {}, [], e.problems);
  throw e;
}
info(`SMTP ${smtp.host}:${smtp.port} ${smtp.secure ? "TLS" : "STARTTLS required"}, ${smtp.user ? "with sign-in" : "no sign-in"}, ${smtp.to.length} recipient(s)`);
try {
  await smtpTransport(smtp).verify();
  ok("connected, TLS on, signed in (no email sent)");
} catch (e) {
  fail(C, `SMTP check failed: ${errKind(e)} (EAUTH = user/password refused, ESOCKET/ETIMEDOUT = host/port/firewall)`);
}
done(C);
