// D-03: Hub read-only client, mapping (client fields stripped, neutral file labels), stand-in, Hub down, downloads.
import assert from "node:assert/strict";
import { test } from "node:test";
import { HubHttpClient } from "../src/hub/http.js";
import { acceptsNewJobTypes, forOlderApp, hubProjectType, isFinishedMilestone, jobTypeFromServiceType, toFiles, toSummary, cityOf } from "../src/hub/map.js";
import { StandInHub } from "../src/hub/standin.js";
import type { HubAuth, HubClient, HubFile, HubProject, HubTokens, FileStream } from "../src/hub/types.js";
import { HubUnauthorizedError, HubUnavailableError } from "../src/hub/types.js";
import { ENG1, harness } from "./helpers.js";

/** A Hub project as projects_v2 returns it, with the fields we must never pass on. Made up. `projectId` is HubSpot's
 *  long record ID; the 10-digit project number is in `recordId` (Hub src/services/cp/projectServices.ts:557). */
const HUB_PROJECT: HubProject = {
  projectId: "58734311753",
  projectName: "Doe Residence Remodel (made-up client name)",
  projectAddress: "500 Example Street, Sampletown, CA 90000",
  projectType: "Garage Conversion",
  serviceScope: "Convert garage to a bedroom (made up)",
  projectManagerName: "Made Up PM",
  projectManagerEmail: "pm@example.invalid",
  recordId: "1234567890",
  cpfeedback: "client said call 555-123-4567",
};

test("toSummary strips projectName and every client/PM field; job type from service_type", () => {
  const s = toSummary(HUB_PROJECT)!;
  assert.deepEqual(s, {
    project_number: "1234567890",
    address: "500 Example Street, Sampletown, CA 90000",
    job_type: "garage_conversion",
    job_type_source: "mapped_from_service_type",
    scope_summary: "Convert garage to a bedroom (made up)",
    hub_project_type: "Garage Conversion",
    site_capture_support: "set_up",
    stage: "active",
  });
  const text = JSON.stringify(s);
  for (const bad of ["Doe", "Made Up PM", "pm@example", "555-123"]) assert.ok(!text.includes(bad), bad);
});

test("job type: Hub field wins; ambiguous or missing service type -> null/unknown; non-10-digit ids dropped", () => {
  assert.equal(toSummary({ ...HUB_PROJECT, jobType: "ADU" })!.job_type_source, "hub_field");
  assert.equal(toSummary({ ...HUB_PROJECT, jobType: "ADU" })!.job_type, "adu");
  const amb = toSummary({ ...HUB_PROJECT, projectType: "ADU + Remodel (made up)" })!;
  assert.equal(amb.job_type, null);
  assert.equal(amb.job_type_source, "unknown");
  // D-JT-3: Hub's "Addition/Remodel" is its own job type now, no longer "the engineer picks".
  assert.equal(toSummary({ ...HUB_PROJECT, projectType: "Addition/Remodel" })!.job_type, "addition_remodel");
  assert.equal(toSummary({ ...HUB_PROJECT, projectType: "N/A" })!.job_type_source, "unknown");
  assert.equal(toSummary({ ...HUB_PROJECT, recordId: "102312313214" }), null);
  // No project number in Hub yet: never offer HubSpot's own ID as one, even when it happens to have 10 digits.
  assert.equal(toSummary({ ...HUB_PROJECT, projectId: "5873431175", recordId: null }), null);
  assert.equal(jobTypeFromServiceType("Detached ADU"), "adu");
  assert.equal(jobTypeFromServiceType("Room Addition"), "addition");
  assert.equal(jobTypeFromServiceType("Kitchen Remodel"), "remodel");
  assert.equal(jobTypeFromServiceType("Garage"), null);
  assert.equal(toSummary({ ...HUB_PROJECT, projectAddress: "N/A" })!.address, "");
});

