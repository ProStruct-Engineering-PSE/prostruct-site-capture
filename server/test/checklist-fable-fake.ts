// A fake Fable client for tests: no network, no AWS, no cost.
import { APIConnectionError, APIError } from "@anthropic-ai/sdk";
import type { Message, MessageCreateParamsNonStreaming } from "@anthropic-ai/sdk/resources/messages";
import type { FableClient, FableConfig } from "../src/checklist/fable.js";
import type { FableOutput } from "../src/checklist/schema.js";

export type Reply = Message | Error | "hang";

export function message(text: string, stop_reason: Message["stop_reason"] = "end_turn",
                        usage = { input_tokens: 4000, output_tokens: 900 }): Message {
  return {
    id: "msg_fake", type: "message", role: "assistant", model: "us.anthropic.claude-fable-5-2",
    content: [{ type: "thinking", thinking: "", signature: "sig" }, { type: "text", text, citations: null }],
    stop_reason, stop_sequence: null, stop_details: null,
    usage: { input_tokens: usage.input_tokens, output_tokens: usage.output_tokens, cache_read_input_tokens: 0,
             cache_creation_input_tokens: 0 },
  } as unknown as Message;
}

export const validOutput = (projectNumber = "0000000001"): FableOutput => ({
  schema_version: "1", project_number: projectNumber,
  items: [
    { title: "Attic over the kitchen: ceiling joists", where: "Attic, above kitchen", how: "photo",
      values: ["width_in", "depth_in", "spacing_in", "direction"], why: "Needed for the new beam's load path",
      required: true, duplicates_standard_id: "FR-2" },
    { title: "Kitchen to living room wall: top plate and what bears on it", where: "Attic, above the wall to be removed",
      how: "photo", values: [], why: "Shows the load the removed wall carries today", required: true,
      duplicates_standard_id: null },
    { title: "Crawl space under the kitchen: girder line", where: "Crawl space, below kitchen", how: "form",
      values: ["nominal", "span_ft"], why: "New post loads land here", required: false, duplicates_standard_id: "XX-9" },
  ],
});

export const serverError = (status: number) => new APIError(status, { type: "error" }, `HTTP ${status}`, new Headers());
export const networkError = () => new APIConnectionError({ message: "connection reset" });

export class FakeFable implements FableClient {
  calls: Array<{ body: MessageCreateParamsNonStreaming; options?: { timeout?: number; maxRetries?: number } }> = [];
  constructor(private replies: Reply[]) {}
  messages = {
    create: async (body: MessageCreateParamsNonStreaming, options?: { timeout?: number; maxRetries?: number; signal?: AbortSignal }) => {
      this.calls.push({ body, options });
      const r = this.replies.shift() ?? new Error("no more fake replies");
      if (r === "hang") return new Promise<Message>(() => {});
      if (r instanceof Error) throw r;
      return r;
    },
  };
}

export const testConfig = (over: Partial<FableConfig> = {}): FableConfig => ({
  modelId: "us.anthropic.claude-fable-5-2", region: "us-east-2", effort: "medium", maxTokens: 16000, timeoutMs: 200,
  retryDelayMs: 0, priceInputPerMTok: null, priceOutputPerMTok: null, priceCacheReadPerMTok: null, ...over,
});
