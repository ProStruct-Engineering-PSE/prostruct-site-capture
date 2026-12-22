# Site Capture server

Our small backend between the iPad app, Design Hub (read-only) and our package bucket. Node 22 + TypeScript +
Express. Contract: `contracts/api/openapi.yaml` (base path `/v1`). Design: `docs/ARCHITECTURE.md` §3-§7.

What it does: email-code sign-in relayed to Hub for any Hub CP (`ENGINEER_ACCESS=hub_cp`, with the real Hub) or
for allow-listed engineers (`allow_list`, the dev default), its own sessions, the engineer's Hub
projects with client fields stripped, project file downloads, the checklist endpoint (provider from
`src/checklist/`), visit registration, signed upload URLs, verify, finalize (writes `manifest.json` last, never
overwrites), stuck-visit monitoring with alerts, and app log intake.

## Run it on your Mac for a device test (Talha)

You need Node 22.9 or newer (`node --version`). Your iPhone/iPad and the Mac must be on the same Wi-Fi.

1. Install once:

   ```bash
   cd server
   npm install
   ```

2. Find the Mac's address on the Wi-Fi:

   ```bash
   ipconfig getifaddr en0      # prints e.g. 192.168.1.20 (try en1 if en0 prints nothing)
   ```

3. Make your settings file and edit it:

   ```bash
   cp .env.example .env
   ```

   In `.env` set:
   - `HOST=0.0.0.0` (so the phone can reach the Mac)
   - `PUBLIC_BASE_URL=http://<the address from step 2>:8080`
   - `ENGINEERS_JSON=[{"email":"<the email you will type in the app>","engineer_id":"ENG-0001","name":"Talha"}]`
   - `DEV_SIGNIN_CODE=` a 6-digit code you will type in the app (or leave it out: the server prints a random one)

   `.env` is git-ignored. Never commit it.

4. Start:

   ```bash
   npm run dev
   ```

   The console shows the sign-in code and the server URL, for example
   `STAND-IN hub_auth: sign in with an allow-listed email and code 123456` and
   `app server URL: http://192.168.1.20:8080/v1`. Log lines (one JSON object per line) follow.

5. In the app (Debug build), set the Debug server setting to `http://192.168.1.20:8080/v1` (your address from
   step 2). Sign in with the email from `ENGINEERS_JSON` and the code from the console.

6. Check from the phone's browser: `http://192.168.1.20:8080/v1/health` (or `/ready`) should show `"ok":true` and the active
   stand-ins.

If the phone can't connect: the Mac firewall may block Node (System Settings → Network → Firewall → allow
incoming connections for `node`), or the phone is on a different network (guest Wi-Fi, VPN).

Uploaded packages land in `server/.data/bucket/<project number>/<visit id>/`. Check one with:

```bash
python3 ../tools/validator/validate_package.py .data/bucket/0000000001/<visit id> --questions ../samples/site_questions_SAMPLE_v2.json
```

Server state (visits, sessions, alert history, stored Fable items) is in `server/.data/state.json`. Delete the `.data` folder to start
fresh.

## Stand-ins (contracts/standins.json)

