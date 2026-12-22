BUILD STATUS: WAITING FOR DEVICE TEST

# Progress

Read this first. Update it before you finish (status by task ID, blockers, next step, session log).

## Job types in Hub wording (branch `claude/site-capture-job-types`, from `main` e58c57f, 2026-12-20)

Talha's decisions D-JT-1..8 (`docs/DECISIONS.md`); summary and tables in `docs/JOB_TYPES.md`. Not merged; no pull
request. Everything on the phone is **NEEDS DEVICE TEST**.

| Task | Status | Note |
|---|---|---|
| JT-1 Hub wording on screen | done, NEEDS DEVICE TEST | Picker: ADU, Addition, Remodel, Addition/Remodel, Load-Bearing Wall Removal(LBWR), Deck/Patio/Porch, Retaining Wall, Legalization, Garage Conversion |
| JT-2 New job types | done | `addition_remodel`, `lbwr`, `deck_patio_porch`, `retaining_wall`, `legalization`: schemas, OpenAPI, server, Swift; additive |
| JT-3 Hub mapping | done | Every Hub wording variant; Addition/Remodel no longer "engineer picks"; not set up / unknown lists per D-JT-3 |
| JT-4 DRAFT extras | done, DRAFT | DCK-1..7, RW-1..6, LEG-1 with existing fields; review list `docs/CHECKLIST.md` §10; no `plangen_map` (Q-JT-1) |
| JT-5 Deck / retaining-wall scope | done, NEEDS DEVICE TEST | `optional_for_job_type` (D-JT-6) in app, on-device check, validator (parity test), sheets tool |
| JT-6 Older app builds | done | Server sends new job types only with `X-Job-Types: 2` (D-JT-7); new app reads unknown job types as nil |
| JT-7 Samples | done | `V20270118-DK7P4R2M` (deck), `V20270119-RW3T8N6Q` (retaining wall); the 6 older samples unchanged, accepted by validator, server and on-device check |
| JT-8 Tests and CI | done | `make test` green on Linux (Swift 759, server 240, Python suites); ci and ios-build: see the session log line |

Blockers: none for coding. Waiting on: the US engineer's review of `docs/CHECKLIST.md` §10, Utsav's schema update
(Q-JT-2) before psdraft reads a package of a new job type, Talha's phone test. Next step: Talha's lead reads the
report and decides on merging into `main`.
## Spec alignment (branch `claude/site-capture-spec-align`, from `main` e58c57f, 2026-12-21)

Aligns the app and server with `docs/SPEC.md`. Not merged; no pull request. Full trace: `docs/SPEC_TRACE.md`.

| Task | Status | Note |
|---|---|---|
| SA-1 Fable reads the project | done | Drawings, permits, plan gen drafts as PDFs, client photos as images, within `FABLE_FILES_*` caps (`server/src/checklist/projectFiles.ts`, docs/CHECKLIST.md §4a). Cache key includes file id + size + updated_at. Client notes ready, wait for Hub (H-7). Live Bedrock call with files never made: check the first `checklist.fable_call` lines on Render (tokens, `files_*`) |
| SA-2 Hold to talk | done, NEEDS DEVICE TEST | D-SPEC-1; `VisitFlow/VoiceNotePress.swift`; note tied to the screen's room and the photo just taken |
| SA-3 3D scans and video on in Debug/preview | done, NEEDS DEVICE TEST | D-SPEC-2; Release stays off until V-T00..V-T14 pass; switch renamed "3D scans and video" |
| SA-4 Link back to Hub | done (our side) | `GET /v1/hub/site-visits` with `HUB_LINK_KEY` (off until set); request H-5 for the Hub owner (HANDOFF §3.1). Proposed openapi entry for the lead (we did not change `contracts/`) |
| SA-5 Spec trace | done | `docs/SPEC_TRACE.md` (98 sentences) |

Blockers: none for coding. Waiting on: Hub owner (H-5 link back, H-7 client notes), Utsav (prompt review, package
agreement), Talha's phone test. Risks: the first checklist download of a project can take longer now (files are read
before Fable; fetch budget 30 s, then Fable up to 120 s): the app's request may time out on a cold project, the
server still stores the items and the next download is instant; the warm-up on the project list usually does it
first. Each file read is one Hub `all-files` call plus the download. Next step: Talha's phone test
(`docs/DEVICE_TEST.md`, U-5 and the v2 section now on by default in Debug), then his lead decides on merging.
## Plan generator hand-off (branch `claude/site-capture-plangen-handoff`, from `main` `e58c57f`, 2026-12-21)

