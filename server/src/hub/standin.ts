// STAND-INs for Hub (contracts/standins.json): hub_auth (sign-in) and hub_projects (project list and files).
// Everything here is made up. Shown in GET /health, in the session's standins_active, and logged at start.
import { timingSafeEqual } from "node:crypto";
import type { EngineerEntry } from "../config.js";
import type { FileStream, HubAuth, HubClient, HubFile, HubProject, HubTokens } from "./types.js";
import { HubUnavailableError } from "./types.js";

/**
 * STAND-IN hub_auth: no Hub call. Every allow-listed dev engineer signs in with one dev code (DEV_SIGNIN_CODE),
 * which is printed only to the dev console at start, never to the structured log.
 */
export class StandInHubAuth implements HubAuth {
  readonly standIn = "hub_auth";
  constructor(
    private readonly devCode: string,
    private readonly engineers: EngineerEntry[],
  ) {}
  /** Only the dev allow-list emails count as CPs here. */
  async isCp(email: string): Promise<boolean> {
    return this.engineers.some((x) => x.email === email);
  }
  async sendCode(_email: string): Promise<void> {}
  async verifyCode(email: string, code: string): Promise<HubTokens | null> {
    const a = Buffer.from(code.trim());
    const b = Buffer.from(this.devCode);
    if (a.length !== b.length || !timingSafeEqual(a, b)) return null;
    const e = this.engineers.find((x) => x.email === email);
    if (!e) return null;
    const token = `standin.${Buffer.from(e.email).toString("base64url")}`;
    return { accessToken: token, refreshToken: token, hubUserId: `standin-${e.engineer_id}` };
  }
  async me(accessToken: string): Promise<{ userId: string; email: string } | null> {
    if (!accessToken.startsWith("standin.")) return null;
    const email = Buffer.from(accessToken.slice(8), "base64url").toString("utf8");
    const e = this.engineers.find((x) => x.email === email);
    return e ? { userId: `standin-${e.engineer_id}`, email } : null;
  }
  async refresh(refreshToken: string): Promise<{ accessToken: string; refreshToken: string } | null> {
    return refreshToken.startsWith("standin.") ? { accessToken: refreshToken, refreshToken } : null;
  }
}

/** Made-up projects. 0000000001 is the remodel the sample packages in samples/ belong to. */
export const STANDIN_PROJECTS: HubProject[] = [
  {
    projectId: "0000000001",
    projectName: "Made-up project name that must never reach the app",
    projectAddress: "100 Example Street, Sampletown, CA (made up)",
    projectType: "Remodel",
    serviceScope: "Kitchen and living room remodel: remove one interior wall, new beam (made up)",
  },
  {
    projectId: "0000000002",
    projectName: "Another made-up name",
    projectAddress: "200 Example Street, Sampletown, CA (made up)",
    projectType: "ADU",
    serviceScope: "Detached ADU in the back yard, one storey (made up)",
  },
  {
    projectId: "0000000003",
    projectName: "Made-up name three",
    projectAddress: "300 Example Street, Sampletown, CA (made up)",
    projectType: "Garage Conversion",
    serviceScope: "Convert attached two-car garage to a bedroom (made up)",
  },
  {
    projectId: "0000000004",
    projectName: "Made-up name four",
    projectAddress: "400 Example Street, Sampletown, CA (made up)",
    projectType: "Addition/Remodel",
    serviceScope: "Rear addition and kitchen remodel (made up)",
  },
];

/** Tiny made-up PDF so the app's download and viewer code has something real to open. */
export function standInPdf(title: string): Buffer {
  const text = `${title} (made up, stand-in)`.replace(/[()\\]/g, "");
  const stream = `BT /F1 18 Tf 72 720 Td (${text}) Tj ET`;
  const objs = [
    "<< /Type /Catalog /Pages 2 0 R >>",
    "<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
    "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Contents 4 0 R /Resources << /Font << /F1 5 0 R >> >> >>",
    `<< /Length ${stream.length} >>\nstream\n${stream}\nendstream`,
    "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>",
  ];
  let out = "%PDF-1.4\n";
  const offsets: number[] = [];
  objs.forEach((o, i) => {
    offsets.push(out.length);
    out += `${i + 1} 0 obj\n${o}\nendobj\n`;
  });
  const xref = out.length;
  out += `xref\n0 ${objs.length + 1}\n0000000000 65535 f \n`;
  for (const off of offsets) out += `${String(off).padStart(10, "0")} 00000 n \n`;
  out += `trailer\n<< /Size ${objs.length + 1} /Root 1 0 R >>\nstartxref\n${xref}\n%%EOF\n`;
  return Buffer.from(out, "latin1");
}

const STANDIN_FILES: { id: string; classification: string; title: string }[] = [
  { id: "standin-file-arch-1", classification: "PDF Architectural Plans", title: "Architectural plans" },
  { id: "standin-file-asbuilt-1", classification: "As-Builts", title: "Existing drawings" },
  { id: "standin-file-permit-1", classification: "Plan Check Documents", title: "Permit document" },
];

/** STAND-IN hub_projects: every allow-listed engineer sees the same made-up projects. */
export class StandInHub implements HubClient {
  readonly standIn = "hub_projects";
  /** Tests flip this to simulate Hub being down. */
  down = false;
  private check(): void {
    if (this.down) throw new HubUnavailableError("stand-in hub is down");
  }
  async listProjects(_t: HubTokens): Promise<HubProject[]> {
    this.check();
    return structuredClone(STANDIN_PROJECTS);
  }
  async getProject(_t: HubTokens, projectId: string): Promise<HubProject | null> {
    this.check();
    return structuredClone(STANDIN_PROJECTS.find((p) => p.projectId === projectId) ?? null);
  }
  async listFiles(_t: HubTokens, projectId: string): Promise<HubFile[]> {
    this.check();
    if (!STANDIN_PROJECTS.some((p) => p.projectId === projectId)) return [];
    return STANDIN_FILES.map((f) => ({
      id: f.id,
      originalName: `Made-up file name ${f.id}.pdf`,
      classification: f.classification,
      mimeType: "application/pdf",
      size: standInPdf(f.title).length,
      downloadUrl: null,
    }));
  }
  async openFile(_t: HubTokens, projectId: string, fileId: string): Promise<FileStream | null> {
    this.check();
    const f = STANDIN_FILES.find((x) => x.id === fileId);
    if (!f || !STANDIN_PROJECTS.some((p) => p.projectId === projectId)) return null;
    const pdf = standInPdf(f.title);
    return { contentType: "application/pdf", bytes: pdf.length, body: (async function* () { yield pdf; })() };
  }
}
