# Offline saving and upload

## 0. Projects ready before the visit (automatic download, newer drawings)

The app checks the engineer's projects by itself: when it opens or comes back, after sign-in, when the connection
changes, and when the project list is pulled down. Never while a visit is open, and never two checks at once.
Code: `VisitFlow/ProjectAutoSync.swift`, `VisitFlow/ProjectCache.swift`; tests: `ProjectAutoSyncTests`.

- **On Wi-Fi** (not mobile data or Low Data Mode, and Settings → "Download my projects on Wi-Fi" on, the default):
  - A project that isn't on the device is downloaded, when Design Hub gives its job type (the checklist depends on it;
    otherwise the engineer picks the job type on the project, as before).
  - A downloaded project whose drawings changed is updated. Only new and changed drawings are fetched; unchanged ones
    are copied from the earlier download.
  - Skipped when the device would have less than 2 GB free afterwards (room for photos and scans).
- **On mobile data** (or with the setting off): nothing is downloaded; a changed project shows
  **"Update available: 1 new drawing, 1 updated"** in orange, with **Update drawings now** on the project.
- **What counts as changed:** Hub gives each file an ID, a size and when it last changed (`updated_at`). A new ID is a
  new drawing (Hub archives the old version), a different size or time is an updated one, a missing ID is removed.
  Downloads made before this have no size or time: they are not called "changed", and are fetched again in full.
- **After an update:** the project shows **"Drawings updated 19 Dec: 1 updated"** and the names, once. A visit that
  was started before the update shows "Drawings changed in Design Hub after this visit started" until it is finished.
- **Resuming:** files fetched by a download that then failed are kept in `Projects/.resume/<project number>/`; the
  next try uses them instead of fetching again. They are deleted when the download finishes or the project is removed.
- **Finished projects** (Hub milestone done, cancelled, on hold or construction support: Hub's own
  `CP_WORKLOAD_COMPLETED_MILESTONES` list, server `isFinishedMilestone`) are never downloaded by themselves. They are
  listed last with a "Finished" tag; the engineer can still open and download one.
- **Download all** (project list, top right): the same check, right now, downloading even on mobile data (it asks
  first). It gets every active project not on the device, the drawings that failed before, and the updates, then says
  what it did ("2 projects downloaded or updated. 1 needs a job type first: open it and pick one.").
- Off in screenshot mode (UI tests and the screenshot tour need the same screens every run); "Download all" still works.

## 1. Saving (on the iPad)

Each visit is a folder in the app container: `Visits/<visit id>/`. It holds:

- `journal.jsonl`: an **append-only journal**: one line per change (photo added, value set, item closed...). Each
  line ends with a checksum. Written with `fsync` before the screen says "Saved".
- `snapshot.json`: the full visit state, rewritten every 50 journal lines (write to a temp file, fsync, rename; a
  rename is all-or-nothing).
- `files/`: photos, audio, scans. A file is written to `files/.tmp/` first, fsynced, renamed into place, and only then
  is its journal line written. So the journal never points at a half-written file.

iOS Data Protection class: "complete until first unlock". Files are excluded from iCloud backup.

**Crash recovery (every launch):** load the snapshot, replay journal lines after it, stop at the first line with a bad
checksum (a torn last write), and log `store.journal_truncated`. Files in `files/.tmp/` are deleted. Files in
`files/` that no journal line names are kept and listed as "recovered" so the engineer can attach or discard them;
nothing is deleted silently.

## 2. Visit states

`draft` → `in_progress` → `sealed` (review gate passed; nothing may change) → `queued` → `uploading` →
`verifying` → `finalizing` → `uploaded` → (`local_deleted` after the engineer's OK).

Shown to the engineer as **Saved on iPad** (draft to queued), **Uploading 63%** (uploading to finalizing),
**Uploaded** (uploaded). A failed visit shows the error's user message and when it retries.

## 3. Upload

1. **Assemble** (on seal): write the package JSON files, compute SHA-256 and MD5 for every file, write the
   manifest locally (not uploaded yet). Run the same checks as the validator. If they fail, the visit is not queued
   and the engineer sees why.
2. **Register**: `POST /visits`. Idempotent by visit ID.
3. **Per file**: `POST /visits/{id}/upload-urls` (batches of 50) → PUT to GCS with `Content-MD5` and
   `x-goog-if-generation-match: 0`. GCS rejects a corrupted body (MD5 mismatch). A `412` means "already there" and
   counts as done after verify.
4. **Verify**: `POST /visits/{id}/verify`. The server checks size and MD5 of every object.
5. **Finalize**: `POST /visits/{id}/finalize` with the manifest. The server validates it against the schema and the
   verified files, then writes `manifest.json` with generation-match 0. **Manifest last**, and never overwritten.

Background: uploads use a background `URLSession` (they continue while the app is closed; NEEDS DEVICE TEST). The
queue restarts when the network comes back (`NWPathMonitor`) and at app launch. Photos, scans, audio and JSON go on
any network. Video (v2) waits for Wi-Fi by default.

**Per-file states:** `pending` → `url_issued` → `uploading` → `uploaded` → `verified`, or `failed(code, attempts)`.

**Retries:** exponential backoff 5 s, 15 s, 45 s ... up to 30 min, with jitter, forever while the visit isn't
uploaded. A signed URL expires after 15 min; an expired URL (403 `SignatureDoesNotMatch` / expired) gets a new one,
it's not a failure. Session expired: queue pauses, "Sign in to upload", and resumes by itself when the engineer signs
in again. VISIT_NOT_FOUND for a visit registered earlier (the server lost its record) registers the visit again once;
a second one blocks and alerts. 4xx from our server that won't change on retry (e.g. schema invalid) stops the visit
and alerts (see `docs/OBSERVABILITY.md`). One upload run per visit at a time: a second trigger waits for the first.

## 4. Low storage

Before starting a visit: need at least 3 GB free (v1, no video), or a warning that names how many photos fit, with
"Start anyway" or "Cancel" (project screen and "start from an address").
During a visit: free space is checked on the visit screen and before every photo and room scan; under 1 GB an orange
banner warns; under 300 MB the banner turns red and photos and room scans are refused with the reason, while voice
notes and typed values still work, so the visit can still be finished and sealed. If the free space can't be read,
nothing is blocked. Code: `CaptureCore/StorageGuard.swift` (thresholds), `VisitFlow/StorageAdvice.swift` (messages,
tested), wired in `ios/App` (NEEDS DEVICE TEST). v2 3D scans and video have their own stop rules (`Capture3D`).

## 5. When local data may be deleted

Only when **all** are true: the server reports the visit `uploaded` (manifest written), every file `verified`, and
the engineer taps "Free up space" and confirms. Never automatic, never on error, never for a visit that a pending
correction depends on. The visit's journal and a small summary are kept, so the history list still shows it.
