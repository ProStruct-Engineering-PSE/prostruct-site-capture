# Hand-off

## 1. What we deliver to Utsav

| Item | Where |
|---|---|
| Complete packages in our bucket at `<project number>/<visit id>/`, `manifest.json` last | GCS bucket (see §4) |
| Schema doc v0.1 (DRAFT) + JSON schemas | `docs/PACKAGE_SCHEMA.md`, `contracts/package-schema/v0.1/` |
| Validator, Python 3.10+, standard library only | `tools/validator/validate_package.py <folder>` (exit 0 = valid) |
| Made-up sample packages: a remodel (`V20261218-K7Q2M9XA`, a full visit), a correction that replaces it (`V20261222-P3R8T2WC`), a structure-only visit with no room scan (`V20261229-S5N4H8ZD`), and a check-existing-drawings visit with drawing pins (`V20270105-D7W3K9PB`) | `samples/packages/` |
| `site_answers.json` in Utsav's 0.2-draft format in every package | each package |
| Agreed with Utsav 2026-12-21 (D-PG-1..10): the plan generator export, written by our server to `<project>/<visit>/plangen/` in the bucket after every upload, `plangen/manifest.json` last | `docs/PLANGEN_HANDOFF.md`; `tools/plangen_export/`, sample output in `samples/plangen_export/` |
| Draft, not agreed (round 3): draft existing-conditions sheets drawn from a package, marked "DRAFT from Site Capture, not for construction" | `tools/sheets/`, sample output in `samples/sheets/` |
| The round 3 proposal and its questions for Utsav (visit types, drawing pins, framing positions, the export) | `docs/PLANGEN_HANDOFF_PROPOSAL.md` |
| Read-only service account for the bucket | from Talha after §4 |

## 2. What Utsav needs to build (psdraft side)

1. A **site question export** per project: `site_questions.json` in the 0.2-draft format, served at a URL or dropped in
   a bucket path our server can read (Q-01). Until then our app uses a STAND-IN source.
2. A **package reader**: find complete packages (`manifest.json` exists), check `format_version`, verify checksums
   (or run our validator), and map values into psdraft (replacing VIF assumptions where a value is present).
3. **Answers matching**: match answers by project number + key + exact question text + `question_set_id`, because
   keys can change when plans are read again.
4. **Corrections**: when a package has `replaces`, use it instead of the replaced one.
5. Review the Fable checklist prompt (`server/src/checklist/prompt.md`) and say what it should ask for.
6. **New job types (2026-12-20, `docs/JOB_TYPES.md`):** update psdraft's copy of the v0.1 schemas to accept the new
   `job_type` values (`addition_remodel`, `lbwr`, `deck_patio_porch`, `retaining_wall`, `legalization`) and
   `mode_scope: "optional_for_job_type"` (Q-JT-2); say which plan generator fields the new items should feed (Q-JT-1).

## 3. Requests to Hub (read-only use; nothing changes in Hub without its owner)

| # | Request | Why | Our fallback until then |
|---|---|---|---|
| H-1 | OK to call `POST /v1/cp/verify`, `POST /v1/cp/otp/send`, `/v1/cp/otp/verify`, `GET /v1/cp/auth/me` and `POST /v1/cp/auth/refresh` from our server. `otp/*` only for emails `/v1/cp/verify` calls a CP (or on our optional extra list): the same gate the delivery hub's own login page uses | App sign-in without Firebase SDK; any Hub CP can sign in (decided by the product owner) | STAND-IN dev accounts on our server |
| H-2 | **Answered from Hub's code (please confirm):** site engineers are Hub CPs. `projects_v2` lists the projects the CP's HubSpot contact is associated with under a CP-type label, so projects come from the CRM associations; no extra role or list is needed on our side. Still to confirm: the Hub role (`project_read`) that every CP who does site visits has | Project list | STAND-IN project list with made-up projects |
| H-3 | A field that says the job type (ADU / garage conversion / addition / remodel) | Pick the standard checklist | Map from `service_type` text (ADU; Addition/Remodel = engineer picks; Load-Bearing Wall Removal = remodel); engineer confirms on the iPad. Hub types with no checklist yet are marked "not set up" (RISKS Q-18) |
| H-4 | Confirm `GET /v1/cp/all-files/:hsObjectId` returns download URLs for drawings and permits | Offline drawings | Engineer can start without drawings; flagged on screen |
| H-5 | A way to show "site visit uploaded" on the Hub project (spec: "after upload, the package links to its Design Hub project"). Option A or B below (§3.1) | Spec "link back" | Our side is ready: `hub_project_link` in the manifest, and our server keeps each uploaded visit's Hub project id, visit type, status and package link and serves them read-only at `GET /v1/hub/site-visits` (§3.1) |
| H-7 | Add `projectDescription` (HubSpot `project_description`, the client notes) to each project in the CP `GET /v1/cp/projects_v2` response, only for projects that CP is on (the list already limits that). Plain text; `null` when empty | Spec "the app pulls ... client notes" and "Fable reads the project": the notes are filled on most projects and often say what the client wants changed | Our server is ready: when the field appears it is masked like the scope (emails, phones, street addresses removed) and sent to Fable only (never to the app, a package or a log). Until then Fable reads the scope, files and photos without the notes. Test: `server/test/checklist-fable-files.test.ts` (client notes) |

