// v2 merged onto main: the server still loads its configuration with exactly main's render.yaml settings (development
// mode, GCS storage, real Hub) and the v2 resumable-upload settings come from safe defaults, so no new variable is
// needed on Render. Only the configuration is loaded: nothing here calls the Hub, Google Cloud, Bedrock or Slack.
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { resolve } from "node:path";
import { test } from "node:test";
import { loadConfig } from "../src/config.js";

const yaml = readFileSync(resolve(import.meta.dirname, "../../render.yaml"), "utf8");

/** The envVars of render.yaml: fixed values as written, generated ones as an obviously fake value, sync:false unset. */
function renderEnv(): { env: Record<string, string>; keys: string[] } {
  const env: Record<string, string> = {};
  const keys: string[] = [];
  const re = /- key: (\S+)\n\s+(value|generateValue|sync): ?(.*)/g;
  for (const m of yaml.matchAll(re)) {
    keys.push(m[1]);
    if (m[2] === "value") env[m[1]] = m[3].trim().replace(/^"(.*)"$/, "$1");
    if (m[2] === "generateValue") env[m[1]] = "FAKE-generated-secret-for-tests-only-0123456789";
  }
  return { env, keys };
}

test("render.yaml settings load in development mode with the v2 defaults", () => {
  const { env, keys } = renderEnv();
  assert.equal(env.NODE_ENV, "development");
  assert.ok(keys.includes("STORAGE_MODE") && keys.includes("HUB_BASE_URL"), "render.yaml parsed");
  for (const k of ["MAX_RESUMABLE_FILE_BYTES", "RESUMABLE_CHUNK_BYTES", "RESUMABLE_SESSION_TTL_SEC"]) {
    assert.ok(!keys.includes(k), `${k} is optional and not needed on Render`);
  }
  // render.yaml fixes POSTHOG_HOST, and main's config refuses a host without a key: on Render the key is set (sync:false).
  // An obviously fake one here. (Pre-existing on main, not from v2: docs/V2_MERGE.md, risks.)
  const c = loadConfig({ ...env, POSTHOG_API_KEY: "phc_FAKE_TEST_ONLY" });
  assert.equal(c.maxResumableFileBytes, 4 * 1024 ** 3);
  assert.equal(c.resumableChunkBytes, 16 * 1024 * 1024);
  assert.equal(c.resumableSessionTtlSec, 6 * 24 * 3600);
});

test("every sample package's manifest and file paths pass the server's checks (v1, round 3, v2, both, job types)", async () => {
  const { manifestSchemaErrors, packagePathProblem } = await import("../src/visits/manifest.js");
  const { readdirSync } = await import("node:fs");
  const base = resolve(import.meta.dirname, "../../samples/packages/0000000001");
  const visits = readdirSync(base).filter((n) => n.startsWith("V")).sort();
  assert.deepEqual(visits, ["V20261218-K7Q2M9XA", "V20261218-M3SH8VD2", "V20261222-P3R8T2WC", "V20261229-S5N4H8ZD",
    "V20270105-D7W3K9PB", "V20270112-C4M8V2QX", "V20270118-DK7P4R2M", "V20270119-H6G2P4ND",
    "V20270119-RW3T8N6Q"]);
  for (const v of visits) {
    const m = JSON.parse(readFileSync(resolve(base, v, "manifest.json"), "utf8")) as { files: { path: string }[] };
    assert.deepEqual(manifestSchemaErrors(m), [], v);
    for (const f of m.files) assert.equal(packagePathProblem(f.path), null, `${v} ${f.path}`);
  }
});
