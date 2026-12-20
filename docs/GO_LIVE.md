# Going live

What is left before engineers use Site Capture for real visits, in order. Owner: Talha (19 Dec 2026: he does what was
listed for Aakash). The release build refuses to start while any stand-in in `contracts/standins.json` is on; the last
step switches them off.

| # | Step | Who | Needs |
|---|---|---|---|
| 1 | Server on Render | Talha | Render account, paid Starter plan |
| 2 | Photo and scan storage (Google Cloud) | Talha (Claude can click through the console) | Google Cloud access to `pse-affiliate-dashboard` |
| 3 | AI checklist items (Fable on AWS Bedrock) | Talha | AWS console access (the account PlanCheck uses) |
| 4 | Slack alerts | Talha | A Slack channel |
| 5 | Office questions per project | Utsav | His export URL |
| 6 | Standard checklists approved | Talha + one US engineer | The review sheet |
| 7 | Stand-ins off, release build, TestFlight | Claude | 1-6 done |
| 8 | Round 3 (visit types, pins, framing on the plan) tested on the phone and merged | Talha, then Claude | `docs/DEVICE_TEST.md`, round 3 sections |
| 9 | Plan generator hand-off agreed | Utsav | `docs/PLANGEN_HANDOFF_PROPOSAL.md` |

## 1. Server on Render (about 15 minutes)

1. GitHub → `talhaf2/prostruct-site-capture` → Settings → General → Danger zone → **Change visibility → Private**.
2. Render → **New → Blueprint** → connect GitHub → pick the repository. Render reads `render.yaml` (branch
   `main`, Starter plan, Oregon, 5 GB disk). When it asks for values:
   - `GOOGLE_IOS_CLIENT_ID`: the same value as in `server/.env` on the Mac (not secret)
   - `FIREBASE_WEB_API_KEY`: the same value as in `server/.env` on the Mac
   - `SLACK_BOT_TOKEN`, `SLACK_CHANNEL_ID`: step 4 (can be added later)
   - `POSTHOG_API_KEY`: optional
3. **Apply**. When the service is green, open `https://<service>.onrender.com/ready`: it answers `ok`.
4. Send Claude the address: it goes into the app (`SC_DEV_SERVER_URL` for test builds; the release address for TestFlight).

## 2. Photo and scan storage (Google Cloud)

Project: `pse-affiliate-dashboard` (Pse Pro Hub). Same setup as `docs/HANDOFF.md` section 4.

1. Cloud Storage → **Create bucket** `prostruct-site-capture-prod`: region `us-west1` (near Render Oregon), Standard,
   **Uniform access on, Public access prevention on**.
2. IAM → Service accounts → **Create** `site-capture-server`. On the bucket only (bucket → Permissions → Grant access):
   `Storage Object Creator` and `Storage Object Viewer`. Nothing project-wide.
3. That service account → Keys → **Add key → JSON**. The file downloads. **Talha only**: never in chat, email or git.
4. Render → the service → Environment → **Secret Files** → add `gcs-key.json` with the file's contents. Then set:
   `STORAGE_MODE=gcs`, `CAPTURE_BUCKET=prostruct-site-capture-prod`, `GCP_PROJECT_ID=pse-affiliate-dashboard`,
   `GOOGLE_APPLICATION_CREDENTIALS=/etc/secrets/gcs-key.json`.
5. Later, for Utsav: service account `psdraft-capture-reader` with `Storage Object Viewer` on the bucket only.

## 3. AI checklist items: Fable on AWS Bedrock

PlanCheck already calls Fable here: model `us.anthropic.claude-fable-5-2`, region `us-east-2`.

1. AWS console → IAM → Users → **Create user** `site-capture-fable` (no console access).
2. Add an inline policy (replace `<ACCOUNT_ID>`):

```json
{
  "Version": "2012-10-17",
  "Statement": [{
    "Effect": "Allow",
    "Action": ["bedrock:InvokeModel", "bedrock:InvokeModelWithResponseStream"],
    "Resource": [
      "arn:aws:bedrock:*:<ACCOUNT_ID>:inference-profile/us.anthropic.claude-fable-5-2*",
      "arn:aws:bedrock:*::foundation-model/anthropic.claude-fable-5-2*"
    ]
  }]
}
```

3. The user → Security credentials → **Create access key** (application outside AWS). Copy both values.
4. Render → Environment: `FABLE_MODE=bedrock`, `FABLE_MODEL_ID=us.anthropic.claude-fable-5-2`,
   `FABLE_AWS_REGION=us-east-2`, `AWS_ACCESS_KEY_ID`, `AWS_SECRET_ACCESS_KEY`.