Utsav's approved plan (21 Dec 2026), decisions D-PG-1..10. Description for Utsav: `docs/PLANGEN_HANDOFF.md`.
**Sample folders for Utsav: `samples/plangen_export/V20270119-H6G2P4ND/`** (with the app changes) **and
`samples/plangen_export/V20261218-K7Q2M9XA/`** (today's packages, fallbacks). All seven samples have one.
Not merged into `main`; no pull request. Merging into `main` redeploys Render (D-DEPLOY-1).

| Task | Status | Note |
|---|---|---|
| PG-1 Export written by the server | done | `server/src/plangen/exporter.ts`: after finalize, in the background, 3 tries, `plangen/manifest.json` last, write-once, JSON inputs only, temp folder deleted; `PLANGEN_EXPORT_FAILED` alert (Slack); python3 + export.py in the image (not built locally: no Docker daemon here) |
| PG-1b Backfill | done | `npm run plangen:backfill` / `node dist/scripts/plangen-backfill.js` (server/README.md). Tried on a local bucket only; never run against GCS |
| PG-2..7 Export format | done | Export manifest (5 fields); no north rotation; `wall_line`; `tape_checks`; `framing.json`; chimneys by id or position; footing all-or-none; serves mapped; facts with no field path listed |
| PG-8 Samples + docs | done | `samples/plangen_export/<visit>/` for every sample (`tools/plangen_export/samples.py --check` in `make test-tools`); `docs/PLANGEN_HANDOFF.md`; READMEs |
| PG-9 App records the missing facts | done, NEEDS DEVICE TEST | New optional file `plangen_fields.json` (D-PG-11; v0.1 files unchanged, older reader still accepts): wall line from the scan merge, tape-check corners, member use + beam ends, chimney point; serves as a pick list; origin hint. Schema, validator, on-device check, parity test, sample `V20270119-H6G2P4ND`; the export uses them. App screens compiled on macOS CI only (`docs/DEVICE_TEST.md`, last section) |

CI: `ci` green on every push; `ios-build` (macos-15 and macos-15-intel) green on `dce6db5`, the last commit that
changes the app (later commits are docs only, which do not start ios-build). `make test` green locally (Swift 762,
server 248, Python suites). Not tested: the Docker image build (no Docker daemon in the session), the backfill against
the real bucket (never run against GCS), anything on a device.

Blocker: none for coding. Next: Talha's phone test (`docs/DEVICE_TEST.md`, last section); the lead reads the report
and decides on merging into `main` (that redeploys Render: the export then starts after every upload); after the
merge, run `node dist/scripts/plangen-backfill.js --dry-run`, then without `--dry-run`, in the Render shell
(server/README.md); send Utsav `docs/PLANGEN_HANDOFF.md` and the two sample folders. Open question for Talha/Utsav:
D-PG-11 (facts in `plangen_fields.json` rather than on the records).

## v2 merged onto main (branch `claude/site-capture-v2-on-main`, 2026-12-20)

`main` (`0a4c3ef`) + `claude/site-capture-v2` (`d8206f6`), real merge commit `cef5b17`. Details, risks and Talha's phone
test order: `docs/V2_MERGE.md`. Not merged into `main`; no pull request.

| Task | Status | Note |
|---|---|---|
| V2M-1 Merge + 13 conflicts | done | Main's behaviour kept; generated files (LogEvents.swift, schemas, samples) regenerated with the repo's tools |
| V2M-2 Package format | done | Round 3 and v2 files coexist, both optional. New sample `V20270112-C4M8V2QX` (structure-only + framing + mesh/video/scan frames). Validator, on-device check (`AllSamplesCheckerTests`), server (`render-config.test.ts`) accept all 6 samples; pre-v2 reader accepts them too (D-V2M-3) |
| V2M-3 Visit flow | done, NEEDS DEVICE TEST | "3D scans and video" = optional step in every visit mode, only with the switch on (D-V2M-1); switch off by default in every build (D-V2M-2) |
| V2M-4 Server | done | Resumable routes merged; 3 optional settings with defaults, no new variable on Render; `render.yaml` unchanged |
| V2M-5 Tests | done | `make test` green on Linux: Swift 750, server 238, Python suites; parity test +7 v2 cases. ci and ios-build: see the session log line |
| V2M-6 Docs | done | `docs/V2_MERGE.md`, DEVICE_TEST v2 section (V-T00, V-T01 rewritten for the merged app), DECISIONS D-V2M-1..3 |

Blocker: none for coding. Next step: Talha's phone test (`docs/V2_MERGE.md` §6), then his lead decides on merging into
`main`. Stand-ins unchanged (`question_source`, `standard_checklist_approval` pilot_allowed).

## Round 3 (branch `claude/site-capture-round3`, from `claude/site-capture-v1`)

Checklist items, visit modes, pins on drawings, framing on the plan, plan generator export, draft sheets. Everything on
the phone is **NEEDS DEVICE TEST** (`docs/DEVICE_TEST.md`). Never push this work to `main` or `claude/site-capture-v1`.
Linux Swift toolchain for this round came from the `swift:6.0-noble` image layers on `mirror.gcr.io`
(download.swift.org was blocked in the session).

**Round 3 complete at commit `ae63c57`** (2026-12-19): Parts A to F done, each reviewed by a separate reviewer,
`make test` green, both CI workflows green on that commit (`ci`; `ios-build` on macos-15 and macos-15-intel). Compiled,
never run on a device: everything on the phone is NEEDS DEVICE TEST. Not merged anywhere; no pull request opened.

| Part | Status | Note |
|---|---|---|
| A 9 checklist items | done, NEEDS DEVICE TEST | New items BLD-4, FL-2, GC-6, GC-7, REM-4; WT-1, FN-1, FN-2, RF-1, RF-3 extended; `plangen_map` on items (hidden from the engineer); optional package fields; review list for the US engineer in `docs/CHECKLIST.md` §8 |
| B Visit modes | done, NEEDS DEVICE TEST | `visit_mode` full / structure_only / verify_drawings (`CaptureModels/VisitMode.swift`, `VisitFlow/VisitModes.swift`); mode-optional items carry `mode_scope`; structure-only sample `V20261229-S5N4H8ZD`; site records may have no wall (null + reason) |
| C Pins on drawings | done, NEEDS DEVICE TEST | Optional package file `drawing_pins.json` (PACKAGE_SCHEMA §4c, D-PIN-1..11); `PinClosing`; Check drawings screens compiled on macOS, never run; sample `V20270105-D7W3K9PB` |
| D1 Framing on the plan | done, NEEDS DEVICE TEST | Optional package file `framing_plan.json` (PACKAGE_SCHEMA §4b, D-FP-1..11); placing is optional and never blocks finishing; sketch grid for floors with no scan |
| D2 Plan generator export | done (draft, waits for Utsav, Q-EXP-1..8) | `tools/plangen_export/`, sample in `samples/plangen_export/` |
| E Draft sheets | done (draft, waits for Utsav and the drafters, Q-SH-1..5) | `tools/sheets/make_sheets.py`, sample output in `samples/sheets/` for three sample packages (D-SH-1..11) |
| F Documents | done | `docs/FIELD_STUDY.md`, `docs/PLANGEN_HANDOFF_PROPOSAL.md`, round 3 sections in GO_LIVE, DECISIONS, DEVICE_TEST |
| Review of each Part | done | One independent reviewer per Part (A, B, C, D, E, F), 2026-12-19. Fixes merged with failing-first tests (`testReview3_*`, `test_review3_*`); what was left open is listed below |

### Round 3 independent review (2026-12-19, branch `claude/site-capture-round3-review`)

Full report: `docs/ROUND3_REVIEW.md`. Verdict: **merge into v1 after these fixes.** Fixed with failing-first tests:
moving the origin left placed framing behind (`b90f373`); NaN/Infinity framing positions were saved (`279835e`);
validator and export accepted NaN/Infinity (`4aadff2`); sheets ran out of memory on a far-off position and were slow
with many labels (`afd0958`). New parity test: the on-device check and the validator agree on 23 framing and pin cases
(`7acb44b`). Still to fix before the device test (needs Xcode): a confirmation when the visit type changes, and pins
too small to tap on an iPhone. Decisions for Talha are in the report §5. `make test` green on the review head (Swift
637, server 227, Python suites).

### Round 3 fixes after Talha's decisions (2026-12-20, branch `claude/site-capture-round3-review`)

Talha accepted all six recommendations (D-R3-1..6 in DECISIONS). Done, one commit each (list in
`docs/ROUND3_REVIEW.md`, top section): visit-type change asks first (Change / Cancel); pins only on form and
measurement items (picker, pin sheet, on-device check, validator; parity test 27 cases); a rescan or re-alignment flags
every post, beam and dragged area on that floor ("Keep it where it is"); an empty optional step says "Optional" in
grey; help text per visit type; pins 34 pt at every zoom, system font, tap within 22 pt; photo strips open through
Presenter.swift; Cancel on a typed pin asks; plain framing direction words; "not placed" not counted as placed; "Under
a new post" everywhere; small-iPhone truncation, dark-mode disabled button, 44 pt "···"; demo ADU items under "ADU";
GO_LIVE: round 3 server before the round 3 app. All of it **NEEDS DEVICE TEST**. Still open: two-building floor IDs,
the server running the full validator at finalize, old validator gaps, sheet locating dimensions (Utsav), Utsav's
questions. CI on `e7bbcac`: ci, ios-build (both Macs) and the screenshot tour (iPhone, iPhone dark, iPad, 15 of 15
parts) green. Not merged into v1: Talha decides after the phone test (ROUND3_REVIEW §6).

### Round 3 review (2026-12-19): fixed

- **A**: office answers now write the new optional values to the record (and refuse a value that does not fit); the
  record picker offers records that have not recorded the value yet; a post support saved as slab / girder no longer
  keeps a hidden footing size; changing the foundation type takes back the old type's reasons.
- **B**: validator and on-device check accept "not needed for this visit type" (`mode_scope`) only on the items the
  mode really makes optional; changing the visit type removes (and, changing back, restores) the "not needed for a
  structure-only visit" reasons on floors.
- **C**: evidence overriding a pin keeps the rule's record IDs; editing a pin's correction keeps the fields entered
  before; a pin on an office question is refused (validator + app check); a second building's floor is looked up by
  building in the pin sheet.
- **D**: a wall already marked bearing but without a run is offered on the plan; the validator reports wrong types
  in `framing_plan.json` instead of crashing; the export no longer writes a twice-listed building's walls twice.
- **E**: long names stay inside the drawing area (cut with the full text in a note); 5 to 8 buildings fit the sheet;
  openings on a wall that is not drawn are listed; a one-point bearing-wall run is listed, not a crash; a PDF
  structure test with a standard-library reader.
- **F**: documents checked against the repo (labels, job types, counts, sample names); GO_LIVE §8 corrected: the v1
  server refuses round 3 packages because every round 3 manifest has `visit_mode`.

### Round 3 review: found, not fixed (needs a decision or a larger change)

| Part | What | Why left |
|---|---|---|
| A | An office answer giving a concrete strength cannot give its source record; the engineer is asked for it in the foundation form | Should the question carry the source? (product) |
| A | The validator accepts `serves: ""` and a strength of 0 (the app refuses both); a list that is `null` crashes it; duplicate IDs in one list are not reported | Validator-wide, older than round 3 |
| B | App: changing the visit type while on "Check drawings" leaves the screen on a step that is gone ("Optional step") | Needs Xcode to fix and check; NEEDS DEVICE TEST |
| B | App: the visit type changes on tap with no "13 more items needed" confirmation (`VisitModes.changeSummary` is unused) | Screen decision |
| B | The server checks `visit_mode` by schema only; it does not run the full validator at finalize | Larger change |
| C | Floors share IDs between buildings: a "different" pin on a floor cannot say which building (two-building visits) | Needs a contract field on the pin |
| C | `ios/App/Screens/StepScreen.swift`: the floor card of a second building opens the first building's record | Same root cause, outside Part C, needs Xcode |
| C | A rescan can remove a record a pin points at; finishing is then refused with the raw checker text | Needs a plain-words blocker |
| C | A "can't verify" pin's photo counts as evidence on photo-only items (ARR-1, WA-1, DM-1) | Rule decision |
| C | A new pin updates the drawing's version for all pins on it; a carried pin whose record is edited still reads as carried | Ask Utsav (Q-PIN-2) |
| D1 | Beams, posts and dragged areas are not flagged "check it" when the plan's frame moves (origin, alignment, rescan); only room-tapped areas are | Product decision |
| D1 | A floor that loses all its walls after framing was placed blocks finishing with raw rule text; "Not placed" runs count as placed on the card | Wording / screen decisions |
| D2 | `walls.json` does not say whether a thickness includes finishes; with no exterior walls the `origin` words still say "outside faces" (the truth is in the README and `walls_bounded_without_thickness`) | Q-EXP-2, Utsav |
| E | More than 8 buildings on one floor get crowded; a cut label can still overlap other items; the correction sample has no stored sheets | Layout decisions |
| all | The validator accepts `NaN` / `Infinity` as numbers | Validator-wide |

## v1 fixes ready for retest

**v1 fixes ready for retest at commit `c1dcf52`** (branch `claude/site-capture-v1`): A1-A8 done, `make test` green,
Linux CI green, the app compiles on the macOS runners (Apple Silicon at `55c5b23`, Intel at `9186776`). Talha: follow
`docs/DEVICE_TEST.md`, "Before every test round", then retest list R-1..R-7, then S-1..S-7.

Later on the same day: an independent review of Part A and of Part B tried to break them; every finding was fixed
(`2b01920`, `8cb62f1`). **Retest the latest commit of the branch**, not `c1dcf52`.

## Simple step screens (branch `claude/site-capture-v1-simple-ui`, NEEDS DEVICE TEST)

From Talha's test on 2026-12-17. Fixed: forms closed by themselves and lost what was typed (sheets were attached to list
rows; `UITests/FormsStayOpenTests.swift` checks every step on a simulator). New: one card per task (`StepTasks`), short
texts, a corner picker for the origin, "can't check" in one tap, one bottom bar, Review by step. Skipping an office
question now answers it with the reason (before, it stayed open). Walls get their type on the Wall types step; job-type
extras (REM-, ADU-, GC-, ADD-) show on Structure or Site instead of only on Review. Not updated yet: the screenshots, the
recorded demo and its narration.

