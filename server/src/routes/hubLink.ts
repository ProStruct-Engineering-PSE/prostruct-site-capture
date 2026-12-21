// GET /v1/hub/site-visits: the "link back" for Design Hub (spec: "after upload, the package links to its Design Hub
// project"). We may not change the Hub; this read-only list is ready for the Hub owner to call (docs/HANDOFF.md H-5).
//
// - Off unless HUB_LINK_KEY is set (a shared secret the Hub sends as "Authorization: Bearer <key>"). Off, a missing or
//   a wrong key all answer 404, like any unknown route, so the route can't be probed.
// - Read-only (GET only). Per visit: visit id, project number, Hub project id, visit type, status, upload time, the
//   correction chain and where the package is. Never the engineer, the address, file names or a signed URL.
// - ?project_number=<10 digits> or ?hub_project_id=<Hub's record id>.
import { timingSafeEqual } from "node:crypto";
import express, { type Router } from "express";
import type { Clock } from "../clock.js";
import type { Config } from "../config.js";
import { AppError } from "../errors.js";
import { ah, PROJECT_NUMBER } from "../http.js";
import { RateLimiter } from "../auth/ratelimit.js";
import { MINUTE } from "../clock.js";
import type { Store, VisitRecord } from "../store.js";

const HUB_PROJECT_ID = /^[A-Za-z0-9_-]{1,40}$/;

export interface SiteVisitLink {
  visit_id: string;
  project_number: string;
  /** Hub's own project id (HubSpot record id), found in the engineer's Hub list at upload; null if Hub was not reachable. */
  hub_project_id: string | null;
  /** full | structure_only | verify_drawings (the manifest's visit_mode); null for visits uploaded before this existed. */
  visit_type: string | null;
  /** uploading = registered, not finished; uploaded = package complete; replaced = a later correction replaced it. */
  status: "uploading" | "uploaded" | "replaced";
  uploaded_at: string | null;
  replaces: string | null;
  replaced_by: string | null;
  /** Folder of the package in the capture bucket. */
  package_path: string;
  /** The package's manifest: gs://<bucket>/... on Google Cloud Storage, local://... on a dev server. Not a signed URL. */
  package_link: string;
}

export function siteVisitLinks(config: Config, visits: readonly VisitRecord[]): SiteVisitLink[] {
  const replacedBy = new Map<string, string>();
  for (const v of visits) if (v.replaces && v.manifest_written_at) replacedBy.set(v.replaces, v.visit_id);
  return visits
    .map((v) => {
      const path = `${v.project_number}/${v.visit_id}/`;
      const by = replacedBy.get(v.visit_id) ?? null;
      return {
        visit_id: v.visit_id,
        project_number: v.project_number,
        hub_project_id: v.hub_link?.hub_project_id ?? null,
        visit_type: v.hub_link?.visit_type ?? null,
        status: !v.manifest_written_at ? "uploading" as const : by ? "replaced" as const : "uploaded" as const,
        uploaded_at: v.manifest_written_at,
        replaces: v.replaces,
        replaced_by: by,
        package_path: path,
        package_link: config.storageMode === "gcs" && config.gcsBucket
          ? `gs://${config.gcsBucket}/${path}manifest.json` : `local://${path}manifest.json`,
      };
    })
    .sort((a, b) => a.visit_id.localeCompare(b.visit_id));
}

export function hubLinkRoutes(d: { config: Config; store: Store; clock: Clock }): Router {
  const r = express.Router();
  const limit = new RateLimiter(d.clock, 120, MINUTE);
  const key = Buffer.from(d.config.hubLinkKey, "utf8");
  r.get(
    "/hub/site-visits",
    ah(async (req, res) => {
      if (!key.length) throw new AppError("NOT_FOUND", "hub link off (HUB_LINK_KEY not set)");
      const got = Buffer.from(String(req.headers.authorization ?? "").replace(/^Bearer\s+/i, ""), "utf8");
      if (got.length !== key.length || !timingSafeEqual(got, key)) throw new AppError("NOT_FOUND", "hub link key");
      if (!limit.hit(`hub-link:${req.ip}`)) throw new AppError("RATE_LIMITED", "hub link limit");
      const pn = typeof req.query.project_number === "string" ? req.query.project_number : null;
      const hubId = typeof req.query.hub_project_id === "string" ? req.query.hub_project_id : null;
      if (pn !== null ? !PROJECT_NUMBER.test(pn) : hubId === null || !HUB_PROJECT_ID.test(hubId)) {
        throw new AppError("BAD_REQUEST", "project_number (10 digits) or hub_project_id");
      }
      const visits = await d.store.read((s) => Object.values(s.visits)
        .filter((v) => (pn !== null ? v.project_number === pn : v.hub_link?.hub_project_id === hubId))
        .map((v) => structuredClone(v)));
      // Corrections of these visits (same project) are in the list too, so "replaced" is known.
      res.json({ ...(pn !== null ? { project_number: pn } : { hub_project_id: hubId }), visits: siteVisitLinks(d.config, visits) });
    }),
  );
  return r;
}
