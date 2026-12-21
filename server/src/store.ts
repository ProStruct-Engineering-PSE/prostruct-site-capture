// Small persistent state: visits, files, sessions, alert history. v1 = one JSON file with atomic writes.
// Behind the Store interface so it can become a database later without touching callers.
import { closeSync, fsyncSync, mkdirSync, openSync, readFileSync, renameSync, writeSync } from "node:fs";
import { dirname } from "node:path";

export type FileState = "pending" | "url_issued" | "uploaded" | "verified" | "failed";

export interface FileRecord {
  path: string;
  bytes: number;
  sha256: string;
  md5_base64: string;
  content_type: string;
  state: FileState;
  /** Verify attempts that did not succeed (missing or mismatched). */
  attempts: number;
  /** Failures reported for this file (verify failures + app-reported upload failures). */
  failures: number;
  error_code: string | null;
  updated_at: string;
  /** v2: the live resumable upload session for this file (absent for v1 files; old state files load unchanged).
   *  session_url is a credential: never logged, never in a status answer. */
  resumable?: { upload_id: string; session_url: string; expires_at: string };
}

export interface VisitRecord {
  visit_id: string;
  project_number: string;
  engineer_id: string;
  files_total: number;
  replaces: string | null;
  registered_at: string;
  last_progress_at: string;
  manifest_written_at: string | null;
  /** sha256 of the stored manifest.json bytes, to tell an identical second finalize from a different one. */
  manifest_sha256: string | null;
  /** Stuck reasons currently flagged by the monitor sweep (cleared on progress). */
  stuck: string[];
  files: Record<string, FileRecord>;
  /** Set when the package is finalized: what Design Hub needs to link back to it (GET /v1/hub/site-visits, HANDOFF
   *  H-5). Absent for visits finalized before this existed. */
  hub_link?: {
    /** Hub's own project id (HubSpot record id) from the engineer's Hub list; null when Hub could not be asked. */
    hub_project_id: string | null;
    /** The manifest's visit_mode (full when absent). */
    visit_type: string;
  };
}

export interface RefreshRecord {
  family_id: string;
  engineer_id: string;
  expires_at: string;
  /** Set when this token has been exchanged. Presenting it again = reuse = the family is revoked. */
  used_at: string | null;
}

export interface FamilyRecord {
  engineer_id: string;
  device_id: string;
  created_at: string;
  revoked_at: string | null;
}

export interface AppQueueReport {
  visit_id: string;
  project_number: string | null;
  engineer_id: string;
  first_reported_at: string;
  last_reported_at: string;
  /** monitor already flagged it as on the device for 48+ hours */
  stuck_flagged: boolean;
  fields: Record<string, unknown>;
}

export interface AlertState {
  /** dedupe key (code|visit) -> ISO time the alert was last sent */
  sent: Record<string, string>;
  /** ISO times of alerts sent (last hour only), for the digest rule */
  recent: string[];
  /** alerts held back for the next digest */
  digest: { key: string; code: string; visit_id: string | null; at: string }[];
  /** occurrence times per (code|visit), for alert_after thresholds like "3/24h" or "15m" */
  occurrences: Record<string, string[]>;
}

/**
 * A Hub CP who signed in (ENGINEER_ACCESS=hub_cp). Kept so sessions can find them and refresh can re-check with Hub
 * that they are still a CP. The email and name stay on this server: never logged, never in a package.
 */
export interface RememberedEngineer {
  email: string;
  name: string;
  /** Hub's userId (the HubSpot contact id); engineer_id is "ENG-" + this. */
  hub_user_id: string;
  first_seen_at: string;
  last_seen_at: string;
}

/**
 * Fable's extra checklist items for one project and job type, kept so Fable is asked once and not on every download
 * (server/src/checklist/fableCache.ts). Holds Fable's items (already checked against
 * contracts/checklist-output.schema.json) and a little about how they were made. The scope of work, the city and the
 * file list are NOT stored: only SHA-256 fingerprints of what Fable was sent.
 */
