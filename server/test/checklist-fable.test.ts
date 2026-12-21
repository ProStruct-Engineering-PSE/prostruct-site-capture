import assert from "node:assert/strict";
import { test } from "node:test";
import { setLogSink } from "../src/log.js";
import {
  buildRequest, callFable, costUsd, fableConfigFromEnv, fableCredentialsPresent, systemPrompt, type FableInput,
} from "../src/checklist/fable.js";
import { apiSchema, outputSchema, validate } from "../src/checklist/schema.js";
import { FakeFable, message, networkError, serverError, testConfig, validOutput } from "./checklist-fable-fake.js";

const SCOPE = "Remove the wall between kitchen and living room; new beam. Unique scope marker 7Q.";
const input: FableInput = {
  project_number: "0000000001", job_type: "remodel", city: "Sampletown", scope_summary: SCOPE, client_notes: null, files_identity: [],
  file_kinds: ["architectural_plans"], plan_gen_site_questions: [{ key: "stage1:Q1", question: "Joists?", answer_fields: ["width_in"] }],
  standard_items: [{ id: "FR-2", section: "Framing", title: "Ceiling joists", how: "form", values: ["width_in"], required: true }],
  package_value_fields: ["width_in"],
};
const ctx = { request_id: "req-fable" };

function logs(): Array<Record<string, any>> {
  const lines: Array<Record<string, any>> = [];
  setLogSink((l) => lines.push(JSON.parse(l)));
  return lines;
}

test("request follows the Fable 5.2 rules", () => {
  const body = buildRequest(input, testConfig()) as unknown as Record<string, any>;
  assert.equal(body.model, "us.anthropic.claude-fable-5-2");
  for (const k of ["thinking", "temperature", "top_p", "top_k", "fallbacks", "stream"]) assert.equal(k in body, false, k);
  assert.equal(body.messages.length, 1);
  assert.equal(body.messages.at(-1).role, "user", "no assistant prefill");
  assert.equal(body.output_config.effort, "medium");
  assert.equal(body.output_config.format.type, "json_schema");
  assert.equal(body.system, systemPrompt());
  assert.ok(body.messages[0].content.includes(SCOPE));
  const sent = JSON.stringify(body.output_config.format.schema);
  for (const k of ["minLength", "maxLength", "maxItems", "pattern", "$schema"]) assert.equal(sent.includes(`"${k}"`), false, k);
  assert.ok(sent.includes('"additionalProperties":false'));
});

test("the schema sent is the full schema minus unsupported constraints", () => {
  const s = apiSchema() as any;
  assert.deepEqual(s.required, ["schema_version", "project_number", "items"]);
  assert.deepEqual(s.properties.items.items.properties.duplicates_standard_id, { anyOf: [{ type: "string" }, { type: "null" }] });
  assert.deepEqual(validate(outputSchema(), validOutput()), []);
  const bad = validOutput() as any;
  bad.items[0].how = "video"; bad.items[1].title = "x"; bad.extra = 1; delete bad.items[2].why;
  assert.equal(validate(outputSchema(), bad).length, 4);
  assert.throws(() => validate({ oneOf: [] }, 1), /not supported/);
});

test("valid output: ok, one call, logged without prompt or output text", async () => {
  const lines = logs();
  const fake = new FakeFable([message(JSON.stringify(validOutput()))]);
  const r = await callFable(fake, testConfig(), input, ctx);
  assert.equal(r.ok, true);
  if (r.ok) assert.equal(r.output.items.length, 3);
  assert.equal(fake.calls.length, 1);
  assert.equal(fake.calls[0].options?.maxRetries, 0);
  const call = lines.filter((l) => l.event === "checklist.fable_call");
  assert.equal(call.length, 1);
  assert.equal(call[0].result, "ok");
  assert.equal(call[0].model_id, "us.anthropic.claude-fable-5-2");
  assert.equal(call[0].input_tokens, 4000);
  assert.equal(call[0].output_tokens, 900);
  assert.equal(call[0].cache_read_tokens, 0);
  assert.equal(call[0].stop_reason, "end_turn");
  assert.equal(call[0].cost_usd, null, "no prices configured: no cost");
  assert.equal(typeof call[0].latency_ms, "number");
  const all = JSON.stringify(lines);
  assert.ok(!all.includes("7Q") && !all.includes("Attic over the kitchen") && !all.includes("plan generator"));
});