v2 (2026-12-18): the same screens, and "3D scans and video" is cards too (`StepTasks.scans3D`, all optional). Scans, video
and placing open from the fixed place like everything else. With the 3D setting off, Next no longer goes to the hidden
step. The mesh, video and placing screens themselves are unchanged. NEEDS DEVICE TEST.

## Scan camera and result screen (branch `claude/site-capture-scan-screen`, NEEDS DEVICE TEST)

Full-screen scan camera with one tip at a time, a live outline with gaps in red, flashlight and one finish button; then the
room in 3D with sizes, what is missing, **Scan again** or **Looks good**. Logic in `FloorPlan/RoomShape.swift` (tested);
Apple's own small model and coaching are switched off. Debug builds started with `-fakeScan` walk through it on a simulator
(`testScanARoom`). Lengths now read 18' 0 9/16", not 18' 9/16". Not built: colouring scanned surfaces (blue grid).

## Status by task

| ID | Status | Note |
|---|---|---|
| L-01 Docs | done | |
| L-02 Repo, CI | done | `Makefile`; `ci.yml` (Linux) and `ios.yml` (macOS: package tests, app build, Release-refusal check) green on GitHub |
| L-03 CaptureModels | done | 25 Swift tests on Linux; models round-trip both samples and Utsav's answer sample |
| L-04 Schemas | done | `contracts/package-schema/v0.1/` generated from `tools/schema/build_schemas.py` |
| L-05 API contract, errors, log events, stand-ins | done | `contracts/api/openapi.yaml`, `errors.json`, `log-events.json`, `standins.json`; Swift generated; server skeleton (4 tests) |
| L-06 Sample package + validator | done | 2 made-up packages (remodel + correction); validator 26 tests incl. 18 broken-package cases |
| E-01 Standard lists (DRAFT) | done | merged; `shared/checklists/standard-v0.1.json`, 34 items since round 3 (32 before) + job-type extras; tests check every package value field is asked for |
| E-02 Plan gen questions | done | merged; `SampleQuestionSource` STAND-IN; `HttpQuestionSource` untested live |
| E-03 Merge, review gate, answer recorder | done | merged; Utsav's 5 sample questions end to end |
| E-04 Fable call on Bedrock | done (fake client) | merged; never called live: no AWS access (STAND-IN `fable_checklist`). Bedrock acceptance of our JSON schema unconfirmed |
| E-05 Provider + fallback | done | merged; server and Swift merge checked against one shared fixture |
| B-01 Floor-plan merge | done | merged; 12 tests (rectangle, L-shape, shared walls, rotated scan, stable IDs on redo) |
| B-02 Multi-floor alignment fallback | done, NEEDS DEVICE TEST | merged; 6 tests on made-up points |
| B-03 Wall types | done | merged; 4 tests |
| B-04 Scale check | done, NEEDS DEVICE TEST | merged; warning over max(1 in, 2%) |
| B-05 RoomPlan screen | written, not compiled, NEEDS DEVICE TEST | merged; compiles only on macOS CI |
| B-06 Photos | written, not compiled, NEEDS DEVICE TEST | merged; tag logic tested |
| B-07 Voice notes | written, not compiled, NEEDS DEVICE TEST | merged |
| B-08 Typed measurements | done | merged; parsing tested; SwiftUI fields not compiled |
| B-09 Capture state journaled | done | merged; scan bookkeeping now in the crash-safe journal; tape checks recomputed after rescans |
| D-01 Server skeleton | done | merged; request ids, contract errors, /health, production refuses stand-ins |
| D-02 Auth | done (stand-in Hub sign-in) | merged; allow-list before Hub, own sessions, refresh rotation with reuse detection |
| D-03 Hub read-only | done (stand-in projects) | merged; client names stripped, file names never sent, files streamed via our 15-min URLs |
| D-04 Visits + signed uploads | done (local stand-in bucket) | merged; GCS V4 signing checked offline only, never against a real bucket |
| D-05 Verify + finalize | done | merged; integration test uploads both samples through the API and the validator passes the stored packages |
| D-06 Monitoring + alerts | done | merged; stuck-visit sweep, dedupe, digest; alerts are log lines (STAND-IN `alert_email`) |
| D-07 App logs intake | done | merged |
| A-01 Visit store (journal + snapshots) | done | merged; disk-full, failed fsync, crash-before-rename tests |
| A-02 Crash recovery | done | merged; torn tail kept in recovered/, orphans listed not deleted; a crashed-and-recovered visit passes the Python validator |
| A-03 Package assembler, checker, SHA-256/MD5, corrections | done | merged; assembled sample passes the Python validator |
| A-04 Upload queue + HTTP client | done (fake server) | merged; drops, restart mid-upload, URL expiry, duplicate finalize, session expiry |
| A-05 App log | done | merged; scrubber keeps GPS, addresses, transcripts, tokens off disk |
| A-06 Storage guard + deletion policy | done | merged |
| A Platform adapters (background upload, Keychain, NWPathMonitor, file protection, MetricKit) | written, not compiled, NEEDS DEVICE TEST | merged |
| C-01 Sign-in + offline session + demo server | done (logic tested); screens not compiled, NEEDS DEVICE TEST | merged; Debug-only `DemoServerAPI` STAND-IN with made-up projects |
| C-02 Project list + offline download | done (logic tested); NEEDS DEVICE TEST | merged |
| C-03 Drawings viewer | written, not compiled, NEEDS DEVICE TEST | merged (PDFKit / Quick Look) |
| C-04 Visit flow (10 steps) | done (logic tested); screens not compiled | merged; order now Rooms before Wall types |
| C-05 Structured forms | done (18 form models tested) | merged |
| C-06 Plan gen question forms | done (logic tested) | merged; assumed_now hidden until answered |
| C-07 Review gate + seal | done (logic tested) | merged |
| C-08 Upload status + free space | done | merged; now fed by the real queue (L-07) |
| C-09 Corrections | done (logic tested) | merged |
| L-07 Integration | done on Linux; app not compiled | wiring to real APIs, `UploadCoordinator` (seal → package → queue → upload), `TokenProvider` (1 h token refresh), app delegate for background upload events, linking after seal, floors per building. Linux test: a sealed visit uploads through a fake server and the stored package passes the Python validator |
| R-01 Review against requirements | done | every requirement met, partly met or device-only; remaining "partly": names inside free text can't be detected (R-10); "structures within 10 ft" is a checklist item, not a distance rule |
| R-02 Break tests | done | 78 attack tests merged; all 28 real bugs fixed and their tests renamed `testFixed_` / `FIXED:` / `test_fixed_` (see session log) |
| macOS build of the app | done | compiles on Apple Silicon and Intel runners (Xcode, generic iOS device, unsigned); Release build refused while stand-ins are active. Compiled, never run: everything on a device is NEEDS DEVICE TEST |
| B1 Accuracy script (A-1) | done | `tools/accuracy/compare.py` (+ 22 tests, `make test-tools`, CI); made-up `samples/accuracy/asbuilt_SAMPLE.csv`. Field use waits for 3 sites with as-builts |
| B3 Device-mirror tests | done (Linux), device tests still needed | 17 `testDevice_*` tests: kills and full disk at each step of a photo, voice note, room scan, visit start, upload state save; server restarts/outage; expired sign-in; duplicate upload. Found and fixed 6 bugs (session log), including photo/note ID reuse after a crash (fixed by the lead with A7) |
| T-01..T-12 Device test | waiting | Talha, following `docs/DEVICE_TEST.md` |
| Fix A2 (iPhone test 1) open space = two rooms | done, NEEDS DEVICE TEST | faces seen from the same side are one face (not shared, not interior); overlap question "same open space, or a redo?" (`RoomOverlap`, `CapturePlanner.resolveOverlap`); open space = one room record "Living room / Dining room"; hint on the scan screen |
| Fix A3 (iPhone test 1) partly captured wall | done, NEEDS DEVICE TEST | outline gaps with where/how long (`RoomGaps`), engineer answers each (rescan / tape / open side / reason); "May be furniture. Keep or remove?" for short low pieces; RM-1 waits for both; gaps in the room note (automatic part) |
| Fix A4 (iPhone test 1) origin vs building setup | done, NEEDS DEVICE TEST | automatic origin provisional; confirm on the Rooms screen; different corner written in words on the building with a note; `OriginCheck.problems` blocks sealing (via `ReviewModel`) |
| Fix A5 (iPhone test 1) outdated wall notes | done | automatic wall note follows the side; engineer note and engineer side (`CapturePlanner.setWallSide`) kept |
| B4 Real connections behind settings (server) | done (fakes only) | Hub relay + projects (endpoint allow-list, file host allow-list), GCS V4 PUT/GET + verify reads, Fable (`FABLE_MODE=bedrock`), question export over HTTP, SMTP alert emails. Stand-ins stay default. One check each: `npm run check:hub|gcs|fable|questions|email` (`docs/HANDOFF.md` §6). None run against a real service |
| B5 Deployable server | done, image not built here | `server/Dockerfile` (multi-stage, non-root, prod deps), `.dockerignore`, `/health` + `/ready`, start-up lists every bad setting, `docs/DEPLOY.md`. No Docker daemon in this environment: the runtime layout was run locally instead. Nothing deployed |
| Fix A1 (iPhone test 1) blank photo / silent note | done, NEEDS DEVICE TEST | `PhotoCheck` (pure, 11 tests) on a 64 px grey copy + EXIF, both photo paths: blank never saved, very dark = **Keep dark photo** / **Retake** (kept with a note during a scan). `VoiceNoteCheck`: duration from the file, rejected when far shorter than the hold or digital silence. Red mirroring bar on photo, voice note, room scan screens (`ScreenCaptureBanner`). Events `capture.photo_blank_rejected`, `photo_dark_warned`, `voice_note_rejected`, `screen_capture_warning_shown/cleared` |
| Fix A6 (iPhone test 1) empty records completing items | done | `ItemEvidence`: rule items (ARR, BLD, WT-1, RM-1/2, FL-1, ST, UT) decided only by `AutoProgress`, both ways (reopen when a value is removed); value items (FN, FR, RF, LT, RM-3...) done only from a record with a real value in a field they ask for; BLD-3 shows "n of 2 measured"; hand **Mark done** refused for those. 10 tests |
| Fix A7 (iPhone test 1) false crash recovery | done | merged floor model is a known file once its floor has a scanned room; recovered photos/notes never overwritten, next ID skips files on disk |
| Fix A8 device test guide | done | `docs/DEVICE_TEST.md`: before-every-round rules, retest list R-1..R-7, open tests S-1..S-7, debug-only **TEST: Close all remaining with a reason** (`#if DEBUG`) |
| B2 lastCrashReportAt | done, NEEDS DEVICE TEST | `CrashReportStamp` file written by the MetricKit reporter, shown in Settings |
| B8 iOS CI and macOS minutes | done | Repo checked on 2026-12-16: **public** (visibility not changed), so macOS minutes are free and the iOS build keeps running on every push to `claude/**` plus manual trigger. If it is made private: remove the `push` trigger and the Intel runner in `.github/workflows/ios.yml` (comment there, RISKS R-09) and run it by hand at the end of each Part |
| B6 Server security review | done | 18 findings fixed with failing-first tests (`docs/SECURITY_REVIEW.md`, Server), incl. a prototype pollution through package paths; new code `RATE_LIMITED`, event `monitor.alert_failed` |
| V-00 v2 docs-first (design) | done | `docs/V2_ARCHITECTURE.md`, `docs/V2_IMPLEMENTATION_BRIEF.md`, `docs/V2_TEST_PLAN.md`, "v2 device tests" in `docs/DEVICE_TEST.md`; package format v2 additions (optional, D-23; moved into new files only by D-30) in schemas, validator (+52 tests) and the made-up sample `V20261218-M3SH8VD2`; contracts: 25 log events, 11 error codes, resumable endpoints (openapi 0.2.0), `session_url` never logged. No app or server code yet |
| V-A1 v2 models | done | `CaptureModels/V2Files.swift`, additive `PackageFormat` paths, `Manifest.captureFeatures`, photo/note `v2Position`, `VisitDraft.meshes/videos/scanFrames`, `VisitChange.addMesh/addVideo/setScanFrames/removeMesh`; `V2FilesTests` round-trip the v2 sample; v1 records encode as before |
| V-A2 frame maths, two-point tie, frame registry | done | `Capture3D`: `FrameMath` (same results as the validator on every sample photo/note), `SharedFrame`, `ScanFrameRegistry`; Linux tests with made-up numbers. Real relocalisation / reference points NEEDS DEVICE TEST (V-T08..V-T10) |
| V-A3 PLY writer | done | binary little-endian, chunks with offset indices, optional classification, atomic (temp in `files/.tmp`, fsync, rename); read back by a test parser and the validator's header reader |
| V-A4 coverage grid, range hint | done | thresholds are initial picks, NEEDS DEVICE TEST (V-T03) |
| V-A5 pose log | done | `PoseLogWriter` (refuses gaps / non-rising time, flush every 30 rows, cuts a torn tail on reopen), `PoseLog.read/reconcile/countTolerance/write` |
| V-A6 capture policy, format choice | done | `VideoPolicy`, `MeshPolicy` (every §6.2 row a test), `VideoFormatChooser` (never says 4K below 3840 wide). All thresholds initial picks, NEEDS DEVICE TEST (V-T06, V-T12) |
| V-A7 v2 records, journal, assembly, checker | done | `V2Records` (null + reason enforced, `nextMeshID/nextVideoID` skip files on disk), assembler writes `scan_frames.json`, `meshes/`, `video/`, `capture_features` = contents (photos/notes without an AR position get null + reason when the package uses the shared frame); Swift checker ports the validator's v2 rules; unjournaled mesh/video files listed and protected as recovered; `files/worldmaps/` never an orphan. Assembled v2 visit and a recovered killed video pass the Python validator; v1 visit unchanged |
| V-A8 resumable upload, Wi-Fi rule | done (fakes + local server) | `ResumableTransport`, `NetworkStatusSource`, `ResumablePolicy`; `UploadQueue(resumable:network:)` (nil = v1 PUT for every file), offset from storage saved after every chunk, new session on 404/410 or near expiry, `UPLOAD_OFFSET_MISMATCH` after 3 short commits, video waits for Wi-Fi, `allowCellularVideo`; `HTTPUploadTransport` conformance. Tests: 100 MiB killed after every chunk; end to end through our real server and the local bucket over URLSession (`V2UploadEndToEndTests`, skipped without `server/node_modules`). Background chunks and real Wi-Fi/cellular NEEDS DEVICE TEST (V-T14) |
| V-A9 server resumable endpoints | done (fakes only for GCS) | `ResumableService`, `resumableRoutes`, storage `startResumable/resumableState/cancelResumable` for the local stand-in (GCS-like sessions, survive restart) and `GcsStorage` (injected fetch, fake bucket); settings `MAX_RESUMABLE_FILE_BYTES`, `RESUMABLE_CHUNK_BYTES`, `RESUMABLE_SESSION_TTL_SEC` (in `.env.example`; `docs/DEPLOY.md` for the lead); `check:gcs` step added, never run against a real bucket |
| V-A10 visit flow | done | `VisitStep.scans3D` (only with the setting on), `V2Features`/`V2Settings`, `Scans3DStepModel`, Wi-Fi status text and cellular prompt, `UploadCoordinator.waitingForWiFiBytes/allowCellularVideo` |
| V-B1 ARSessionHub, photo/note `scan_pose` + `position` | compiled (macOS CI), NEEDS DEVICE TEST | Agent B, branch `v2-agent-b`. One RealityKit ARView/ARSession for mesh and video; world maps in `files/worldmaps/` (never an orphan, never packaged, freed with the visit's files); RoomPlan keeps its own session (`ActiveScan` registers it with the hub). In a visit with scan frames every new photo/note gets both v2 fields (null + reason outside an AR session) |
| V-B2 MeshScanAdapter, MeshScanScreen, USDZ/PLY | compiled (macOS CI), NEEDS DEVICE TEST | mesh anchors → `MeshBuffers` every 0.5 s on a background queue; PLY via `PlyWriter`, USDZ via ModelIO (SceneKit fallback), both imported into the visit, then `addMesh`; range line, coverage map, MeshPolicy auto-stop |
| V-B3 FrameTieSheet + Place in building | compiled (macOS CI), NEEDS DEVICE TEST | half-height sheet that lets taps reach the camera view; relocalise (30 s) → `world_map`, reference points → `two_point`, Skip with a reason |
| V-B4 ARVideoWriter, VideoRecorderScreen | compiled (macOS CI), NEEDS DEVICE TEST | HEVC `.mov`, fragments every 2 s, one pose row per appended frame, segments (`continues_video_id`), size read back from the file; never claims 4K |
| V-B5 CaptureConditionsMonitor | compiled (macOS CI), NEEDS DEVICE TEST | thermal, battery, free space, app active, AR interruption; 5 s timer |
| V-B6 VideoRecovery | compiled (macOS CI), NEEDS DEVICE TEST | at launch: AVAssetReader frame count, `PoseLog.reconcile`, `app_killed_recovered`; unreadable → `recovered/` + CAPTURE_VIDEO_UNREADABLE |
| V-B7 NetworkMonitor, BackgroundChunkTransport | compiled (macOS CI), NEEDS DEVICE TEST | NWPathMonitor (Wi-Fi/Ethernet, not expensive, not Low Data Mode = unmetered); chunks copied to `<visit>/upload/chunks/<n>.part` and sent with a second background URLSession |
| V-B8 Wiring | compiled (macOS CI), NEEDS DEVICE TEST | step "3D scans and video", Settings toggle **3D scans and video (v2 test)** (`v2CaptureEnabled`), **Upload video on cellular** + dialog, `AppWiring` (resumable + network into `UploadQueue`, VideoRecovery at launch, capture events now reach the app log), project links `Capture3D`. Reconciled with Agent A's API in V-INT |
| V-INT v2 integration | done | App on Agent A's real API: steps via `VisitSteps.progress(_:review:v2Enabled:)` (the step was hidden before), `V2Features` key/title, `SettingsInfo(v2CaptureEnabled:)`, `VisitRow.statusText`/`CellularVideo`, `UploadCoordinator.allowCellularVideo` + `network`, queue run ignoring backoff on every network change, `Scans3DStepModel(draft:supported:)`, `V2Records.nextMeshID/nextVideoID`, `VideoRecovery` = `PoseLog.write` → `addVideo` → `markOrphanAttached`, 308 Range via `HTTPUploadTransport.committedBytes`. openapi: resumable start PACKAGE_INVALID = 422; `docs/DEPLOY.md` resumable settings. Test: photos/notes before the first scan frame get null + reason (§7.6). App compiles on macOS CI; everything on a device NEEDS DEVICE TEST |
| V-RC review C fixes (v2) | done (Linux tests); app changes compile only on macOS CI, NEEDS DEVICE TEST | **D-30 format:** v2 data only in new files (`capture_v2.json` = `capture_features` + photo/note `scan_pose`/`position` keyed by ID; `scan_frames.json`, `meshes/`, `video/` kept); manifest, photo and note JSON exactly v0.1; `contracts/package-schema/v0.1/` and `tools/validator/schemas/v0.1/` byte-identical to v1, new schemas in `v2-additions/`; the v0.1-era validator (`tools/validator/compat/v0.1/`) accepts the v2 sample and an assembled v2 visit (tests). Validator: PLY body vs header, `has_classification` vs PLY, blank v2 reasons. Uploads: one storage-answer reader for both transports (`chunkOutcome(status:rangeHeader:body:)`), local digest check on final-chunk failure / gone session (no endless re-send), unique chunk file names, setting off = v1 single PUT and no Wi-Fi rule (`UploadQueue(v2Enabled:)`, `V2GatedNetwork`). Server: resumable session URL masked in `server.request`, case-only path clash refused at resumable start. Video: policy at the chosen format's bit rate (4K 3.0 GB to start), writer: no size fallback, measured fps in `note`, writer failure stops and tells the engineer, row 0 = first written frame. USDZ: y up; `metersPerUnit` has no public API, NEEDS DEVICE TEST. V-03: RoomPlan sessions are `roomplan_session` frames with their rooms, reference session tied, room-scan photos/notes get poses (`RoomPlanFrames`) |
| V-T01..V-T14 v2 device test | waiting | after V-B*; Talha, `docs/DEVICE_TEST.md` "v2 device tests" |
| B6 App security review | done (Linux tests); app wiring not compiled here | 10 findings fixed with failing-first tests (`docs/SECURITY_REVIEW.md`, App): Release https only (`TransportPolicy`), project numbers checked before they become folders (`remove("..")` deleted every visit), project cache per engineer, other engineers' visits hidden and not uploaded, package paths = server rule, scrubber masks URLs / secrets / drawing names, no redirects, no `file:` downloads, Release strips the ATS exception. Watch the macOS build |
| Part B independent review fixes | done (branch `partb-fixes`, not pushed) | 11 reviewer findings fixed (`docs/SECURITY_REVIEW.md`, "Independent Part B review"): sign-in attempt reserved before Hub, `manifest.json` in any case and case-only path clashes refused, queue reports owner-checked and capped, server and app log scrubbers identical (shared cases `shared/logging/scrub-cases.json`, camelCase split), `compare.py` encodings/shapes/`1-1/4"`/duplicates, local bucket temp files cleaned, app ID checks refuse a trailing newline, one reader for `QUESTIONS_*` |
| B7 Layout review (iPhone + iPad) | done, NEEDS DEVICE TEST | `docs/LAYOUT_REVIEW.md`: 11 small SwiftUI fixes (voice note out of the nav bar, button rows that stack on iPhone, 44 pt targets, Can't-check toggle no longer fires from a field tap); 9-step phone check for Talha |
| UX-1 ProStruct look | done, NEEDS DEVICE TEST | Colours from the PM hub (emerald-700 `#047857`, header `#134E35`→`#1A6B47`, logo teal `#0F4643`); app icon from the house mark, wordmark on sign-in; `ios/App/Theme/Brand.swift`; no system red/orange/green left as status colours. Dark mode uses `#059669` / `#EF4444` so white button text reads (3.8:1) |
| UX-2 Capture screens | done, NEEDS DEVICE TEST | Camera stays open with **Done**, "Saved – Photo N" and thumbnails, Open Settings when camera access is off; tap-to-record voice notes with a timer; length fields keep every keystroke, keyboard bar with ' " ½ ¼ ¾; room-name chooser; plain wall and room names (no W-2/R-1 on screen); photos and notes can be deleted (`removePhoto`/`removeNote`) |
| UX-3 Visit screens (S1–S20) | done (logic tested), NEEDS DEVICE TEST | Delete with reasons (`Removal`, logged `capture.element_removed`/`media_removed`), no lost forms, Save keeps the typed value, automatic arrival GPS, "Main house" from the start (origin left empty for the engineer), bulk wall types, one method per form, **Next** button and step count, review "Still to do" first, plain names everywhere (`DisplayNames`), "Office questions", "Finish & lock visit", upload advice + **Upload now**, offline line, search on projects. Not done: keyboard **Next** key. Tests `UXFlowTests`, `DisplayNamesTests`. Device checks U-1..U-11 in `docs/DEVICE_TEST.md` |

## Stand-ins (release builds fail while any is active)

| Stand-in | Replaces | Real one from |
|---|---|---|
| `hub_auth` | Hub email-code sign-in relay | Aakash / Hub owner (H-1, Q-03) |
| `hub_projects` | Hub project list for site engineers | Aakash (H-2, Q-02) |
| `question_source` | Utsav's site question export | Utsav (Q-01) |
| `fable_checklist` | Fable call on Bedrock | Aakash: AWS access (Q-09) |
| `storage_bucket` | GCS bucket | Talha (HANDOFF §4) |
| `standard_checklist_approval` | Approved standard lists | Aakash + US engineer (Q-07) |
| `apple_team` | Company Apple Developer team | Aakash |
| `alert_email` | Alerts (log lines until Slack or email is set up; Slack is the choice, D-ALERT-1) | Talha: Slack bot token + channel ID |
| `server_address` | Production server address in Release builds (placeholder `https://invalid.invalid/v1`) | Aakash: hosting (Q-08) |

Switch and check for each server stand-in: `docs/HANDOFF.md` §6 (settings) and `npm run check:<name>`.

## Blockers

- Round 3 (`claude/site-capture-round3`): waiting for Talha's device test of the round 3 sections of
  `docs/DEVICE_TEST.md`, and for Utsav's answers (Q-EXP-*, Q-SH-*, Q-PIN-*, Q-MODE-*, Q-CL-*). The Render test server
  runs the v1 branch and refuses round 3 visits (`docs/GO_LIVE.md` §8): use the dev server from the round 3 checkout.
- Waiting for Talha's retest (`docs/DEVICE_TEST.md`). No coding blocker. Parts A and B done and reviewed. v2 is
  on its own branch `claude/site-capture-v2` (see its PROGRESS.md).
- v1: waiting for Talha's retest (`docs/DEVICE_TEST.md`). No coding blocker.
- v2: built, integrated, independently reviewed and fixed; the app compiles on macOS CI. Waiting for Talha's v2
  device tests (`docs/DEVICE_TEST.md`, "v2 device tests", V-T01..V-T14). Open: Q-14 (Utsav: v2 data is only in new
  files (D-30); does psdraft want it?), Q-15..Q-17.

## Not built (by design or waiting on someone)

- Known limits from the Part A review, not fixed: a gap at a missing corner is shown as the straight distance between
  the loose wall ends; files recovered after a crash are kept and protected but not yet shown on any screen (attach
  or discard needs a screen).
- v2 limits: RoomPlan reference-session ties have no height (`z_ft` null with a reason); other RoomPlan sessions stay
  untied with a reason unless placed by hand; USDZ unit metadata can't be set through ModelIO/SceneKit (NEEDS DEVICE
  TEST); sealing copies each video into the package folder, so a 2 GB video needs about 2 GB extra free space.
- Real Hub sign-in and project list, Utsav's question export, Fable on Bedrock, the GCS bucket, alert emails, the
  company Apple team, the production server address: all STAND-INs (table above). Nothing deployed.
- Field validation (phase 8): accuracy on 3 sites, 5 pilot visits, EOR sign-off. `tools/accuracy/compare.py` is ready.
- Package schema v0.1 stays DRAFT until Utsav loads a sample in psdraft.

## Next step

1. Talha retests v1 (`claude/site-capture-v1`, `docs/DEVICE_TEST.md` R-1..R-7, S-1..S-7).
2. Talha runs the v2 device tests on this branch (V-T01..V-T14), with "3D scans and video" turned on in Settings.
3. Lead fixes what fails; v1 fixes are merged into v2 as they land. After Talha confirms v1: open the v1 pull request.
4. Utsav: Q-14 with the v2 sample (`samples/packages/0000000001/V20261218-M3SH8VD2`) before the first v2 field visit.
5. When credentials exist: Talha / Aakash run the checks in `docs/HANDOFF.md` §6; the lead flips each stand-in in
   `contracts/standins.json` after its check passes. Hosting decision (Aakash), then `docs/DEPLOY.md`.
6. In parallel, people: Aakash (H-1, H-2, Q-02, Q-03, Q-07, Q-08, Q-09, Apple team, Q-15), Utsav (Q-01, Q-04..Q-06,
   Q-10, Q-11, Q-13, Q-14, Q-16, Q-17, test the samples with the validator), Talha (bucket per HANDOFF §4, Q-12).

## Notes for whoever continues

- Fixes A2-A5: `RoomScanScreen.swift` changed (not compiled on Linux; watch the macOS build). The app's step list
  (`VisitViewModel.reviewOutcome`) now also includes the origin check (`ReviewOutcome.addingFloorPlanChecks`). No UI yet to set a wall's side by hand (`CapturePlanner.setWallSide` is
  ready).  Photos and notes of a folded or replaced scan move to the kept room.

