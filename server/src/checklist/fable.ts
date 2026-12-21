// The Fable checklist call: Claude Fable 5.2 on AWS Bedrock (bedrock-runtime) through the official
// @anthropic-ai/bedrock-sdk `AnthropicBedrock` client, as plancheck-ai-backend does (bedrock_fable.py).
//
// Claude Fable 5.2 request rules followed here:
// - no `thinking` parameter: thinking is always on; {type: "disabled"} or a budget is a 400.
// - no temperature / top_p / top_k (a 400), no assistant prefill (a 400).
// - output_config.effort "medium" (FABLE_EFFORT to change it): the job is narrow (add a few short items to a known
//   list, at most 40), the engineer waits for the checklist while downloading the project, and effort is the main
//   cost and latency lever on this model. Raise it if Utsav's review shows items being missed.
// - structured output: output_config.format with our JSON schema (minus constraints the API doesn't take); we still
//   validate the JSON against the full schema ourselves.
// - stop_reason is checked before reading content: "refusal" is a failure (server-side `fallbacks` don't exist on
//   Bedrock), "max_tokens" is a failure (the JSON would be cut off).
// - one retry only, for network errors, 5xx and 429. A timeout (FABLE_TIMEOUT_MS, ~120 s) is not retried.
// Logged per attempt as `checklist.fable_call` (model, tokens, latency, stop_reason, result, cost). Never the prompt
// or the output text.
import { readFileSync } from "node:fs";
import { resolve } from "node:path";
import AnthropicBedrock from "@anthropic-ai/bedrock-sdk";
import { APIConnectionError, APIConnectionTimeoutError, APIError } from "@anthropic-ai/sdk";
import type { ContentBlockParam, Message, MessageCreateParamsNonStreaming } from "@anthropic-ai/sdk/resources/messages";
import { repoRoot } from "../contracts.js";
import { log, scrub } from "../log.js";
import { apiSchema, outputSchema, validate, type FableOutput } from "./schema.js";
import { attachedFilesInfo, attachmentBlocks, type FableAttachment } from "./projectFiles.js";
import type { JobType } from "./types.js";

export const DEFAULT_FABLE_MODEL_ID = "us.anthropic.claude-fable-5-2";
export const DEFAULT_FABLE_REGION = "us-east-2";
export const DEFAULT_FABLE_EFFORT = "medium";
export const DEFAULT_FABLE_MAX_TOKENS = 16_000;
export const DEFAULT_FABLE_TIMEOUT_MS = 120_000;
const EFFORTS = ["low", "medium", "high", "xhigh", "max"] as const;
export type Effort = (typeof EFFORTS)[number];

export const PROMPT_PATH = resolve(repoRoot, "server/src/checklist/prompt.md");

/** The one SDK call we make. AnthropicBedrock satisfies it; tests pass a fake. */
export interface FableClient {
  messages: {
    create(body: MessageCreateParamsNonStreaming,
           options?: { timeout?: number; maxRetries?: number; signal?: AbortSignal }): Promise<Message>;
  };
}

export interface FableConfig {
  /** Bedrock model ID (FABLE_MODEL_ID). */
  modelId: string;
  /** FABLE_AWS_REGION. */
  region: string;
  effort: Effort;
  maxTokens: number;
  timeoutMs: number;
  /** Wait before the one retry. */
  retryDelayMs: number;
  /** USD per million tokens, from config only (the AWS Bedrock price page). null = cost not computed. */
  priceInputPerMTok: number | null;
  priceOutputPerMTok: number | null;
  priceCacheReadPerMTok: number | null;
}

const num = (v: string | undefined): number | null => {
  if (v === undefined || v.trim() === "") return null;
  const n = Number(v);
  return Number.isFinite(n) && n >= 0 ? n : null;
};

export function fableConfigFromEnv(env: NodeJS.ProcessEnv = process.env): FableConfig {
  const effort = (env.FABLE_EFFORT ?? DEFAULT_FABLE_EFFORT).trim().toLowerCase();
  return {
    modelId: env.FABLE_MODEL_ID?.trim() || DEFAULT_FABLE_MODEL_ID,
    region: env.FABLE_AWS_REGION?.trim() || DEFAULT_FABLE_REGION,
    effort: (EFFORTS as readonly string[]).includes(effort) ? (effort as Effort) : DEFAULT_FABLE_EFFORT,
    maxTokens: Math.min(128_000, Math.max(1024, num(env.FABLE_MAX_TOKENS) ?? DEFAULT_FABLE_MAX_TOKENS)),
    timeoutMs: num(env.FABLE_TIMEOUT_MS) ?? DEFAULT_FABLE_TIMEOUT_MS,
    retryDelayMs: 1000,
    priceInputPerMTok: num(env.FABLE_PRICE_INPUT_PER_MTOK),
    priceOutputPerMTok: num(env.FABLE_PRICE_OUTPUT_PER_MTOK),
    priceCacheReadPerMTok: num(env.FABLE_PRICE_CACHE_READ_PER_MTOK),
  };
}

