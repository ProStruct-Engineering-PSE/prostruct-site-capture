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
