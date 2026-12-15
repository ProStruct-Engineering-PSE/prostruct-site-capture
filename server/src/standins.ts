import { standIns } from "./contracts.js";

export const activeStandIns = (): string[] => standIns.filter((s) => s.active).map((s) => s.name);

/** Production must not start while a stand-in is active (docs/DECISIONS.md D-20). */
export function assertNoStandInsInProduction(env: NodeJS.ProcessEnv = process.env): void {
  if (env.NODE_ENV === "production" && activeStandIns().length > 0) {
    throw new Error(`refusing to start in production: stand-ins active: ${activeStandIns().join(", ")}`);
  }
}

/** Stand-ins this running server uses (from its injected parts), plus the contract's active list. */
export function standInsInUse(runtime: (string | null | undefined)[]): string[] {
  return [...new Set([...activeStandIns(), ...runtime.filter((s): s is string => !!s)])].sort();
}

/** Production must also not start while the server itself runs a stand-in (local storage, dev sign-in, made-up Hub). */
export function assertNoRuntimeStandInsInProduction(runtime: (string | null | undefined)[], env: NodeJS.ProcessEnv = process.env): void {
  const used = runtime.filter((s): s is string => !!s);
  if (env.NODE_ENV === "production" && used.length > 0) {
    throw new Error(`refusing to start in production: this server is configured with stand-ins: ${used.join(", ")}`);
  }
}
