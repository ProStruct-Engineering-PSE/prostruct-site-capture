# Architecture

Plain-English map of the parts. Terms: **package** = one visit's folder of files in cloud storage; **manifest** =
the `manifest.json` index of that folder; **stand-in** = a placeholder for something we don't have yet (see
`contracts/standins.json`).

## 1. Components and data flow

```
 Design Hub (read-only)        Our server (server/)                     Cloud storage (new bucket)
 ┌───────────────────┐   ┌──────────────────────────────────┐   ┌──────────────────────────────┐
 │ /v1/cp/verify     │◄──┤ auth: sign-in relay, own session │   │ <project number>/<visit id>/ │
 │ /v1/cp/otp/*      │◄──┤ hub: project list, files (read)  │   │   photos/ scans/ notes/ ...  │
 │ /v1/cp/projects_v2│   │ checklist: standard + plan gen   │   │   manifest.json  (last)      │
 │ /v1/cp/all-files  │   │   questions + Fable (Bedrock)    │──►│                              │
 └───────────────────┘   │ uploads: signed PUT URLs, verify │   └──────────────┬───────────────┘
                         │ finalize: writes manifest last   │                  │ read
 AWS Bedrock (Fable) ◄───┤ monitor: stuck visits, alerts    │                  ▼
                         └──────────────▲───────────────────┘        psdraft (Utsav, read-only)
                                        │ HTTPS (only when online)
                         ┌──────────────┴───────────────────┐
                         │ iPad app (ios/)                   │
                         │ offline-first, all captures local │
                         └───────────────────────────────────┘
```

1. Before the visit (online): sign in, pick a project, download its files, standard checklist, plan gen questions
   and Fable items. All cached on the iPad.
2. On site (offline is fine): capture against the checklist. Every capture is written to disk at once.
3. Review gate: required items done, or a reason given. The visit is then **sealed**: no more edits; a correction is
   a new visit ID.
4. Upload (whenever online): the app asks our server for signed upload URLs, uploads each file straight to the
   bucket, the server checks each file, then the server writes `manifest.json` last.
5. psdraft lists `<project number>/*/manifest.json` and reads complete packages only.

## 2. App modules

The app is split so most logic is plain Swift that builds and tests on Linux (we have no Mac in CI for every run).

| Module | Path | Owner | Linux-tested | What it does |
|---|---|---|---|---|
| `CaptureModels` | `ios/Packages/CaptureKit/Sources/CaptureModels` | lead | yes | Package schema types (v0.1), units, IDs, error codes, log event names, stand-in registry |
| `CaptureCore` | `.../Sources/CaptureCore` | Agent A | yes | Visit store (journal on disk), crash recovery, package assembly, SHA-256 and MD5, upload queue state machine, app log buffer, storage guard |
| `FloorPlan` | `.../Sources/FloorPlan` | Agent B | yes | Merge room scans into one plan per building, one origin, tape-measure scale check, wall-thickness fallback |
| `Checklist` | `.../Sources/Checklist` | Agent E | yes | Standard lists, merge with plan gen questions and Fable items, review gate rules |
| `VisitFlow` | `.../Sources/VisitFlow` | Agent C | yes | Screen logic without UI: visit steps, form models that build records, project download state |
| App target | `ios/App` | Agents B (capture), C (screens) | no (macOS CI build only) | SwiftUI screens, RoomPlan, ARKit/AVFoundation camera, audio + Speech, Keychain, background URLSession |

Swift terms: a **package** (Swift sense) is a folder of code with a `Package.swift`; a **target** is one module in
it; **SwiftUI** is Apple's screen framework; **RoomPlan** is Apple's framework that turns a LiDAR room scan into walls,
doors and windows; **ARKit** tracks the camera's position in 3D; **Keychain** is the iPad's encrypted secret store.

iOS-only code talks to the Linux-tested modules through small protocols (for example `UploadTransport`,
`ClockSource`, `FileStore`), so the logic is tested with fakes and the device code stays thin.

Platform: iPadOS/iOS 17+ (RoomPlan multi-room merge needs 17). The Release build targets iPad only. The Debug build
also allows iPhone so Talha can test on an iPhone 14 Pro Max (it has LiDAR). The product stays iPad-only.

## 3. Server endpoints

