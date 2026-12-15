import { standIns } from "./contracts.js";

export const activeStandIns = (): string[] => standIns.filter((s) => s.active).map((s) => s.name);

/** Production must not start while a stand-in is active (docs/DECISIONS.md D-20). */
export function assertNoStandInsInProduction(env: NodeJS.ProcessEnv = process.env): void {
  if (env.NODE_ENV === "production" && activeStandIns().length > 0) {
    throw new Error(`refusing to start in production: stand-ins active: ${activeStandIns().join(", ")}`);
  }
}