- B6 app / B7 (2026-12-16) changed these app files (not compiled on Linux): `AppShell/AppModel.swift`,
  `AppShell/AppWiring.swift`, `AppShell/StandInBanner.swift`, `Platform/BackgroundUploadTransport.swift`,
  `Screens/DeviceServices.swift`, `Screens/VisitListScreen.swift`, `Screens/VisitScreen.swift`, `Screens/FormKit.swift`,
  `Screens/RecordForms.swift`, `Screens/ProjectListScreen.swift`, `Screens/StepViews.swift`,
  `Capture/RoomScanScreen.swift`, `Capture/MeasurementFields.swift`, and `ios/project.yml` (Release post-build step).
  Release's built-in server address is `https://invalid.invalid/v1` until the server has a public https address.

- If `swift test` crashes with signal 11 right after a change to a CaptureModels struct, the incremental build is
  stale: `rm -rf ios/Packages/CaptureKit/.build` and run again.

## Session log

- 2026-12-15: Verified Hub, psdraft, plancheck facts (read-only clones). Swift 6.0.3 installed. Docs written (L-01).
- 2026-12-15: Utsav's updated requirements and samples added. Foundation L-02..L-06 done; `make test` green.
- 2026-12-15: Branch pushed. Agent E merged after rerunning tests (Swift 58, server 42, validator 26). Fixed the
  assumed_now comparison (one shared rule: lumber actual sizes count as nominal). Contract: `questions_error_code`,
  item `required_if_present`/`question_key`/`help` (server to fill them during Agent D integration), `code` no longer
  a never-log field.
