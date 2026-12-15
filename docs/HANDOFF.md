# Hand-off

## 1. What we deliver to Utsav

| Item | Where |
|---|---|
| Complete packages in our bucket at `<project number>/<visit id>/`, `manifest.json` last | GCS bucket (see §4) |
| Schema doc v0.1 (DRAFT) + JSON schemas | `docs/PACKAGE_SCHEMA.md`, `contracts/package-schema/v0.1/` |
| Validator, Python 3.10+, standard library only | `tools/validator/validate_package.py <folder>` (exit 0 = valid) |
| Made-up sample packages: a remodel, and a correction that replaces it | `samples/packages/` |
| `site_answers.json` in Utsav's 0.2-draft format in every package | each package |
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

## 3. Requests to Hub (read-only use; nothing changes in Hub without its owner)

| # | Request | Why | Our fallback until then |
|---|---|---|---|
| H-1 | OK to call `POST /v1/cp/otp/send`, `/v1/cp/otp/verify`, `GET /v1/cp/auth/me` and `POST /v1/cp/auth/refresh` from our server for allow-listed engineers | App sign-in without Firebase SDK | STAND-IN dev accounts on our server |
| H-2 | Confirm which Hub role/`cpTypes` site-visit engineers have, so `projects_v2` lists their projects | Project list | STAND-IN project list with made-up projects |
| H-3 | A field that says the job type (ADU / garage conversion / addition / remodel) | Pick the standard checklist | Map from `service_type` text; engineer confirms on the iPad |
| H-4 | Confirm `GET /v1/cp/all-files/:hsObjectId` returns download URLs for drawings and permits | Offline drawings | Engineer can start without drawings; flagged on screen |
| H-5 | Later: a way to show "capture package uploaded" on the Hub project | Spec "link back" | `hub_project_link` in the manifest + our server's visit list |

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
| Hub sign-in OK (H-1) and engineer accounts | Aakash / Hub owner | dev accounts |
| Bucket (§4) | Talha | local folder storage on the server |
| Apple Developer team (TestFlight, signing) | Aakash | free personal team for device runs |
| Approval of standard checklists | Aakash + a US engineer | DRAFT lists |
| Server hosting decision (where it runs) | Aakash | runs locally / dev VM |
