// npm run check:fable — Fable on AWS Bedrock: ONE real checklist call (billed, small) with a made-up project, through
// the same code the server uses, then the same output checks. Also confirms Bedrock accepts our JSON schema.
// Prints model, tokens, result and cost (when prices are set). Never prints the prompt or the output text.
import { callFable, createBedrockFableClient, fableConfigFromEnv, fableCredentialsPresent } from "../src/checklist/fable.js";
import { loadStandardFile, standardItemsFor } from "../src/checklist/standard.js";
import { setLogSink } from "../src/log.js";
import { done, fail, info, ok, requireSettings } from "./lib.js";

const C = "check:fable";
const env = process.env;
requireSettings(C, env, ["FABLE_MODEL_ID", "FABLE_AWS_REGION"], env.FABLE_MODE === "bedrock" ? [] : ["FABLE_MODE must be bedrock"]);
const cfg = fableConfigFromEnv(env);
info(`model ${cfg.modelId}, region ${cfg.region}, effort ${cfg.effort}; credentials ${fableCredentialsPresent(env) ? "from the environment" : "from the AWS default chain (profile / role)"}`);
info("this makes ONE billed Bedrock call");

let line: Record<string, unknown> = {};
setLogSink((l) => {
  const j = JSON.parse(l) as Record<string, unknown>;
  if (j.event === "checklist.fable_call") line = j;
});
const file = loadStandardFile();
const standard = standardItemsFor(file, "remodel");
const result = await callFable(createBedrockFableClient(cfg), cfg, {
  project_number: "0000000001",
  job_type: "remodel",
  city: "Faketown",
  client_notes: null,
  files_identity: [],
  scope_summary: "Made-up check project: remove one interior wall between kitchen and living room; new beam.",
  file_kinds: ["architectural_plans"],
  plan_gen_site_questions: [],
  standard_items: standard.map((s) => ({ id: s.id, section: s.section, title: s.title, how: s.how, values: s.values, required: s.required })),
  package_value_fields: [...new Set(standard.flatMap((s) => s.values))].sort(),
}, { request_id: "check" });
info(`tokens in ${line.input_tokens ?? "?"}, out ${line.output_tokens ?? "?"}, ${line.latency_ms ?? "?"} ms, stop_reason ${line.stop_reason ?? "?"}, cost ${line.cost_usd ?? "not computed (FABLE_PRICE_* unset)"}`);
if (!result.ok) fail(C, `Fable call failed: ${result.reason} (${result.detail})`);
ok(`Fable answered valid JSON (schema_version ${result.schema_version}, ${result.output.items.length} items)`);
done(C);
