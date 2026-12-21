// npm run plangen:backfill -- [--dry-run] [--project <10 digits>] [--visit <visit id>]
//
// One-off: write the plan generator export (docs/PLANGEN_HANDOFF.md) for visits that were finalized before the
// server did it by itself, or whose export failed. It uses the server's own settings (STORAGE_MODE, CAPTURE_BUCKET,
// GOOGLE_APPLICATION_CREDENTIALS, PLANGEN_PYTHON ...), so run it where the server runs (a Render shell) or with the
// same settings in server/.env. Each visit is exported exactly as after finalize: only its JSON files are downloaded,
// plangen/manifest.json is written last, and a visit that already has an export is skipped. Nothing else in the
// bucket is changed. It prints visit ids and counts only (never package content), and sends no alert.
//
// Exit code: 0 every export written (or nothing to do), 1 at least one failed, 2 bad arguments or settings.
import { loadConfig } from "../src/config.js";
import { PROJECT_NUMBER, VISIT_ID } from "../src/http.js";
import { buildStorage } from "../src/index.js";
import { PlangenExporter, visitsWithoutExport } from "../src/plangen/exporter.js";
import { errKind, info } from "./lib.js";

const C = "plangen:backfill";

function usage(problem: string): never {
  process.stderr.write(`${C}: ${problem}\nusage: npm run plangen:backfill -- [--dry-run] [--project <10 digits>] [--visit <visit id>]\n`);
  process.exit(2);
}

const args = process.argv.slice(2);
let dryRun = false;
let project: string | null = null;
let visit: string | null = null;
for (let i = 0; i < args.length; i++) {
  const a = args[i];
  if (a === "--dry-run") dryRun = true;
  else if (a === "--project") project = args[++i] ?? usage("--project needs a project number");
  else if (a === "--visit") visit = args[++i] ?? usage("--visit needs a visit id");
  else usage(`unknown argument ${a}`);
}
if (project !== null && !PROJECT_NUMBER.test(project)) usage("--project must be 10 digits");
if (visit !== null && !VISIT_ID.test(visit)) usage("--visit must be a visit id like V20261218-K7Q2M9XA");

let config;
try {
  config = loadConfig();
} catch (e) {
  usage(`settings problem: ${(e as Error).message}`);
}
const storage = await buildStorage(config);
info(`storage: ${config.storageMode}${dryRun ? " (dry run: nothing is written)" : ""}`);

let todo;
try {
  todo = await visitsWithoutExport(storage, project ? `${project}/` : "");
} catch (e) {
  process.stderr.write(`${C}: cannot list storage: ${errKind(e)}\n`);
  process.exit(1);
}
if (visit) todo = todo.filter((v) => v.visit_id === visit);
info(`${todo.length} finalized visit(s) without a plan generator export`);

const exporter = new PlangenExporter(storage, null, {
  python: config.plangenPython,
  attempts: config.plangenAttempts,
  retryMs: Math.min(config.plangenRetryMs, 5000),
});
let written = 0;
let failed = 0;
for (const v of todo) {
  if (dryRun) {
    info(`would export ${v.project_number}/${v.visit_id}`);
    continue;
  }
  const r = await exporter.schedule(v);
  if (r === "failed") failed++;
  else written++;
  info(`${v.project_number}/${v.visit_id}: ${r}`);
}
process.stdout.write(`${C}: ${dryRun ? `${todo.length} to do` : `${written} written or already there, ${failed} failed`}\n`);
process.exit(failed ? 1 : 0);