Each shows in `GET /v1/health` → `standins_active`, in every sign-in response (`standins_active`, the app shows a
banner), and as a `server.standin_active` log line at start. `NODE_ENV=production` refuses to start while any is
active (contract list or this server's own parts).

| Stand-in | What it does now | Real one | Switch (details: `docs/HANDOFF.md` §6) | Check |
|---|---|---|---|---|
| `hub_auth` | No Hub call. Allow-listed emails sign in with `DEV_SIGNIN_CODE` (printed on the dev console only) | Hub `POST /v1/cp/verify` (is this a CP?), `POST /v1/cp/otp/send` + `/otp/verify`, then `GET /v1/cp/auth/me` | `HUB_AUTH_MODE=http`, `HUB_BASE_URL` | `npm run check:hub` |
| `hub_projects` | Four made-up projects ("… Example Street … (made up)"); `0000000001` is the remodel the samples belong to; three made-up PDF files each | Hub `GET /v1/cp/projects_v2` (the project is found there), `/all-files/:id` (only for a project in that list) | `HUB_MODE=http`, `HUB_BASE_URL` | `npm run check:hub` |
| `storage_bucket` | Folder `server/.data/bucket/`. The server hands out its own signed PUT/GET URLs (15 min) and enforces the GCS rules: signed headers, `Content-MD5` (400 `BadDigest`), `x-goog-if-generation-match: 0` (412 if the object exists) | Our GCS bucket (`docs/HANDOFF.md` §4) | `STORAGE_MODE=gcs`, `CAPTURE_BUCKET`, `GCP_PROJECT_ID` | `npm run check:gcs` |
| `question_source` | Utsav's sample file for project `0000000001` | Utsav's export (0.2-draft) over HTTP | `QUESTIONS_SOURCE=http`, `QUESTIONS_URL_TEMPLATE` | `npm run check:questions -- <n>` |
| `fable_checklist` | No Fable items (`fable.status: "standin"`) | Fable 5.2 on AWS Bedrock | `FABLE_MODE=bedrock`, `FABLE_MODEL_ID`, `FABLE_AWS_REGION`, AWS credentials | `npm run check:fable` (one billed call) |
| `alert_email` | Alerts are a `monitor.alert_sent` log line | SMTP email to Talha | `ALERT_MODE=smtp`, `SMTP_*`, `ALERT_EMAIL_*` | `npm run check:email` (sends nothing) |

Production start lists every missing setting and every stand-in still switched on, by setting name (`docs/DEPLOY.md`).

## Environment variables

All configuration comes from the environment (or `server/.env`). Full list with dummy values: `.env.example`.

| Variable | Default | Meaning |
|---|---|---|
| `NODE_ENV` | none = production (fail closed); `npm run dev` sets `development` | `production` needs `SESSION_SECRET`, no stand-ins, and an allow-list when `ENGINEER_ACCESS=allow_list` |
| `HOST` | `127.0.0.1` | Listen address. `0.0.0.0` for phone tests on the same Wi-Fi |
| `PORT` | `8080` | Listen port |
| `PUBLIC_BASE_URL` | `http://<HOST>:<PORT>` | Base URL the app reaches the server at; signed URLs point here |
| `SESSION_SECRET` | random per start (dev) | Key for our access tokens, our signed URLs and the Hub-token encryption (32+ chars) |
| `ENGINEER_ACCESS` | `hub_cp` when `HUB_AUTH_MODE=http`, else `allow_list` | `hub_cp`: any Hub CP (Hub `POST /v1/cp/verify`) plus the optional list; engineer_id `ENG-<Hub user id>`, re-checked with Hub at each refresh. `allow_list`: the list only |
| `ENGINEERS_JSON` / `ENGINEERS_FILE` | one made-up dev engineer (`hub_cp` with real Hub: none) | `[{"email","engineer_id":"ENG-XXXX","name"}]`. `allow_list`: who may sign in. `hub_cp`: optional extra people who are not CPs |
| `HUB_AUTH_MODE` | `standin` | `standin` or `http` |
| `HUB_MODE` | `standin` | `standin` or `http` |
| `HUB_BASE_URL` | - | Hub backend base URL (http modes) |
| `HUB_TIMEOUT_MS` | `10000` | Per Hub call |
| `DEV_SIGNIN_CODE` | random per start | 6 digits; `hub_auth` stand-in only |
| `STORAGE_MODE` | `local` | `local` (stand-in) or `gcs` |
| `LOCAL_BUCKET_DIR` | `<DATA_DIR>/bucket` | Local bucket folder |
| `CAPTURE_BUCKET` | - | GCS bucket name (gcs mode) |
| `GCP_PROJECT_ID` | - | GCS project (gcs mode); credentials from Application Default Credentials |
| `DATA_DIR` | `server/.data` | Where `state.json` lives |
| `MAX_FILE_BYTES` | 1 GiB | Largest file accepted (`UPLOAD_FILE_TOO_LARGE` above) |
| `SIGNED_URL_TTL_SEC` | `900` | Signed upload/download URL lifetime (60-3600) |
| `ACCESS_TTL_SEC` / `REFRESH_TTL_SEC` | `3600` / `2592000` | Our session lifetimes (1 h / 30 d) |
| `SWEEP_INTERVAL_MS` | `600000` | Stuck-visit sweep interval |
| `TRUST_PROXY` | `false` | `false`, or the number of proxies in front (1-9) so rate limits see the client's address |
| `API_RATE_LIMIT_PER_MIN` | `600` | Requests per minute per signed-in engineer (`RATE_LIMITED` above) |
| `HUB_FILE_HOSTS` | `storage.googleapis.com` | Hosts Hub's file download URLs may point at |
| `QUESTIONS_SOURCE` | `sample` | `sample` (stand-in) or `http`; then `QUESTIONS_URL_TEMPLATE`, `QUESTIONS_BEARER_TOKEN`, `QUESTIONS_TIMEOUT_MS` |
| `FABLE_MODE` | `standin` | `standin` or `bedrock`; then `FABLE_MODEL_ID`, `FABLE_AWS_REGION`, AWS credentials, optional `FABLE_*` |
| `FABLE_CACHE_MAX` | `2000` | Fable once per project: most projects whose Fable items are kept in `state.json` (oldest dropped past this) |
| `FABLE_WARMUP` / `FABLE_WARMUP_MAX` | `on` / `20` | Start Fable in the background when a project list is loaded; most projects one list load may start (each is a billed call) |
| `FABLE_FILES`, `FABLE_FILES_MAX_PDFS` / `_PAGES` / `_IMAGES` / `_FILE_MB` / `_IMAGE_MB` / `_TOTAL_MB`, `FABLE_FILES_FETCH_SEC` | `on`, `6` / `60` / `12` / `10` / `3` / `15`, `30` | Fable reads the project's drawings (PDF) and photos within these caps; over a cap = skipped, never fatal (docs/CHECKLIST.md §4a) |
| `FABLE_RETRY_AFTER_SEC` | `300` | After a failed Fable call, wait before asking again for that project |
| `HUB_LINK_KEY` | not set (off) | Secret, 32+ characters: lets Design Hub read `GET /v1/hub/site-visits` (link back, docs/HANDOFF.md §3.1). Set on the host only |
| `PLANGEN_EXPORT` | `on` | Plan generator export after every finalize (`docs/PLANGEN_HANDOFF.md`, D-PG-1). `off` only for drills |
| `PLANGEN_PYTHON` | `python3` | Program that runs `tools/plangen_export/export.py` (in the image) |
| `PLANGEN_ATTEMPTS` / `PLANGEN_RETRY_MS` | `3` / `30000` | Tries per visit, and the wait before the 2nd try (doubled each time). Then a `PLANGEN_EXPORT_FAILED` alert |
| `ALERT_MODE` | `log` | `log` (stand-in) or `smtp`; then `SMTP_HOST`, `SMTP_PORT`, `SMTP_SECURE`, `SMTP_USER`, `SMTP_PASSWORD`, `ALERT_EMAIL_FROM`, `ALERT_EMAIL_TO` |

## Code map

| Path | What |
|---|---|
| `src/index.ts` | Entry: reads env, builds real or stand-in parts, starts HTTP and the sweep. **Checklist wiring point** |
| `src/app.ts` | `createApp(deps)`: everything external injected (Hub, storage, store, clock, checklist, alert sink, config) |
| `src/http.ts` | Request id, `X-Visit-Id` / `X-App-Version` into the log context, `server.request` lines, error handler |
| `src/auth/` | Our HS256 access tokens, rotating refresh tokens (stored hashed; reuse revokes the family), rate limits, encrypted Hub-token vault |
| `src/hub/` | `HubClient` / `HubAuth` interfaces, `HubHttpClient` (real, GET + sign-in calls), stand-ins, mapping (client fields stripped) |
| `src/storage/` | `StorageBackend`, `GcsStorage` (V4 signed PUT/GET, injected bucket), `LocalFolderStorage` (stand-in) |
| `src/visits/` | Register, upload URLs, verify, finalize; manifest schema check (ajv, draft 2020-12) |
| `src/monitor/` | Stuck-visit sweep, alerts (24 h dedupe, digest over 5/h, thresholds from `contracts/errors.json`); `email.ts` SMTP alert sink |
| `src/plangen/` | Plan generator export after finalize: runs `tools/plangen_export/export.py`, writes `<project>/<visit>/plangen/`, `manifest.json` last; retries and alert (D-PG-1) |
| `src/ready.ts` | `/ready`: storage check (cached 10 s) and stand-ins |
| `scripts/` | `npm run check:*`: one connection check each (`docs/HANDOFF.md` §6) |
| `Dockerfile` | Image build, from the repo root (`docs/DEPLOY.md`) |
| `src/routes/` | HTTP routes |
| `src/store.ts` | `Store` interface; `JsonFileStore` (atomic writes) and `MemoryStore` |
| `src/checklist/` | Checklist provider: standard list, question source (sample / HTTP), Fable on Bedrock, Fable once per project (`fableCache.ts`: stored items, warm-up from the project list) |

## Plan generator export (D-PG-1)

After each finalize the server writes `<project>/<visit>/plangen/` in the bucket (description for Utsav:
`docs/PLANGEN_HANDOFF.md`). It runs in the background; a failure never touches the upload. Log events
`plangen.export_written`, `plangen.export_skipped`, `plangen.export_failed`; after the last try an alert
`PLANGEN_EXPORT_FAILED` goes to Slack. To write it for visits uploaded before this change, or after a failure is fixed:

```bash
# On Render: open the service's Shell, then
cd /app/server && node dist/scripts/plangen-backfill.js --dry-run      # list what would be written
cd /app/server && node dist/scripts/plangen-backfill.js                # write every missing export
node dist/scripts/plangen-backfill.js --project 0000000001             # one project
node dist/scripts/plangen-backfill.js --visit V20261218-K7Q2M9XA       # one visit
# On a Mac with the same settings in server/.env:
npm run plangen:backfill -- --dry-run
```

It only adds `plangen/` folders (write-once); a visit that already has `plangen/manifest.json` is skipped.

## Tests

```bash
npm test     # type check + all tests (node:test), no network, no Google or Hub calls
```

The upload integration test pushes `samples/packages/0000000001/V20261218-K7Q2M9XA` (and its correction) through
the real endpoints into a temporary local bucket and runs `tools/validator/validate_package.py` on the result.