Full contract: `contracts/api/openapi.yaml`. Base path `/v1`. All JSON. Errors: `{"error": {"code", "message",
"retry"}}` with codes from `contracts/errors.json`.

| Method + path | What |
|---|---|
| `POST /auth/code/send` | Send a sign-in code to the engineer's email (relays Hub `POST /v1/cp/otp/send`) |
| `POST /auth/code/verify` | Check the code (relays Hub `POST /v1/cp/otp/verify`), returns our own session token |
| `POST /auth/refresh` | New session token from a refresh token |
| `GET /projects` | The engineer's Hub projects (from Hub `GET /v1/cp/projects_v2`), client names stripped |
| `GET /projects/{projectNumber}` | Scope, address, job type, file list |
| `GET /projects/{projectNumber}/files/{fileId}` | Short-lived download URL for one project file |
| `GET /projects/{projectNumber}/checklist?jobType=` | Merged checklist: standard + plan gen questions + Fable items |
| `POST /visits` | Register a visit (project number, visit ID, file count). Idempotent |
| `POST /visits/{visitId}/upload-urls` | Signed PUT URLs for listed files (path, size, sha256, md5) |
| `POST /visits/{visitId}/verify` | Server checks objects exist with the right size and MD5 |
| `POST /visits/{visitId}/finalize` | Server validates the manifest, then writes `manifest.json` (never overwrites) |
| `GET /visits/{visitId}` | Status per file and for the package |
| `POST /logs` | App log batch (already scrubbed on the device) |
| `GET /health` | Liveness, plus active stand-ins (also without `/v1`) |
| `GET /ready` | Readiness: settings loaded, storage reachable, stand-ins (also without `/v1`); `docs/DEPLOY.md` |

## 4. Reading from Hub (read-only)

Verified in `ProStruct-Affiliate-Hub-Backend` (main, commit `3fb9a7d`):

- CP routes are mounted at `/v1/cp` (`src/index.ts:160`, `src/routes/cp/index.ts:26`). Project list:
  `GET /v1/cp/projects` and `GET /v1/cp/projects_v2` (`src/routes/cp/projectRoutes.ts:33-46`), both need
  `authMiddleware` + role `project_read`/`project_write`/`invoicing`. `projects_v2` lists the projects the CP's
  HubSpot contact (and its linked-email group) is associated with under a CP-type label: the CRM decides.
  Files: `GET /v1/cp/all-files/:hsObjectId`.
- **We do not use** `GET /v1/cp/project/:projectId`: it reads another source (`Contact.associatedProjects`) and can
  answer 404 for a project that `projects_v2` lists. Our server finds a project in the engineer's `projects_v2` list.
- **`all-files` has no check that the caller is on the project** (`src/controllers/cp/projectController.ts:822`).
  Our server lists or opens files only for a project in the caller's `projects_v2` list; any other project is "not
  found" and Hub is not asked (`server/src/hub/http.ts`; a `projects_v2` answer is reused for 30 seconds for this
  check only).
- `projects_v2` returns `projectName`, `projectAddress`, `projectType` (from `service_type`) and service scope
  (`src/services/cp/projectServices.ts:622` onward). `projectName` can contain a client's name, so our server never
  passes it on; it shows project number + street address only.
- Sign-in: Hub issues HS256 JWTs, access 2 days, refresh 7 days (`src/utils/jwt.ts`). Ways in:
  `POST /v1/cp/auth/verify` with a Firebase ID token (`src/controllers/cp/authController.ts:291`), or email code
  `POST /v1/cp/otp/send` + `/v1/cp/otp/verify` (`src/routes/cp/index.ts:37-38`). Hub's JWT `userId` is the CP's
  HubSpot contact id.
- "Is this email a CP?": `POST /v1/cp/verify {email}` (`src/routes/cp/index.ts:27`,
  `src/controllers/cp/verifyController.ts`). No auth, reads only, answers `{success: true|false}`. It is the gate
  the delivery hub's own login page uses. Yes when the contact has a CP-type project association, a signed MSA, an
  approved MSA email link, or is an additional email with roles.
- Signed upload pattern: `getFileUploadSignedUrlController` (`src/controllers/pm/fileControllersQueue.ts:491`) makes
  a V4 `write` URL valid 15 minutes. We copy the **pattern** into our server and our own bucket. We never call that
  endpoint or write to Hub's bucket.

