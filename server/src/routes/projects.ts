// GET /projects, /projects/{n}, /projects/{n}/files/{fileId}, /projects/{n}/checklist, and the signed file download.
import { createHmac, timingSafeEqual } from "node:crypto";
import express, { type Router } from "express";
import type { Clock } from "../clock.js";
import type { Config, EngineerEntry } from "../config.js";
import { AppError } from "../errors.js";
import { ah, ctxOf, logCtx, PROJECT_NUMBER } from "../http.js";
import type { HubTokenVault } from "../auth/sessions.js";
import type { ChecklistProvider } from "../checklistProvider.js";
import { acceptsNewJobTypes, cityOf, clientNotesOf, forOlderApp, JOB_TYPES, JOB_TYPES_HEADER, toFiles, toSummary, type JobType } from "../hub/map.js";
import { hubProjectNumber } from "../hub/types.js";
import { HubUnauthorizedError, HubUnavailableError, type HubAuth, type HubClient, type HubFile, type HubTokens } from "../hub/types.js";
import { log } from "../log.js";
import type { Response } from "express";

export interface ProjectDeps {
  config: Config;
  clock: Clock;
  hub: HubClient;
  hubAuth: HubAuth;
  vault: HubTokenVault;
  checklist: ChecklistProvider;
  /** Record the projects an engineer was shown (used to allow visits on them later). */
  remember?: (engineerId: string, projectNumbers: string[]) => void;
  /** Our list, then the remembered Hub CPs (SessionService.engineerById). */
  engineerById: (id: string) => Promise<EngineerEntry | undefined>;
}

/** The kinds of a project's files (e.g. "architectural_plans"), each once. Never file names. */
const fileKinds = (files: HubFile[]): string[] => [...new Set(toFiles(files).map((f) => f.kind))];

const FILE_ID = /^[A-Za-z0-9_\-]{1,100}$/;
export const DOWNLOAD_ROUTE = "/v1/_files";

/** Run a Hub read with the engineer's Hub tokens: one Hub refresh on 401, HUB_UNAVAILABLE when Hub is down. */
async function withHub<T>(d: ProjectDeps, res: Response, engineer: EngineerEntry, fn: (t: HubTokens) => Promise<T>): Promise<T> {
  let tokens = await d.vault.get(engineer.engineer_id);
  if (!tokens) throw new AppError("AUTH_SESSION_EXPIRED", "no Hub session for this engineer");
  try {
    try {
      return await fn(tokens);
    } catch (e) {
      if (!(e instanceof HubUnauthorizedError)) throw e;
      const fresh = await d.hubAuth.refresh(tokens.refreshToken);
      if (!fresh) {
        log("warn", "auth.session_expired", logCtx(res, { code: "AUTH_SESSION_EXPIRED" }), { reason: "hub_session_expired" });
        throw new AppError("AUTH_SESSION_EXPIRED", "Hub session expired");
      }
      tokens = { ...tokens, ...fresh };
      await d.vault.put(engineer.engineer_id, tokens);
      return await fn(tokens);
    }
  } catch (e) {
    if (e instanceof HubUnavailableError) {
      log("error", "hub.unavailable", logCtx(res, { code: "HUB_UNAVAILABLE" }), { detail: e.message });
      throw new AppError("HUB_UNAVAILABLE");
    }
    if (e instanceof HubUnauthorizedError) throw new AppError("AUTH_SESSION_EXPIRED", "Hub refused the refreshed token");
    throw e;
  }
}

function projectNumberParam(res: Response, raw: string): string {
  if (!PROJECT_NUMBER.test(raw)) throw new AppError("BAD_REQUEST", "project number format");
  ctxOf(res).project_number = raw;
  return raw;
}

interface DownloadClaims {
  e: string; // engineer_id
  p: string; // project number
  f: string; // file id
  x: number; // expiry, unix seconds
}

