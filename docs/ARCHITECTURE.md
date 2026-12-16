# Architecture

Plain-English map of the parts. Terms: **package** = one visit's folder of files in cloud storage; **manifest** =
the `manifest.json` index of that folder; **stand-in** = a placeholder for something we don't have yet (see
`contracts/standins.json`).

## 1. Components and data flow

```
 Design Hub (read-only)        Our server (server/)                     Cloud storage (new bucket)
 ┌───────────────────┐   ┌──────────────────────────────────┐   ┌──────────────────────────────┐
 │ /v1/cp/otp/*      │◄──┤ auth: sign-in relay, own session │   │ <project number>/<visit id>/ │
 │ /v1/cp/projects_v2│◄──┤ hub: project list, files (read)  │   │   photos/ scans/ notes/ ...  │
 │ /v1/cp/project/:id│   │ checklist: standard + plan gen   │   │   manifest.json  (last)      │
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
  `authMiddleware` + role `project_read`/`project_write`/`invoicing`. Single project: `GET /v1/cp/project/:projectId`.
  Files: `GET /v1/cp/all-files/:hsObjectId`.
- `projects_v2` returns `projectName`, `projectAddress`, `projectType` (from `service_type`) and service scope
  (`src/services/cp/projectServices.ts:622` onward). `projectName` can contain a client's name, so our server never
  passes it on; it shows project number + street address only.
- Sign-in: Hub issues HS256 JWTs, access 2 days, refresh 7 days (`src/utils/jwt.ts`). Ways in:
  `POST /v1/cp/auth/verify` with a Firebase ID token (`src/controllers/cp/authController.ts:291`), or email code
  `POST /v1/cp/otp/send` + `/v1/cp/otp/verify` (`src/routes/cp/index.ts:37-38`).
- Signed upload pattern: `getFileUploadSignedUrlController` (`src/controllers/pm/fileControllersQueue.ts:491`) makes
  a V4 `write` URL valid 15 minutes. We copy the **pattern** into our server and our own bucket. We never call that
  endpoint or write to Hub's bucket.

We only call existing Hub GET endpoints plus its sign-in endpoints (`otp/send`, `otp/verify`, `auth/me`, and
`auth/refresh` on a Hub 401: it only reads in Hub, `src/services/cp/auth.ts:43`). Hub's file URLs live about a
year (`src/services/common/generateSignedUrls.ts:32`), so our server fetches the bytes and serves them to the app
through its own 15-minute signed URL; the long-lived URL never reaches the iPad. Anything else we need is a request in
`docs/HANDOFF.md`, with our fallback.

## 5. Auth, including offline sign-in

- **Sign-in (online, once):** email code through our server to Hub (no Firebase SDK in the app, Apple frameworks
  only). Our server checks the Hub token with `GET /v1/cp/auth/me`, then issues its **own** session: access token
  (1 hour) and refresh token (30 days), signed with our server's key. The Hub tokens stay on our server, encrypted in
  memory/DB, and are used only to read Hub for that engineer.
- **Offline:** the app keeps a local "signed-in engineer" record and the refresh token in the Keychain. Starting,
  capturing and finishing a visit never need the network or a valid token. Only upload and project download do.
- **Expired while offline (more than 30 days):** captures stay safe; the upload queue shows "Sign in to upload". After
  sign-in it resumes. A visit is tied to the engineer who captured it, so another account can't upload it.
- **Risk:** Hub's email-code verify can create a HubSpot contact and a Firebase user for an unknown email
  (`src/controllers/cp/otpController.ts:100-140`). Our server only relays for emails on our engineer allow-list, so
  we never trigger that. Needs Aakash's OK (RISKS R-03). Until then sign-in is a **STAND-IN** (local dev accounts).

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

## 9. v2

Mesh scans, video with pose, the shared scan frame and resumable uploads are designed in `docs/V2_ARCHITECTURE.md`
(new target `Capture3D`, new app folder `ios/App/Capture3D`, new endpoints under `/visits/{visitId}/resumable-uploads`).
Everything in this file stays as it is.