test("cost comes from configured prices only", async () => {
  const lines = logs();
  const cfg = testConfig({ priceInputPerMTok: 2, priceOutputPerMTok: 10 });
  await callFable(new FakeFable([message(JSON.stringify(validOutput()))]), cfg, input, ctx);
  assert.equal(lines.find((l) => l.event === "checklist.fable_call")!.cost_usd, (4000 * 2 + 900 * 10) / 1e6);
  assert.equal(costUsd(cfg, { input: 1, output: 1, cacheRead: 5 }), null, "cache reads need their own price");
  assert.equal(costUsd({ ...cfg, priceCacheReadPerMTok: 1 }, { input: 0, output: 0, cacheRead: 1_000_000 }), 1);
});

const failures: Array<[string, () => any[], string]> = [
  ["refusal", () => [message("", "refusal")], "refusal"],
  ["max_tokens", () => [message('{"schema_version": "1", "items": [', "max_tokens")], "error"],
  ["invalid JSON", () => [message("Here is the checklist: {")], "invalid_json"],
  ["schema-invalid", () => [message(JSON.stringify({ ...validOutput(), items: [{ title: "x" }] }))], "schema_invalid"],
  ["other project", () => [message(JSON.stringify(validOutput("0000000002")))], "schema_invalid"],
  ["timeout", () => ["hang"], "timeout"],
  ["400", () => [serverError(400)], "error"],
];
for (const [name, replies, reason] of failures) {
  test(`${name}: failure '${reason}', no retry`, async () => {
    const lines = logs();
    const fake = new FakeFable(replies());
    const r = await callFable(fake, testConfig(), input, ctx);
    assert.equal(r.ok, false);
    if (!r.ok) assert.equal(r.reason, reason);
    assert.equal(fake.calls.length, 1, "not retried");
    assert.equal(lines.filter((l) => l.event === "checklist.fable_call")[0].result, reason);
  });
}

for (const [name, first] of [["503", () => serverError(503)], ["429", () => serverError(429)], ["network", networkError]] as const) {
  test(`${name}: retried once`, async () => {
    const ok = new FakeFable([first(), message(JSON.stringify(validOutput()))]);
    assert.equal((await callFable(ok, testConfig(), input, ctx)).ok, true);
    assert.equal(ok.calls.length, 2);
    const lines = logs();
    const bad = new FakeFable([first(), first(), message(JSON.stringify(validOutput()))]);
    const r = await callFable(bad, testConfig(), input, ctx);
    assert.equal(r.ok, false);
    assert.equal(bad.calls.length, 2, "only one retry");
    assert.deepEqual(lines.filter((l) => l.event === "checklist.fable_call").map((l) => l.attempt), [1, 2]);
  });
}

test("config: documented defaults, env overrides, no prices by default", () => {
  const d = fableConfigFromEnv({});
  assert.equal(d.modelId, "us.anthropic.claude-fable-5-2");
  assert.equal(d.region, "us-east-2");
  assert.equal(d.effort, "medium");
  assert.equal(d.timeoutMs, 120_000);
  assert.equal(d.priceInputPerMTok, null);
  const e = fableConfigFromEnv({ FABLE_MODEL_ID: "global.anthropic.claude-fable-5-2", FABLE_AWS_REGION: "us-west-2",
                                 FABLE_EFFORT: "nonsense", FABLE_PRICE_INPUT_PER_MTOK: "3.5", FABLE_PRICE_OUTPUT_PER_MTOK: "x" });
  assert.equal(e.modelId, "global.anthropic.claude-fable-5-2");
  assert.equal(e.region, "us-west-2");
  assert.equal(e.effort, "medium");
  assert.equal(e.priceInputPerMTok, 3.5);
  assert.equal(e.priceOutputPerMTok, null);
});

test("credentials decide stand-in", () => {
  assert.equal(fableCredentialsPresent({}), false);
  assert.equal(fableCredentialsPresent({ AWS_ACCESS_KEY_ID: "a" }), false);
  assert.equal(fableCredentialsPresent({ AWS_ACCESS_KEY_ID: "a", AWS_SECRET_ACCESS_KEY: "b" }), true);
  assert.equal(fableCredentialsPresent({ AWS_PROFILE: "p" }), true);
  assert.equal(fableCredentialsPresent({ AWS_PROFILE: "p", FABLE_STANDIN: "1" }), false);
});
