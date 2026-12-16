// npm run check:hub — Hub reachability, read-only. Never calls otp/send (that sends an email) or anything that writes.
//   1. GET /v1/cp/auth/me without a token: Hub must answer 401/403 (reachable, right base URL).
//   2. Optional, with CHECK_HUB_ACCESS_TOKEN (a Hub access token from one manual engineer sign-in): auth/me and
//      projects_v2 with that token. Prints counts only, never names or addresses.
import { HubHttpClient } from "../src/hub/http.js";
import { HubUnauthorizedError, HubUnavailableError } from "../src/hub/types.js";
import { done, errKind, fail, info, ok, requireSettings } from "./lib.js";

const C = "check:hub";
const env = process.env;
requireSettings(C, env, ["HUB_BASE_URL"]);
const base = env.HUB_BASE_URL!.trim().replace(/\/+$/, "");
const client = new HubHttpClient(base, Number(env.HUB_TIMEOUT_MS) || 10_000);
info(`Hub base URL host: ${new URL(base).host}`);

try {
  const me = await client.me("");
  if (me !== null) fail(C, "auth/me answered without a token: this is not the Hub CP API");
  ok("Hub answers; auth/me refuses a missing token (401/403)");
} catch (e) {
  fail(C, e instanceof HubUnavailableError ? `Hub not reachable or wrong HUB_BASE_URL: ${e.message}` : errKind(e));
}

const token = (env.CHECK_HUB_ACCESS_TOKEN ?? "").trim();
if (!token) {
  info("CHECK_HUB_ACCESS_TOKEN not set: skipped the signed-in reads (auth/me, projects_v2)");
} else {
  const t = { accessToken: token, refreshToken: "", hubUserId: "" };
  try {
    const me = await client.me(token);
    if (!me) fail(C, "Hub refused CHECK_HUB_ACCESS_TOKEN (expired or wrong token)");
    ok("auth/me accepts the token");
    const projects = await client.listProjects(t);
    const numbered = projects.filter((p) => /^[0-9]{10}$/.test(String(p.projectId ?? "").trim())).length;
    ok(`projects_v2: ${projects.length} projects, ${numbered} with a 10-digit project number (the ones the app shows)`);
    if (projects.length === 0) info("no projects: check the engineer's Hub role / cpTypes (request H-2)");
  } catch (e) {
    if (e instanceof HubUnauthorizedError) fail(C, "projects_v2 refused the token (role project_read missing? request H-2)");
    fail(C, e instanceof HubUnavailableError ? e.message : errKind(e));
  }
}
done(C);
