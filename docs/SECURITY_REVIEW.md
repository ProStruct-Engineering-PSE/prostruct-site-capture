# Security review

## Server

Review of `server/` (B6, 2026-12-16), on top of the R-02 attack tests (`server/test/review-attacks.test.ts`). Every
fix started with a test that failed before it. Tests are in `server/test/security-review.test.ts` (SR) and
`server/test/connections.test.ts` (CN); names below are the test names.

### Found and fixed

| # | What | Risk | Fix | Test |
|---|---|---|---|---|
| S-1 | A package path such as `__proto__` reached `Object.prototype` through the visit's file table: `verify`, `upload-urls` and an app log `upload.file_failed` all looked paths up in plain objects | **High.** Any signed-in engineer could set `state`, `failures` and other fields on every object in the server process until it restarted | Reserved object names refused as paths; every lookup by path uses own properties only (`own()` in `visits/manifest.ts`) | SR "verify with paths like __proto__ ...", "upload-urls refuses __proto__-like paths ...", "an app log upload.file_failed with path __proto__ ..." |
| S-2 | `code/verify` answered `AUTH_NOT_ALLOWED` for unknown emails and `AUTH_CODE_INVALID` for engineers | Medium. Anyone could test which emails are engineers (a phishing list) | Unknown emails get `AUTH_CODE_INVALID`, the same as a wrong code; the log still records `not_on_allow_list` | SR "code/verify does not reveal whether an email is on the allow-list" |
| S-3 | Codes guessed for unknown emails did not count toward the per-email limit | Low. Made S-2 cheaper | They count like wrong codes (10 per 15 min) | SR "guessing codes for an unknown email counts ..." |
| S-4 | `code/send` waited for Hub only for allow-listed emails | Low. Response time showed allow-list membership | The Hub call is not awaited; the answer is always an immediate 202 | SR "code/send answers before Hub does ..." |
| S-5 | `trust proxy` was `loopback`: a client on the same machine (or behind a local proxy) could set `X-Forwarded-For` and pick a fresh rate-limit bucket per request. Behind a cloud load balancer, every client would share one bucket | Medium. Sign-in rate limits bypassed, or everyone locked out together | New setting `TRUST_PROXY`, off by default; set it to the number of proxy hops when deployed (`docs/DEPLOY.md`) | SR "a spoofed X-Forwarded-For does not reset the per-address sign-in limit ...", "TRUST_PROXY setting ..." |
| S-6 | JSON bodies up to 5 MB were parsed before the session check, for anyone; sign-in routes took 5 MB too | Medium. Cheap CPU/memory load without an account | Session checked first, then the body; sign-in bodies capped at 16 KB | SR "unauthenticated requests are refused before their body is parsed", "sign-in endpoints take at most 16 KB of JSON" |
| S-7 | No rate limit on the signed-in API (`upload-urls`, `verify`, `finalize`, `logs`, `projects`) | Medium. A leaked or buggy session could flood storage calls, Hub and the logs | Per-engineer limit `API_RATE_LIMIT_PER_MIN` (default 600), new code `RATE_LIMITED` (429, retry auto) | SR "the signed-in API is rate limited per engineer ..." |
| S-8 | The in-memory rate limiter never forgot keys | Low. Random emails or addresses grew memory without bound | Idle keys are dropped once the limiter holds over 1000 | SR "the rate limiter forgets idle keys ..." |
| S-9 | A malformed `%` encoding in a URL gave 500 `SERVER_ERROR` (and counted toward the server-error alert) | Low. Noise; easy false alerts | Express's own 4xx errors map to `BAD_REQUEST` | SR "a malformed %-encoding in the URL is BAD_REQUEST ..." |
| S-10 | Responses with tokens and signed URLs had no `Cache-Control`; no `nosniff` | Low. A caching proxy could keep a session | `Cache-Control: no-store` and `X-Content-Type-Options: nosniff` on every response | SR "sign-in responses are never cached ..." |
| S-11 | A 121-255+ character name in a path reached the disk (local bucket: 500); `verify` accepted paths of any length and wrote one log line per unknown path (1000 per request) | Low. Errors and log flooding | Names capped at 120 characters; `verify` paths capped at 300; unknown paths logged as one summary line | SR "a path segment longer than 120 characters is refused ...", "verify refuses over-long paths ..." |
| S-12 | `SIGNED_URL_TTL_SEC` had no upper bound (GCS allows 7 days) | Low. A typo could make week-long upload URLs | Allowed 60-3600 seconds | SR "SIGNED_URL_TTL_SEC is limited to 60..3600 seconds" |
| S-13 | Our server fetched whatever `downloadUrl` Hub's file list contained, following redirects | Medium. If Hub data were wrong or tampered with, our server would call internal addresses (cloud metadata) | Only `https` URLs on `HUB_FILE_HOSTS` (default `storage.googleapis.com`), no credentials in the URL, no redirects | CN "Hub: a project file URL outside HUB_FILE_HOSTS (or not https) is never fetched" |
| S-14 | The Hub client could call any Hub path | Low today. A future coding mistake could write to Hub | Fixed allow-list of 7 endpoints (4 sign-in, 3 reads); anything else throws before a request | CN "Hub: only the allow-listed endpoints can be called ..." |
| S-15 | The GCS adapter trusted object names from its callers | Low (callers validate). Defence in depth | Names checked again in the adapter (characters, no `.`/`..`, no empty segments, 1024 max) | CN "GCS: V4 signed GET ..." |
| S-16 | Fable turned on whenever AWS credentials were in the environment (an instance role on an AWS host would do it) | Medium. Project scope text sent to Bedrock without an explicit decision | Only `FABLE_MODE=bedrock` turns Fable on | CN "Fable: FABLE_MODE decides, not the presence of AWS credentials ..." |
| S-17 | A broken `ENGINEERS_JSON` printed Node's JSON error, which quotes the start of the input (an email) | Low. An email in the host's start-up log | Only "not valid JSON" is reported; all start-up messages name settings, never values | SR "a broken ENGINEERS_JSON is reported without echoing its content ..." |
| S-18 | The question export client followed redirects and read answers of any size | Low | No redirects, 2 MB cap, timeout setting | CN "question export (QUESTIONS_SOURCE=http) against a fake server ..." |