test("toFiles: neutral labels, kinds from classification, never file names, contracts and SOWs dropped", () => {
  const files: HubFile[] = [
    { id: "f1", originalName: "DOE_RESIDENCE_ARCH_SET.pdf", classification: "PDF Architectural Plans", mimeType: "application/pdf", size: 1000 },
    { id: "f2", originalName: "Smith as-built.pdf", classification: "As-Builts", mimeType: "application/pdf", size: 2000 },
    { id: "f3", originalName: "client contract.pdf", classification: "Client Contract", mimeType: "application/pdf", size: 1 },
    { id: "f4", originalName: "SOW Contract - Doe.pdf", classification: "Scope of Work Agreement for the CP", size: 1 },
    { id: "f5", originalName: "photo of Mrs Doe kitchen.jpg", classification: "Survey Photos", mimeType: "image/jpeg", size: 5 },
    { id: "f6", originalName: "misc.dwg", classification: "Something new", size: null },
    { id: "f7", originalName: "arch 2.pdf", classification: "Floor Plans", mimeType: "application/pdf", size: 3 },
  ];
  const out = toFiles(files);
  assert.deepEqual(out.map((f) => [f.file_id, f.kind, f.label]), [
    ["f1", "architectural_plans", "Architectural plans 1"],
    ["f2", "existing_drawings", "Existing drawings 1"],
    ["f5", "client_photo", "Client photo 1"],
    ["f6", "other", "Other file 1"],
    ["f7", "architectural_plans", "Architectural plans 2"],
  ]);
  assert.equal(out[3].content_type, "application/octet-stream");
  assert.equal(out[3].bytes, 0);
  const text = JSON.stringify(out);
  for (const bad of ["DOE", "Smith", "Doe", ".pdf", "contract"]) assert.ok(!text.includes(bad), bad);
});

test("toFiles: Hub's updatedAt goes along as updated_at (so the app can spot a newer drawing); junk is dropped", () => {
  const out = toFiles([
    { id: "a", classification: "Floor Plans", updatedAt: "2026-12-18T10:00:00.000Z", size: 1 },
    { id: "b", classification: "Floor Plans", updatedAt: "not a date", size: 1 },
    { id: "c", classification: "Floor Plans", size: 1 },
  ]);
  assert.equal(out[0].updated_at, "2026-12-18T10:00:00.000Z");
  assert.equal("updated_at" in out[1], false);
  assert.equal("updated_at" in out[2], false);
});

test("isFinishedMilestone: Hub's finished milestones and their variants; everything else is active", () => {
  for (const m of ["Completed/Done", "completed/done", "Completed-Due Pymnt.", "Completed_issue Payment", "Project Completed",
    "Project Completed Payment Pending", "Cancelled", "On Hold", "Plan Check Completed/Done", "Construction Support"]) {
    assert.equal(isFinishedMilestone(m), true, m);
  }
  for (const m of ["Design Phase", "EOR Review", "Client Review", "N/A", "", null, undefined, 3, "Not completed_issue_payment"]) {
    assert.equal(isFinishedMilestone(m), false, String(m));
  }
  assert.equal(toSummary({ projectId: "1", recordId: "2026090105", milestone: "Completed/Done" })!.stage, "finished");
  assert.equal(toSummary({ projectId: "1", recordId: "2026090105", milestone: "Design Phase" })!.stage, "active");
});

test("cityOf gives the city only", () => {
  assert.equal(cityOf("100 Example Street, Sampletown, CA (made up)"), "Sampletown");
  assert.equal(cityOf("somewhere"), undefined);
});

test("GET /projects and /projects/{n} from the hub_projects stand-in: project 0000000001 is the sample remodel", async () => {
  const h = await harness();
  try {
    const s = await h.signIn();
    const list = await h.req("GET", "/v1/projects", { token: s.access_token });
    assert.equal(list.status, 200);
    const p1 = list.json.projects.find((p: { project_number: string }) => p.project_number === "0000000001");
    assert.equal(p1.job_type, "remodel");
    assert.match(p1.address, /Example Street.*\(made up\)/);
    assert.ok(!JSON.stringify(list.json).includes("Made-up project name"), "projectName never passed on");
    const detail = await h.req("GET", "/v1/projects/0000000001", { token: s.access_token });
    assert.equal(detail.status, 200);
    assert.equal(detail.json.files.length, 3);
    assert.ok(!JSON.stringify(detail.json).includes("Made-up file name"));
    assert.equal((await h.req("GET", "/v1/projects/0000000099", { token: s.access_token })).json.error.code, "HUB_PROJECT_NOT_FOUND");
    assert.equal((await h.req("GET", "/v1/projects/12", { token: s.access_token })).json.error.code, "BAD_REQUEST");
    assert.equal(h.logs.events("hub.projects_listed").at(-1)!.standin, "hub_projects");
  } finally {
    await h.close();
  }
});

