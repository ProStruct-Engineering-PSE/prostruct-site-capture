// "Fable once per project": Fable's extra items are generated once and reused, not asked for on every download.
//
// - One entry per (project number, job type) in the server's Store (StoreData.fableCache), so every engineer on the
//   project gets the same items and they survive a restart.
// - An entry is used only while the fingerprint of what Fable would be sent is unchanged. A changed scope, city,
//   client notes, file kinds, a new or changed file (id + size + updated_at), job type, standard list, prompt, schema, model or effort means: ask again and replace the entry.
// - Only a successful, schema-checked answer is stored. A failure is never stored; the project is then left alone for
//   a short time (retryAfterMs) so a broken Fable isn't called on every request.
// - Two requests for the same thing at the same time share one call.
// - The entry holds Fable's items and SHA-256 fingerprints. Never the scope text, the city or file names.
import { createHash } from "node:crypto";
import type { Clock } from "../clock.js";
import { log } from "../log.js";
import type { FableCacheEntry, Store } from "../store.js";
import { type FableConfig, type FableInput, systemPrompt } from "./fable.js";
import { OUTPUT_SCHEMA_VERSION, outputSchema, validate } from "./schema.js";

/** Raise to throw away every stored entry (e.g. after a change to how the request is built). */
// 2: Fable also reads the project's drawings and photos, and the client notes (fingerprint covers both).
export const FABLE_CACHE_VERSION = 2;

export const sha256 = (text: string): string => createHash("sha256").update(text, "utf8").digest("hex");

export const cacheKey = (projectNumber: string, jobType: string): string => `${projectNumber}|${jobType}`;

export interface FableFingerprints {
  /** Everything Fable is sent except the plan gen questions. */
  fingerprint: string;
  /** The part known from the project list alone (no file kinds). */
  list_fingerprint: string;
  questions_sha256: string;
}

/** Prompt text, output schema, model and effort: a change to any of them changes every fingerprint. */
export function settingsFingerprint(cfg: FableConfig, prompt: string = systemPrompt(), schema: unknown = outputSchema()): string {
  return sha256(JSON.stringify({
    v: FABLE_CACHE_VERSION, model_id: cfg.modelId, effort: cfg.effort, prompt_sha256: sha256(prompt),
    schema_version: OUTPUT_SCHEMA_VERSION, schema_sha256: sha256(JSON.stringify(schema)),
  }));
}

/** What the project list alone tells us: scope, city, job type (with its standard list) and the Fable settings. */
export function listFingerprint(cfg: FableConfig,
                                input: Omit<FableInput, "file_kinds" | "files_identity" | "plan_gen_site_questions">): string {
  return sha256(JSON.stringify({
    settings: settingsFingerprint(cfg), project_number: input.project_number, job_type: input.job_type,
    city: input.city, scope_sha256: sha256(input.scope_summary), notes_sha256: sha256(input.client_notes ?? ""),
    standard_sha256: sha256(JSON.stringify([input.standard_items, input.package_value_fields])),
  }));
}

export function fingerprintsOf(cfg: FableConfig, input: FableInput): FableFingerprints {
  const list = listFingerprint(cfg, input);
  return {
    list_fingerprint: list,
    // The kinds as a set: their order in Hub's file list doesn't matter.
    // Each readable file by id + size + updated_at: a new or changed drawing or photo means Fable runs again.
    fingerprint: sha256(JSON.stringify({ list, file_kinds: [...new Set(input.file_kinds)].sort(),
                                         files: [...input.files_identity].sort() })),
    questions_sha256: sha256(JSON.stringify(input.plan_gen_site_questions)),
  };
}

export interface FableCacheOptions {
  /** Most entries kept; past this the oldest (by generated_at) are dropped. */
  max: number;
  /** After a failed call, how long a project is left alone. 0 = no wait. */
  retryAfterMs: number;
}

const BACKOFF_MAP_MAX = 5000;

export class FableCache {
  /** project number -> time (ms) before which Fable is not asked again. In memory: a restart clears it. */
  private readonly retryAt = new Map<string, number>();
  private readonly inFlight = new Map<string, Promise<unknown>>();

  constructor(private readonly store: Store, private readonly clock: Clock, private readonly opts: FableCacheOptions) {}

  /** The stored entry, or undefined when there is none or it doesn't pass the output schema (then it is ignored). */
  async get(projectNumber: string, jobType: string): Promise<FableCacheEntry | undefined> {
    let e: FableCacheEntry | undefined;
    try {
      e = await this.store.read((d) => d.fableCache?.[cacheKey(projectNumber, jobType)]);
    } catch {
      return undefined;
    }
    if (!e || e.project_number !== projectNumber || e.job_type !== jobType || e.schema_version !== OUTPUT_SCHEMA_VERSION) return undefined;
    if (typeof e.fingerprint !== "string" || typeof e.questions_sha256 !== "string") return undefined;
    const problems = validate(outputSchema(), { schema_version: e.schema_version, project_number: e.project_number, items: e.items });
    return problems.length ? undefined : e;
  }

  /** Store (or replace) an entry, then drop the oldest entries past the cap. A store failure is logged, not thrown. */
  async put(entry: FableCacheEntry, ctx: { request_id: string }): Promise<void> {
    try {
      await this.store.update((d) => {
        d.fableCache ??= {}; // data written before the cache existed
        d.fableCache[cacheKey(entry.project_number, entry.job_type)] = entry;
        const keys = Object.keys(d.fableCache);
        if (keys.length > this.opts.max) {
          // Oldest first; an entry without a readable date (damaged data) goes first of all.
          const at = (k: string) => String(d.fableCache[k]?.generated_at ?? "");
          keys.sort((a, b) => at(a).localeCompare(at(b)));
          for (const k of keys.slice(0, keys.length - this.opts.max)) delete d.fableCache[k];
        }
      });
    } catch (e) {
      log("error", "server.error", { request_id: ctx.request_id, project_number: entry.project_number, code: "SERVER_ERROR" },
          { where: "fable_cache.put", error: e instanceof Error ? e.name : "error" });
    }
  }

  /** true while a failed call for this project is too recent to ask Fable again. */
  inBackoff(projectNumber: string): boolean {
    const until = this.retryAt.get(projectNumber);
    if (until === undefined) return false;
    if (this.clock.now().getTime() < until) return true;
    this.retryAt.delete(projectNumber);
    return false;
  }

  noteFailure(projectNumber: string): void {
    if (this.opts.retryAfterMs <= 0) return;
    const now = this.clock.now().getTime();
    if (this.retryAt.size >= BACKOFF_MAP_MAX) {
      for (const [k, until] of this.retryAt) if (until <= now) this.retryAt.delete(k);
      if (this.retryAt.size >= BACKOFF_MAP_MAX) this.retryAt.delete(this.retryAt.keys().next().value!);
    }
    this.retryAt.set(projectNumber, now + this.opts.retryAfterMs);
  }

  noteSuccess(projectNumber: string): void {
    this.retryAt.delete(projectNumber);
  }

  /** Run `fn` once per key at a time: a second caller with the same key gets the first caller's result. */
  once<T>(key: string, fn: () => Promise<T>): Promise<T> {
    const running = this.inFlight.get(key) as Promise<T> | undefined;
    if (running) return running;
    const p = fn().finally(() => this.inFlight.delete(key));
    this.inFlight.set(key, p);
    return p;
  }

  joinable(key: string): boolean {
    return this.inFlight.has(key);
  }
}
