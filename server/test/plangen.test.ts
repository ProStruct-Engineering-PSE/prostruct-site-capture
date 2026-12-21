// D-PG-1: the plan generator export after finalize. Uses the local folder bucket, the real export.py (python3) and
// made-up sample packages only. No network.
import assert from "node:assert/strict";
import { createHash } from "node:crypto";
import { cpSync, existsSync, mkdtempSync, readFileSync, readdirSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join, resolve } from "node:path";
import { test } from "node:test";
import { FakeClock } from "../src/clock.js";
import { repoRoot } from "../src/contracts.js";
import { Alerts } from "../src/monitor/alerts.js";
import {
  PLANGEN_INPUT_FILES,
  PLANGEN_OUTPUT_FILES,
  PlangenExporter,
  pythonRunner,
  visitsWithoutExport,
  type ExportRunner,
} from "../src/plangen/exporter.js";
import { LocalFolderStorage } from "../src/storage/local.js";
import type { StorageBackend } from "../src/storage/types.js";
import { MemoryStore } from "../src/store.js";
import { captureLogs, harness, MemoryAlertSink, type Harness } from "./helpers.js";

const PROJECT = "0000000001";
const VISIT = "V20261218-K7Q2M9XA";
const SAMPLE = resolve(repoRoot, "samples/packages", PROJECT, VISIT);
const EXPECTED = resolve(repoRoot, "samples/plangen_export", VISIT);

interface Setup {
  dir: string;
  storage: LocalFolderStorage;
  sink: MemoryAlertSink;
  alerts: Alerts;
  tmpRoot: string;
  writes: string[];
  close(): void;
}

/** A local bucket holding the sample package exactly as finalize leaves it (every file, manifest.json included). */
function setup(visits: { project: string; visit: string; from: string }[] = [{ project: PROJECT, visit: VISIT, from: SAMPLE }]): Setup {
  const dir = mkdtempSync(join(tmpdir(), "pg-bucket-"));
  const tmpRoot = mkdtempSync(join(tmpdir(), "pg-work-"));
  for (const v of visits) cpSync(v.from, join(dir, v.project, v.visit), { recursive: true });
  const clock = new FakeClock("2026-12-21T10:00:00Z");
  const storage = new LocalFolderStorage(dir, "http://127.0.0.1:0", Buffer.from("test-secret-not-real-0123456789"), clock, 50 * 1024 * 1024);
  const writes: string[] = [];
  const create = storage.createIfAbsent.bind(storage);
  storage.createIfAbsent = async (name, body, ct) => {
    writes.push(name);
    return create(name, body, ct);
  };
  const sink = new MemoryAlertSink();
  const alerts = new Alerts(new MemoryStore(), sink, clock);
  return {
    dir, storage, sink, alerts, tmpRoot, writes,
    close() {
      rmSync(dir, { recursive: true, force: true });
      rmSync(tmpRoot, { recursive: true, force: true });
    },
  };
}

const opts = (s: Setup, over: Partial<{ attempts: number; retryMs: number }> = {}) => ({ python: "python3", attempts: 3, retryMs: 0, tmpRoot: s.tmpRoot, ...over });

/** The real runner, and what it was given to read. */
function spyRunner(seen: string[][]): ExportRunner {
  const real = pythonRunner("python3");
  return async (pkg, out) => {
    seen.push(readdirSync(pkg).sort());
    return real(pkg, out);
  };
}