export function projectRoutes(d: ProjectDeps): Router {
  const r = express.Router();
  const key = createHmac("sha256", d.config.sessionSecret).update("site-capture file download").digest();
  const signDownload = (c: DownloadClaims) => {
    const body = Buffer.from(JSON.stringify(c)).toString("base64url");
    return `${body}.${createHmac("sha256", key).update(body).digest("base64url")}`;
  };

  r.get(
    "/projects",
    ah(async (req, res) => {
      const engineer = ctxOf(res).engineer!;
      const raw = await withHub(d, res, engineer, (t) => d.hub.listProjects(t));
      const newTypes = acceptsNewJobTypes(req.get(JOB_TYPES_HEADER));
      const projects = raw
        .map(toSummary)
        .filter((p): p is NonNullable<typeof p> => !!p)
        .map((p) => (newTypes ? p : forOlderApp(p)));
      d.remember?.(engineer.engineer_id, projects.map((p) => p.project_number));
      log("info", "hub.projects_listed", logCtx(res), { count: projects.length, skipped_not_ten_digits: raw.length - projects.length, standin: d.hub.standIn });
      res.json({ projects });
      // Warm-up: Fable's extra items are generated in the background (never awaited, never fails this request), so
      // they are usually ready when the engineer downloads a project. Only projects whose job type is known.
      try {
        const notes = new Map(raw.map((p) => [hubProjectNumber(p), clientNotesOf(p)]));
        d.checklist.warm?.(
          projects.flatMap((p) => {
            const city = cityOf(p.address);
            const note = notes.get(p.project_number);
            return p.job_type ? [{ project_number: p.project_number, job_type: p.job_type, scope_summary: p.scope_summary,
                                   ...(city ? { address_city: city } : {}), ...(note ? { client_notes: note } : {}) }] : [];
          }),
          async (n) => {
            const tokens = await d.vault.get(engineer.engineer_id);
            if (!tokens) throw new Error("no Hub session");
            // The files and a reader: Fable reads the drawings and photos (only on a cache miss).
            return {
              files: toFiles(await d.hub.listFiles(tokens, n)),
              fetchFile: async (fileId: string) => {
                const t = await d.vault.get(engineer.engineer_id);
                if (!t) throw new Error("no Hub session");
                return d.hub.openFile(t, n, fileId);
              },
            };
          },
          { request_id: ctxOf(res).request_id },
        );
      } catch {
        // The list is already sent; the checklist request generates the items itself if the warm-up didn't.
      }
    }),
  );

  r.get(
    "/projects/:projectNumber",
    ah(async (req, res) => {
      const n = projectNumberParam(res, req.params.projectNumber);
      const engineer = ctxOf(res).engineer!;
      const { project, files } = await withHub(d, res, engineer, async (t) => {
        const project = await d.hub.getProject(t, n);
        return { project, files: project ? await d.hub.listFiles(t, n) : [] };
      });
      const found = project ? toSummary(project) : null;
      if (!found) throw new AppError("HUB_PROJECT_NOT_FOUND");
      const summary = acceptsNewJobTypes(req.get(JOB_TYPES_HEADER)) ? found : forOlderApp(found);
      d.remember?.(engineer.engineer_id, [summary.project_number]);
      const list = toFiles(files);
      log("info", "hub.project_read", logCtx(res), { files: list.length, job_type_source: summary.job_type_source, standin: d.hub.standIn });
      res.json({ ...summary, files: list });
    }),
  );

  r.get(
    "/projects/:projectNumber/files/:fileId",
    ah(async (req, res) => {
      const n = projectNumberParam(res, req.params.projectNumber);
      const fileId = req.params.fileId;
      if (!FILE_ID.test(fileId)) throw new AppError("BAD_REQUEST", "file id format");
      const engineer = ctxOf(res).engineer!;
      // Only a project in the engineer's Hub list (Hub's all-files does not check this itself).
      const files = await withHub(d, res, engineer, async (t) => ((await d.hub.getProject(t, n)) ? d.hub.listFiles(t, n) : []));
      if (!toFiles(files).some((f) => f.file_id === fileId)) throw new AppError("HUB_FILE_UNAVAILABLE", "no such file for this engineer's project");
      const exp = Math.floor(d.clock.now().getTime() / 1000) + d.config.signedUrlTtlSec;
      const token = signDownload({ e: engineer.engineer_id, p: n, f: fileId, x: exp });
      log("info", "hub.file_url_issued", logCtx(res), { expires_in_sec: d.config.signedUrlTtlSec });
      res.json({ url: `${d.config.publicBaseUrl}${DOWNLOAD_ROUTE}/${token}`, expires_at: new Date(exp * 1000).toISOString() });
    }),
  );

  r.get(
    "/projects/:projectNumber/checklist",
    ah(async (req, res) => {
      const n = projectNumberParam(res, req.params.projectNumber);
      const jobType = String(req.query.jobType ?? "");
      if (!(JOB_TYPES as readonly string[]).includes(jobType)) throw new AppError("BAD_REQUEST", "jobType");
      const engineer = ctxOf(res).engineer!;
      const { project, files } = await withHub(d, res, engineer, async (t) => {
        const project = await d.hub.getProject(t, n);
        return { project, files: project ? await d.hub.listFiles(t, n) : [] };
      });
      const summary = project ? toSummary(project) : null;
      if (!summary) throw new AppError("HUB_PROJECT_NOT_FOUND");
      const city = cityOf(summary.address);
      const notes = clientNotesOf(project!);
      const body = await d.checklist.build(
        n,
        jobType as JobType,
        {
          scope_summary: summary.scope_summary, ...(city ? { address_city: city } : {}), file_kinds: fileKinds(files),
          ...(notes ? { client_notes: notes } : {}),
          // Fable reads the drawings and photos through the engineer's Hub session, the same path as a download.
          // Only on a Fable cache miss; any failure here just leaves that file out.
          files: toFiles(files),
          fetchFile: (fileId: string) => withHub(d, res, engineer, (t) => d.hub.openFile(t, n, fileId)),
        },
        { request_id: ctxOf(res).request_id },
      );
      res.json(body);
    }),
  );

  return r;
}

