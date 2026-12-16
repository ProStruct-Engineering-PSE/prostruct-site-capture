// npm run check:questions -- <project number> — Utsav's site question export, read-only: one GET for one project,
// then the same format check the server runs (format "site-questions", format_version 0.2-draft).
import { questionSourceFromEnv } from "../src/checklist/index.js";
import { KNOWN_ANSWER_TYPES, readQuestions, siteVisitQuestions } from "../src/checklist/questions.js";
import { done, errKind, fail, info, ok, requireSettings } from "./lib.js";

const C = "check:questions";
const env = process.env;
const projectNumber = (process.argv[2] ?? "").trim();
requireSettings(C, env, ["QUESTIONS_URL_TEMPLATE"], [
  ...(env.QUESTIONS_SOURCE === "http" ? [] : ["QUESTIONS_SOURCE must be http"]),
  ...(/^[0-9]{10}$/.test(projectNumber) ? [] : ["give a 10-digit project number: npm run check:questions -- 1234567890"]),
]);
const source = questionSourceFromEnv(env);
info(`question source host: ${new URL(env.QUESTIONS_URL_TEMPLATE!.replace("{project_number}", projectNumber)).host}${env.QUESTIONS_BEARER_TOKEN ? " (bearer token set)" : ""}`);

let raw: unknown;
try {
  raw = await source.fetch(projectNumber, { request_id: "check" });
} catch (e) {
  fail(C, `export not reachable: ${(e as Error).message ?? errKind(e)}`);
}
if (raw === null) fail(C, `no questions for project ${projectNumber} (404). Try a project plan gen has read`);
const r = readQuestions(raw, projectNumber);
if (r.status !== "ok") fail(C, `format refused: ${r.detail}`);
const site = siteVisitQuestions(r.set);
ok(`format ${r.set.format} ${r.set.format_version}, question_set_id ${r.set.question_set_id}`);
ok(`${r.set.questions.length} questions, ${site.length} for the site visit`);
const unknown = [...new Set(site.map((q) => q.answer_type).filter((t) => !KNOWN_ANSWER_TYPES.has(t)))];
if (unknown.length) info(`answer types without a form (answered as text): ${unknown.join(", ")}`);
done(C);