test("project file: short-lived signed URL served by this server; the bytes are the stand-in PDF; expiry enforced", async () => {
  const h = await harness();
  try {
    const s = await h.signIn();
    const detail = await h.req("GET", "/v1/projects/0000000001", { token: s.access_token });
    const fileId = detail.json.files[0].file_id;
    const u = await h.req("GET", `/v1/projects/0000000001/files/${fileId}`, { token: s.access_token });
    assert.equal(u.status, 200);
    assert.equal(new Date(u.json.expires_at).getTime() - h.clock.now().getTime(), 15 * 60_000);
    assert.ok(u.json.url.startsWith(`${h.base}/v1/_files/`));
    const res = await fetch(u.json.url);
    assert.equal(res.status, 200);
    assert.equal(res.headers.get("content-type"), "application/pdf");
    assert.equal(res.headers.get("cache-control"), "no-store");
    assert.ok((await res.text()).startsWith("%PDF-1.4"));
    const tampered = await fetch(u.json.url.slice(0, -2) + "xx");
    assert.equal(tampered.status, 403);
    h.clock.advance(15 * 60_000);
    const late = await fetch(u.json.url);
    assert.equal(late.status, 403);
    assert.equal(((await late.json()) as { error: { code: string } }).error.code, "DOWNLOAD_URL_EXPIRED");
    assert.equal((await h.req("GET", "/v1/projects/0000000001/files/nope", { token: s.access_token })).json.error.code, "HUB_FILE_UNAVAILABLE");
  } finally {
    await h.close();
  }
});

test("Hub down -> 503 HUB_UNAVAILABLE and a hub.unavailable log line", async () => {
  const hub = new StandInHub();
  const h = await harness({ hub });
  try {
    const s = await h.signIn();
    hub.down = true;
    const r = await h.req("GET", "/v1/projects", { token: s.access_token });
    assert.equal(r.status, 503);
    assert.equal(r.json.error.code, "HUB_UNAVAILABLE");
    assert.equal(r.json.error.retry, "auto");
    assert.equal(h.logs.events("hub.unavailable").length, 1);
  } finally {
    await h.close();
  }
});

test("Hub 401 -> one Hub refresh, then retry; refresh refused -> AUTH_SESSION_EXPIRED", async () => {
  class ExpiringHub extends StandInHub {
    accepted = "standin-fresh";
    override async listProjects(t: HubTokens) {
      if (t.accessToken !== this.accepted) throw new HubUnauthorizedError();
      return super.listProjects(t);
    }
  }
  let refreshOk = true;
  const hub = new ExpiringHub();
  const hubAuth: HubAuth = {
    standIn: "hub_auth",
    async isCp() {
      return false;
    },
    async sendCode() {},
    async verifyCode(email) {
      return email === ENG1 ? { accessToken: "standin-old", refreshToken: "r", hubUserId: "1" } : null;
    },
    async me() {
      return { userId: "1", email: ENG1 };
    },
    async refresh() {
      return refreshOk ? { accessToken: "standin-fresh", refreshToken: "r2" } : null;
    },
  };
  const h = await harness({ hub, hubAuth });
  try {
    const s = await h.signIn();
    assert.equal((await h.req("GET", "/v1/projects", { token: s.access_token })).status, 200);
    hub.accepted = "something-else";
    refreshOk = false;
    const r = await h.req("GET", "/v1/projects", { token: s.access_token });
    assert.equal(r.status, 401);
    assert.equal(r.json.error.code, "AUTH_SESSION_EXPIRED");
  } finally {
    await h.close();
  }
});

test("checklist endpoint calls the injected ChecklistProvider with scope, city, file kinds and the files (no names)", async () => {
  const h = await harness();
  try {
    const s = await h.signIn();
    const r = await h.req("GET", "/v1/projects/0000000001/checklist?jobType=remodel", { token: s.access_token });
    assert.equal(r.status, 200);
    assert.equal(r.json.fable.status, "standin");
    const [n, job, project, ctx] = h.checklist.calls[0] as [string, string, Record<string, unknown>, { request_id: string }];
    assert.equal(n, "0000000001");
    assert.equal(job, "remodel");
    assert.deepEqual(Object.keys(project).sort(), ["address_city", "fetchFile", "file_kinds", "files", "scope_summary"]);
    // The files as the app sees them: neutral labels, never Hub's file names.
    assert.ok(!JSON.stringify(project.files).includes("Made-up file name"));
    assert.deepEqual((project.files as { label: string }[]).map((f) => f.label), ["Architectural plans 1", "Existing drawings 1", "Permit document 1"]);
    assert.equal(project.address_city, "Sampletown");
    assert.ok(ctx.request_id);
    assert.equal((await h.req("GET", "/v1/projects/0000000001/checklist?jobType=castle", { token: s.access_token })).status, 400);
  } finally {
    await h.close();
  }
});