### 3.1 Request H-5 for the Hub owner: link each site visit back to its Hub project

We change nothing in the Hub. Two ways the Hub owner could do it; either is fine for us:

- **Option A (small):** after upload, our server adds a link (or a small `site-visit-<visit id>.json`) to the
  project's Hub folder. This needs a Hub endpoint our server may call to add a file or link to one project, with a
  service key limited to that. Today no such endpoint exists for us (we call Hub read-only), so the Hub owner would
  add one and tell us its path and key. Until then we add nothing.
- **Option B (no write from us):** the Hub shows a **Site visits** list on the project page by calling our read-only
  endpoint below with the project's number or its own project id. Nothing is written into the Hub by us.

Our endpoint, ready now (tested in `server/test/hub-link.test.ts`):

- `GET /v1/hub/site-visits?project_number=<10 digits>` or `?hub_project_id=<Hub's project id>`
- Header `Authorization: Bearer <HUB_LINK_KEY>`. `HUB_LINK_KEY` is a shared secret (32+ characters) that Talha sets
  on Render and gives to the Hub owner; it is never in the repo or `render.yaml`. Not set = the endpoint is off.
  Off, a missing or a wrong key all answer 404. At most 120 calls a minute per caller.
- Answer: `{"project_number": "...", "visits": [{"visit_id", "project_number", "hub_project_id", "visit_type"
  (full | structure_only | verify_drawings), "status" (uploading | uploaded | replaced), "uploaded_at",
  "replaces", "replaced_by", "package_path", "package_link"}]}`. `package_link` is the manifest's place in our bucket
  (`gs://<bucket>/<project>/<visit>/manifest.json`), not a signed URL; a link people can click is for the Hub owner
  and us to agree (for example a page on our server that checks the Hub user).
- No engineer names or ids, no address, no file names.
- Proposed contract entry (the lead adds it to `contracts/api/openapi.yaml`; we did not change the contract):
  `/hub/site-visits: get: security: hubLinkKey (bearer); parameters: project_number | hub_project_id; responses:
  200 SiteVisitLinks, 400 BAD_REQUEST, 404 NOT_FOUND, 429 RATE_LIMITED`.

## 4. Storage setup steps for Talha (we create nothing ourselves)

In the existing Google Cloud account (Console → Cloud Storage, or `gcloud`). Check costs with Aakash first; we don't
quote prices.

1. Create two buckets: `prostruct-site-capture-dev` and `prostruct-site-capture-prod`. Region: same as the server.
   Storage class Standard. **Uniform bucket-level access ON. Public access prevention ON.** Soft delete: leave default.
2. Create service account `site-capture-server`. Give it, on **these buckets only**: `Storage Object Creator` and
   `Storage Object Viewer`. Not Admin, nothing project-wide.
3. Create service account `psdraft-capture-reader` with `Storage Object Viewer` on the prod bucket only. Share with
   Utsav.
4. Allow the server to sign URLs: give `site-capture-server` the role `Service Account Token Creator` on itself (V4
   signing without a key file), or create a key and store it in Secret Manager (never in git).
