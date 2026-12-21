// The plan generator export (docs/PLANGEN_HANDOFF.md, D-PG-1): after a package is complete (manifest.json written by
// finalize), write <project>/<visit>/plangen/ with plangen/manifest.json LAST. Plan generator lists the bucket and
// treats a visit's export as ready only when plangen/manifest.json is there.
//
// The export itself is tools/plangen_export/export.py (the one source of truth), run as a child process. Only the
// package's JSON files the export reads are downloaded (never photos, scans, audio or video), into a temp folder that
// is always deleted. It runs in the background with retries, never blocks or fails the upload, and is idempotent:
// every object is written "only if absent", and the export gives the same bytes for the same package, so a retry or a
// second run finds equal objects and carries on. Nothing from the package is ever logged: only counts, timings, the
// exit code and a fixed error kind.
import { execFile } from "node:child_process";
import { mkdir, mkdtemp, readFile, rm, writeFile } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join, resolve } from "node:path";
import { repoRoot } from "../contracts.js";
import { PROJECT_NUMBER, VISIT_ID } from "../http.js";
import { log } from "../log.js";
import type { Alerts } from "../monitor/alerts.js";
import { objectNameProblem, type StorageBackend } from "../storage/types.js";

/** Same list as INPUT_FILES in tools/plangen_export/export.py (a test keeps the two equal). JSON only. */
export const PLANGEN_INPUT_FILES = [
  "manifest.json",
  "floorplan.json",
  "structure.json",
  "framing_plan.json",
  "measurements.json",
  "checklist.json",
  "site_answers.json",
  "site.json",
  "plangen_fields.json",
] as const;

/** Same order as OUTPUT_FILES in export.py; manifest.json is LAST and is uploaded last. */
export const PLANGEN_OUTPUT_FILES = [
  "walls.json",
  "framing.json",
  "answers.jsonl",
  "not_verified.json",
  "EXPORT_README.md",
  "manifest.json",
] as const;

const CONTENT_TYPES: Record<string, string> = {
  ".json": "application/json",
  ".jsonl": "application/x-ndjson",
  ".md": "text/markdown; charset=utf-8",
};

export const PLANGEN_FOLDER = "plangen/";

/** Why one try failed. A fixed word: safe to log and to put in an alert. */
export type PlangenFailure =
  | "package_manifest_missing"
  | "package_manifest_unreadable"
  | "export_failed"
  | "export_output_missing"
  | "export_differs_from_stored"
  | "storage_error";

export class PlangenExportError extends Error {
  constructor(
    readonly kind: PlangenFailure,
    /** false = trying again cannot help (a stored export differs, the package has no manifest). */
    readonly retryable: boolean,
    readonly exitCode: number | null = null,
  ) {
    super(kind);
    this.name = "PlangenExportError";
  }
}

/** Runs the export on a package folder. Resolves with the exit code; never rejects for a non-zero exit. */
export type ExportRunner = (packageDir: string, outDir: string) => Promise<number>;

export interface PlangenOptions {
  /** The python 3 program (PLANGEN_PYTHON, default "python3"). */
  python: string;
  /** Tries per visit (PLANGEN_ATTEMPTS, default 3). */
  attempts: number;
  /** Wait before the 2nd try; doubled each time (PLANGEN_RETRY_MS, default 30 s). */
  retryMs: number;
  /** Longest one run of the export may take. */
  timeoutMs?: number;
  /** Where temp folders go (default: the OS temp folder). */
  tmpRoot?: string;
}

export const EXPORT_SCRIPT = resolve(repoRoot, "tools/plangen_export/export.py");
export const EXPORT_CHECKLIST = resolve(repoRoot, "shared/checklists/standard-v0.1.json");

/** The real runner: `python3 export.py <package> --out <out> --checklist <standard list>`. Output is not kept. */
export function pythonRunner(python: string, timeoutMs = 60_000): ExportRunner {
  return (packageDir, outDir) =>
    new Promise((done) => {
      execFile(python, ["-I", EXPORT_SCRIPT, packageDir, "--out", outDir, "--checklist", EXPORT_CHECKLIST],
        { timeout: timeoutMs, maxBuffer: 1024 * 1024, windowsHide: true },
        (err) => {
          if (!err) return done(0);
          const c = (err as { code?: unknown }).code;
          done(typeof c === "number" ? c : -1);
        });
    });
}

export interface VisitRef {
  project_number: string;
  visit_id: string;
}

export type ExportResult = "written" | "already_written";

const sleepReal = (ms: number) => new Promise<void>((r) => setTimeout(r, ms));

export class PlangenExporter {
  private readonly running = new Map<string, Promise<ExportResult | "failed">>();

  constructor(
    private readonly storage: StorageBackend,
    private readonly alerts: Alerts | null,
    private readonly opts: PlangenOptions,
    private readonly runner: ExportRunner = pythonRunner(opts.python, opts.timeoutMs),
    private readonly sleep: (ms: number) => Promise<void> = sleepReal,
  ) {}

  /**
   * Start the export in the background (after finalize). Never throws; the promise is for tests and the backfill
   * command. A second call for a visit already running joins the first.
   */
  schedule(v: VisitRef): Promise<ExportResult | "failed"> {
    const key = `${v.project_number}/${v.visit_id}`;
    const now = this.running.get(key);
    if (now) return now;
    const p = this.withRetries(v).finally(() => this.running.delete(key));
    this.running.set(key, p);
    return p;
  }