test("HubHttpClient reads: GET only, Bearer token, response unwrapping, 401 -> unauthorized, 5xx/network -> unavailable", async () => {
  const seen: string[] = [];
  let mode: "ok" | "500" | "throw" | "401" = "ok";
  const fake = (async (url: string | URL, init?: RequestInit) => {
    const u = String(url);
    seen.push(`${init?.method ?? "GET"} ${u.replace("https://hub.example.invalid", "")} ${new Headers(init?.headers).get("authorization")}`);
    if (mode === "throw") throw new TypeError("fetch failed");
    if (mode === "500") return new Response("x", { status: 500 });
    if (mode === "401") return Response.json({ error: "Invalid or expired token" }, { status: 401 });
    if (u.endsWith("/v1/cp/projects_v2")) return Response.json({ success: true, data: [HUB_PROJECT] });
    if (u.endsWith("/v1/cp/all-files/58734311753")) { // Hub looks files up by its own ID, not the project number
      return Response.json({ success: true, data: { files: [{ id: "f1", classification: "As-Builts", downloadUrl: "https://storage.example.invalid/f1?sig=1", mimeType: "application/pdf", size: 3 }] } });
    }
    if (u.startsWith("https://storage.example.invalid/f1")) return new Response("PDF", { headers: { "content-type": "application/pdf", "content-length": "3" } });
    return new Response("no", { status: 404 });
  }) as typeof fetch;
  const c: HubClient = new HubHttpClient("https://hub.example.invalid", 1000, fake, ["storage.example.invalid"]);
  const t = { accessToken: "HUBTOKEN", refreshToken: "R", hubUserId: "1" };
  assert.equal((await c.listProjects(t))[0].recordId, "1234567890");
  assert.equal((await c.getProject(t, "1234567890"))!.projectType, "Garage Conversion");
  assert.equal(await c.getProject(t, "0000000009"), null);
  assert.equal((await c.listFiles(t, "1234567890"))[0].id, "f1");
  const f = (await c.openFile(t, "1234567890", "f1")) as FileStream;
  let body = "";
  for await (const chunk of f.body) body += Buffer.from(chunk).toString();
  assert.equal(body, "PDF");
  assert.equal(f.bytes, 3);
  assert.ok(seen.every((s) => s.startsWith("GET ")), "reads are GET only");
  assert.ok(!seen.some((s) => s.includes("/v1/cp/project/")), "a project is found in projects_v2, never via project/:id");
  assert.ok(seen.filter((s) => s.includes("/v1/cp/")).every((s) => s.endsWith("Bearer HUBTOKEN")));
  mode = "401";
  await assert.rejects(c.listProjects(t), HubUnauthorizedError);
  mode = "500";
  await assert.rejects(c.listProjects(t), HubUnavailableError);
  mode = "throw";
  await assert.rejects(c.listProjects(t), HubUnavailableError);
});

