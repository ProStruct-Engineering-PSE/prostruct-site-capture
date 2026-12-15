// The Fable output schema (contracts/checklist-output.schema.json, lead-owned) and a small validator for exactly the
// JSON Schema keywords it uses. A keyword it doesn't know fails loudly, so a schema change can't be silently ignored.
import { readFileSync } from "node:fs";
import { resolve } from "node:path";
import { repoRoot } from "../contracts.js";

export type JsonSchema = Record<string, unknown>;

export const OUTPUT_SCHEMA_PATH = resolve(repoRoot, "contracts/checklist-output.schema.json");
export const OUTPUT_SCHEMA_VERSION = "1";

let cached: JsonSchema | null = null;
export function outputSchema(): JsonSchema {
  cached ??= JSON.parse(readFileSync(OUTPUT_SCHEMA_PATH, "utf8")) as JsonSchema;
  return cached;
}

export interface FableOutputItem {
  title: string;
  where: string;
  how: "scan" | "photo" | "measurement" | "note" | "form";
  values: string[];
  why: string;
  required: boolean;
  duplicates_standard_id: string | null;
}
export interface FableOutput {
  schema_version: "1";
  project_number: string;
  items: FableOutputItem[];
}

const ANNOTATIONS = new Set(["$schema", "$id", "title", "description"]);
const CHECKED = new Set(["type", "const", "enum", "pattern", "minLength", "maxLength", "minItems", "maxItems",
                         "required", "properties", "additionalProperties", "items"]);

function typeOf(v: unknown): string {
  if (v === null) return "null";
  if (Array.isArray(v)) return "array";
  if (typeof v === "number") return Number.isInteger(v) ? "integer" : "number";
  return typeof v;
}

/** Problems with `value` against `schema` (empty = valid). Paths like `$.items[2].how`. */
export function validate(schema: JsonSchema, value: unknown, path = "$"): string[] {
  const out: string[] = [];
  for (const k of Object.keys(schema)) {
    if (!ANNOTATIONS.has(k) && !CHECKED.has(k)) throw new Error(`schema keyword '${k}' at ${path} is not supported`);
  }
  if (schema.type !== undefined) {
    const types = Array.isArray(schema.type) ? (schema.type as string[]) : [schema.type as string];
    const t = typeOf(value);
    if (!types.includes(t) && !(t === "integer" && types.includes("number"))) {
      return [`${path}: expected ${types.join(" or ")}, got ${t}`];
    }
  }
  if ("const" in schema && value !== schema.const) out.push(`${path}: must be ${JSON.stringify(schema.const)}`);
  if (Array.isArray(schema.enum) && !schema.enum.includes(value)) out.push(`${path}: must be one of ${schema.enum.join(", ")}`);
  if (typeof value === "string") {
    if (typeof schema.pattern === "string" && !new RegExp(schema.pattern, "u").test(value)) out.push(`${path}: does not match ${schema.pattern}`);
    if (typeof schema.minLength === "number" && [...value].length < schema.minLength) out.push(`${path}: shorter than ${schema.minLength}`);
    if (typeof schema.maxLength === "number" && [...value].length > schema.maxLength) out.push(`${path}: longer than ${schema.maxLength}`);
  }
  if (Array.isArray(value)) {
    if (typeof schema.minItems === "number" && value.length < schema.minItems) out.push(`${path}: fewer than ${schema.minItems} items`);
    if (typeof schema.maxItems === "number" && value.length > schema.maxItems) out.push(`${path}: more than ${schema.maxItems} items`);
    if (schema.items) value.forEach((v, i) => out.push(...validate(schema.items as JsonSchema, v, `${path}[${i}]`)));
  }
  if (value && typeof value === "object" && !Array.isArray(value)) {
    const obj = value as Record<string, unknown>;
    const props = (schema.properties ?? {}) as Record<string, JsonSchema>;
    for (const r of (schema.required ?? []) as string[]) if (!(r in obj)) out.push(`${path}.${r}: missing`);
    for (const [k, v] of Object.entries(obj)) {
      if (props[k]) out.push(...validate(props[k], v, `${path}.${k}`));
      else if (schema.additionalProperties === false) out.push(`${path}.${k}: not allowed`);
    }
  }
  return out;
}

// Constraints the structured-output feature doesn't take (the SDK helpers strip these too); we check them ourselves
// with `validate` on the full schema after the call.
const NOT_SENT = new Set(["$schema", "$id", "minLength", "maxLength", "minItems", "maxItems", "pattern"]);

/** The schema as sent in output_config.format: unsupported constraints removed, `type: [a, b]` as anyOf. */
export function apiSchema(schema: JsonSchema = outputSchema()): JsonSchema {
  const out: JsonSchema = {};
  for (const [k, v] of Object.entries(schema)) {
    if (NOT_SENT.has(k)) continue;
    if (k === "properties") {
      out.properties = Object.fromEntries(Object.entries(v as Record<string, JsonSchema>).map(([p, s]) => [p, apiSchema(s)]));
    } else if (k === "items") {
      out.items = apiSchema(v as JsonSchema);
    } else {
      out[k] = v;
    }
  }
  if (Array.isArray(out.type)) {
    const types = out.type as string[];
    delete out.type;
    return { ...out, anyOf: types.map((t) => ({ type: t })) };
  }
  return out;
}