We only call existing Hub GET endpoints plus its sign-in endpoints (`verify`, `otp/send`, `otp/verify`, `auth/me`,
and `auth/refresh` on a Hub 401). The full list is fixed in `server/src/hub/http.ts` (`HUB_ENDPOINTS`); anything else
is refused before a request is made. Hub's file URLs live about a
year (`src/services/common/generateSignedUrls.ts:32`), so our server fetches the bytes and serves them to the app
through its own 15-minute signed URL; the long-lived URL never reaches the iPad. Anything else we need is a request in
`docs/HANDOFF.md`, with our fallback.

## 5. Auth, including offline sign-in

- **Who can sign in (`ENGINEER_ACCESS`):** site engineers are Hub CPs. With the real Hub (`hub_cp`, the default
  when `HUB_AUTH_MODE=http`) **any Hub CP** can sign in, with no list to keep: our server asks Hub
  `POST /v1/cp/verify` whether the email is a CP. An optional `ENGINEERS_FILE`/`ENGINEERS_JSON` adds extra people
  (e.g. office staff, who still need a Hub account). With the stand-in sign-in (`allow_list`, the dev default) only
  the configured list can sign in, as before.
- **Sign-in (online, once):** email code through our server to Hub (no Firebase SDK in the app, Apple frameworks
  only). `POST /auth/code/send` always answers 202 at once; the CP check and Hub's `otp/send` run after the answer,
  so the answer and its timing say nothing about whether the email is a CP. `POST /auth/code/verify` answers a
  non-CP exactly like a wrong code (`AUTH_CODE_INVALID`, counted the same) and never calls Hub's `otp/verify` for
  them. Our server checks the Hub token with `GET /v1/cp/auth/me`, then issues its **own** session: access token
  (1 hour) and refresh token (30 days), signed with our server's key. The Hub tokens stay on our server, encrypted in
  memory/DB, and are used only to read Hub for that engineer.
- **Engineer id for a CP:** `ENG-` + Hub's user id (the HubSpot contact id), e.g. `ENG-58734311753`; Hub's id must
  make a valid `engineer_id` (`^ENG-[0-9A-Z]{4,}$`), else `AUTH_NOT_ALLOWED`. Hub's `/auth/me` has no name, so the
  name shown is made from the email (`jane.doe@...` -> "Jane Doe"). Our server remembers each CP who signed in
  (`engineers` in its state file: email, name, Hub user id, first/last seen) so sessions can find them. Emails and
  names are never logged.
- **Projects:** exactly the engineer's `projects_v2` list (the CRM associations). A project not in it is "not
  found", including its files.
- **Access follows the CRM:** on every refresh (about hourly) our server asks Hub again whether a remembered CP is
  still a CP. No -> all of that engineer's sessions end (every device) and their Hub tokens are dropped; the app
  hears `AUTH_SESSION_EXPIRED`. Hub down -> the refresh is allowed (engineers keep working; checked again next
  hour). An access token already issued stays valid for its hour.
- **Offline:** the app keeps a local "signed-in engineer" record and the refresh token in the Keychain. Starting,
  capturing and finishing a visit never need the network or a valid token. Only upload and project download do.
- **Expired while offline (more than 30 days):** captures stay safe; the upload queue shows "Sign in to upload". After
  sign-in it resumes. A visit is tied to the engineer who captured it, so another account can't upload it.
- **Risk:** Hub's email-code verify can create a HubSpot contact (and a Firebase user) for an email without a
  Contact row (`src/controllers/cp/otpController.ts:85-145`). Our server only relays for emails on our list or that
  `POST /v1/cp/verify` called a CP, the same gate the delivery hub's own login uses. A CP's first sign-in creates
  their Firebase user if missing, exactly as a normal delivery-hub login does. Relaying still needs Aakash's OK
  (H-1, Q-03). Until then sign-in is a **STAND-IN** (local dev accounts).

## 6. Storage

- New Google Cloud Storage bucket under the existing account, e.g. `prostruct-site-capture-prod` (and `-dev`). Not
  Hub's bucket. Setup steps for Talha: `docs/HANDOFF.md` §4. We create no cloud resources ourselves.
