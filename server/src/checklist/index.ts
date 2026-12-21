// The checklist for GET /projects/{projectNumber}/checklist: standard list + plan gen site questions + Fable items.
// Never removes a standard item. When questions or Fable are missing, the standard list still goes out.
//
// Wire-up (Agent D's app): const provider = createChecklistProvider();
//   res.json(await provider.build(projectNumber, jobType, { scope_summary, address_city, file_kinds }, { request_id }))
//
// STAND-INS: question_source (SampleQuestionSource unless QUESTIONS_SOURCE=http) and fable_checklist (no AWS
// credentials configured: no Fable items, fable.status "standin", logged as checklist.fable_standin).
//
// Fable once per project (fableCache.ts): Fable's items are stored per (project number, job type) and reused while
// what Fable would be sent is unchanged. `warm()` starts the call in the background when a project list is loaded, so
// the items are usually ready before the engineer downloads the project. The stand-in is never stored or warmed.
import { AsyncResource } from "node:async_hooks";
import { type Clock, systemClock } from "../clock.js";
import { fableOnceSettings, questionsSettings, type FableOnceSettings } from "../config.js";
import type { ProjectFile } from "../hub/map.js";
import { log, scrub } from "../log.js";
import { MemoryStore, type Store } from "../store.js";
import {
  callFable, createBedrockFableClient, fableConfigFromEnv, type FableClient, type FableConfig,
  type FableInput, type FableResult,
} from "./fable.js";
import { cacheKey, FableCache, fingerprintsOf, listFingerprint } from "./fableCache.js";
import { fableOutputToItems, mergeChecklist } from "./merge.js";
import {
  collectAttachments, eligibleFiles, fableFilesSettings, filesIdentity, type FableFilesSettings, type FileFetcher,
} from "./projectFiles.js";
import {
  HttpQuestionSource, SampleQuestionSource, loadQuestions, siteVisitQuestions, type QuestionSource,
  type SiteQuestionSet,
} from "./questions.js";
import type { FableOutputItem } from "./schema.js";
import { loadStandardFile, standardItemsFor, type StandardChecklistFile } from "./standard.js";
import { isJobType, type ChecklistItem, type ChecklistResponseBody, type JobType } from "./types.js";

export type { ChecklistItem, ChecklistResponseBody, JobType } from "./types.js";
export { isJobType, JOB_TYPES } from "./types.js";

export interface ChecklistProjectInfo {
  /** Hub's scope of work. Emails and phone numbers are masked before Fable sees it. */
  scope_summary: string;
  /** City only: never the street. */
  address_city?: string;
  /** Kinds of project files on record (e.g. "architectural_plans"), never file names. */
  file_kinds: string[];
  /** Hub's client notes (projectDescription, request H-7). Scrubbed like the scope before Fable sees it. */
  client_notes?: string;
  /** The project's files (neutral labels, ids, sizes, dates) and a way to read one. With both, Fable reads the
   *  drawings and photos (projectFiles.ts); without, it gets the file kinds only. */
  files?: ProjectFile[];
  fetchFile?: FileFetcher;
}

/** What the warm-up reads for one project: its files and a way to read one (or, as before, the file kinds only). */
export type WarmFiles = string[] | { files: ProjectFile[]; fetchFile: FileFetcher };

/** A project as the project list shows it (no file kinds yet), for the warm-up. */
export interface WarmProject {
  project_number: string;
  job_type: JobType;
  scope_summary: string;
  address_city?: string;
  client_notes?: string;
}

export interface ChecklistProvider {
  /** Stand-ins in use right now (fable_checklist, question_source), for /health and the production guard. */
  standIns(): string[];
  build(projectNumber: string, jobType: JobType, project: ChecklistProjectInfo,
        ctx: { request_id: string }): Promise<ChecklistResponseBody>;
  /**
   * Warm-up: start Fable in the background for the listed projects that have no stored items for their current
   * scope, city and job type. Returns at once and never throws. At most WARM_CONCURRENCY calls run at a time and one
   * call of warm() starts at most FABLE_WARMUP_MAX projects. Does nothing with the Fable stand-in or FABLE_WARMUP=off.
   * `fileKinds` reads a project's file kinds (a Hub read); when it fails that project is skipped.
   */
  warm(projects: WarmProject[], fileKinds: (projectNumber: string) => Promise<WarmFiles>, ctx: { request_id: string }): void;
  /** Resolves when no warm-up work is queued or running (tests). */
  whenIdle(): Promise<void>;
}

