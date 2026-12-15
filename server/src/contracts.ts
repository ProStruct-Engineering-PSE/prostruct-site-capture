// Reads the lead-owned contracts (contracts/*.json). Agents never edit those files.
import { readFileSync } from "node:fs";
import { dirname, resolve } from "node:path";
import { fileURLToPath } from "node:url";

const here = dirname(fileURLToPath(import.meta.url));
// Works from src/ (tsx) and dist/src/ (built).
export const repoRoot = [resolve(here, ".."), resolve(here, "../.."), resolve(here, "../../..")]
  .map((p) => resolve(p, ".."))
  .find((p) => {
    try {
      readFileSync(resolve(p, "contracts/errors.json"));
      return true;
    } catch {
      return false;
    }
  }) ?? resolve(here, "../..");

function load<T>(rel: string): T {
  return JSON.parse(readFileSync(resolve(repoRoot, rel), "utf8")) as T;
}

export type Retry = "auto" | "user" | "never";
export interface ErrorSpec {
  http: number;
  retry: Retry;
  alert: "none" | "talha" | "talha+utsav";
  alert_after: string | null;
  user_message: string;
}
export const errorCodes: Record<string, ErrorSpec> = load<{ codes: Record<string, ErrorSpec> }>("contracts/errors.json").codes;

interface LogContract {
  events: string[];
  never_log_fields: string[];
  context_fields: string[];
}
const logContract = load<LogContract>("contracts/log-events.json");
export const logEvents = new Set(logContract.events);
export const neverLogFields = new Set(logContract.never_log_fields);

export interface StandInSpec {
  name: string;
  replaces: string;
  provider: string;
  active: boolean;
}
export const standIns: StandInSpec[] = load<{ standins: StandInSpec[] }>("contracts/standins.json").standins;
