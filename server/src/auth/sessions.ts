// Our own sessions (docs/DECISIONS.md D-14): HS256 access token (1 h) + opaque rotating refresh token (30 d).
// Refresh tokens are stored hashed (sha256). Using an already-used refresh token revokes its whole family.
import { createCipheriv, createDecipheriv, createHash, hkdfSync, randomBytes, randomUUID } from "node:crypto";
import type { Clock } from "../clock.js";
import type { Config, EngineerEntry } from "../config.js";
import { AppError } from "../errors.js";
import type { Store } from "../store.js";
import { signJwt, verifyJwt } from "./jwt.js";

export interface SessionBody {
  access_token: string;
  access_expires_at: string;
  refresh_token: string;
  refresh_expires_at: string;
  engineer: { engineer_id: string; name: string };
  standins_active: string[];
}

const sha256 = (s: string) => createHash("sha256").update(s).digest("hex");

export type RefreshResult =
  | { ok: true; engineer: EngineerEntry; session: Omit<SessionBody, "standins_active"> }
  | { ok: false; reason: "unknown" | "expired" | "reused" | "revoked" | "not_allowed" };

export class SessionService {
  private readonly jwtKey: Buffer;
  constructor(
    private readonly config: Config,
    private readonly store: Store,
    private readonly clock: Clock,
  ) {
    this.jwtKey = Buffer.from(hkdfSync("sha256", config.sessionSecret, "", "site-capture access jwt", 32));
  }

  engineerById(id: string): EngineerEntry | undefined {
    return this.config.engineers.find((e) => e.engineer_id === id);
  }

  /** New family (a fresh sign-in on one device). */
  async issue(engineer: EngineerEntry, deviceId: string): Promise<Omit<SessionBody, "standins_active">> {
    const familyId = randomUUID();
    const now = this.clock.now();
    await this.store.update((d) => {
      d.families[familyId] = { engineer_id: engineer.engineer_id, device_id: deviceId.slice(0, 100), created_at: now.toISOString(), revoked_at: null };
    });
    return this.mint(engineer, familyId);
  }

  private async mint(engineer: EngineerEntry, familyId: string): Promise<Omit<SessionBody, "standins_active">> {
    const now = this.clock.now();
    const nowSec = Math.floor(now.getTime() / 1000);
    const accessExp = nowSec + this.config.accessTtlSec;
    const access = signJwt({ sub: engineer.engineer_id, fam: familyId, iat: nowSec, exp: accessExp, typ: "access" }, this.jwtKey);
    const refresh = randomBytes(32).toString("base64url");
    const refreshExp = new Date(now.getTime() + this.config.refreshTtlSec * 1000);
    await this.store.update((d) => {
      d.refreshTokens[sha256(refresh)] = {
        family_id: familyId,
        engineer_id: engineer.engineer_id,
        expires_at: refreshExp.toISOString(),
        used_at: null,
      };
      // Housekeeping: forget expired refresh tokens.
      for (const [k, r] of Object.entries(d.refreshTokens)) if (new Date(r.expires_at) < now) delete d.refreshTokens[k];
    });
    return {
      access_token: access,
      access_expires_at: new Date(accessExp * 1000).toISOString(),
      refresh_token: refresh,
      refresh_expires_at: refreshExp.toISOString(),
      engineer: { engineer_id: engineer.engineer_id, name: engineer.name },
    };
  }

  /** Rotate: the old token is marked used and a new one issued in the same family. Reuse revokes the family. */
  async refresh(token: string): Promise<RefreshResult> {
    const now = this.clock.now();
    const h = sha256(token);
    const outcome = await this.store.update((d): { ok: false; reason: "unknown" | "expired" | "reused" | "revoked" } | { ok: true; family: string; engineer_id: string } => {
      const rec = d.refreshTokens[h];
      if (!rec) return { ok: false, reason: "unknown" };
      const fam = d.families[rec.family_id];
      if (!fam || fam.revoked_at) return { ok: false, reason: "revoked" };
      if (rec.used_at) {
        fam.revoked_at = now.toISOString();
        return { ok: false, reason: "reused" };
      }
      if (new Date(rec.expires_at) <= now) return { ok: false, reason: "expired" };
      rec.used_at = now.toISOString();
      return { ok: true, family: rec.family_id, engineer_id: rec.engineer_id };
    });
    if (!outcome.ok) return outcome;
    const engineer = this.engineerById(outcome.engineer_id);
    if (!engineer) return { ok: false, reason: "not_allowed" };
    return { ok: true, engineer, session: await this.mint(engineer, outcome.family) };
  }

  /** Check an access token. Throws AUTH_SESSION_EXPIRED when invalid, expired, revoked or no longer allow-listed. */
  async authenticate(authorization: string | undefined): Promise<EngineerEntry> {
    const m = /^Bearer (.+)$/.exec(authorization ?? "");
    if (!m) throw new AppError("AUTH_SESSION_EXPIRED", "no bearer token");
    const claims = verifyJwt(m[1], this.jwtKey, Math.floor(this.clock.now().getTime() / 1000));
    if (!claims) throw new AppError("AUTH_SESSION_EXPIRED", "bad or expired token");
    const revoked = await this.store.read((d) => !d.families[claims.fam] || !!d.families[claims.fam].revoked_at);
    if (revoked) throw new AppError("AUTH_SESSION_EXPIRED", "family revoked");
    const engineer = this.engineerById(claims.sub);
    if (!engineer) throw new AppError("AUTH_SESSION_EXPIRED", "engineer no longer allowed");
    return engineer;
  }
}

/** Hub tokens kept server-side only, encrypted at rest (AES-256-GCM, key derived from SESSION_SECRET). Never logged. */
export interface HubTokens {
  accessToken: string;
  refreshToken: string;
  hubUserId: string;
}

export class HubTokenVault {
  private readonly key: Buffer;
  constructor(
    secret: Buffer,
    private readonly store: Store,
    private readonly clock: Clock,
  ) {
    this.key = Buffer.from(hkdfSync("sha256", secret, "", "site-capture hub token vault", 32));
  }
  async put(engineerId: string, tokens: HubTokens): Promise<void> {
    const iv = randomBytes(12);
    const c = createCipheriv("aes-256-gcm", this.key, iv);
    const ct = Buffer.concat([c.update(JSON.stringify(tokens), "utf8"), c.final()]);
    const enc = Buffer.concat([iv, c.getAuthTag(), ct]).toString("base64");
    await this.store.update((d) => {
      d.hubSessions[engineerId] = { enc, updated_at: this.clock.now().toISOString() };
    });
  }
  async get(engineerId: string): Promise<HubTokens | null> {
    const rec = await this.store.read((d) => d.hubSessions[engineerId]);
    if (!rec) return null;
    try {
      const raw = Buffer.from(rec.enc, "base64");
      const d = createDecipheriv("aes-256-gcm", this.key, raw.subarray(0, 12));
      d.setAuthTag(raw.subarray(12, 28));
      return JSON.parse(Buffer.concat([d.update(raw.subarray(28)), d.final()]).toString("utf8")) as HubTokens;
    } catch {
      return null; // key changed (e.g. dev restart with a random SESSION_SECRET): sign in again
    }
  }
}