test("Hub's project types: which ones Site Capture has a checklist for", () => {
  // Names as in the Hub backend's src/data/projectFileTypes.ts.
  const cases: [string, string, string, string | null][] = [
    // D-JT-1, D-JT-3: Hub's wording is the name; every variant Hub uses maps to its job type.
    ["ADU", "ADU", "set_up", "adu"],
    ["Addition", "Addition", "set_up", "addition"],
    ["Remodel", "Remodel", "set_up", "remodel"],
    ["Addition/Remodel", "Addition/Remodel", "set_up", "addition_remodel"],
    ["Load-Bearing Wall Removal(LBWR)", "Load-Bearing Wall Removal(LBWR)", "set_up", "lbwr"],
    ["Load Bearing Wall", "Load-Bearing Wall Removal(LBWR)", "set_up", "lbwr"],
    ["LBWR", "Load-Bearing Wall Removal(LBWR)", "set_up", "lbwr"],
    ["Deck/Patio/Porch", "Deck/Patio/Porch", "set_up", "deck_patio_porch"],
    ["Outdoor Living Space (Deck/Patio/Porch)", "Deck/Patio/Porch", "set_up", "deck_patio_porch"],
    ["Outdoor Living Space (Decks/Patios/Pergolas etc.)", "Deck/Patio/Porch", "set_up", "deck_patio_porch"],
    ["Deck/Patio/Patch", "Deck/Patio/Porch", "set_up", "deck_patio_porch"],
    ["Retaining Wall", "Retaining Wall", "set_up", "retaining_wall"],
    ["Legalization", "Legalization", "set_up", "legalization"],
    // Not set up: new homes on empty lots, civil work, inspections (they have their own Hub checklist).
    ["Ground Up Construction", "Ground Up Construction", "not_set_up", null],
    ["New Custom Home", "New Custom Home", "not_set_up", null],
    ["New Home", "New Home", "not_set_up", null],
    ["Civil Engineering", "Civil Engineering", "not_set_up", null],
    ["OSE", "OSE", "not_set_up", null],
    ["OSE (Structural)", "OSE (Structural)", "not_set_up", null],
    ["Special Inspection", "Special Inspection", "not_set_up", null],
    // Unknown: the engineer picks from the list.
    ["Foundation", "", "unknown", null],
    ["Retrofit", "", "unknown", null],
    ["Anchorage", "", "unknown", null],
    ["Roof", "", "unknown", null],
    ["Redline and Calcs", "", "unknown", null],
    ["T24", "", "unknown", null],
    ["Other", "", "unknown", null],
    ["Pool", "", "unknown", null],
    ["Commercial", "", "unknown", null],
    ["As-Builts", "", "unknown", null],
    ["", "", "unknown", null],
    ["Something new (made up)", "", "unknown", null],
  ];
  for (const [text, name, support, job] of cases) {
    assert.deepEqual(hubProjectType(text), { name, support }, text);
    assert.equal(jobTypeFromServiceType(text), job, text);
    const s = toSummary({ projectId: "1234567890", projectType: text })!;
    assert.equal(s.hub_project_type, name, text);
    assert.equal(s.site_capture_support, support, text);
    assert.equal(s.job_type, job, text);
  }
  // Hub's raw text is never passed on, only our own name for the type.
  const odd = toSummary({ projectId: "1234567890", projectType: "Deck for Jane Doe (made up)" })!;
  assert.equal(odd.hub_project_type, "Deck/Patio/Porch");
  assert.ok(!JSON.stringify(odd).includes("Jane"));
  // A job type Hub gives directly is always set up, and wins over the type text.
  const direct = toSummary({ projectId: "1234567890", projectType: "New Home", jobType: "remodel" })!;
  assert.equal(direct.site_capture_support, "set_up");
  assert.equal(direct.job_type, "remodel");
  // Two kinds of work named together: the engineer picks; a wall removal with a remodel or an addition is combined.
  assert.equal(jobTypeFromServiceType("ADU and Deck (made up)"), null);
  assert.equal(jobTypeFromServiceType("Kitchen Remodel + LBWR (made up)"), "remodel");
  assert.equal(jobTypeFromServiceType("Addition + Load Bearing Wall (made up)"), "addition_remodel");
  // Garage Conversion is never sent by Hub, but text that says it still maps.
  assert.equal(jobTypeFromServiceType("Garage conversion (made up)"), "garage_conversion");
});

test("D-JT-7: an app that does not send X-Job-Types: 2 gets only the four job types it can read", () => {
  assert.equal(acceptsNewJobTypes(undefined), false);
  assert.equal(acceptsNewJobTypes(""), false);
  assert.equal(acceptsNewJobTypes("1"), false);
  assert.equal(acceptsNewJobTypes("2"), true);
  assert.equal(acceptsNewJobTypes(" 3 "), true);
  const old = (text: string) => forOlderApp(toSummary({ projectId: "1234567890", projectType: text })!);
  // Exactly what the server sent before 2026-12-20.
  assert.deepEqual([old("Load-Bearing Wall Removal(LBWR)").job_type, old("Load-Bearing Wall Removal(LBWR)").site_capture_support], ["remodel", "set_up"]);
  assert.deepEqual([old("Addition/Remodel").job_type, old("Addition/Remodel").job_type_source, old("Addition/Remodel").site_capture_support], [null, "unknown", "set_up"]);
  assert.deepEqual([old("Deck/Patio/Porch").job_type, old("Deck/Patio/Porch").site_capture_support], [null, "not_set_up"]);
  assert.deepEqual([old("Retaining Wall").job_type, old("Retaining Wall").site_capture_support], [null, "not_set_up"]);
  assert.deepEqual([old("Legalization").job_type, old("Legalization").site_capture_support], [null, "unknown"]);
  for (const t of ["ADU", "Addition", "Remodel", "Garage conversion (made up)", "Pool"]) {
    const s = toSummary({ projectId: "1234567890", projectType: t })!;
    assert.deepEqual(forOlderApp(s), s, t);
  }
  for (const t of ["Deck/Patio/Porch", "Retaining Wall", "Legalization", "Addition/Remodel", "LBWR"]) {
    assert.ok([null, "adu", "garage_conversion", "addition", "remodel"].includes(old(t).job_type), t);
  }
});