  private async withRetries(v: VisitRef): Promise<ExportResult | "failed"> {
    const attempts = Math.max(1, this.opts.attempts);
    const ctx = { visit_id: v.visit_id, project_number: v.project_number };
    for (let attempt = 1; attempt <= attempts; attempt++) {
      const started = Date.now();
      try {
        const r = await this.exportOnce(v);
        if (r === "already_written") log("info", "plangen.export_skipped", ctx, { reason: "already_written", attempt });
        else log("info", "plangen.export_written", ctx, { attempt, files: PLANGEN_OUTPUT_FILES.length, ms: Date.now() - started });
        return r;
      } catch (e) {
        const err = e instanceof PlangenExportError ? e : new PlangenExportError("storage_error", true);
        const last = attempt === attempts || !err.retryable;
        log(last ? "error" : "warn", "plangen.export_failed", { ...ctx, code: "PLANGEN_EXPORT_FAILED" }, {
          attempt,
          attempts,
          failure: err.kind,
          exit_code: err.exitCode,
          will_retry: !last,
        });
        if (last) {
          await this.alerts
            ?.raise({ kind: "error", code: "PLANGEN_EXPORT_FAILED", ...ctx,
              reason: `plan generator export not written after ${attempt} ${attempt === 1 ? "try" : "tries"} (${err.kind}); the upload itself is complete` })
            .catch(() => undefined);
          return "failed";
        }
        await this.sleep(this.opts.retryMs * 2 ** (attempt - 1));
      }
    }
    return "failed";
  }

  /** One try. Throws PlangenExportError. */
  async exportOnce(v: VisitRef): Promise<ExportResult> {
    const prefix = `${v.project_number}/${v.visit_id}/`;
    const outPrefix = prefix + PLANGEN_FOLDER;
    if (!PROJECT_NUMBER.test(v.project_number) || !VISIT_ID.test(v.visit_id) || objectNameProblem(prefix + "manifest.json")) throw new PlangenExportError("package_manifest_unreadable", false);
    if (await this.storageCall(() => this.storage.stat(outPrefix + "manifest.json"))) return "already_written";

    const manifestBytes = await this.storageCall(() => this.storage.read(prefix + "manifest.json"));
    if (!manifestBytes) throw new PlangenExportError("package_manifest_missing", false);
    let listed: Set<string>;
    try {
      const m = JSON.parse(manifestBytes.toString("utf8")) as { files?: { path?: unknown }[] };
      listed = new Set((m.files ?? []).map((f) => f?.path).filter((p): p is string => typeof p === "string"));
    } catch {
      throw new PlangenExportError("package_manifest_unreadable", false);
    }

    const work = await mkdtemp(join(this.opts.tmpRoot ?? tmpdir(), "plangen-"));
    try {
      const pkgDir = join(work, "package");
      const outDir = join(work, "out");
      await mkdir(pkgDir);
      await writeFile(join(pkgDir, "manifest.json"), manifestBytes);
      for (const name of PLANGEN_INPUT_FILES) {
        if (name === "manifest.json" || !listed.has(name)) continue;
        const body = await this.storageCall(() => this.storage.read(prefix + name));
        if (body) await writeFile(join(pkgDir, name), body);
      }
      let code: number;
      try {
        code = await this.runner(pkgDir, outDir);
      } catch {
        code = -1; // could not start (python missing) or crashed
      }
      if (code !== 0) throw new PlangenExportError("export_failed", true, code);

      const outputs: [string, Buffer][] = [];
      for (const name of PLANGEN_OUTPUT_FILES) {
        try {
          outputs.push([name, await readFile(join(outDir, name))]);
        } catch {
          throw new PlangenExportError("export_output_missing", true);
        }
      }
      for (const [name, body] of outputs) await this.put(outPrefix + name, body); // manifest.json is last
      return "written";
    } finally {
      await rm(work, { recursive: true, force: true }).catch(() => undefined);
    }
  }

  /** Write only if absent. An object already there with the same bytes is fine (a retry); different bytes are not. */
  private async put(name: string, body: Buffer): Promise<void> {
    const ext = name.slice(name.lastIndexOf("."));
    const r = await this.storageCall(() => this.storage.createIfAbsent(name, body, CONTENT_TYPES[ext] ?? "application/octet-stream"));
    if (r === "created") return;
    const stored = await this.storageCall(() => this.storage.read(name));
    if (!stored || !stored.equals(body)) throw new PlangenExportError("export_differs_from_stored", false);
  }

  private async storageCall<T>(fn: () => Promise<T>): Promise<T> {
    try {
      return await fn();
    } catch (e) {
      if (e instanceof PlangenExportError) throw e;
      throw new PlangenExportError("storage_error", true);
    }
  }
}

/** Visits in storage that are complete (manifest.json) but have no plangen/manifest.json yet. For the backfill. */
export async function visitsWithoutExport(storage: StorageBackend, prefix = ""): Promise<VisitRef[]> {
  const objects = await storage.list(prefix);
  const names = new Set(objects.map((o) => o.name));
  const out: VisitRef[] = [];
  for (const o of objects) {
    const m = /^([^/]+)\/([^/]+)\/manifest\.json$/.exec(o.name);
    if (!m || !PROJECT_NUMBER.test(m[1]) || !VISIT_ID.test(m[2])) continue;
    if (names.has(`${m[1]}/${m[2]}/${PLANGEN_FOLDER}manifest.json`)) continue;
    out.push({ project_number: m[1], visit_id: m[2] });
  }
  return out;
}
