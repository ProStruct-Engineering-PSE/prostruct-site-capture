# Observability

## 1. One visit ID end to end

The visit ID (`V20261218-K7Q2M9XA`) is made on the iPad when the visit starts and is in: every app log line, the
`X-Visit-Id` header on every server call, every server log line, the storage path, the manifest, and every alert. With
the project number it is the only identifier logs carry. Each server request also gets a `request_id`, returned in
error responses so the engineer can quote it.

## 2. Structured logs, fixed event names

One JSON object per line: `ts`, `level`, `event`, `visit_id`, `project_number`, `request_id`, `engineer_id`,
`app_version`, `code` (error code if any), plus event fields. Event names are fixed in `contracts/log-events.json`
(e.g. `upload.file_failed`, `checklist.fable_failed`). A test fails if code uses a name not in that file.

**Never logged:** secrets, tokens, sign-in codes, transcripts, photo bytes or file names from Hub, exact addresses, GPS,
client names, phones, emails. Both the app and the server run a scrubber before writing: it drops fields named in a
deny list (`address`, `gps`, `lat`, `lon`, `transcript`, `token`, `email`, `phone`, `url`, ...; camelCase names are
split, so `deviceLat` counts) and masks web addresses, `key=secret` text, drawing file names, tokens, email, phone,
address and GPS patterns in strings. The two scrubbers have the same rules: both run the cases in
`shared/logging/scrub-cases.json`.

## 3. App logs offline

App logs go to a ring buffer on disk (`Logs/`, max 5 MB, oldest dropped first, drop counted). They're sent to
`POST /v1/logs` in batches when online, and deleted once accepted. Levels `info` and up are kept; `debug` only in
Debug builds.

## 4. Crash reporting

Apple's MetricKit (`MXCrashDiagnostic`, Apple framework, no third party): crash reports arrive at the next launch and
are sent as log event `app.crash_report` (stack only, scrubbed). The visit journal (`docs/OFFLINE_AND_UPLOAD.md`)
makes crashes recoverable; `store.recovered_after_crash` counts them.

## 5. Error codes

All codes in `contracts/errors.json` with: `http` status, `user_message` (what the engineer sees, plain English),
`retry` (`auto`, `user`, `never`), `alert` (`none`, `talha`, `talha+utsav`). Examples:

| Code | User message | Retry | Alert |
|---|---|---|---|
| `AUTH_SESSION_EXPIRED` | "Sign in again to upload. Your visits are safe on this iPad." | user | none |
| `UPLOAD_URL_EXPIRED` | (none, handled silently) | auto | none |
| `UPLOAD_CHECKSUM_MISMATCH` | "A file didn't arrive intact. Retrying." | auto | talha after 3 |
| `PACKAGE_INVALID` | "This visit can't be sent: <reason>. Contact Talha." | never | talha |
| `MANIFEST_EXISTS` | (none: the package is already complete) | never | none |
| `HUB_UNAVAILABLE` | "Design Hub isn't answering. Try again later." | auto | talha after 15 min |
| `FABLE_FAILED` | "Extra checklist items from Fable are missing." | user | talha after 3/h |
| `STORAGE_LOW` | "Less than 1 GB free. Free up space before more photos." | user | none |

## 6. Upload tracking and stuck visits

The server keeps a row per visit and per file (state, attempts, last error, timestamps). A sweep every 10 minutes
flags a visit as **stuck** when: registered but no file progress for 6 hours; all files verified but not finalized
for 1 hour; or the same file failed 10 times. The app also reports its queue (`upload.queue_status`) when online, so
a visit that never reached the server but sits on an iPad for more than 48 hours is visible too. A queue report
counts only from the engineer who owns the visit; for visits the server has never seen, at most 20 per engineer are
kept.

## 7. Fable usage

Per call, logged as `checklist.fable_call`: model ID, input tokens, output tokens, cache read tokens, latency,
`stop_reason`, result (`ok`, `refusal`, `invalid_json`, `schema_invalid`, `timeout`, `error`), and cost in USD
computed from **configured** per-token prices (`FABLE_PRICE_INPUT_PER_MTOK`, `FABLE_PRICE_OUTPUT_PER_MTOK`, set
from the AWS Bedrock price page). No prompt or output text is logged.

Fable is called once per project, then its items are reused (`docs/ARCHITECTURE.md` §8), so there is one
`checklist.fable_call` line per generation, not per download. `checklist.built` has `fable_from`: `cache` (reused),
`call` (generated for this request) or `joined` (shared another request's call). `checklist.fable_failed` with
`reason: "backoff"` means no call was made (a failure less than 5 minutes ago); `warmup: true` marks a failure of the
background warm-up started by a project list load.

## 8. Alerts without noise

- Alerts go to one channel: email to Talha (`ALERT_MODE=smtp`, `docs/HANDOFF.md` §6.5; a log line while the
  `alert_email` stand-in is on). A failed send is logged as `monitor.alert_failed` with the alert's fields.
- Dedupe: one alert per (code, visit) per 24 hours; grouped digest if more than 5 in an hour.
- Only alert on things a person must act on: package invalid, stuck visit, Fable failing repeatedly, Hub down for
  15+ min, checksum mismatches repeating. Expired URLs, single retries and offline periods never alert.

## 9. Metrics

Visits started / sealed / uploaded per day; time from seal to uploaded; files retried; stuck visits; checklist items
closed with a reason (by item: tells us what engineers can't reach); Fable calls, failures, tokens and cost per
project; app crashes per 100 visits; visit duration (target under 45 min).
