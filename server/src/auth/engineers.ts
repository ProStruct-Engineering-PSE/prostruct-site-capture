// Engineers who are Hub CPs (ENGINEER_ACCESS=hub_cp): their engineer_id comes from Hub's user id, their name from
// their email (Hub's /auth/me has no name). Nothing here is ever logged.
import { ENGINEER_ID, type EngineerEntry } from "../config.js";

/** "jane.doe@x" -> "Jane Doe"; "j_smith-jones+site@x" -> "J Smith Jones". Never empty. */
export function nameFromEmail(email: string): string {
  const local = email.split("@")[0]?.split("+")[0] ?? "";
  const words = local
    .split(/[._\-\s]+/)
    .map((w) => w.replace(/[^\p{L}\p{N}']/gu, ""))
    .filter(Boolean)
    .map((w) => w.charAt(0).toUpperCase() + w.slice(1).toLowerCase());
  const name = words.join(" ").slice(0, 100).trim();
  return name || "Engineer";
}

/** "ENG-" + Hub's user id (a HubSpot contact id, digits). null when that does not make a valid engineer_id. */
export function engineerIdFromHubUser(hubUserId: string): string | null {
  const id = `ENG-${String(hubUserId).trim()}`;
  return ENGINEER_ID.test(id) ? id : null;
}

/** The engineer for a Hub CP who is not on our list. */
export function cpEngineer(email: string, hubUserId: string): EngineerEntry | null {
  const engineer_id = engineerIdFromHubUser(hubUserId);
  return engineer_id ? { engineer_id, email, name: nameFromEmail(email) } : null;
}