test("D-PG-1: export written to <project>/<visit>/plangen/, same bytes as the stored sample, manifest.json last", async () => {
  const s = setup();
  try {
    const seen: string[][] = [];
    const logs = captureLogs();
    const ex = new PlangenExporter(s.storage, s.alerts, opts(s), spyRunner(seen));
    assert.equal(await ex.schedule({ project_number: PROJECT, visit_id: VISIT }), "written");
    for (const name of PLANGEN_OUTPUT_FILES) {
      const got = readFileSync(join(s.dir, PROJECT, VISIT, "plangen", name));
      assert.ok(got.equals(readFileSync(join(EXPECTED, name))), `${name} differs from samples/plangen_export`);
    }
    assert.deepEqual(s.writes, PLANGEN_OUTPUT_FILES.map((n) => `${PROJECT}/${VISIT}/plangen/${n}`));
    assert.equal(s.writes.at(-1), `${PROJECT}/${VISIT}/plangen/manifest.json`);
    // Only the JSON files the export needs were downloaded: never photos, scans, audio or notes.
    assert.equal(seen.length, 1);
    assert.ok(seen[0].every((n) => n.endsWith(".json") && (PLANGEN_INPUT_FILES as readonly string[]).includes(n)), seen[0].join(","));
    assert.ok(seen[0].includes("floorplan.json") && seen[0].includes("structure.json"));
    // The temp folder is gone; nothing from the package was logged.
    assert.deepEqual(readdirSync(s.tmpRoot), []);
    assert.equal(logs.events("plangen.export_written").length, 1);
    const raw = logs.raw.join("\n");
    for (const secret of ["Living room", "Example Street", "Sample Engineer", "37.0001", "fireplace"]) assert.ok(!raw.includes(secret), secret);
    // The package itself is unchanged.
    assert.ok(readFileSync(join(s.dir, PROJECT, VISIT, "manifest.json")).equals(readFileSync(join(SAMPLE, "manifest.json"))));
  } finally {
    s.close();
  }
});

test("D-PG-1: idempotent: a second run skips, a half-written export from a crashed run is completed", async () => {
  const s = setup();
  try {
    const ex = new PlangenExporter(s.storage, s.alerts, opts(s));
    assert.equal(await ex.exportOnce({ project_number: PROJECT, visit_id: VISIT }), "written");
    assert.equal(await ex.exportOnce({ project_number: PROJECT, visit_id: VISIT }), "already_written");
    // Crash after two files: the manifest is not there, so the export is not complete; a new run finishes it.
    rmSync(join(s.dir, PROJECT, VISIT, "plangen", "manifest.json"));
    rmSync(join(s.dir, PROJECT, VISIT, "plangen", "answers.jsonl"));
    assert.equal(await ex.exportOnce({ project_number: PROJECT, visit_id: VISIT }), "written");
    assert.ok(existsSync(join(s.dir, PROJECT, VISIT, "plangen", "manifest.json")));
    // Two at once join one run.
    const a = ex.schedule({ project_number: PROJECT, visit_id: VISIT });
    const b = ex.schedule({ project_number: PROJECT, visit_id: VISIT });
    assert.equal(a, b);
    assert.equal(await a, "already_written");
    assert.equal(s.sink.sent.length, 0);
  } finally {
    s.close();
  }
});

test("D-PG-1: a failing export is retried, then logged and alerted once; no export manifest is written", async () => {
  const s = setup();
  try {
    const logs = captureLogs();
    const waits: number[] = [];
    let runs = 0;
    const failing: ExportRunner = async () => {
      runs++;
      return 2;
    };
    const ex = new PlangenExporter(s.storage, s.alerts, opts(s, { retryMs: 1000 }), failing, async (ms) => {
      waits.push(ms);
    });
    assert.equal(await ex.schedule({ project_number: PROJECT, visit_id: VISIT }), "failed");
    assert.equal(runs, 3);
    assert.deepEqual(waits, [1000, 2000]);
    const failed = logs.events("plangen.export_failed");
    assert.deepEqual(failed.map((l) => [l.level, l.code, l.attempt, l.will_retry, l.failure, l.exit_code]), [
      ["warn", "PLANGEN_EXPORT_FAILED", 1, true, "export_failed", 2],
      ["warn", "PLANGEN_EXPORT_FAILED", 2, true, "export_failed", 2],
      ["error", "PLANGEN_EXPORT_FAILED", 3, false, "export_failed", 2],
    ]);
    assert.equal(s.sink.sent.length, 1);
    assert.equal(s.sink.sent[0].code, "PLANGEN_EXPORT_FAILED");
    assert.equal(s.sink.sent[0].visit_id, VISIT);
    assert.match(s.sink.sent[0].reason ?? "", /after 3 tries \(export_failed\)/);
    assert.equal(existsSync(join(s.dir, PROJECT, VISIT, "plangen", "manifest.json")), false);
    assert.deepEqual(readdirSync(s.tmpRoot), []);
  } finally {
    s.close();
  }
});