/** GET /v1/_files/<token>: streams one Hub project file through our own 15-minute signed URL. No session needed. */
export function downloadRoute(d: ProjectDeps): Router {
  const r = express.Router();
  const key = createHmac("sha256", d.config.sessionSecret).update("site-capture file download").digest();
  r.get(
    `${DOWNLOAD_ROUTE}/:token`,
    ah(async (req, res) => {
      const [body, sig] = String(req.params.token).split(".");
      const want = createHmac("sha256", key).update(body ?? "").digest();
      const got = Buffer.from(sig ?? "", "base64url");
      if (!body || got.length !== want.length || !timingSafeEqual(got, want)) throw new AppError("DOWNLOAD_URL_EXPIRED", "bad signature");
      const c = JSON.parse(Buffer.from(body, "base64url").toString("utf8")) as DownloadClaims;
      if (c.x * 1000 <= d.clock.now().getTime()) throw new AppError("DOWNLOAD_URL_EXPIRED", "download URL expired");
      const engineer = await d.engineerById(c.e);
      if (!engineer) throw new AppError("AUTH_SESSION_EXPIRED");
      ctxOf(res).engineer = engineer;
      ctxOf(res).project_number = c.p;
      const file = await withHub(d, res, engineer, (t) => d.hub.openFile(t, c.p, c.f));
      if (!file) throw new AppError("HUB_FILE_UNAVAILABLE");
      res.status(200);
      res.setHeader("Content-Type", file.contentType);
      res.setHeader("Cache-Control", "no-store");
      if (file.bytes !== null) res.setHeader("Content-Length", String(file.bytes));
      try {
        for await (const chunk of file.body) {
          if (!res.write(chunk)) await new Promise((ok) => res.once("drain", ok));
        }
        res.end();
      } catch {
        res.destroy(); // headers are out; cut the connection so the app sees an incomplete download
      }
    }),
  );
  return r;
}
