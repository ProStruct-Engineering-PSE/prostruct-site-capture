// Stuck-visit sweep (docs/OBSERVABILITY.md §6). Runs every SWEEP_INTERVAL_MS (10 min). A visit is stuck when:
//   - registered but no file progress for 6 hours                     -> reason "no_progress_6h"
//   - all files verified but not finalized for 1 hour                 -> reason "verified_not_finalized_1h"
//   - the same file failed 10 times                                   -> reason "file_failed_10_times"
//   - the app reported it in its queue 48+ hours ago and it is still not uploaded -> reason "on_device_48h"
// Each new reason is logged once (`monitor.visit_stuck`) and alerted (deduped). Progress clears the flags.
import { HOUR, type Clock } from "../clock.js";
import { log } from "../log.js";
import type { Store } from "../store.js";
import type { Alerts } from "./alerts.js";
import { own } from "../visits/manifest.js";

export const NO_PROGRESS_MS = 6 * HOUR;
export const VERIFIED_NOT_FINALIZED_MS = 1 * HOUR;
export const FILE_FAILURE_LIMIT = 10;
export const ON_DEVICE_MS = 48 * HOUR;
/** Queue reports kept per engineer for visits the server has never seen (a real iPad holds a handful). */
export const MAX_UNREGISTERED_QUEUE_PER_ENGINEER = 20;

export interface StuckFinding {
  visit_id: string;
  project_number: string | null;
  reason: string;
}

export class Monitor {
  constructor(
    private readonly store: Store,
    private readonly alerts: Alerts,
    private readonly clock: Clock,
  ) {}

  async sweep(): Promise<StuckFinding[]> {
    const now = this.clock.now().getTime();
    const fresh = await this.store.update((d) => {
      const found: StuckFinding[] = [];
      for (const v of Object.values(d.visits)) {
        if (v.manifest_written_at) continue;
        const files = Object.values(v.files);
        const verified = files.filter((f) => f.state === "verified").length;
        const idle = now - new Date(v.last_progress_at).getTime();
        const reasons: string[] = [];
        if (v.files_total > 0 && verified >= v.files_total) {
          if (idle >= VERIFIED_NOT_FINALIZED_MS) reasons.push("verified_not_finalized_1h");
        } else if (idle >= NO_PROGRESS_MS) reasons.push("no_progress_6h");
        if (files.some((f) => f.failures >= FILE_FAILURE_LIMIT)) reasons.push("file_failed_10_times");
        const q = d.appQueue[v.visit_id];
        if (q && q.engineer_id === v.engineer_id && now - new Date(q.first_reported_at).getTime() >= ON_DEVICE_MS) reasons.push("on_device_48h");
        for (const r of reasons) if (!v.stuck.includes(r)) found.push({ visit_id: v.visit_id, project_number: v.project_number, reason: r });
        v.stuck = reasons;
      }
      // Visits the app reported but the server never saw.
      for (const q of Object.values(d.appQueue)) {
        if (d.visits[q.visit_id]) continue;
        if (now - new Date(q.first_reported_at).getTime() < ON_DEVICE_MS) continue;
        if (q.stuck_flagged) continue;
        q.stuck_flagged = true;
        found.push({ visit_id: q.visit_id, project_number: q.project_number, reason: "on_device_48h" });
      }
      return found;
    });
    for (const f of fresh) {
      log("warn", "monitor.visit_stuck", { visit_id: f.visit_id, project_number: f.project_number }, { reason: f.reason });
      await this.alerts.raise({ kind: "visit_stuck", code: "VISIT_STUCK", visit_id: f.visit_id, project_number: f.project_number, reason: f.reason });
    }
    await this.alerts.flushDigest();
    return fresh;
  }

  /**
   * The app's queue report (log event upload.queue_status) for a visit. Ignored (false) when the visit belongs to
   * another engineer, when another engineer already reported that visit id, or when the engineer already has
   * MAX_UNREGISTERED_QUEUE_PER_ENGINEER reports for visits the server has never seen (so made-up ids cannot fill
   * the store or raise alerts without end).
   */
  async noteQueueReport(visitId: string, projectNumber: string | null, engineerId: string, fields: Record<string, unknown>): Promise<boolean> {
    const now = this.clock.now().toISOString();
    return this.store.update((d) => {
      const visit = own(d.visits, visitId);
      if (visit && visit.engineer_id !== engineerId) return false;
      if (visit?.manifest_written_at) {
        delete d.appQueue[visitId];
        return true;
      }
      let old = own(d.appQueue, visitId);
      if (old && old.engineer_id !== engineerId) {
        if (!visit) return false; // someone else's report for an unknown id stays theirs
        old = undefined; // the visit is the caller's: a stray report by someone else is replaced
      }
      if (!visit && !old) {
        const mine = Object.values(d.appQueue).filter((q) => q.engineer_id === engineerId && !own(d.visits, q.visit_id)).length;
        if (mine >= MAX_UNREGISTERED_QUEUE_PER_ENGINEER) return false;
      }
      d.appQueue[visitId] = {
        visit_id: visitId,
        project_number: projectNumber ?? old?.project_number ?? null,
        engineer_id: engineerId,
        first_reported_at: old?.first_reported_at ?? now,
        last_reported_at: now,
        stuck_flagged: old?.stuck_flagged ?? false,
        fields,
      };
      return true;
    });
  }

  /** The app reported a failed upload of one file (log event upload.file_failed with fields.path). */
  async noteAppFileFailure(visitId: string, engineerId: string, path: string): Promise<void> {
    await this.store.update((d) => {
      const v = d.visits[visitId];
      const f = v?.engineer_id === engineerId ? own(v.files, path) : undefined;
      if (!f || f.state === "verified") return;
      f.failures += 1;
      f.updated_at = this.clock.now().toISOString();
    });
  }
}