- 2026-12-15: Agent B merged (Swift 89 tests). Added journaled `captureState` to the visit model.
- 2026-12-15: Agent D merged, Agent E's checklist provider wired into the server. Fixed the log scrubber after the
  `code` change (a `code` field is kept only if it is a contract error code). New codes NOT_FOUND,
  DOWNLOAD_URL_EXPIRED, VISIT_STUCK; stand-in `alert_email`. Tests: Swift 89, server 97, validator 26.
- 2026-12-15: Agent A and B-09 merged. Same `code` scrubber rule in Swift. API types got public initializers;
  NETWORK_UNAVAILABLE and `app.log_dropped` added. Tests: Swift 161, server 97, validator 26.
- 2026-12-15: Review (R-01/R-02) merged and every bug it found fixed: newer-app journal lines refused not truncated;
  one ≥3-character null-reason rule (app + validator); sealing allowed before linking, no re-linking after; package
  never rebuilt once queued; staging copies cleaned; end-before-start refused; corrections keep the first origin and
  refuse when files were freed; sealed-but-unqueued visits queued at every run; token refresh single-flight;
  re-measured wall types applied to their walls; assumed_now equal answers allowed, whole-value re-check; unknown
  answer types answerable; MANIFEST_EXISTS says identical/different and the app blocks on "different"; corrupted
  package files stop the visit instead of retrying forever; clock jumps capped; server: visits only on projects the
  engineer can see, log scrubber matches the app's, production guard fails closed; iOS: free-space status refresh,
  Release never uses the demo server, local-network ATS for the dev server. Tests: Swift 273, server 115, validator 51.