### Checked, no change needed

- **Refresh reuse:** a used refresh token revokes its whole family, also when replayed concurrently (R-02 tests).
  Refresh tokens are 32 random bytes, stored hashed.
- **Access tokens:** HS256 only, signature, type and expiry checked; refused once the family is revoked or the
  engineer leaves the allow-list.
- **Other engineers' visits:** every visit call checks the owner (`VISIT_WRONG_ENGINEER`); visits only on projects the
  engineer can see in Hub.
- **Signed URL scope:** an upload URL covers one object, its content type, its MD5 and generation-match 0, for 15
  minutes. A read URL (local stand-in) is a different signature and can't be used to write.
- **Path handling:** traversal, absolute paths, `%2e%2e`, NUL, backslashes, full-width letters and `manifest.json`
  are refused (R-02 list), now plus reserved names and long names.
- **Logs:** the scrubber drops tokens, codes, emails, phones, addresses and GPS by field name and by pattern;
  alert emails carry ids and codes only; mail server errors are logged as an error code only.
- **Error messages:** responses carry the contract's user message and a request ID, never internal detail.
  `/ready` says "unavailable", not why.

### Open (not fixed, by design or for later)

- Rate limits and the "projects this engineer has seen" cache are in memory: they reset on restart and assume one
  instance (`docs/DEPLOY.md`). An engineer removed from a Hub project can still register a visit on it until the
  server restarts.
- A signed project-file download URL (`/v1/_files/...`) stays usable for its 15 minutes after sign-out (it does check
  the allow-list).
- Slow-request limits (headers/body timeouts) are left to the proxy in front; Node's defaults apply otherwise.
- The `hub_auth` stand-in uses one code for all dev engineers that never expires. Dev only: production refuses to
  start with it.
- Hub's own code expiry and attempt limits are unknown to us (part of request H-1).