test("D-PG-1: storage trouble is retried; an export that differs from a stored one is not overwritten", async () => {
  const s = setup();
  try {
    let fail = 1;
    const read = s.storage.read.bind(s.storage);
    s.storage.read = async (name) => {
      if (fail-- > 0) throw new Error("storage down");
      return read(name);
    };
    const ex = new PlangenExporter(s.storage, s.alerts, opts(s));
    assert.equal(await ex.schedule({ project_number: PROJECT, visit_id: VISIT }), "written");
    assert.equal(s.sink.sent.length, 0);

    // Someone left a different walls.json and no manifest: never overwritten, no retry, alert.
    rmSync(join(s.dir, PROJECT, VISIT, "plangen"), { recursive: true });
    await s.storage.createIfAbsent(`${PROJECT}/${VISIT}/plangen/walls.json`, Buffer.from("{}\n"), "application/json");
    let runs = 0;
    const counting: ExportRunner = async (p, o) => {
      runs++;
      return pythonRunner("python3")(p, o);
    };
    const ex2 = new PlangenExporter(s.storage, s.alerts, opts(s), counting);
    assert.equal(await ex2.schedule({ project_number: PROJECT, visit_id: VISIT }), "failed");
    assert.equal(runs, 1);
    assert.equal(readFileSync(join(s.dir, PROJECT, VISIT, "plangen", "walls.json"), "utf8"), "{}\n");
    assert.equal(s.sink.sent.at(-1)?.code, "PLANGEN_EXPORT_FAILED");
    assert.match(s.sink.sent.at(-1)?.reason ?? "", /export_differs_from_stored/);
  } finally {
    s.close();
  }
});

test("D-PG-1: a visit with no package manifest is not exported (and not retried)", async () => {
  const s = setup([]);
  try {
    let runs = 0;
    const ex = new PlangenExporter(s.storage, s.alerts, opts(s), async () => {
      runs++;
      return 0;
    });
    assert.equal(await ex.schedule({ project_number: PROJECT, visit_id: VISIT }), "failed");
    assert.equal(runs, 0);
    assert.match(s.sink.sent[0].reason ?? "", /package_manifest_missing/);
    assert.equal(await ex.schedule({ project_number: "../../etc", visit_id: VISIT }), "failed");
  } finally {
    s.close();
  }
});

test("D-PG-1: backfill finds complete visits without an export", async () => {
  const other = resolve(repoRoot, "samples/packages", PROJECT, "V20261229-S5N4H8ZD");
  const s = setup([{ project: PROJECT, visit: VISIT, from: SAMPLE }, { project: PROJECT, visit: "V20261229-S5N4H8ZD", from: other }]);
  try {
    rmSync(join(s.dir, PROJECT, "V20261229-S5N4H8ZD", "manifest.json")); // not finalized yet: left alone
    const ex = new PlangenExporter(s.storage, s.alerts, opts(s));
    assert.deepEqual(await visitsWithoutExport(s.storage), [{ project_number: PROJECT, visit_id: VISIT }]);
    await ex.exportOnce({ project_number: PROJECT, visit_id: VISIT });
    assert.deepEqual(await visitsWithoutExport(s.storage), []);
    assert.deepEqual(await visitsWithoutExport(s.storage, "0000000002/"), []);
  } finally {
    s.close();
  }
});

test("D-PG-1: the input and output file lists are the same as export.py's", () => {
  const py = readFileSync(resolve(repoRoot, "tools/plangen_export/export.py"), "utf8");
  const tuple = (name: string) => [...(new RegExp(`${name} = \\(([^)]*)\\)`).exec(py)?.[1] ?? "").matchAll(/"([^"]+)"/g)].map((m) => m[1]);
  assert.deepEqual(tuple("INPUT_FILES"), [...PLANGEN_INPUT_FILES]);
  assert.deepEqual(tuple("OUTPUT_FILES"), [...PLANGEN_OUTPUT_FILES]);
  assert.equal(PLANGEN_OUTPUT_FILES.at(-1), "manifest.json");
});

// ---- through the real endpoints