- 2026-12-15: Agent C merged. Lead integration L-07 (see table). PR #1 had been merged into main by Talha with the
  docs and foundation; main merged back into the branch. Tests: Swift 228, server 97, validator 26.
- 2026-12-16: macOS build loop: fixed a SwiftUI multi-variable @State, main-actor start-up, an exhaustive switch,
  a public initializer, CI flakiness (ECR image mirror, Apple Silicon + Intel runners, grep exit code). The app
  compiles on both runners; Release refuses while stand-ins are active. Device-test guide written; dev server address
  editable on the sign-in screen; local-network ATS. Status: WAITING FOR DEVICE TEST.
- 2026-12-16: Agent B fixes from iPhone test 1 (A2 same-side walls and open spaces, A3 outline gaps and possible
  furniture, A4 origin check, A5 wall notes); 11 new log events; no package format change. Tests: Swift 305, server
  115, validator 51.
- 2026-12-16: B1 accuracy script and B3 device-mirror tests (build agent). Bugs found by the new tests and fixed:
  a failed Start (disk full) left an empty visit in the list; a full disk on the save after a PUT was reported as
  "No connection" and marked the stored file failed; a server that lost the visit (VISIT_NOT_FOUND) blocked the upload
  forever (now registers again once); two overlapping runs of one visit (launch + network monitor) sent every file
  twice (now one run per visit); nothing resumed uploads after signing in again (now `SessionKeeper` posts
  `.siteCaptureSignedIn` and `UploadCoordinator` resumes). Tests: Swift 290 (1 skipped: known bug), server 115,
  validator 51, accuracy 22.