/** Fable calls the warm-up runs at the same time. */
export const WARM_CONCURRENCY = 2;
/** Most warm-up jobs waiting at once, over all engineers. Past this, new ones are dropped (the download still works). */
export const WARM_QUEUE_MAX = 200;

export interface ChecklistProviderConfig {
  /** Default: from env (QUESTIONS_SOURCE=http + QUESTIONS_URL_TEMPLATE), else the SampleQuestionSource stand-in. */
  questionSource?: QuestionSource;
  /** Default: the Bedrock client when AWS credentials are configured, else null = stand-in. Tests pass a fake. */
  fableClient?: FableClient | null;
  /** Default: fableConfigFromEnv(env). */
  fable?: FableConfig;
  standardList?: StandardChecklistFile;
  env?: NodeJS.ProcessEnv;
  /** Where Fable's items are kept between requests. Default: in memory only (lost on restart); the server passes its Store. */
  store?: Store;
  clock?: Clock;
  /** Default: fableOnceSettings(env) (FABLE_CACHE_MAX, FABLE_WARMUP, FABLE_WARMUP_MAX, FABLE_RETRY_AFTER_SEC). */
  once?: Partial<Omit<FableOnceSettings, "problems">>;
  /** Default: fableFilesSettings(env) (FABLE_FILES, FABLE_FILES_MAX_*). */
  files?: Partial<FableFilesSettings>;
}

/** The files Fable may read for one request: kept in memory only for that request. */
interface FilesSource {
  files: ProjectFile[];
  fetchFile: FileFetcher;
}

type FableItems =
  | { ok: true; items: FableOutputItem[]; schema_version: string; from: "cache" | "call" | "joined" }
  | { ok: false; reason: string };

export function questionSourceFromEnv(env: NodeJS.ProcessEnv = process.env): QuestionSource {
  const qs = questionsSettings(env); // same reading as loadConfig
  if (qs.mode === "http") {
    if (!qs.urlTemplate) throw new Error("QUESTIONS_SOURCE=http needs QUESTIONS_URL_TEMPLATE");
    return new HttpQuestionSource({
      urlTemplate: qs.urlTemplate,
      bearerToken: qs.bearerToken || undefined,
      timeoutMs: qs.timeoutMs,
    });
  }
  return new SampleQuestionSource();
}

/** Fable is real only when FABLE_MODE=bedrock (an explicit switch; AWS keys on the host alone never turn it on). */
export const fableEnabled = (env: NodeJS.ProcessEnv = process.env): boolean => (env.FABLE_MODE ?? "").trim() === "bedrock";

