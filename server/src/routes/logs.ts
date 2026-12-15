// POST /logs: app log batches (already scrubbed on the device; scrubbed again here). Unknown event names are
// counted and dropped, never failing the batch. Lines are written as structured logs tagged source=app.
import express, { type Router } from "express";
import { errorCodes, logEvents } from "../contracts.js";
import { AppError } from "../errors.js";
import { ah, ctxOf, logCtx, obj, PROJECT_NUMBER, VISIT_ID } from "../http.js";
import { LEVELS, logFromApp, type Level } from "../log.js";
import type { Monitor } from "../monitor/sweep.js";

export const MAX_LOG_ENTRIES = 500;

export function logRoutes(monitor: Monitor): Router {
  const r = express.Router();
  r.post(
    "/logs",
    ah(async (req, res) => {
      const entries = obj(req.body, "body").entries;
      if (!Array.isArray(entries)) throw new AppError("BAD_REQUEST", "entries must be an array");
      if (entries.length > MAX_LOG_ENTRIES) throw new AppError("BAD_REQUEST", `at most ${MAX_LOG_ENTRIES} entries`);
      const engineer = ctxOf(res).engineer!;
      const base = logCtx(res);
      let accepted = 0;
      let unknownEvent = 0;
      let invalid = 0;
      for (const raw of entries) {
        const e = raw as Record<string, unknown> | null;
        if (!e || typeof e !== "object" || typeof e.ts !== "string" || typeof e.event !== "string" || !LEVELS.includes(e.level as Level)) {
          invalid++;
          continue;
        }
        if (!logEvents.has(e.event)) {
          unknownEvent++;
          continue;
        }
        const visitId = typeof e.visit_id === "string" && VISIT_ID.test(e.visit_id) ? e.visit_id : null;
        const projectNumber = typeof e.project_number === "string" && PROJECT_NUMBER.test(e.project_number) ? e.project_number : null;
        const fields = e.fields && typeof e.fields === "object" && !Array.isArray(e.fields) ? (e.fields as Record<string, unknown>) : {};
        logFromApp(
          { ts: e.ts.slice(0, 40), level: e.level as Level, event: e.event, fields },
          {
            request_id: base.request_id,
            engineer_id: engineer.engineer_id,
            app_version: base.app_version,
            visit_id: visitId,
            project_number: projectNumber,
            code: typeof e.code === "string" && errorCodes[e.code] ? e.code : null,
          },
        );
        accepted++;
        if (visitId && e.event === "upload.queue_status") await monitor.noteQueueReport(visitId, projectNumber, engineer.engineer_id, pickQueueFields(fields));
        if (visitId && e.event === "upload.file_failed" && typeof fields.path === "string") await monitor.noteAppFileFailure(visitId, engineer.engineer_id, fields.path);
      }
      res.status(202).json({ accepted, rejected_unknown_event: unknownEvent, rejected_invalid: invalid });
    }),
  );
  return r;
}

/** Only small numeric/state fields of a queue report are kept in the store. */
function pickQueueFields(f: Record<string, unknown>): Record<string, unknown> {
  const out: Record<string, unknown> = {};
  for (const [k, v] of Object.entries(f)) {
    if (Object.keys(out).length >= 10) break;
    if (/^[a-z_]{1,40}$/.test(k) && (typeof v === "number" || typeof v === "boolean" || (typeof v === "string" && v.length <= 40 && /^[a-z_]+$/.test(v)))) out[k] = v;
  }
  return out;
}