- 2026-12-16: B4/B5/B6 (server): real connections ready behind settings with check scripts, Dockerfile + `/ready` +
  `docs/DEPLOY.md`, security review with 18 fixes (`docs/SECURITY_REVIEW.md`). Unknown emails now get
  AUTH_CODE_INVALID; Fable needs `FABLE_MODE=bedrock`. Tests: server 148, validator 51, contracts green.
- 2026-12-16: V-00 v2 docs-first (design agent, branch `v2-docs` from `claude/site-capture-v2`): v2 architecture,
  implementation brief (exact paths and signatures for Agents A and B), test plan, device steps V-T01..V-T14; package
  v2 additions kept under format 0.1 (D-23..D-29), validator v2 rules + 52 tests, v2 sample; contracts (events, codes,
  resumable endpoints). v0.1 samples byte-identical. Tests: Swift 347, server 148, validator 103, contracts green.
- 2026-12-16 (later): Lead: A1 (photo/voice checks, mirroring bar), A6 (`ItemEvidence`, AutoProgress both ways),
  A7 (floor model known; orphan photos/notes protected, B3 known bug fixed), A8 guide + debug fast path, B2. Merged
  the A2-A5, B1/B3 and B4-B6 agent branches. Swift 349, server 148, validator 51, tools 22. v2 branch created from
  v1; v2 docs agent started.

- 2026-12-16: B6 app security review (10 fixes, `docs/SECURITY_REVIEW.md` App) and B7 layout review (11 fixes,
  `docs/LAYOUT_REVIEW.md`). Tests: Swift 363 (16 new), server 148, validator 51, accuracy 22.
- 2026-12-16: V-A1..V-A10 (v2 Agent A, branch `v2-agent-a` from `claude/site-capture-v2`): v2 models, `Capture3D`
  target, v2 assembly + checker, resumable uploads with the Wi-Fi rule, server resumable endpoints (local stand-in +
  GCS adapter with fakes), visit-flow step; end-to-end Linux test through our real server. Nothing on a device:
  everything camera/LiDAR/AR/background is NEEDS DEVICE TEST. Tests: Swift 450, server 155, validator 103, tools 22,
  contracts green.
- 2026-12-16: v2 Agent B (branch `v2-agent-b`): V-B1..V-B8 app code in `ios/App/Capture3D/` and `ios/App/Platform/`
  plus the step, settings, visit-list and wiring edits. Written against the brief's CaptureKit signatures before Agent
  A's interface commit landed; not compiled anywhere yet (macOS CI after the merge). Everything NEEDS DEVICE TEST.
- 2026-12-16: V-INT v2 integration (branch `claude/site-capture-v2`): the merged A+B app already compiled on the
  macOS runner; fixed the places where it used the brief instead of Agent A's API (the v2 step never showed, Wi-Fi
  waits, IDs, world-map folder, video recovery orphans) and the openapi/DEPLOY gaps; one new Swift test. Tests: Swift
  469, server 168, validator and contracts green; ios-build green. Everything v2 on a device: NEEDS DEVICE TEST.
- 2026-12-16: Part B independent review: 11 findings fixed on `partb-fixes` with the reviewer's failing tests plus
  new ones. Tests: Swift 383, server 161, validator 51, accuracy 31.
- 2026-12-16: v2 review C fixes (branch `claude/site-capture-v2`). D-30: v2 data moved out of the v0.1 files into the
  new `capture_v2.json`; the v0.1-era validator now accepts the v2 sample (it refused it with 52 errors). Plus PLY body
  checks, upload fixes (background transport reads storage answers like the foreground one, no endless re-send of a
  changed file, unique chunk names, setting off = v1 upload), two server log/path fixes, video policy at the real
  bit rate, video writer fixes, RoomPlan sessions as scan frames. Tests: Swift 479, server 170, validator 119. CI at `01c38b2`: Linux "ci" run 49917262339 green; macOS "ios-build" run 49917262260 green on both runners (app compiles). Everything on a device NEEDS DEVICE TEST.
- 2026-12-16 (evening): Independent reviews of Part A (12 failing tests: job-type extras, pre-filled defaults, stale
  origin words, floor model of pending rooms, repeated recovery logs, flat black AR frames...) and Part B (11
  findings: parallel code guessing, case-insensitive manifest name, /logs ownership, scrubber parity, compare.py
  encodings/feet-inches/duplicates, temp files, ID newline) all fixed. App B6/B7 merged; stand-in `server_address`.
  Tests: Swift 383, server 161, validator 51, tools 31. Status back to WAITING FOR DEVICE TEST.
- 2026-12-16 (night): v2 review C fixes merged (D-30: v2 data only in new files; a checked-in copy of the v0.1
  validator accepts the v2 sample); lead wired the upload queue to the "3D scans and video" setting (off = v1
  uploads) and merged the latest v1. Status: WAITING FOR DEVICE TEST.
- 2026-12-17 00:16 UTC: Safety-net session checked: Parts A, B and C done and independently reviewed; CI green on both
  branches (v1 `196ff7c`, ios-build green at `8cb62f1`; v2 `9b6776b`, all checks green). Marked ROUND 2 STATUS: ALL PARTS COMPLETE.
- 2026-12-17: Low-storage warnings wired into the app (spec "warns before storage runs low"): StorageGuard
  thresholds were tested but no screen used them. Now: under 3 GB a warning with the photo count before a visit
  starts ("Start anyway" / "Cancel"); under 1 GB an orange banner on the visit; under 300 MB a red banner and photos
  and room scans refused with the reason (voice notes and typed values still work, so the visit can be sealed).
  `VisitFlow/StorageAdvice.swift` + 5 tests; app wiring NEEDS DEVICE TEST (`docs/DEVICE_TEST.md` L-1..L-3).
- 2026-12-17: UX pass and ProStruct look (UX-1..3). Theme from the PM hub; capture screens (camera Done and multi-shot,
  tap-to-record, length fields, room names); visit screens S1-S20 by an agent (delete by mistake, no lost forms,
  automatic GPS, Main house, Next button, review "Still to do" first, plain names, upload advice, offline line).
  Lead: error messages without "Fable"/"plan gen", removal log events, dark-mode contrast, wall/room IDs off the
  room-scan screen. v1 merged into v2; v2 3D scan/video screens themed, coverage in words (UX-P8). Swift 407 (v1) /
  485 (v2), server 161 / 170, all pass. All screen changes NEEDS DEVICE TEST (U-1..U-11).
