// Plan gen site questions (Utsav's draft format "site-questions" 0.2-draft). Read-only.
//
// QuestionSource gets the raw file for a project. SampleQuestionSource is the STAND-IN `question_source`
// (contracts/standins.json) until Utsav's real export exists (Q-01): it serves samples/site_questions_SAMPLE_v2.json
// for project 0000000001 and nothing for any other project. HttpQuestionSource is the real one: a read-only GET to
// a URL template from config; it is never called in tests.
import { readFileSync } from "node:fs";
import { resolve } from "node:path";
import { repoRoot } from "../contracts.js";
import { log } from "../log.js";

export const QUESTIONS_FORMAT = "site-questions";
export const SUPPORTED_QUESTION_VERSIONS = new Set(["0.2-draft"]);
export const SITE_VISIT = "site visit";
/** Answer types the app has a form for; anything else is answered as plain text (and logged). */
export const KNOWN_ANSWER_TYPES = new Set(["member", "dimensions", "choice", "yes_no"]);

export interface SiteQuestion {
  key: string;
  question: string;
  step?: number | null;
  step_name?: string | null;
  who_can_answer: string;
  answer_type: string;
  answer_fields: string[];
  choices?: string[] | null;
  assumed_now?: string | null;
  photo_required: boolean;
}

export interface SiteQuestionSet {
  format: string;
  format_version: string;
  project_number: string;
  question_set_id: string;
  questions: SiteQuestion[];
}

export interface QuestionContext {
  request_id: string;
}

export interface QuestionSource {
  /** Shown in logs. */
  readonly name: string;
  /** true while this source is a stand-in (logged with every load). */
  readonly standin: boolean;
  /** The raw question file for a project, or null when there is none. Throws when the source can't be reached. */
  fetch(projectNumber: string, ctx: QuestionContext): Promise<unknown | null>;
}

/** STAND-IN (question_source): Utsav's sample file for project 0000000001, nothing for other projects. */
export class SampleQuestionSource implements QuestionSource {
  readonly name = "sample";
  readonly standin = true;
  static readonly sampleProject = "0000000001";
  constructor(private readonly path = resolve(repoRoot, "samples/site_questions_SAMPLE_v2.json")) {}
  async fetch(projectNumber: string): Promise<unknown | null> {
    if (projectNumber !== SampleQuestionSource.sampleProject) return null;
    return JSON.parse(readFileSync(this.path, "utf8"));
  }
}

export interface HttpQuestionSourceConfig {
  /** e.g. "https://plangen.example/projects/{project_number}/site-questions". From env QUESTIONS_URL_TEMPLATE. */
  urlTemplate: string;
  timeoutMs?: number;
  /** Sent as "Authorization: Bearer <token>" (QUESTIONS_BEARER_TOKEN). Never logged. */
  bearerToken?: string;
  /** Extra request headers (e.g. auth), from config. Never logged. */
  headers?: Record<string, string>;
  fetchImpl?: typeof fetch;
  /** Largest answer accepted (bytes). Default 2 MB; a question file is a few KB. */
  maxBytes?: number;
}

export const DEFAULT_QUESTIONS_MAX_BYTES = 2 * 1024 * 1024;

/** The real source: one read-only GET, no redirects, size-capped. 404 = no questions for this project. */
export class HttpQuestionSource implements QuestionSource {
  readonly name = "http";
  readonly standin = false;
  constructor(private readonly cfg: HttpQuestionSourceConfig) {
    if (!cfg.urlTemplate.includes("{project_number}")) {
      throw new Error("QUESTIONS_URL_TEMPLATE must contain {project_number}");
    }
  }
  async fetch(projectNumber: string): Promise<unknown | null> {
    const url = this.cfg.urlTemplate.replace("{project_number}", encodeURIComponent(projectNumber));
    const res = await (this.cfg.fetchImpl ?? fetch)(url, {
      method: "GET",
      redirect: "error",
      headers: {
        accept: "application/json",
        ...(this.cfg.bearerToken ? { authorization: `Bearer ${this.cfg.bearerToken}` } : {}),
        ...(this.cfg.headers ?? {}),
      },
      signal: AbortSignal.timeout(this.cfg.timeoutMs ?? 15_000),
    });
    if (res.status === 404) return null;
    if (!res.ok) throw new Error(`question source answered ${res.status}`);
    const max = this.cfg.maxBytes ?? DEFAULT_QUESTIONS_MAX_BYTES;
    const declared = Number(res.headers.get("content-length"));
    if (Number.isFinite(declared) && declared > max) throw new Error("question file too large");
    const buf = Buffer.from(await res.arrayBuffer());
    if (buf.length > max) throw new Error("question file too large");
    try {
      return JSON.parse(buf.toString("utf8"));
    } catch {
      throw new Error("question file is not JSON");
    }
  }
}