/** Are AWS credentials configured in a way the SDK picks up from the environment? Used for a start-up hint and by
 *  `npm run check:fable` only: FABLE_MODE=bedrock is what turns Fable on (an instance role needs no env var). */
export function fableCredentialsPresent(env: NodeJS.ProcessEnv = process.env): boolean {
  if (env.FABLE_STANDIN === "1" || env.FABLE_STANDIN === "true") return false;
  return Boolean(
    (env.AWS_ACCESS_KEY_ID && env.AWS_SECRET_ACCESS_KEY) || env.AWS_PROFILE || env.AWS_BEARER_TOKEN_BEDROCK ||
    env.AWS_WEB_IDENTITY_TOKEN_FILE || env.AWS_CONTAINER_CREDENTIALS_RELATIVE_URI ||
    env.AWS_CONTAINER_CREDENTIALS_FULL_URI,
  );
}

/** The real client. Credentials come from the AWS chain (env keys, profile, role); never from code. */
export function createBedrockFableClient(cfg: FableConfig): FableClient {
  // maxRetries 0: we retry once ourselves, only for the errors docs/CHECKLIST.md §5 allows.
  return new AnthropicBedrock({ awsRegion: cfg.region, maxRetries: 0, timeout: cfg.timeoutMs });
}

/** What Fable gets. City only: no street, no client names, phones or emails. */
export interface FableInput {
  project_number: string;
  job_type: JobType;
  city: string | null;
  scope_summary: string;
  /** Hub's client notes (HubSpot project_description) once Hub sends them (request H-7), emails and phone numbers
   *  masked like the scope. null when Hub has none. */
  client_notes: string | null;
  file_kinds: string[];
  /** Identity of the project files Fable may read (file id|size|updated_at), for the cache fingerprint only: never
   *  sent to Fable. */
  files_identity: string[];
  plan_gen_site_questions: Array<{ key: string; question: string; answer_fields: string[] }>;
  standard_items: Array<{ id: string; section: string; title: string; how: string; values: string[]; required: boolean }>;
  package_value_fields: string[];
}

/** Masks email addresses and phone numbers (same patterns as the logger). Names can't be found reliably: Hub's scope
 *  summary must not contain them. */
export const scrubText = (s: string): string => scrub(s) as string;

let promptCache: string | null = null;
export function systemPrompt(): string {
  promptCache ??= readFileSync(PROMPT_PATH, "utf8");
  return promptCache;
}

/**
 * The request. Without attachments the user message is the JSON text alone, exactly as before files were read. With
 * attachments, the drawings (PDF document blocks, titled with their neutral label) and photos (image blocks, each after
 * a "Photo: <label>" line) come first, then the JSON, which lists what is attached under `attached_files`.
 */
export function buildRequest(input: FableInput, cfg: FableConfig,
                             attachments: readonly FableAttachment[] = []): MessageCreateParamsNonStreaming {
  const { files_identity: _identity, ...sent } = input;
  const json = (body: object) => `Project to prepare the site checklist for (JSON):\n\n${JSON.stringify(body, null, 2)}`;
  const content: string | ContentBlockParam[] = attachments.length
    ? [...attachmentBlocks(attachments), { type: "text", text: json({ ...sent, attached_files: attachedFilesInfo(attachments) }) }]
    : json(sent);
  return {
    model: cfg.modelId,
    max_tokens: cfg.maxTokens,
    system: systemPrompt(),
    messages: [{ role: "user", content }],
    output_config: { effort: cfg.effort, format: { type: "json_schema", schema: apiSchema() } },
  };
}

export type FableFailure = "refusal" | "invalid_json" | "schema_invalid" | "timeout" | "error";
export type FableResult =
  | { ok: true; output: FableOutput; schema_version: string }
  | { ok: false; reason: FableFailure; detail: string };

class FableTimeout extends Error {}

/** Cost in USD from configured prices; null when a needed price isn't configured. */
export function costUsd(cfg: FableConfig, usage: { input: number; output: number; cacheRead: number }): number | null {
  if (cfg.priceInputPerMTok === null || cfg.priceOutputPerMTok === null) return null;
  if (usage.cacheRead > 0 && cfg.priceCacheReadPerMTok === null) return null;
  const c = (usage.input * cfg.priceInputPerMTok + usage.output * cfg.priceOutputPerMTok +
             usage.cacheRead * (cfg.priceCacheReadPerMTok ?? 0)) / 1e6;
  return Math.round(c * 1e6) / 1e6;
}

