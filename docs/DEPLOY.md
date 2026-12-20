# Deploying the server

Nothing is deployed yet. Where it runs is still Aakash's decision (`docs/HANDOFF.md` §5). This page covers what any
host needs. Terms: an **image** is a packaged copy of the server that a host runs as a **container**; a **probe** is
a URL the host calls to see whether the container is alive or ready.

## 1. Build the image

From the repository root (the server reads `contracts/` and `shared/` at run time, so the build starts there):

```bash
docker build -f server/Dockerfile -t site-capture-server:$(git rev-parse --short HEAD) .
```

The `Dockerfile` has three stages: compile TypeScript, install production dependencies only (`npm ci --omit=dev`),
then a small Node 22 runtime image that runs as the non-root `node` user. `.dockerignore` (repository root) sends only
the files the image needs; `.env` files, keys and `node_modules` never go in. No settings or secrets are baked in.

Tag every image with the git commit. Never reuse a tag.

Not checked yet: the image was never built in this environment (no Docker daemon). The same file layout was run
locally with production dependencies only, and `/health`, `/ready` and the production refusal worked.

## 2. Run it

```bash
docker run --rm -p 8080:8080 --env-file /secure/place/site-capture.env \
  -v site-capture-data:/data site-capture-server:<commit>
```

- The container listens on `0.0.0.0:8080`. Put HTTPS in front of it: a load balancer or reverse proxy. Then set
  `TRUST_PROXY=1` (or the number of proxies in front) so rate limits see the real client address.
- **State lives in `/data/state.json`** (visits, sessions, refresh tokens, alert history, stored Fable items). Mount a persistent volume
  there and run **one instance only**: the JSON file store is not shared between instances. Hosts that throw away the
  disk on every start (for example Cloud Run without a volume) lose sessions and upload tracking. Packages
  themselves are safe in the bucket either way.
- Production mode is the default (`NODE_ENV=production` in the image). The server then refuses to start while any
  setting is missing or invalid, or any stand-in is active. It prints one plain message that lists **every**
  problem by setting name, never the values, for example:

  ```
  server failed to start: the server cannot start (production mode). Fix these settings:
    - SESSION_SECRET is required in production (32+ random characters, from the secret store)
    - STORAGE_MODE is local (STAND-IN storage_bucket): set STORAGE_MODE=gcs and CAPTURE_BUCKET
    - contracts/standins.json still marks stand-ins active: ... (the lead switches them off ...)
  ```

  The last line stays until the lead marks the stand-ins inactive in `contracts/standins.json` (lead-owned). That
  includes `apple_team` and `standard_checklist_approval`, which are not server settings.

## 3. Settings

All settings come from the environment. Keep secrets (`SESSION_SECRET`, `SMTP_PASSWORD`, `QUESTIONS_BEARER_TOKEN`,
AWS keys if no role is used) in the host's secret store, never in git or in the image.

| Group | Settings | Notes |
|---|---|---|
| Basics | `NODE_ENV=production`, `PUBLIC_BASE_URL` (https), `SESSION_SECRET` (32+ chars) | `HOST`/`PORT` are already set in the image |
| Who signs in | `ENGINEER_ACCESS` (default `hub_cp` with the real Hub: any Hub CP), optional `ENGINEERS_FILE` or `ENGINEERS_JSON` | The list is required only with `ENGINEER_ACCESS=allow_list`; `docs/HANDOFF.md` §6.1 |
| Proxy | `TRUST_PROXY` | `false` (default) or the number of proxies in front (1-9) |
| Limits | `API_RATE_LIMIT_PER_MIN` (600), `MAX_FILE_BYTES` (1 GiB), `SIGNED_URL_TTL_SEC` (900, allowed 60-3600) | |
| v2 resumable uploads | `MAX_RESUMABLE_FILE_BYTES` (4 GiB, largest file sent in chunks), `RESUMABLE_CHUNK_BYTES` (16 MiB; a multiple of 262144), `RESUMABLE_SESSION_TTL_SEC` (518400 = 6 days, allowed 3600-604800) | Files over 32 MiB (video, big meshes) use resumable sessions. Defaults are fine; start-up refuses a chunk size that is not a multiple of 256 KiB |
| Hub | `HUB_AUTH_MODE=http`, `HUB_MODE=http`, `HUB_BASE_URL` (https), `HUB_FILE_HOSTS` | `docs/HANDOFF.md` §6.1 |
| Storage | `STORAGE_MODE=gcs`, `CAPTURE_BUCKET`, `GCP_PROJECT_ID` | §6.2; credentials from the service account |
| Fable | `FABLE_MODE=bedrock`, `FABLE_MODEL_ID`, `FABLE_AWS_REGION`, AWS credentials | §6.3 |
| Questions | `QUESTIONS_SOURCE=http`, `QUESTIONS_URL_TEMPLATE` (https), `QUESTIONS_BEARER_TOKEN` | §6.4 |
| Alerts | `SLACK_WEBHOOK_URL` (Slack, the choice); or `ALERT_MODE=smtp`, `SMTP_HOST`, `SMTP_PORT`, `SMTP_SECURE`, `SMTP_USER`, `SMTP_PASSWORD`, `ALERT_EMAIL_FROM`, `ALERT_EMAIL_TO` | §6.5 |
| Google sign-in (optional) | `GOOGLE_IOS_CLIENT_ID`, `FIREBASE_WEB_API_KEY` | `docs/GOOGLE_SIGNIN.md`; email code only when empty |
| Analytics (optional) | `POSTHOG_API_KEY` (PostHog project key), `POSTHOG_HOST` (default `https://us.i.posthog.com`) | `docs/ANALYTICS.md`; off when the key is empty |

Full list with defaults: `server/README.md` and `server/.env.example`. Before the first deploy, run each connection
check (`docs/HANDOFF.md` §6) with the same settings. Inside the image, the checks run with
`node dist/scripts/check-<name>.js` (for example
`docker run --rm --env-file ... site-capture-server:<commit> node dist/scripts/check-gcs.js`).

## 4. Health checks

| URL | Use as | Answers |
|---|---|---|
| `GET /health` (also `/v1/health`) | liveness probe | `200 {"ok":true,"version",...}` while the process serves requests. Restart the container if it fails |
| `GET /ready` (also `/v1/ready`) | readiness probe | `200` when settings loaded and storage answers its cheap check (GCS: list at most one object, cached 10 s); `503` with `"storage":"unavailable"` otherwise. Also reports `storage_mode` and `standins_active`. Send no traffic while 503 |

Neither needs a session. The image also has a Docker `HEALTHCHECK` on `/health`.

## 5. Logs

One JSON object per line on **stdout** (`docs/OBSERVABILITY.md`). Start-up failures go to **stderr** as plain
text. Let the host collect stdout and stderr (Cloud Logging, CloudWatch, `docker logs`); the server writes no log
files. Logs carry visit IDs, project numbers, engineer IDs and error codes, never addresses, GPS, emails, tokens or
transcripts. Search by `visit_id` or `request_id` (every error response includes the request ID).

## 6. Roll back

1. Find the previous good image tag (the commit before the bad one).
2. Run that tag with the same settings and the same `/data` volume. The state file format has not changed in v1,
   so an older server reads it.
3. Check `/ready`, then watch the logs for `server.error` lines.

Packages already in the bucket are never touched by a rollback: objects are written once (generation-match 0) and
never overwritten. Before rolling back across a release that changes `state.json`, copy `/data/state.json` first.