5. Set the server's environment: `CAPTURE_BUCKET=prostruct-site-capture-dev`, `GCP_PROJECT_ID=<id>`.
6. Add a CORS rule only if a web tool ever needs it (the iPad doesn't).

## 5. Other things we need, and from whom

| Need | From | Stand-in now |
|---|---|---|
| Real site question export | Utsav | sample file `samples/site_questions_SAMPLE_v2.json` |
| AWS Bedrock access for Fable (key or role, region, model ID) | Aakash / whoever runs plancheck's AWS | Fable stand-in: no extra items |
| Hub sign-in OK (H-1); engineers are Hub CPs (H-2) | Aakash / Hub owner | dev accounts |
| Bucket (§4) | Talha | local folder storage on the server |
| Apple Developer team (TestFlight, signing) | Aakash | free personal team for device runs |
| Approval of standard checklists | Aakash + a US engineer | DRAFT lists |
| Server hosting decision (where it runs) | Aakash | runs locally / dev VM |

## 6. Turning on the real connections

Every connection below is ready in code and tested against fakes, but has **never run against the real service**.
The stand-in stays the default: nothing changes until the setting is switched. Production refuses to start while any
connection is still a stand-in (and while `contracts/standins.json` marks any as active: the lead flips those after
each check passes).

For each one: put the settings in `server/.env` (on a Mac) or the host's secret store, then run its **one check**
from `server/`. Each check refuses to run without its settings (exit 2), prints `PASSED` or `FAILED` with a plain
reason, and never prints secrets, tokens, names or addresses. Inside the server image use
`node dist/scripts/check-<name>.js` instead of `npm run check:<name>`.

### 6.1 Hub sign-in relay and project list (H-1, H-2): Aakash / Hub owner

| Setting | Value |
|---|---|
| `HUB_AUTH_MODE` | `http` (sign-in through Hub's email code) |
| `HUB_MODE` | `http` (project list, project, files from Hub) |
| `HUB_BASE_URL` | Hub backend base URL, https (without `/v1/cp`) |
| `HUB_TIMEOUT_MS` | optional, default `10000` |
| `HUB_FILE_HOSTS` | optional, default `storage.googleapis.com`: hosts Hub's file download URLs may use |
| `ENGINEER_ACCESS` | optional. `hub_cp` (default when `HUB_AUTH_MODE=http`): any Hub CP can sign in; `allow_list`: only the list below (default with the stand-in sign-in) |
| `ENGINEERS_FILE` / `ENGINEERS_JSON` | `hub_cp`: optional extra people who are not CPs (e.g. office staff; they still need a Hub account). `allow_list`: the list, required in production |
| `CHECK_HUB_ACCESS_TOKEN` | check only, optional: a Hub access token from one manual engineer sign-in |

- Stand-in now: no Hub call. Allow-listed emails sign in with the dev code; four made-up projects.
- Calls made, and only these (the client refuses anything else): `POST /v1/cp/verify`, `POST /v1/cp/otp/send`,
  `POST /v1/cp/otp/verify`, `GET /v1/cp/auth/me`, `POST /v1/cp/auth/refresh`, `GET /v1/cp/projects_v2`,
  `GET /v1/cp/all-files/:id`. Not `GET /v1/cp/project/:id` (it reads another source and can disagree with
  `projects_v2`); a project is found in `projects_v2`. `all-files` is only called for a project in the engineer's
  `projects_v2` list.
- With `hub_cp`, sign-in asks `/v1/cp/verify` for every email typed in the app that is not on the extra list, and
  re-asks on each hourly refresh. A CP whom Hub no longer calls a CP loses all sessions at their next refresh. If Hub
  is down at a refresh, the engineer keeps working.
- Check: `npm run check:hub`. Read-only: calls `auth/me` without a token (Hub must refuse it). With
  `CHECK_HUB_ACCESS_TOKEN` it also calls `auth/me` and `projects_v2` and prints only counts. It never calls
  `otp/send`, because that sends an email.

### 6.1.1 Found in Hub (for its owner; we change nothing)

Seen while reading Hub's code (read-only clone). Our server works around each one; Hub itself is unchanged.

- `GET /v1/cp/all-files/:hsObjectId` does not check that the caller is associated with the project
  (`src/controllers/cp/projectController.ts:822`): any signed-in CP with a read role can list any project's files and
  get their download URLs. Our server only asks for a project in the caller's `projects_v2` list.
- `POST /v1/cp/otp/verify` logs the submitted code in plain text (`src/controllers/cp/otpController.ts:66`,
  `provided OTP: ...`), and `/v1/cp/verify` logs every email typed at login.
- The OTP store is in process memory (`src/services/otpService.ts`, `otpStore`): codes are lost on a restart, and with
  more than one Hub instance a code sent by one is not known to another.
- `POST /v1/cp/auth/refresh` (and `otp/verify` for an "additional email" without a Contact row) can create a HubSpot
  contact through `ensureHubSpotContact` (`src/services/cp/auth.ts:35`, `src/controllers/cp/otpController.ts:100`).
  Our server only relays sign-in for emails `/v1/cp/verify` said yes to, and refreshes only tokens Hub issued.

### 6.2 Package bucket on Google Cloud Storage: Talha (after §4)

| Setting | Value |
|---|---|
| `STORAGE_MODE` | `gcs` |
| `CAPTURE_BUCKET` | `prostruct-site-capture-dev` (later `-prod`) |
| `GCP_PROJECT_ID` | the Google Cloud project ID |
| credentials | Application Default Credentials of service account `site-capture-server` (§4). On a Mac: `gcloud auth application-default login --impersonate-service-account=site-capture-server@<project>.iam.gserviceaccount.com`. Never a key file in the repo |

- Stand-in now: the folder `server/.data/bucket/`; the server signs its own upload URLs and enforces the same rules
  (Content-MD5, generation-match 0, 15 minutes).
- Real: V4 signed PUT URLs that sign `content-md5`, `content-type`, `host` and `x-goog-if-generation-match: 0`
  (an object can't be overwritten), V4 signed GET URLs, and server reads for verify/finalize (object size and MD5,
  listing, `manifest.json` written with generation-match 0).
- Check: `npm run check:gcs`. Lists at most one object (what `/ready` does), signs a PUT URL **without using it**,
  signs a GET URL for an object that doesn't exist and expects 404. Writes nothing.

### 6.3 Fable on AWS Bedrock (Q-09): Aakash

| Setting | Value |
|---|---|
| `FABLE_MODE` | `bedrock` (AWS credentials alone no longer turn it on) |
| `FABLE_MODEL_ID` | the Bedrock model ID for Claude Fable 5.2 (`bedrock-runtime`, e.g. the `us.anthropic.` profile plancheck uses) |
| `FABLE_AWS_REGION` | e.g. `us-east-2` (plancheck's default) |
| AWS credentials | an IAM role on the host (preferred), or `AWS_ACCESS_KEY_ID` + `AWS_SECRET_ACCESS_KEY`, or `AWS_PROFILE`. Needs `bedrock:InvokeModel` on that model only |
| optional | `FABLE_EFFORT` (`medium`), `FABLE_MAX_TOKENS`, `FABLE_TIMEOUT_MS`, `FABLE_PRICE_INPUT_PER_MTOK`, `FABLE_PRICE_OUTPUT_PER_MTOK`, `FABLE_PRICE_CACHE_READ_PER_MTOK` (from the AWS Bedrock price page; we don't fill prices in) |

| once per project | `FABLE_CACHE_MAX` (`2000`: projects whose Fable items are kept), `FABLE_WARMUP` (`on` / `off`: start Fable in the background when a project list is loaded), `FABLE_WARMUP_MAX` (`20`: most projects one list load may start; `0` = none), `FABLE_RETRY_AFTER_SEC` (`300`: wait after a failed call before asking again for that project) |
| project files | `FABLE_FILES` (`on`), `FABLE_FILES_MAX_PDFS` (`6`), `FABLE_FILES_MAX_PAGES` (`60`), `FABLE_FILES_MAX_IMAGES` (`12`), `FABLE_FILES_MAX_FILE_MB` (`10`), `FABLE_FILES_MAX_IMAGE_MB` (`3`), `FABLE_FILES_MAX_TOTAL_MB` (`15`), `FABLE_FILES_FETCH_SEC` (`30`). All optional; not in `render.yaml` (the defaults apply). Cost: docs/CHECKLIST.md §4a |

- Fable is called once per project and job type, then its items are reused from `state.json` until the scope, city,
  file kinds, questions, prompt or model change (`docs/ARCHITECTURE.md` §8). **Cost note:** with `FABLE_WARMUP=on` a
  project list load can start up to `FABLE_WARMUP_MAX` billed calls for projects never generated before, including
  projects the engineer never opens. Set `FABLE_WARMUP=off` to call Fable only when a project is downloaded.
- Stand-in now: no extra checklist items; the checklist says `fable.status: "standin"`.
- Check: `npm run check:fable`. Makes **one billed Bedrock call** with a made-up project through the server's own
  code, then checks the answer against our schema (this also confirms Bedrock accepts our JSON schema, still
  unconfirmed). Prints model, tokens, result and cost if prices are set. Not read-only: it's a model call, nothing
  is stored.

### 6.4 Utsav's site question export (Q-01): Utsav

| Setting | Value |
|---|---|
| `QUESTIONS_SOURCE` | `http` |
| `QUESTIONS_URL_TEMPLATE` | https URL containing `{project_number}`, answering `site_questions.json` in format `site-questions` 0.2-draft (404 = no questions for that project) |
| `QUESTIONS_BEARER_TOKEN` | optional, sent as `Authorization: Bearer ...` |
| `QUESTIONS_TIMEOUT_MS` | optional, default `15000` |

- Stand-in now: Utsav's sample file for project `0000000001`, nothing for other projects.
- Real: one GET per checklist build. No redirects, at most 2 MB, other format versions refused (never guessed).
- Check: `npm run check:questions -- <project number>`. One GET for that project, then the same format check the
  server runs. Read-only.

### 6.5 Alerts: Slack (Talha, 19 Dec 2026: Slack only, no email)

The same way as the Hub's Slack messages: a Slack bot posts into a channel.

| Setting | Value |
|---|---|
| `SLACK_BOT_TOKEN` | the Hub's bot token (`xoxb-...`, the Hub's `SLACK_BOT_TOKEN` on its Render service). A secret: only in the host's settings |
| `SLACK_CHANNEL_ID` | the alerts channel's ID (`C...`): Slack → the channel → its name → **About** → Channel ID at the bottom |
| `SLACK_WEBHOOK_URL` | instead of the two above, a Slack incoming webhook (optional) |

- Setting them switches `ALERT_MODE` to `slack`.
- **Invite the bot to the channel** (in the channel: `/invite @<the Hub's bot name>`), or Slack answers `not_in_channel`.
- Real: one Slack message per alert (same dedupe and hourly digest as email): visit ID, project number, error code,
  reason. Never an address, name or photo. If Slack refuses or can't be reached, the alert is logged as
  `monitor.alert_failed` with Slack's error (e.g. `slack_not_in_channel`).
- Code: `server/src/monitor/slack.ts`; tests: `server/test/slack.test.ts`.

### 6.5.1 Alert emails (not used; kept as an option)

Any mail service that offers SMTP works (Google Workspace, Microsoft 365, Amazon SES, Postmark, SendGrid, ...). We
don't pick one or quote prices.

| Setting | Value |
|---|---|
| `ALERT_MODE` | `smtp` |
| `SMTP_HOST` | the provider's SMTP host |
| `SMTP_PORT` | `587` (STARTTLS, default) or `465` with `SMTP_SECURE=true` |
| `SMTP_SECURE` | `false` (default: STARTTLS is then **required**) or `true` |
| `SMTP_USER`, `SMTP_PASSWORD` | the SMTP sign-in (set both or neither) |
| `ALERT_EMAIL_FROM` | sender address the provider allows |
| `ALERT_EMAIL_TO` | Talha's address; several comma-separated |

- Stand-in now: each alert is a `monitor.alert_sent` log line.
- Real: one plain-text email per alert (same dedupe and hourly digest as now). The email holds ids and codes only:
  visit ID, project number, error code, reason. If sending fails, the alert is logged as `monitor.alert_failed`
  with the same fields.
- Check: `npm run check:email`. Connects, starts TLS, signs in and hangs up. **Sends no email.**

### 6.6 After all checks pass

1. Lead marks the stand-ins inactive in `contracts/standins.json` (lead-owned), regenerates the Swift file and
   runs `make test`.
2. Deploy per `docs/DEPLOY.md`; `/ready` must answer 200.
