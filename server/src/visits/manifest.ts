// Manifest schema check (contracts/package-schema/v0.1/manifest.schema.json) with ajv, draft 2020-12.
// The schema uses x-value annotations; strict mode is off so unknown keywords are allowed.
import { readFileSync } from "node:fs";
import { resolve } from "node:path";
import Ajv2020Module from "ajv/dist/2020.js";
import { repoRoot } from "../contracts.js";

type AjvClass = typeof import("ajv/dist/2020.js").default;
const Ajv2020 = ((Ajv2020Module as unknown as { default?: AjvClass }).default ?? Ajv2020Module) as AjvClass;

const schema = JSON.parse(readFileSync(resolve(repoRoot, "contracts/package-schema/v0.1/manifest.schema.json"), "utf8")) as object;
const ajv = new Ajv2020({ strict: false, allErrors: true });
const validate = ajv.compile(schema);

/** Schema problems as "where: keyword" strings (no values: they may hold the address or GPS). Empty = valid. */
export function manifestSchemaErrors(manifest: unknown): string[] {
  if (validate(manifest)) return [];
  return (validate.errors ?? []).map((e) => `${e.instancePath || "/"}: ${e.keyword}${e.keyword === "additionalProperties" ? ` (${String((e.params as { additionalProperty?: string }).additionalProperty)})` : ""}${e.keyword === "required" ? ` (${String((e.params as { missingProperty?: string }).missingProperty)})` : ""}`);
}

/** Relative path inside a package: same characters as the manifest schema, no "..", never manifest.json. */
const PATH_CHARS = /^[A-Za-z0-9_\-./]+$/;
export function packagePathProblem(path: unknown): string | null {
  if (typeof path !== "string" || !path) return "path must be a non-empty string";
  if (path.length > 300) return "path too long";
  if (!PATH_CHARS.test(path)) return "path has characters outside A-Z a-z 0-9 _ - . /";
  if (path.startsWith("/")) return "path must be relative";
  const parts = path.split("/");
  if (parts.some((p) => p === "" || p === "." || p === "..")) return "path has an empty, '.' or '..' segment";
  if (path === "manifest.json") return "manifest.json is written by the server, never uploaded";
  return null;
}
