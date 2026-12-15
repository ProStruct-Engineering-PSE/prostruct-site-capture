// POST /visits, GET /visits/{id}, POST /visits/{id}/upload-urls, /verify, /finalize.
import express, { type Response, type Router } from "express";
import { ah, ctxOf, obj, VISIT_ID } from "../http.js";
import { AppError } from "../errors.js";
import type { VisitService } from "../visits/service.js";

function visitParam(res: Response, raw: string): string {
  if (!VISIT_ID.test(raw)) throw new AppError("BAD_REQUEST", "visit id format");
  ctxOf(res).visit_id = raw;
  return raw;
}

export function visitRoutes(visits: VisitService): Router {
  const r = express.Router();

  r.post(
    "/visits",
    ah(async (req, res) => {
      const body = obj(req.body, "body");
      if (typeof body.visit_id === "string" && VISIT_ID.test(body.visit_id)) ctxOf(res).visit_id = body.visit_id;
      const { created, status } = await visits.register(ctxOf(res).engineer!, body);
      ctxOf(res).project_number = status.project_number;
      res.status(created ? 201 : 200).json(status);
    }),
  );

  r.get(
    "/visits/:visitId",
    ah(async (req, res) => {
      const id = visitParam(res, req.params.visitId);
      const status = await visits.status(ctxOf(res).engineer!, id);
      ctxOf(res).project_number = status.project_number;
      res.json(status);
    }),
  );

  r.post(
    "/visits/:visitId/upload-urls",
    ah(async (req, res) => {
      const id = visitParam(res, req.params.visitId);
      res.json(await visits.uploadUrls(ctxOf(res).engineer!, id, obj(req.body, "body")));
    }),
  );

  r.post(
    "/visits/:visitId/verify",
    ah(async (req, res) => {
      const id = visitParam(res, req.params.visitId);
      res.json(await visits.verify(ctxOf(res).engineer!, id, obj(req.body, "body")));
    }),
  );

  r.post(
    "/visits/:visitId/finalize",
    ah(async (req, res) => {
      const id = visitParam(res, req.params.visitId);
      res.json(await visits.finalize(ctxOf(res).engineer!, id, obj(req.body, "body")));
    }),
  );

  return r;
}
