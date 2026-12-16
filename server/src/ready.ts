// GET /ready (readiness): settings loaded (the server would not have started otherwise), storage reachable through
// the adapter's cheap check, and the stand-ins in use. 503 when storage can't be reached. The storage check is cached
// for a few seconds so frequent probes stay cheap. No internal error text is returned.
import type { Clock } from "./clock.js";
import type { Config } from "./config.js";
import { log } from "./log.js";
import type { StorageBackend } from "./storage/types.js";

export const READY_CACHE_MS = 10_000;
export const READY_STORAGE_TIMEOUT_MS = 3_000;

export interface ReadyBody {
  ready: boolean;
  version: string;
  checks: { config: "ok"; storage: "ok" | "unavailable" };
  storage_mode: string;
  standins_active: string[];
}

export function readiness(d: { storage: StorageBackend; clock: Clock; config: Config; standInsActive: () => string[] }): () => Promise<ReadyBody> {
  let cached: { at: number; ok: boolean } | null = null;
  let lastOk = true;
  return async () => {
    const now = d.clock.now().getTime();
    if (!cached || now - cached.at >= READY_CACHE_MS) {
      let ok = true;
      let timer: NodeJS.Timeout | undefined;
      try {
        await Promise.race([
          d.storage.check(),
          new Promise<never>((_, reject) => {
            timer = setTimeout(() => reject(new Error("timeout")), READY_STORAGE_TIMEOUT_MS);
          }),
        ]);
      } catch (e) {
        ok = false;
        // Logged when it turns bad, not on every probe.
        if (lastOk) log("error", "server.error", { code: "STORAGE_UNAVAILABLE" }, { where: "ready.storage", error: (e as Error)?.message?.slice(0, 120) ?? "error" });
      } finally {
        clearTimeout(timer);
      }
      lastOk = ok;
      cached = { at: now, ok };
    }
    return {
      ready: cached.ok,
      version: d.config.version,
      checks: { config: "ok", storage: cached.ok ? "ok" : "unavailable" },
      storage_mode: d.config.storageMode,
      standins_active: d.standInsActive(),
    };
  };
}
