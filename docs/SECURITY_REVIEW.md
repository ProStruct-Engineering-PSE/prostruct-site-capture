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
| S-14 | The Hub client could call any Hub path | Low today. A future coding mistake could write to Hub | Fixed allow-list of 7 endpoints (5 sign-in incl. the `/v1/cp/verify` CP check, 2 reads; since 2026-12-17 `project/:id` is no longer called); anything else throws before a request | CN "Hub: only the allow-listed endpoints can be called ..." |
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

## App

Review of the iOS app (`ios/App`) and CaptureKit (B6 app half, 2026-12-16). Every fix started with a test that failed
before it. Tests are in `ios/Packages/CaptureKit/Tests/CaptureCoreTests/AppSecurityReviewTests.swift` (CC) and
`ios/Packages/CaptureKit/Tests/VisitFlowTests/AppSecurityReviewFlowTests.swift` (VF); names below are the test names.
App code (`ios/App`) does not compile on Linux: the app-side wiring of each fix is small and listed under "App files".
A "policy" below is `TransportPolicy` (CaptureCore): Release allows `https` only; Debug also allows plain `http` for
the dev server on Talha's Mac.

### Found and fixed

| # | What | Risk | Fix | Test |
|---|---|---|---|---|
| AS-1 | The app log scrubber let through web addresses (a signed upload or download URL keeps its signature in the query), `token=...` / `sig=...` text, file names of client drawings ("Smith_Residence_Permit_Set.pdf"), and fields named `url`, `signature`, `filename`, `label` | Medium. Nothing logs these today, but one careless log line would put a working signed URL or a client name on disk and on our server | Any `http(s)://`, `gs://`, `file://` address becomes `[url]`; `key=value` secrets become `key=[secret]`; document and image file names become `[file]` (our own `IMG_001`, `NOTE_001` and folder paths stay); those field names are dropped | CC `testAS1_signedURLsAreMaskedInLogText`, `testAS1_urlAndSignatureFieldsAreDropped`, `testAS1_clientDrawingFileNamesAreMasked` |
| AS-2 | `RelativePath.validate` (CaptureCore, package paths) refused only `/`-absolute paths and `.`/`..`: it took NUL (the disk call stops at NUL and writes a different file), backslashes, spaces, full-width letters, `manifest.json`, `files/.tmp/...` and names of any length, all of which the server refuses (the upload would then block for good). The assembler copied whatever path the draft named: a `../../engineer.json` photo path (corrupted journal or an old app's bug) copied a file from outside the visit into the package | Low. Only local data names these paths | Same rule as the server's `packagePathProblem`: `A-Z a-z 0-9 _ - . /`, 300 characters, names up to 120, no empty/`.`/`..`/`.tmp` names, never `manifest.json`. `PackageChecker` reports any invalid file path in the draft (sealing is refused) and the assembler checks every path again | CC `testAS2_relativePathRefusesWhatTheServerRefuses`, `testAS2_aDraftPathThatLeavesTheVisitFolderIsNeverPackaged` |
| AS-3 | Release builds had the dev server `http://192.168.1.10:8080/v1` as their built-in address, and the Info.plist ATS exception `NSAllowsLocalNetworking` applies to Release too. The API client and both upload transports sent to any URL, plain `http` included | Medium. A Release build on a shop Wi-Fi would send the email, sign-in code and session token unencrypted | `HTTPServerAPI` / `HTTPUploadTransport` / `BackgroundUploadTransport` take a policy and refuse anything else before a byte is sent (no token either). The app passes `.debug` only in Debug builds. Release's built-in address is `https://invalid.invalid/v1` until our server has a public https address (Release is blocked by stand-ins anyway) | CC `testAS3_transportPolicyRefusesPlainHTTPInRelease`, `testAS3_uploadTransportRefusesAPlainHTTPTargetInRelease`, `testAS3_apiClientRefusesAPlainHTTPServerInRelease` |
| AS-4 | The foreground URLSession followed redirects | Low. Our server never redirects; a redirect would send the request (and on some systems its `Authorization` header) elsewhere | `URLSessionHTTPClient`'s session is ephemeral and refuses every redirect (`NoRedirectDelegate`); a 3xx answer becomes an error | CC `testAS4_foregroundClientRefusesRedirects` (checks the delegate; on Linux, Foundation does not ask the delegate for completion-handler tasks, so the end-to-end behaviour is for the macOS build / device) |
| AS-5 | Project numbers from the server became folder names unchecked: `ProjectCache.remove("..")` **deleted the whole app folder, every visit included** (the test reproduced it); a download for `../Visits` wrote next to the visits. A cached file's path could point outside its project folder | **High** impact, needs a bad project number from our server or Hub | Only 10-digit project numbers become folders (`remove`, download, commit, index entries); a cached file path must be `files/<name>` | VF `testAS5_aProjectNumberThatIsNotTenDigitsIsNeverWrittenOrDeleted`, `testAS5_aCachedFilePathCannotLeaveItsProjectFolder` |
| AS-6 | Downloaded projects (addresses, scope, client drawings) stayed on the device for the next engineer who signed in, although Hub decides per engineer which projects they may see | Medium on shared iPads | The cache index records its engineer; when a different engineer signs in, the earlier downloads are removed (visits are never touched). A cache from before this change is adopted by the first engineer | VF `testAS6_anotherEngineerSigningInDoesNotSeeTheFirstEngineersDownloads` |
| AS-7 | Every visit on the device was listed and uploaded under whoever was signed in. The server registers the visit under that session's engineer and refuses a manifest naming someone else (`visited_by`), so the visit was blocked for good with an alert | Medium. Other engineers' client addresses shown; a real visit stuck | The visit list shows only the signed-in engineer's visits plus one line "N visits by another engineer are on this device"; the upload coordinator uploads only the signed-in engineer's visits (others wait for that engineer to sign in here) | VF `testAS7_visitsOfOtherEngineersAreHiddenAndNotUploaded` |
| AS-8 | A signed-in record for the dev server (plain http) or the demo server, left by a Debug build, stayed in use when a Release build was installed over it | Low | At launch, a sign-in for a server the build refuses is signed out, tokens included; `ServerChoice.baseURL(policy:allowDemo:)` is the one place that turns a server choice into an address | VF `testAS8_serverChoiceFollowsTheBuildPolicy`, `testAS8_aSignedInRecordForAServerReleaseRefusesIsSignedOut` |
| AS-9 | The app's file fetcher read `file:` URLs: a download URL from the server such as `file:///.../engineer.json` would copy any file on the device into the project cache. Downloads went through `URLSession.shared` (disk URL cache outside our protected folder) | Medium-low | `PolicyCheckedFetcher` allows only web URLs the policy allows; the app's fetcher has no file branch and uses an ephemeral session. The demo server keeps using `LocalFileFetcher` directly | VF `testAS9_projectFileDownloadsRefuseFileAndPlainHTTPURLs` |
| AS-10 | The ATS exception (`NSAllowsLocalNetworking`) and the local-network prompt text are in the one Info.plist used by Release | Low (AS-3 already refuses http in code) | A Release-only build step (`ios/project.yml`, post-build) deletes `NSAppTransportSecurity` and `NSLocalNetworkUsageDescription` from the built Info.plist and fails the build if the exception is still there | None on Linux. Runs only in a Release build, which CI blocks while stand-ins are active: check on the first Release build |

### Checked, no change needed

- **Token storage:** session tokens live only in the Keychain (`kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`: not
  in backups, not moved to another device). No `UserDefaults` or `@AppStorage` anywhere in the app. Tokens are not
  written to files or logs: auth events carry `engineer_id` only; `token`, `refresh_token`, `authorization` are dropped
  by the scrubber. Sign-out deletes the Keychain item and the engineer record.
- **Session expiry:** the access token (1 h) is refreshed 2 minutes early, one refresh at a time (a second refresh with
  the same token would look like a replay and revoke the session). An expired or refused refresh shows "Sign in to
  upload"; capture never needs a token.
- **Engineer record:** `engineer.json` holds the engineer's own email (to pre-fill sign-in), not a secret, in the
  protected app folder.
- **File protection:** the whole app folder (visits, logs, project cache, engineer record) is
  `completeUntilFirstUserAuthentication` and excluded from backup; `UIFileSharingEnabled` is off. NEEDS DEVICE TEST.
- **Signed URLs:** never logged (and now masked if one ever were, AS-1). An upload URL is kept in the visit's upload
  queue file (protected folder) until used; it is valid 15 minutes for one object. Storage PUTs carry exactly the signed
  headers, never our token.
- **Package file names** come from our own IDs (`IMG_001`, `NOTE_001`, room IDs), never from the server. Hub file names
  are never used as file names on the device: a downloaded drawing is saved as its sanitised file ID plus an extension.
- **Symbolic links:** nothing in the app creates them and other apps can't write into our sandbox; package files are
  read only from inside the visit folder (AS-2).

### Open (not fixed, by design or for later)

- Voice notes and room-scan exports are first written to the system `tmp/` folder (default protection class) and
  deleted after they are copied into the visit. Moving them into the protected folder means a logic change in
  `VoiceNoteButton.swift` / `RoomScanScreen.swift` (left to their owner).
- After a refused refresh the tokens are kept, so every later call tries the dead refresh token again (no harm, extra
  calls); the engineer signs in again in any case.
- Release's server address is a placeholder until our server has a public https address. Suggest a stand-in entry
  (`server_address`) in `contracts/standins.json` (lead).
- Sign-out keeps the engineer's visits and downloads on the device (visits must never be lost); the next engineer
  can't see them (AS-6, AS-7).
- The app switcher snapshot and screenshots show whatever is on screen (address, drawings); not blurred.

## Independent Part B review (2026-12-16)

An independent reviewer wrote failing tests for the bugs below; each was fixed in the product code. Reviewer tests:
`server/test/review-b-attacks.test.ts` (RB), `tools/accuracy/test_review_b_attacks.py` (RBP),
`ios/Packages/CaptureKit/Tests/CaptureCoreTests/ReviewBAttackTests.swift` (RBS). Tests added with the fixes:
`server/test/review-b-fixes.test.ts` (RBF), `ios/.../CaptureCoreTests/ScrubParityTests.swift` (SP),
`tools/accuracy/test_compare.py` (TC).

| # | What | Risk | Fix | Test |
|---|---|---|---|---|
| RB-1 | Sign-in: the per-email wrong-code limit was checked before the Hub call but counted after it, so parallel guesses all passed the check (25 parallel guesses reached Hub with a limit of 10) | Medium. Code guessing faster than the limit says | The attempt is counted (reserved) before Hub is called. A right code resets the count; a Hub outage gives the attempt back (`RateLimiter.release`) | RB "parallel wrong codes for one email are capped ...", RBF "a Hub outage gives the reserved attempt back ...", "wrong codes reserved before Hub still allow the right code ..." |
| RB-2 | `MANIFEST.json` (any letter case other than `manifest.json`) was a valid package path. On a case-insensitive disk (APFS, the Mac the dev server runs on) it is the manifest, so finalize found "a manifest already in storage" and skipped validation | Medium. An unchecked package marked finalized | Server and app refuse `manifest.json` in any case; the app also refuses `.tmp` in any case. The server refuses two paths in one visit that differ only by case (in one request or across requests) | RB "package path rule refuses manifest.json in any letter case", RBF "package paths that differ only by letter case are refused ...", SP `testRelativePathRefusesManifestAndTmpInAnyCase` |
| RB-3 | `POST /logs`: any engineer's `upload.queue_status` replaced another engineer's queue record, and made-up visit ids were each kept in `state.json` for good and alerted (`on_device_48h`) two days later | Medium. Store growth and false alerts from one session | A queue report for an existing visit counts only from its owner. For an id the server has never seen (the documented "on the iPad, never reached the server" case) a report by another engineer is never taken over, and each engineer may have at most `MAX_UNREGISTERED_QUEUE_PER_ENGINEER` (20) such records. The stuck sweep uses a queue record only when its engineer owns the visit | RB "app queue reports for another engineer's visit are ignored", RBF "queue reports: made-up visit ids are capped per engineer ..." |
| RB-4 | The server's log scrubber, documented as "same rules as the app", did not mask web addresses (signed URLs), `key=secret` text or drawing file names, and kept fields named `url`, `signature`, `filename`, `label` | Medium. Unknown-error messages and `POST /logs` text pass through it | The server now has the app's text patterns, name lists and 4000-character cut. Both sides run the same cases from `shared/logging/scrub-cases.json`. A phone number at the end of a sentence ("... 555-010-0123.") was missed by both; now masked | RB "server scrubber masks signed URLs and key=secret text like the app does", RBF "log scrubber matches shared/logging/scrub-cases.json ...", SP `testSharedCasesDeniedAndKeptKeys`, `testSharedCasesTextMasks` |
| RB-5 | The app scrubber did not split camelCase names: `deviceLat`, `gpsFix`, `clientName`, `fileURL` reached disk and the server | Medium. GPS or a client name in a log | Names are split like the server's (`deviceLat` -> device, lat; `fileURL` -> file, url; `URLString` -> url, string); deny substrings are also checked on the split name (`originalName`). The only names kept despite "token" are the exact Fable counters (`input_tokens`, `output_tokens`, `cache_read_tokens`, `max_tokens`), on both sides | RBS `testReviewB_camelCaseSensitiveKeysAreDropped`, SP `testCamelCaseSplit` |
| RB-6 | `compare.py` crashed (exit 1, read as FAIL) on an Excel-on-Windows CSV (Windows-1252) and on a `floorplan.json` that is not an object | Low. A wrong verdict on an accuracy run | CSV read as UTF-8 (byte-order mark allowed), then Windows-1252; anything else, a top level that is not an object, or a package list that is not a list is exit 2 | RBP `test_excel_windows_csv_is_read_not_a_traceback`, `test_floorplan_that_is_not_an_object_is_exit_2`, TC `test_csv_neither_utf8_nor_cp1252_is_input_error`, `test_package_list_that_is_not_a_list_is_input_error` |
| RB-7 | `compare.py` refused `12' 1-1/4"` (the usual US form) and silently read `12' 13"` as 13' 1" | Low. Wrong accuracy results | `1-1/4` accepted (feet-inches, `in` and `ft`); after feet, inches of 12 or more are refused | RBP `test_dash_fraction_inches_common_on_us_tapes_and_plans`, `test_inches_of_12_or_more_after_feet_are_refused` |
| RB-8 | `compare.py` counted the same element+field twice (copy-paste inflated "percent within"); conflicting expected values were both kept | Low. Wrong accuracy results | Repeated with the same value: counted once, with a warning. Different values: one row "conflicting expected values on lines ...", not compared, counts as NOT within tolerance | RBP `test_duplicate_rows_are_reported_not_counted_twice`, TC `test_conflicting_duplicate_rows_are_a_conflict_not_compared`, `test_same_value_written_two_ways_is_a_duplicate` |
| RB-9 | A PUT to the local bucket cut off mid-body left its temp file in `.tmp` for good | Low. Disk fills on the dev Mac over time | The body is received through one promise that rejects when the client goes away; the temp file is removed on any error. At start, temp files not written to for an hour are removed | RB "an interrupted PUT to the local bucket leaves no temp file behind", RBF "local bucket: stale temp files are removed at start ..." |
| RB-10 | App ID checks (`Identifiers.isProjectNumber`, `isVisitID`, `isEngineerID`) accepted a trailing newline (`$` matches before a final newline), so `"0000000001\n"` could become a folder name | Low | The match must cover the whole string (`Identifiers.wholeMatch`) | RBS `testReviewB_identifierChecksRefuseATrailingNewline` |
| RB-11 | `QUESTIONS_SOURCE="http "` passed the settings check (trimmed) but the provider compared it untrimmed and silently used the sample stand-in | Low. Production would run with sample questions while the stand-in check passed | One reader, `questionsSettings()` in `config.ts`, used by both `loadConfig` and `questionSourceFromEnv` | RB "QUESTIONS_SOURCE is read the same way ...", RBF "QUESTIONS_SOURCE: an unknown value is refused ..." |

Changed from the reviewer's tests: `test_excel_windows_csv_is_exit_2_not_a_traceback` expected exit 2. The lead asked
for the CSV to be read as Windows-1252 instead (the file is fine, only its encoding differs), so the test was renamed
`..._is_read_not_a_traceback` and expects the row to be compared (exit 0); a file that is neither encoding is exit 2.
The old `test_threshold_95_percent` repeated one wall 20 times; it now uses 20 different walls.

Open: the app does not refuse two package paths that differ only by case (its own paths come from our IDs; the server
refuses them in any case).