## 4. Slack alerts (the same setup as the Hub)

1. In Slack, make or pick the alerts channel (e.g. `#site-capture-alerts`) and invite the Hub's bot:
   `/invite @<the Hub's bot>`.
2. Channel name → **About** → copy the **Channel ID** (`C...`).
3. Render: `SLACK_CHANNEL_ID` = that ID, `SLACK_BOT_TOKEN` = the Hub's bot token (copy it from the Hub's Render
   service → Environment → `SLACK_BOT_TOKEN`). Details: `docs/HANDOFF.md` 6.5.

## 5. Office questions (Utsav)

Message to send him (Talha's words to change as he likes):

> Hi Utsav, Site Capture is close to going live. Two things from your side:
> 1. The site-question export: a URL with `{project_number}` in it that answers `site_questions.json` in your
>    `site-questions` 0.2-draft format (404 when a project has none). If it needs a token, send it separately.
> 2. Reading the packages: they land in the bucket `prostruct-site-capture-prod` at `<project number>/<visit id>/`,
>    `manifest.json` last. I'll give you a read-only service account. The format and a validator are in the repo
>    (`docs/PACKAGE_SCHEMA.md`, `tools/validator/`).

Then Render: `QUESTIONS_SOURCE=http`, `QUESTIONS_URL_TEMPLATE=<his URL>`, and `QUESTIONS_BEARER_TOKEN` if any.

## 6. Standard checklists approved

Review sheet: https://claude.ai/artifact/55hA8yVBJDtG31e3b6VeCT (share it with the engineer). Each item: Approve, Change
or Remove, with a comment. Claude then updates `shared/checklists/standard-v0.1.json` and marks it approved.

**Round 3 added 5 items and changed 5** (now 34 standard items plus the job-type extras). They are not on the review
sheet above yet: the engineer reviews them in `docs/CHECKLIST.md` section 8 (13 rows, one per new or changed value,
with an approve column). Also to decide there: which items a "Check existing drawings" visit needs (Q-MODE-5, Q-PIN-6).

## 7. Last step (Claude)

1. Mark the stand-ins off in `contracts/standins.json`, regenerate, `make test`.
2. Render: `NODE_ENV=production`. The server refuses to start if anything is still a stand-in, and says which.
3. Put the Render address into the release build; `make expo-production` → TestFlight.
4. One real visit end to end, and Utsav reads the package.

## 8. Round 3 on the phone (Talha)

Round 3 was merged into `claude/site-capture-v1` and `main` on 20 Dec 2026 (Talha's yes), and Render deploys `main`,
so the server on Render has the round 3 schema. The text below explains why the order mattered. Round 3 adds no endpoint to the server's API, and the server stores the new optional package files
(`framing_plan.json`, `drawing_pins.json`) like any other file. But the server checks every manifest against the
manifest schema of the branch it runs, and only the round 3 branch knows the new optional field `visit_mode`, which
the round 3 app writes in every visit. So **a server running the v1 branch (Render today) refuses every round 3
visit when it is finalized** (error `PACKAGE_INVALID`), and it serves the checklist without the round 3 items. Test
round 3 against the dev server on the Mac, started from the round 3 checkout (`docs/DEVICE_TEST.md` section D). Order:

1. Build the app from `claude/site-capture-round3` and run the round 3 sections of `docs/DEVICE_TEST.md`, with the
   dev server from the same checkout.
2. Report what fails; Claude fixes it on the same branch.
3. When it passes, the branch is merged into the v1 work (one pull request, opened only when Talha asks). Render then
   deploys the server with the round 3 schema; until that deploy is live, do not use a round 3 app against Render.

### Deploy order (decided by Talha, D-R3-6): server first, then the app

1. **First** deploy the round 3 server (Render, after the merge into v1) and check it is live.
2. **Only then** give anyone a round 3 app build (TestFlight or Expo).

Why: the v1 server refuses every package that has `visit_mode` in its manifest (`PACKAGE_INVALID`), and the round 3
app writes `visit_mode` in every visit. A round 3 app against a v1 server can't finish a single visit. The other way
round is safe: the round 3 server accepts packages from the v1 app (checked on all six sample packages). Never roll
the server back to v1 while round 3 apps are in use.

## 9. Plan generator hand-off (Utsav)

Send Utsav `docs/PLANGEN_HANDOFF_PROPOSAL.md` (one page) with the sample folders `samples/plangen_export/` and
`samples/sheets/`. Until he answers, the export and the draft sheets are drafts: useful to look at, not wired into
anything. Going live for visits (steps 1 to 7) does not wait for this.
