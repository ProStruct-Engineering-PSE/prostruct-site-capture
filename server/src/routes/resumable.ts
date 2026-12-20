// v2: POST /visits/{id}/resumable-uploads, GET and DELETE /visits/{id}/resumable-uploads/{uploadId}
// (contracts/api/openapi.yaml 0.2.0). Mounted with the visit routes: session, per-engineer rate limit, JSON body.
import express, { type Response, type Router } from "express";
import { AppError } from "../errors.js";
import { ah, ctxOf, obj, VISIT_ID } from "../http.js";
import { UPLOAD_ID, type ResumableService } from "../visits/resumable.js";

function visitParam(res: Response, raw: string): string {
  if (!VISIT_ID.test(raw)) throw new AppError("BAD_REQUEST", "visit id format");
  ctxOf(res).visit_id = raw;
  return raw;
}

function uploadParam(raw: string): string {
  if (!UPLOAD_ID.test(raw)) throw new AppError("BAD_REQUEST", "upload id format");
  return raw;
}

export function resumableRoutes(svc: ResumableService): Router {
  const r = express.Router();

  r.post(
    "/visits/:visitId/resumable-uploads",
    ah(async (req, res) => {
      const id = visitParam(res, req.params.visitId);
      const { created, session } = await svc.start(ctxOf(res).engineer!, id, obj(req.body, "body"));
      res.status(created ? 201 : 200).json(session);
    }),
  );

  r.get(
    "/visits/:visitId/resumable-uploads/:uploadId",
    ah(async (req, res) => {
      const id = visitParam(res, req.params.visitId);
      res.json(await svc.status(ctxOf(res).engineer!, id, uploadParam(req.params.uploadId)));
    }),
  );

  r.delete(
    "/visits/:visitId/resumable-uploads/:uploadId",
    ah(async (req, res) => {
      const id = visitParam(res, req.params.visitId);
      await svc.cancel(ctxOf(res).engineer!, id, uploadParam(req.params.uploadId));
      res.status(204).end();
    }),
  );

  return r;
}
