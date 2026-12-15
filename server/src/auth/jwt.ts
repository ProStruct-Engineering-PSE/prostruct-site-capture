// Minimal HS256 JWT (sign + verify) with node:crypto. Only what our own access tokens need.
import { createHmac, timingSafeEqual } from "node:crypto";

const b64url = (b: Buffer | string) => Buffer.from(b).toString("base64url");
const HEADER = b64url(JSON.stringify({ alg: "HS256", typ: "JWT" }));

export interface AccessClaims {
  sub: string; // engineer_id
  fam: string; // refresh family id
  iat: number;
  exp: number;
  typ: "access";
}

export function signJwt(claims: AccessClaims, key: Buffer): string {
  const body = `${HEADER}.${b64url(JSON.stringify(claims))}`;
  return `${body}.${createHmac("sha256", key).update(body).digest("base64url")}`;
}

/** Returns the claims, or null when the token is malformed, wrongly signed, not HS256, or expired at `nowSec`. */
export function verifyJwt(token: string, key: Buffer, nowSec: number): AccessClaims | null {
  const parts = token.split(".");
  if (parts.length !== 3) return null;
  const [h, p, s] = parts;
  let header: { alg?: unknown };
  let claims: AccessClaims;
  try {
    header = JSON.parse(Buffer.from(h, "base64url").toString("utf8")) as { alg?: unknown };
    claims = JSON.parse(Buffer.from(p, "base64url").toString("utf8")) as AccessClaims;
  } catch {
    return null;
  }
  if (header.alg !== "HS256") return null;
  const want = createHmac("sha256", key).update(`${h}.${p}`).digest();
  const got = Buffer.from(s, "base64url");
  if (got.length !== want.length || !timingSafeEqual(got, want)) return null;
  if (claims.typ !== "access" || typeof claims.sub !== "string" || typeof claims.exp !== "number") return null;
  if (claims.exp <= nowSec) return null;
  return claims;
}