function retryable(e: unknown): boolean {
  if (e instanceof FableTimeout || e instanceof APIConnectionTimeoutError) return false;
  if (e instanceof APIConnectionError) return true;
  const status = e instanceof APIError ? e.status : (e as { status?: unknown })?.status;
  return typeof status === "number" && (status === 429 || status >= 500);
}

/** Read and check a finished message. */
export function readMessage(msg: Message, projectNumber: string): FableResult {
  if (msg.stop_reason === "refusal") return { ok: false, reason: "refusal", detail: "model declined (stop_reason refusal)" };
  if (msg.stop_reason === "max_tokens") return { ok: false, reason: "error", detail: "output cut off (stop_reason max_tokens)" };
  if (msg.stop_reason !== "end_turn" && msg.stop_reason !== "stop_sequence") {
    return { ok: false, reason: "error", detail: `unexpected stop_reason ${String(msg.stop_reason)}` };
  }
  const text = msg.content.flatMap((b) => (b.type === "text" ? [b.text] : [])).join("");
  let parsed: unknown;
  try {
    parsed = JSON.parse(text);
  } catch {
    return { ok: false, reason: "invalid_json", detail: "output is not JSON" };
  }
  const problems = validate(outputSchema(), parsed);
  if (problems.length) return { ok: false, reason: "schema_invalid", detail: problems.slice(0, 5).join("; ") };
  const out = parsed as FableOutput;
  if (out.project_number !== projectNumber) return { ok: false, reason: "schema_invalid", detail: "project_number differs" };
  return { ok: true, output: out, schema_version: out.schema_version };
}

/** One Fable call (plus at most one retry). Never throws. */
export interface FilesSummary {
  attached_pdfs: number;
  attached_pages: number;
  attached_images: number;
  skipped: number;
}

export async function callFable(client: FableClient, cfg: FableConfig, input: FableInput,
                                ctx: { request_id: string }, attachments: readonly FableAttachment[] = [],
                                files: FilesSummary | null = null): Promise<FableResult> {
  const body = buildRequest(input, cfg, attachments);
  const lc = { request_id: ctx.request_id, project_number: input.project_number };
  for (let attempt = 1; ; attempt++) {
    const started = Date.now();
    let msg: Message | null = null;
    let result: FableResult;
    let error: unknown = null;
    const ac = new AbortController();
    let timer: NodeJS.Timeout | undefined;
    try {
      const timeout = new Promise<never>((_, reject) => {
        timer = setTimeout(() => { ac.abort(); reject(new FableTimeout("timeout")); }, cfg.timeoutMs);
      });
      msg = await Promise.race([client.messages.create(body, { timeout: cfg.timeoutMs, maxRetries: 0, signal: ac.signal }), timeout]);
      result = readMessage(msg, input.project_number);
    } catch (e) {
      error = e;
      const isTimeout = e instanceof FableTimeout || e instanceof APIConnectionTimeoutError;
      const status = e instanceof APIError ? e.status : undefined;
      result = { ok: false, reason: isTimeout ? "timeout" : "error",
                 detail: isTimeout ? "no answer in time" : `call failed${status ? ` (HTTP ${status})` : ""}` };
    } finally {
      clearTimeout(timer);
    }
    const usage = {
      input: msg?.usage?.input_tokens ?? 0, output: msg?.usage?.output_tokens ?? 0,
      cacheRead: msg?.usage?.cache_read_input_tokens ?? 0,
    };
    log(result.ok ? "info" : "warn", "checklist.fable_call", lc, {
      model_id: cfg.modelId, effort: cfg.effort, attempt,
      input_tokens: msg ? usage.input : null, output_tokens: msg ? usage.output : null,
      cache_read_tokens: msg ? usage.cacheRead : null, latency_ms: Date.now() - started,
      stop_reason: msg?.stop_reason ?? null, result: result.ok ? "ok" : result.reason,
      cost_usd: msg ? costUsd(cfg, usage) : null,
      // Counts only: never file names, labels or bytes.
      files_pdfs: files?.attached_pdfs ?? 0, files_pages: files?.attached_pages ?? 0,
      files_images: files?.attached_images ?? 0, files_skipped: files?.skipped ?? 0,
    });
    if (result.ok || attempt >= 2 || error === null || !retryable(error)) return result;
    await new Promise((r) => setTimeout(r, cfg.retryDelayMs));
  }
}