export function createChecklistProvider(config: ChecklistProviderConfig = {}): ChecklistProvider {
  const env = config.env ?? process.env;
  const fableCfg = config.fable ?? fableConfigFromEnv(env);
  const source = config.questionSource ?? questionSourceFromEnv(env);
  const client = config.fableClient !== undefined
    ? config.fableClient
    : (fableEnabled(env) ? createBedrockFableClient(fableCfg) : null);
  const file = config.standardList ?? loadStandardFile();

  const clock = config.clock ?? systemClock;
  const once = { ...fableOnceSettings(env), ...config.once };
  const filesCfg: FableFilesSettings = { ...fableFilesSettings(env), ...config.files };
  const cache = new FableCache(config.store ?? new MemoryStore(), clock, { max: once.cacheMax, retryAfterMs: once.retryAfterMs });
  const valueFields = [...new Set([...file.items, ...Object.values(file.extras).flat()].flatMap((i) => i!.values))].sort();

  /** What Fable is sent, minus the parts that need a Hub or question read. */
  const baseInput = (projectNumber: string, jobType: JobType,
                     project: { scope_summary: string; address_city?: string; client_notes?: string },
                     standard: ChecklistItem[]): Omit<FableInput, "file_kinds" | "files_identity" | "plan_gen_site_questions"> => ({
    project_number: projectNumber, job_type: jobType, city: project.address_city?.trim() || null,
    scope_summary: scrub(project.scope_summary) as string,
    // Client notes: masked exactly like the scope (emails, phones, street addresses, web addresses, file names).
    client_notes: project.client_notes?.trim() ? (scrub(project.client_notes.trim()) as string) : null,
    standard_items: standard.map((s) => ({ id: s.id, section: s.section, title: s.title, how: s.how,
                                           values: s.values, required: s.required })),
    package_value_fields: valueFields,
  });
  /** Files Fable would read (none when reading files is off): their identity is part of the cache key. */
  const identityOf = (files: FilesSource | null): string[] => (files && filesCfg.enabled ? filesIdentity(files.files) : []);
  const questionsFor = (set: SiteQuestionSet | null): FableInput["plan_gen_site_questions"] =>
    siteVisitQuestions(set).map((x) => ({ key: x.key, question: x.question, answer_fields: x.answer_fields }));

  /**
   * Fable's items for this input: from the store when what Fable would be sent is unchanged, else one call (shared by
   * everyone asking for the same thing right now), stored when it succeeds. `questionsDown`: the question source
   * could not be reached, so stored items are not thrown away just because the questions can't be compared.
   */
  async function fableItems(c: FableClient, input: FableInput, questionsDown: boolean,
                            ctx: { request_id: string }, filesSrc: FilesSource | null = null): Promise<FableItems> {
    const fp = fingerprintsOf(fableCfg, input);
    const hit = await cache.get(input.project_number, input.job_type);
    if (hit && hit.fingerprint === fp.fingerprint && (hit.questions_sha256 === fp.questions_sha256 || questionsDown)) {
      return { ok: true, items: hit.items, schema_version: hit.schema_version, from: "cache" };
    }
    const key = `${cacheKey(input.project_number, input.job_type)}|${fp.fingerprint}|${fp.questions_sha256}`;
    const joined = cache.joinable(key);
    if (!joined && cache.inBackoff(input.project_number)) return { ok: false, reason: "backoff" };
    const r = await cache.once<FableItems>(key, async () => {
      let res: FableResult;
      try {
        // The files are read only now, on a cache miss, and dropped when the call ends. A file problem never stops
        // the call: Fable then reads what could be fetched, or the text alone.
        const got = filesSrc && filesCfg.enabled
          ? await collectAttachments(eligibleFiles(filesSrc.files), filesSrc.fetchFile, filesCfg).catch(() => null)
          : null;
        const attachments = got?.attachments ?? [];
        res = await callFable(c, fableCfg, input, ctx, attachments, got && {
          attached_pdfs: attachments.filter((a) => a.type === "pdf").length,
          attached_pages: attachments.reduce((n, a) => n + (a.pages ?? 0), 0),
          attached_images: attachments.filter((a) => a.type === "image").length,
          skipped: Object.values(got.skipped).reduce((a, b) => a + b, 0),
        });
      } catch {
        res = { ok: false, reason: "error", detail: "call threw" };
      }
      if (!res.ok) {
        cache.noteFailure(input.project_number);
        return { ok: false, reason: res.reason };
      }
      cache.noteSuccess(input.project_number);
      await cache.put({
        project_number: input.project_number, job_type: input.job_type, ...fp,
        generated_at: clock.now().toISOString(), model_id: fableCfg.modelId, schema_version: res.schema_version,
        items: res.output.items,
      }, ctx);
      return { ok: true, items: res.output.items, schema_version: res.schema_version, from: "call" };
    });
    return r.ok && joined ? { ...r, from: "joined" } : r;
  }

  // Warm-up queue: at most WARM_CONCURRENCY jobs at a time, one job per (project, job type).
  const queue: Array<() => Promise<void>> = [];
  const pending = new Set<string>();
  let running = 0;
  let scanning = 0;
  const idleWaiters: Array<() => void> = [];
  const settle = () => {
    if (running === 0 && scanning === 0 && queue.length === 0) for (const w of idleWaiters.splice(0)) w();
  };
  const pump = () => {
    while (running < WARM_CONCURRENCY && queue.length) {
      const job = queue.shift()!;
      running++;
      void job().catch(() => undefined).finally(() => {
        running--;
        pump();
        settle();
      });
    }
  };

  return {
    standIns() {
      return [...(client === null ? ["fable_checklist"] : []), ...(source.standin ? ["question_source"] : [])];
    },
    whenIdle() {
      return running === 0 && scanning === 0 && queue.length === 0 ? Promise.resolve() : new Promise((ok) => idleWaiters.push(ok));
    },
    warm(projects, fileKinds, ctx) {
      if (client === null || !once.warmup || once.warmupMax <= 0) return;
      const c = client;
      scanning++;
      void (async () => {
        let started = 0;
        for (const p of projects) {
          if (started >= once.warmupMax || queue.length >= WARM_QUEUE_MAX) break;
          if (!isJobType(p.job_type)) continue;
          const key = cacheKey(p.project_number, p.job_type);
          if (pending.has(key) || cache.inBackoff(p.project_number)) continue;
          const base = baseInput(p.project_number, p.job_type, p, standardItemsFor(file, p.job_type));
          // Quick check from the list alone: stored items for this scope, city and job type are left as they are.
          // (New file kinds or questions are noticed by the checklist request itself.)
          const hit = await cache.get(p.project_number, p.job_type);
          if (hit?.list_fingerprint === listFingerprint(fableCfg, base) || pending.has(key)) continue;
          pending.add(key);
          started++;
          // Bound to the list request that asked for it, so its log lines carry that request's id.
          queue.push(AsyncResource.bind(async () => {
            try {
              if (cache.inBackoff(p.project_number)) return;
              const read = await fileKinds(p.project_number);
              const files = Array.isArray(read) ? null : read;
              const file_kinds = files ? [...new Set(files.files.map((f) => f.kind))] : read as string[];
              const q = await loadQuestions(source, p.project_number, ctx);
              // Questions can't be read right now: wait for the next list load rather than generate without them.
              if (q.status === "unavailable" && q.reason === "source_error") return;
              const input: FableInput = { ...base, file_kinds: [...file_kinds], files_identity: identityOf(files),
                                          plan_gen_site_questions: questionsFor(q.status === "ok" ? q.set : null) };
              const r = await fableItems(c, input, false, ctx, files);
              if (!r.ok && r.reason !== "backoff") {
                log("warn", "checklist.fable_failed", { request_id: ctx.request_id, project_number: p.project_number },
                    { error_code: "FABLE_FAILED", reason: r.reason, warmup: true });
              }
            } finally {
              pending.delete(key);
            }
          }));
          pump();
        }
      })().catch(() => undefined).finally(() => {
        scanning--;
        settle();
      });
    },
    async build(projectNumber, jobType, project, ctx) {
      const lc = { request_id: ctx.request_id, project_number: projectNumber };
      const standard = standardItemsFor(file, jobType);
      const q = await loadQuestions(source, projectNumber, ctx);
      const set = q.status === "ok" ? q.set : null;

      let fableItemsOut: ChecklistItem[] = [];
      let fable: ChecklistResponseBody["fable"];
      let fableFrom: "cache" | "call" | "joined" | null = null;
      if (client === null) {
        fable = { status: "standin", schema_version: null, error_code: "FABLE_STANDIN" };
        log("info", "checklist.fable_standin", lc, { error_code: "FABLE_STANDIN", standin: "fable_checklist" });
      } else {
        const files = project.files && project.fetchFile ? { files: project.files, fetchFile: project.fetchFile } : null;
        const input: FableInput = { ...baseInput(projectNumber, jobType, project, standard),
                                    file_kinds: [...project.file_kinds], files_identity: identityOf(files),
                                    plan_gen_site_questions: questionsFor(set) };
        let r: FableItems;
        try {
          r = await fableItems(client, input, q.status === "unavailable" && q.reason === "source_error", ctx, files);
        } catch {
          r = { ok: false, reason: "error" };
        }
        if (r.ok) {
          fableItemsOut = fableOutputToItems({ items: r.items }, new Set(standard.map((s) => s.id)));
          fable = { status: "ok", schema_version: r.schema_version, error_code: null };
          fableFrom = r.from;
        } else {
          fable = { status: "failed", schema_version: null, error_code: "FABLE_FAILED" };
          log("warn", "checklist.fable_failed", lc, { error_code: "FABLE_FAILED", reason: r.reason });
        }
      }

      const items = mergeChecklist(standard, set, fableItemsOut);
      const body: ChecklistResponseBody = {
        project_number: projectNumber, job_type: jobType, standard_list_version: file.version, items,
        questions: q.status === "ok" ? q.raw : null, question_set_id: set?.question_set_id ?? null, fable,
      };
      log("info", "checklist.built", lc, {
        job_type: jobType, standard_list_version: file.version, items_total: items.length,
        items_standard: standard.length, items_plan_gen: items.filter((i) => i.source === "plan_gen").length,
        items_fable: items.filter((i) => i.source === "fable").length,
        fable_repeats: items.filter((i) => i.also_asked_by.includes("fable")).length,
        fable_status: fable.status, fable_from: fableFrom, question_set_id: body.question_set_id,
        questions_error_code: q.status === "ok" ? null : q.error_code,
      });
      return body;
    },
  };
}