async function finalizeSample(h: Harness): Promise<number> {
  const token = (await h.signIn()).access_token;
  const manifest = JSON.parse(readFileSync(join(SAMPLE, "manifest.json"), "utf8"));
  const reg = await h.req("POST", "/v1/visits", { token, body: { visit_id: VISIT, project_number: PROJECT, files_total: manifest.files.length, replaces: null } });
  assert.equal(reg.status, 201);
  const sha = (b: Buffer) => createHash("sha256").update(b).digest("hex");
  const md5 = (b: Buffer) => createHash("md5").update(b).digest("base64");
  const bodies = new Map<string, Buffer>(manifest.files.map((f: { path: string }) => [f.path, readFileSync(join(SAMPLE, f.path))]));
  for (let i = 0; i < manifest.files.length; i += 50) {
    const batch = manifest.files.slice(i, i + 50).map((f: { path: string; content_type: string }) => {
      const b = bodies.get(f.path)!;
      return { path: f.path, bytes: b.length, sha256: sha(b), md5_base64: md5(b), content_type: f.content_type };
    });
    const u = await h.req("POST", `/v1/visits/${VISIT}/upload-urls`, { token, body: { files: batch } });
    assert.equal(u.status, 200);
    for (const url of u.json.urls) {
      const r = await fetch(url.url, { method: "PUT", headers: url.headers, body: new Uint8Array(bodies.get(url.path)!) });
      assert.equal(r.status, 200);
    }
  }
  const v = await h.req("POST", `/v1/visits/${VISIT}/verify`, { token, body: { paths: manifest.files.map((f: { path: string }) => f.path) } });
  assert.equal(v.status, 200);
  return (await h.req("POST", `/v1/visits/${VISIT}/finalize`, { token, body: { manifest } })).status;
}

test("D-PG-1: finalize starts the export in the background; a failing export never fails the upload", async () => {
  let release!: () => void;
  const gate = new Promise<void>((r) => (release = r));
  const h = await harness({
    config: { plangenExport: "on", plangenAttempts: 2 },
    plangenRunner: async (p, o) => {
      await gate; // the export is still running when finalize answers
      return pythonRunner("python3")(p, o);
    },
  });
  try {
    assert.equal(await finalizeSample(h), 200);
    const running = h.created.plangen!.schedule({ project_number: PROJECT, visit_id: VISIT });
    assert.equal(existsSync(join(h.bucketDir, PROJECT, VISIT, "plangen", "manifest.json")), false);
    release();
    assert.equal(await running, "written");
    assert.ok(readFileSync(join(h.bucketDir, PROJECT, VISIT, "plangen", "walls.json")).equals(readFileSync(join(EXPECTED, "walls.json"))));
  } finally {
    await h.close();
  }

  const h2 = await harness({ config: { plangenExport: "on", plangenAttempts: 2 }, plangenRunner: async () => { throw new Error("python missing"); } });
  try {
    assert.equal(await finalizeSample(h2), 200);
    assert.equal(await h2.created.plangen!.schedule({ project_number: PROJECT, visit_id: VISIT }), "failed");
    assert.equal(h2.alerts.sent.filter((a) => a.code === "PLANGEN_EXPORT_FAILED").length, 1);
    const st = await h2.req("GET", `/v1/visits/${VISIT}`, { token: (await h2.signIn()).access_token });
    assert.equal(st.json.state, "finalized");
  } finally {
    await h2.close();
  }
});

test("D-PG-1: PLANGEN_EXPORT=off writes nothing", async () => {
  const h = await harness();
  try {
    assert.equal(h.created.plangen, null);
    assert.equal(await finalizeSample(h), 200);
    assert.equal(existsSync(join(h.bucketDir, PROJECT, VISIT, "plangen")), false);
  } finally {
    await h.close();
  }
});

export type { StorageBackend };

test("D-PG-1: the server image has python3 and export.py", () => {
  const docker = readFileSync(resolve(repoRoot, "server/Dockerfile"), "utf8");
  assert.match(docker, /apt-get install -y --no-install-recommends python3\b/);
  assert.match(docker, /COPY tools\/plangen_export\/export\.py \.\/tools\/plangen_export\/export\.py/);
  assert.match(docker, /COPY shared\/checklists\/standard-v0\.1\.json/);
});
