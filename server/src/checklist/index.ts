// The checklist for GET /projects/{projectNumber}/checklist: standard list + plan gen site questions + Fable items.
// Never removes a standard item. When questions or Fable are missing, the standard list still goes out.
//
// Wire-up (Agent D's app): const provider = createChecklistProvider();
//   res.json(await provider.build(projectNumber, jobType, { scope_summary, address_city, file_kinds }, { request_id }))
//
// STAND-INS: question_source (SampleQuestionSource unless QUESTIONS_SOURCE=http) and fable_checklist (no AWS
// credentials configured: no Fable items, fable.status "standin", logged as checklist.fable_standin).
import { log, scrub } from "../log.js";
import {
  callFable, createBedrockFableClient, fableConfigFromEnv, type FableClient, type FableConfig,
  type FableInput,
} from "./fable.js";
import { fableOutputToItems, mergeChecklist } from "./merge.js";
import {
  HttpQuestionSource, SampleQuestionSource, loadQuestions, siteVisitQuestions, type QuestionSource,
} from "./questions.js";
import { loadStandardFile, standardItemsFor, type StandardChecklistFile } from "./standard.js";
import type { ChecklistItem, ChecklistResponseBody, JobType } from "./types.js";

export type { ChecklistItem, ChecklistResponseBody, JobType } from "./types.js";
export { isJobType, JOB_TYPES } from "./types.js";

export interface ChecklistProjectInfo {
  /** Hub's scope of work. Emails and phone numbers are masked before Fable sees it. */
  scope_summary: string;
  /** City only: never the street. */
  address_city?: string;
  /** Kinds of project files on record (e.g. "architectural_plans"), never file names. */
  file_kinds: string[];
}

export interface ChecklistProvider {
  /** Stand-ins in use right now (fable_checklist, question_source), for /health and the production guard. */
  standIns(): string[];
  build(projectNumber: string, jobType: JobType, project: ChecklistProjectInfo,
        ctx: { request_id: string }): Promise<ChecklistResponseBody>;
}

export interface ChecklistProviderConfig {
  /** Default: from env (QUESTIONS_SOURCE=http + QUESTIONS_URL_TEMPLATE), else the SampleQuestionSource stand-in. */
  questionSource?: QuestionSource;
  /** Default: the Bedrock client when AWS credentials are configured, else null = stand-in. Tests pass a fake. */
  fableClient?: FableClient | null;
  /** Default: fableConfigFromEnv(env). */
  fable?: FableConfig;
  standardList?: StandardChecklistFile;
  env?: NodeJS.ProcessEnv;
}

export function questionSourceFromEnv(env: NodeJS.ProcessEnv = process.env): QuestionSource {
  if (env.QUESTIONS_SOURCE === "http") {
    if (!env.QUESTIONS_URL_TEMPLATE) throw new Error("QUESTIONS_SOURCE=http needs QUESTIONS_URL_TEMPLATE");
    const timeout = Number(env.QUESTIONS_TIMEOUT_MS);
    return new HttpQuestionSource({
      urlTemplate: env.QUESTIONS_URL_TEMPLATE,
      bearerToken: env.QUESTIONS_BEARER_TOKEN || undefined,
      timeoutMs: Number.isFinite(timeout) && timeout > 0 ? timeout : undefined,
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

  return {
    standIns() {
      return [...(client === null ? ["fable_checklist"] : []), ...(source.standin ? ["question_source"] : [])];
    },
    async build(projectNumber, jobType, project, ctx) {
      const lc = { request_id: ctx.request_id, project_number: projectNumber };
      const standard = standardItemsFor(file, jobType);
      const q = await loadQuestions(source, projectNumber, ctx);
      const set = q.status === "ok" ? q.set : null;

      let fableItems: ChecklistItem[] = [];
      let fable: ChecklistResponseBody["fable"];
      if (client === null) {
        fable = { status: "standin", schema_version: null, error_code: "FABLE_STANDIN" };
        log("info", "checklist.fable_standin", lc, { error_code: "FABLE_STANDIN", standin: "fable_checklist" });
      } else {
        const input: FableInput = {
          project_number: projectNumber, job_type: jobType, city: project.address_city?.trim() || null,
          scope_summary: scrub(project.scope_summary) as string, file_kinds: [...project.file_kinds],
          plan_gen_site_questions: siteVisitQuestions(set).map((x) => ({ key: x.key, question: x.question,
                                                                         answer_fields: x.answer_fields })),
          standard_items: standard.map((s) => ({ id: s.id, section: s.section, title: s.title, how: s.how,
                                                 values: s.values, required: s.required })),
          package_value_fields: [...new Set([...file.items, ...Object.values(file.extras).flat()]
                                            .flatMap((i) => i!.values))].sort(),
        };
        let reason: string;
        try {
          const r = await callFable(client, fableCfg, input, ctx);
          if (r.ok) {
            fableItems = fableOutputToItems(r.output, new Set(standard.map((s) => s.id)));
            reason = "ok";
          } else {
            reason = r.reason;
          }
        } catch {
          reason = "error";
        }
        if (reason === "ok") {
          fable = { status: "ok", schema_version: "1", error_code: null };
        } else {
          fable = { status: "failed", schema_version: null, error_code: "FABLE_FAILED" };
          log("warn", "checklist.fable_failed", lc, { error_code: "FABLE_FAILED", reason });
        }
      }

      const items = mergeChecklist(standard, set, fableItems);
      const body: ChecklistResponseBody = {
        project_number: projectNumber, job_type: jobType, standard_list_version: file.version, items,
        questions: q.status === "ok" ? q.raw : null, question_set_id: set?.question_set_id ?? null, fable,
      };
      log("info", "checklist.built", lc, {
        job_type: jobType, standard_list_version: file.version, items_total: items.length,
        items_standard: standard.length, items_plan_gen: items.filter((i) => i.source === "plan_gen").length,
        items_fable: items.filter((i) => i.source === "fable").length,
        fable_repeats: items.filter((i) => i.also_asked_by.includes("fable")).length,
        fable_status: fable.status, question_set_id: body.question_set_id,
        questions_error_code: q.status === "ok" ? null : q.error_code,
      });
      return body;
    },
  };
}