export type QuestionsResult =
  | { status: "ok"; raw: Record<string, unknown>; set: SiteQuestionSet }
  /** reason "source_error": the source could not be reached (may work again in a minute). "none": it has no
   *  questions for this project. */
  | { status: "unavailable"; error_code: "CHECKLIST_QUESTIONS_UNAVAILABLE"; detail: string; reason: "source_error" | "none" }
  | { status: "format"; error_code: "CHECKLIST_QUESTIONS_FORMAT"; detail: string };

const isObj = (v: unknown): v is Record<string, unknown> => !!v && typeof v === "object" && !Array.isArray(v);
const isStrList = (v: unknown): v is string[] => Array.isArray(v) && v.every((x) => typeof x === "string");

/** Check format, version and shape. A different version is refused, never guessed. */
export function readQuestions(raw: unknown, projectNumber: string): QuestionsResult {
  const fail = (detail: string): QuestionsResult => ({ status: "format", error_code: "CHECKLIST_QUESTIONS_FORMAT", detail });
  if (!isObj(raw)) return fail("not a JSON object");
  if (raw.format !== QUESTIONS_FORMAT) return fail(`format ${String(raw.format)}`);
  if (typeof raw.format_version !== "string" || !SUPPORTED_QUESTION_VERSIONS.has(raw.format_version)) {
    return fail(`format_version ${String(raw.format_version)}`);
  }
  if (raw.project_number !== projectNumber) return fail("project_number differs from the project asked for");
  if (typeof raw.question_set_id !== "string" || !raw.question_set_id) return fail("question_set_id missing");
  if (!Array.isArray(raw.questions)) return fail("questions is not a list");
  const questions: SiteQuestion[] = [];
  for (const [i, q] of raw.questions.entries()) {
    if (!isObj(q) || typeof q.key !== "string" || typeof q.question !== "string" || typeof q.who_can_answer !== "string") {
      return fail(`questions[${i}] needs key, question and who_can_answer`);
    }
    if (q.answer_fields !== undefined && q.answer_fields !== null && !isStrList(q.answer_fields)) {
      return fail(`questions[${i}].answer_fields is not a list of names`);
    }
    questions.push({
      key: q.key, question: q.question, who_can_answer: q.who_can_answer,
      step: typeof q.step === "number" ? q.step : null,
      step_name: typeof q.step_name === "string" ? q.step_name : null,
      // Same defaults as the app (CaptureModels/SiteQuestions.swift).
      answer_type: typeof q.answer_type === "string" ? q.answer_type : "text",
      answer_fields: isStrList(q.answer_fields) ? q.answer_fields : ["value"],
      choices: isStrList(q.choices) ? q.choices : null,
      assumed_now: typeof q.assumed_now === "string" ? q.assumed_now : null,
      photo_required: q.photo_required === true,
    });
  }
  return {
    status: "ok", raw,
    set: { format: raw.format, format_version: raw.format_version, project_number: raw.project_number,
           question_set_id: raw.question_set_id, questions },
  };
}

export const siteVisitQuestions = (set: SiteQuestionSet | null): SiteQuestion[] =>
  set ? set.questions.filter((q) => q.who_can_answer === SITE_VISIT) : [];

/** Get and check the questions for a project. Never throws: no questions means the standard list still goes out. */
export async function loadQuestions(source: QuestionSource, projectNumber: string, ctx: QuestionContext): Promise<QuestionsResult> {
  const lc = { request_id: ctx.request_id, project_number: projectNumber };
  let raw: unknown;
  try {
    raw = await source.fetch(projectNumber, ctx);
  } catch (e) {
    const r: QuestionsResult = { status: "unavailable", error_code: "CHECKLIST_QUESTIONS_UNAVAILABLE",
                                 detail: e instanceof Error ? e.message : "source failed", reason: "source_error" };
    log("warn", "checklist.questions_unavailable", lc, { error_code: r.error_code, source: source.name,
                                                       standin: source.standin, reason: "source_error" });
    return r;
  }
  if (raw === null || raw === undefined) {
    log("info", "checklist.questions_unavailable", lc, { error_code: "CHECKLIST_QUESTIONS_UNAVAILABLE",
                                                       source: source.name, standin: source.standin, reason: "none" });
    return { status: "unavailable", error_code: "CHECKLIST_QUESTIONS_UNAVAILABLE", detail: "no questions for this project",
             reason: "none" };
  }
  const r = readQuestions(raw, projectNumber);
  if (r.status !== "ok") {
    log("warn", "checklist.questions_unavailable", lc, { error_code: r.error_code, source: source.name,
                                                       standin: source.standin, reason: "format", detail: r.detail });
    return r;
  }
  const site = siteVisitQuestions(r.set);
  log("info", "checklist.questions_loaded", lc, {
    question_set_id: r.set.question_set_id, questions_total: r.set.questions.length, site_visit_questions: site.length,
    source: source.name, standin: source.standin,
  });
  for (const q of site) {
    if (!KNOWN_ANSWER_TYPES.has(q.answer_type)) {
      log("warn", "checklist.question_unknown_type", lc, { question_key: q.key, answer_type: q.answer_type });
    }
  }
  return r;
}