export interface FableCacheEntry {
  project_number: string;
  job_type: string;
  /** SHA-256 over everything Fable was sent except the plan gen questions (scope, city, file kinds, job type,
   *  standard list, prompt, schema, model, effort). A different value = generate again. */
  fingerprint: string;
  /** The part of `fingerprint` known from the project list alone (no file kinds): the warm-up's quick check. */
  list_fingerprint: string;
  /** SHA-256 of the plan gen site questions Fable was sent. */
  questions_sha256: string;
  generated_at: string;
  model_id: string;
  schema_version: string;
  items: {
    title: string;
    where: string;
    how: "scan" | "photo" | "measurement" | "note" | "form";
    values: string[];
    why: string;
    required: boolean;
    duplicates_standard_id: string | null;
  }[];
}

export interface StoreData {
  version: 1;
  visits: Record<string, VisitRecord>;
  refreshTokens: Record<string, RefreshRecord>;
  families: Record<string, FamilyRecord>;
  /** engineer_id -> Hub tokens, AES-GCM encrypted with a key derived from SESSION_SECRET */
  hubSessions: Record<string, { enc: string; updated_at: string }>;
  alerts: AlertState;
  appQueue: Record<string, AppQueueReport>;
  /** engineer_id -> a Hub CP who signed in (missing in data written before ENGINEER_ACCESS existed). */
  engineers: Record<string, RememberedEngineer>;
  /** "<project number>|<job type>" -> Fable's items (missing in data written before the Fable cache existed). */
  fableCache: Record<string, FableCacheEntry>;
}

export function emptyData(): StoreData {
  return {
    version: 1,
    visits: {},
    refreshTokens: {},
    families: {},
    hubSessions: {},
    alerts: { sent: {}, recent: [], digest: [], occurrences: {} },
    appQueue: {},
    engineers: {},
    fableCache: {},
  };
}

export interface Store {
  read<T>(fn: (d: Readonly<StoreData>) => T): Promise<T>;
  /** Run fn on the data and persist the result. Updates are serialized. */
  update<T>(fn: (d: StoreData) => T): Promise<T>;
}

/** In-memory store (tests). */
export class MemoryStore implements Store {
  protected data: StoreData;
  private chain: Promise<unknown> = Promise.resolve();
  constructor(initial: StoreData = emptyData()) {
    this.data = initial;
  }
  async read<T>(fn: (d: Readonly<StoreData>) => T): Promise<T> {
    return fn(this.data);
  }
  update<T>(fn: (d: StoreData) => T): Promise<T> {
    const run = this.chain.then(() => {
      // Work on a copy so a throwing fn leaves the data unchanged.
      const draft = structuredClone(this.data);
      const result = fn(draft);
      this.persist(draft);
      this.data = draft;
      return result;
    });
    this.chain = run.catch(() => undefined);
    return run;
  }
  protected persist(_d: StoreData): void {}
}

/** JSON file store: write to a temp file, fsync, rename (all-or-nothing). */
export class JsonFileStore extends MemoryStore {
  constructor(private readonly file: string) {
    super(JsonFileStore.load(file));
  }
  private static load(file: string): StoreData {
    try {
      const d = JSON.parse(readFileSync(file, "utf8")) as StoreData;
      return { ...emptyData(), ...d, alerts: { ...emptyData().alerts, ...(d.alerts ?? {}) } };
    } catch (e) {
      if ((e as NodeJS.ErrnoException).code === "ENOENT") return emptyData();
      throw e;
    }
  }
  protected override persist(d: StoreData): void {
    mkdirSync(dirname(this.file), { recursive: true });
    const tmp = `${this.file}.tmp-${process.pid}`;
    const fd = openSync(tmp, "w", 0o600);
    try {
      writeSync(fd, JSON.stringify(d));
      fsyncSync(fd);
    } finally {
      closeSync(fd);
    }
    renameSync(tmp, this.file);
  }
}