- Path: `<project number>/<visit id>/<relative path>`. Uploads use `x-goog-if-generation-match: 0`, so an object can
  never be overwritten. `manifest.json` is written last by the server, also with generation-match 0.
- Service accounts: server = create + read on this bucket only. psdraft reader = read-only on this bucket.

## 7. Privacy of home photos and GPS

- Photos, scans and audio are of people's homes. They are stored only on the iPad (app container, iOS Data
  Protection "complete until first unlock") and in our private bucket. No public URLs. Signed URLs last 15 minutes.
- GPS and the street address are package data (plan gen needs them) but **never** go into logs, analytics or crash
  reports. Logs carry the project number and visit ID only.
- No client names, phones or emails in the package. The app never downloads Hub contact fields, and the package
  validator scans text for email and phone patterns.
- Voice transcripts are package data but are never logged.
- After the server confirms every file, the engineer can free space on the iPad (never automatic).

## 8. Fable checklist call

On our server only (`server/src/checklist/`). Claude Fable 5.2 on AWS Bedrock through `@anthropic-ai/bedrock-sdk`
(`AnthropicBedrock`, `bedrock-runtime` endpoint). Model ID and region come from config (plancheck uses
`BEDROCK_FABLE_MODEL_ID` and region `us-east-2` by default, `plancheck-ai-backend/app/services/llm/bedrock_fable.py`).
Structured JSON output against `contracts/checklist-output.schema.json`. Server-side refusal fallbacks don't exist
on Bedrock, so a refusal or failure falls back to the standard list (see `docs/CHECKLIST.md`). Until we have an AWS key
it is a **STAND-IN** that returns no extra items and says so.

**Fable once per project** (`server/src/checklist/fableCache.ts`). Fable is not called on every download:

- Its items are stored on our server per project number and job type (in `state.json`, field `fableCache`) and
  reused. Every engineer on the project gets the same items, and they survive a restart.
- Each entry carries a SHA-256 fingerprint of what Fable was sent: scope of work, city, kinds of files, job type,
  standard list, plan gen questions, prompt text, output schema, model ID and effort. When any of these changes
  (scope edited in Hub, a new kind of file, a new prompt), the next request calls Fable again and replaces the entry.
  If the question source can't be reached, stored items are kept (they are not thrown away because the questions
  can't be compared).
- Stored: Fable's items (already checked against the schema), the fingerprints, when they were made, model ID and
  schema version. Not stored: the scope text, the city, file names.
- Only a successful answer is stored. A failure is never stored; that project is then left alone for 5 minutes
  (`FABLE_RETRY_AFTER_SEC`) so a broken Fable isn't called on every request. The stand-in is never stored.
- Two requests for the same thing at the same time share one call.
- **Warm-up:** when an engineer's project list is loaded (`GET /projects`), the server starts Fable in the background
  for the projects whose job type is known and that have no stored items for their current scope, city and job
  type. The list request never waits for it and never fails because of it. At most 2 calls run at a time and one
  list load starts at most 20 projects (`FABLE_WARMUP_MAX`; the next list load carries on). Each started project costs
  one Hub file-list read (plus the project list again when our copy is older than 30 seconds) and one question
  read, all read-only; a project that already has stored items costs no Hub read. So the items are usually ready when
  the engineer taps "Download for offline use"; if they are not, the checklist request generates them as before.
  With the stand-in, or `FABLE_WARMUP=off`, the warm-up does nothing. The warm-up sees scope, city and job type
  changes; a new kind of file or new questions are noticed by the checklist request itself.
- At most 2,000 entries are kept (`FABLE_CACHE_MAX`); past that the oldest are dropped and are generated again when
  next asked for.
- The checklist response has the same shape as before. Logs: `checklist.built` says where the Fable items came from
  (`fable_from`: `cache`, `call`, or `joined` for a shared call); `checklist.fable_failed` has `reason: "backoff"`
  when no call was made because of the 5-minute wait, and `warmup: true` when the warm-up failed.

## 9. v2

Mesh scans, video with pose, the shared scan frame and resumable uploads are designed in `docs/V2_ARCHITECTURE.md`
(new target `Capture3D`, new app folder `ios/App/Capture3D`, new endpoints under `/visits/{visitId}/resumable-uploads`).
Everything in this file stays as it is.