- 2026-12-17: Simulator screenshots (`docs/screenshots/`, workflow `screenshots.yml`, commit message `[screenshots]`;
  test builds' `-screenshotMode` hides the test-build bar). Found and fixed: Sign in hidden behind the iPhone number
  pad (6 digits now sign in, keypad button), a failed sign-in save said "no connection", and Arrive listed GPS twice
  (step line + ARR-3): now one line "GPS, date and time" with "Can't do this? Give a reason".
- 2026-12-17: Hub CP sign-in (server): `ENGINEER_ACCESS=hub_cp` (default with the real Hub) lets any Hub CP sign in via Hub's `POST /v1/cp/verify`; projects from `projects_v2` only (no `project/:id`), files only for a project in that list; access re-checked with Hub at each refresh (Hub down -> allowed). Docs: ARCHITECTURE §4-§5, HANDOFF H-1/H-2/§6.1 + "Found in Hub", RISKS Q-02/Q-03. Server 175 tests, `make test` green. Never run against the real Hub.
- 2026-12-17: Hub project types. Hub has 12 types, the app 4 job types (RISKS Q-18). Server maps Load-Bearing Wall
  Removal to remodel and sends two optional fields on every project (`hub_project_type`: our own name for the type,
  never Hub's text; `site_capture_support`: set_up / not_set_up / unknown; `contracts/api/openapi.yaml`). The app
  names the type in the project list and shows a plain note on a "not set up" project (deck, retaining wall, new
  home, civil, inspections) while still letting the visit start. Demo server has a made-up deck project. Steps that
  change with the project type wait for Q-18 (new job types change the package format). Swift 410, server 176.
- 2026-12-17: Fable once per project (server): Fable's items stored per project number + job type in `state.json` (`fableCache`, fingerprints only, no scope text), reused until the input, prompt, schema or model changes; failures never stored, 5-minute wait per project; one shared call for simultaneous requests; warm-up from `GET /projects` (background, 2 at a time, `FABLE_WARMUP`, `FABLE_WARMUP_MAX`, `FABLE_CACHE_MAX`, `FABLE_RETRY_AFTER_SEC`). No contract change. Fake client only, never run against Bedrock. Server 196 tests, `make test` green.
- 2026-12-17: Demo video pipeline. `ios/UITests/DemoTour.swift` uses the app on the simulator (demo server, made-up
  projects) paced to a narration (`tools/demo/narration.json`, audio by Piper with the LibriTTS voice, CC BY 4.0, free,
  made on our side: `tools/demo/make_narration.py`); `.github/workflows/demo-video.yml` records the screen on iPhone
  and iPad, `tools/demo/mux_demo.py` lays the voice over it; videos go to the branch `claude/demo-media`. Commit
  message tag `[demo-video]`. Test builds' screenshot mode now shows a dot where the screen is touched
  (`AppShell/TouchDots.swift`, not in Release). Camera and LiDAR can't run on a simulator: narrated, not shown.
- 2026-12-18: Round 3 started on `claude/site-capture-round3`. Parts A, B, D2 merged (Swift 513, server 227, validator 78 tests; ci green, app compiles on macos-15). Fixed a chance failure in `server/test/google.test.ts`.
- 2026-12-19: Round 3 resumed by the watchdog (the first session stopped at `3ef0535` with Parts C, D1, E, F merged but
  not marked). At `3ef0535`: `make test` green (Swift 615 test functions, server 227), ci green, app compiled on macOS at
  `f01b8be` (no app change since). Independent review of each Part started.
- 2026-12-19: Independent review of every round 3 Part (six reviewers, each in its own worktree). 16 defects fixed
  with failing-first tests, documents corrected, open findings listed above. `make test` green: Swift 632, server 227,
  validator 178, accuracy 31, expo 3, export 38, sheets 101. App files touched by the reviews (uncompiled on Linux):
  `Screens/DrawingPinViews.swift`, `Screens/RecordForms.swift`.
- 2026-12-19: Round 3 complete at `ae63c57`: ci and ios-build green. Next: Talha's device test of the round 3
  sections, Utsav's answers, then decide on the open review findings.
- 2026-12-19: Independent round 3 review on `claude/site-capture-round3-review`: 4 data fixes with failing-first tests, parity test, docs; report in `docs/ROUND3_REVIEW.md` (merge after the visit-type confirmation and pin-size screen fixes).
- 2026-12-20: Round 3 fixes after Talha's decisions on `claude/site-capture-round3-review` (15 commits, failing-first
  tests where the logic is in CaptureKit or the validator); ROUND3_REVIEW top section, §6 phone test, DEVICE_TEST
  and GO_LIVE updated. `make test` green locally (Swift 650, server 227, Python suites). Two app commits did not
  compile on the Mac at first (fixed in `4aceaa8`, `756aa35`). ci, ios-build and screenshots green on `e7bbcac`.
  Next: Talha's phone test (ROUND3_REVIEW §6), then Talha decides on the merge into v1.
- 2026-12-19: v2 brought up to date with v1 (20 commits: Google sign-in, projects downloading by themselves, Face ID
  lock, Download all, iPhone and iPad in every build, the new scan camera screen, Render, Expo, PostHog, Slack
  alerts, GO_LIVE). Three conflicts, both sides kept: `Info.plist` (Face ID text + v2's camera text),
  `server/src/config.ts` (resumable upload settings + PostHog and Google settings), `RoomScanScreen.swift` (v2's
  scan frame for the room scan + v1's keep-awake, live outline updates and test scan). Swift 542, server 231, all
  pass on Linux. The merged room scan screen is compiled on macOS by CI only: NEEDS DEVICE TEST. Round 3 is not in v2.
- 2026-12-20: v2 merged onto main (branch `claude/site-capture-v2-on-main`): 13 conflicts resolved (main wins), new round 3 + v2 sample, D-V2M-1..3, `docs/V2_MERGE.md`. `make test` green (Swift 750, server 238). Talha's phone test next.
- 2026-12-20: Job types in Hub wording on `claude/site-capture-job-types` (D-JT-1..8, `docs/JOB_TYPES.md`): five new job types, Hub mapping, DRAFT deck/retaining wall/legalization items, `optional_for_job_type`, older-app safety header, two new made-up samples. `make test` green (Swift 759, server 240). CI: see the last commit's checks.
- 2026-12-21: Plan generator hand-off part 2: app records wall line, tape-check corners, member use/ends, chimney point + serves pick list in `plangen_fields.json` (D-PG-9, D-PG-11); new sample `V20270119-H6G2P4ND`. Swift 762 on Linux.
- 2026-12-21: Plan generator hand-off part 1 (branch `claude/site-capture-plangen-handoff`): export in the bucket after finalize, agreed format, samples for all six packages, `docs/PLANGEN_HANDOFF.md`, D-PG-1..10.

## 20 Dec 2026: going live on Render

- Server live on Render at `https://site-capture-test.onrender.com` (Blueprint from `main`), `/ready` ok, storage `gcs` (bucket `prostruct-site-capture-prod`).
- Stand-ins off: `hub_auth`, `hub_projects`, `storage_bucket`, `apple_team`, `server_address` (D-DEPLOY-2). Release builds now use the Render address.
- Still active: `question_source` (Utsav), `fable_checklist` (AWS key), `standard_checklist_approval` (US engineer), `alert_email` (Slack on Render to confirm).
- 2026-12-21: Spec alignment on `claude/site-capture-spec-align` (SA-1..SA-5): Fable reads drawings and photos,
  hold-to-talk voice notes, 3D scans and video on in Debug/preview, Hub link-back endpoint, `docs/SPEC_TRACE.md`.
  `make test` green on Linux (Swift 757, server 255, Python suites). ci and ios-build: see the report.
- 2026-12-22: Release 1 on `claude/site-capture-release-1`: job types + spec alignment + plan gen hand-off merged, Utsav's tape-check wall rule (D-PG-12), plan gen sample renumbered to visit 9, date-based test fixed. `make test` green on the Mac. `docs/RELEASE_1.md`.
