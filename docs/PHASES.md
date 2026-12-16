# Phases

Task IDs are used in commits, `docs/PROGRESS.md` and `docs/TEST_PLAN.md`. "Device check" = something only Talha can
test on a real iPhone/iPad; until then it is marked `NEEDS DEVICE TEST`.

## Is one week realistic for v1?

**Writing the v1 code: yes, roughly, with parallel agents. A v1 that is proven on site: no.** These parts cannot be
proven inside a week from a Linux machine:

- RoomPlan accuracy, multi-room merge and multi-floor origin (needs device tests, then site tests).
- Background upload on a real network, battery-drain and force-quit tests.
- The real Hub sign-in, the bucket, Utsav's real question export, the AWS key and Apple Developer access. Each is a
  stand-in until someone provides it.
- The acceptance items (3 accuracy sites, 5 pilot visits, EOR sign-off) take weeks of field work.

**Proposal:** call week 1 "v1 code complete + first device test". Field validation follows as phase 8. If time runs
short, cut in this order (last first): (1) the drawings viewer becomes a plain file list opened with iOS Quick Look,
(2) ground slope and nearby structures fall back to photo + typed note, (3) corrections start blank but keep
`replaces`. Never cut: crash-safe saving, review gate, checksums, manifest last.

## Phase 0: docs and foundation (lead). Done when every item below is committed and `make test` passes

| ID | Task | Depends | Tests |
|---|---|---|---|
| L-01 | Docs (this set) | - | review |
| L-02 | Repo layout, Makefile, CI (Linux: Swift, server, validator; macOS: iOS build) | - | CI green |
| L-03 | `CaptureModels`: schema types, units, IDs, evidence, errors, log events, stand-in registry | L-04 | `swift test` |
| L-04 | Package JSON schemas v0.1 + site questions/answers reader types | - | validator tests |
| L-05 | API contract (`contracts/api/openapi.yaml`), `errors.json`, `log-events.json`, `standins.json` | - | contract tests |
| L-06 | Made-up remodel sample package + validator `validate_package.py` | L-04 | sample passes; broken copies fail |

## Phase 1: app core (Agent A). Owns `CaptureCore/`

| ID | Task | Depends | Tests | Device check |
|---|---|---|---|---|
| A-01 | Visit store: append-only journal + snapshots, atomic file writes | L-03 | kill-mid-write tests | - |
| A-02 | Crash recovery on launch: replay journal, find orphan files | A-01 | corrupted-tail tests | force-quit during photo |
| A-03 | Package assembler: write JSON files, SHA-256 + MD5, manifest builder, correction carry-over | A-01 | sample round-trip passes validator | - |
| A-04 | Upload queue state machine: per-file states, retries with backoff, resume, manifest last | A-03 | fake transport: drops, 403, expiry | airplane mode, background |
| A-05 | App log buffer: on-disk ring, scrubber, batch send | L-03 | scrubber blocks GPS/email | - |
| A-06 | Storage guard: free-space checks, warnings, delete-after-confirm rules | A-04 | thresholds | low-storage phone |

Done when: all tests pass on Linux, and a visit written, "crashed" and recovered in tests produces a package the
validator accepts.

## Phase 2: capture (Agent B). Owns `FloorPlan/` and `ios/App/Capture/`

| ID | Task | Depends | Tests | Device check |
|---|---|---|---|---|
| B-01 | Floor-plan merge: rooms to one plan per building, wall de-duplication, origin, axes | L-03 | geometry fixtures | - |
| B-02 | Multi-floor origin fallback: two taped reference points per floor | B-01 | fixtures | NEEDS DEVICE TEST |
| B-03 | Wall-type thickness: measured once per type at an opening, applied to walls | B-01 | unit | - |
| B-04 | Tape-check scale: compare taped vs plan length, warn over 1 in or 2% | B-01 | unit | NEEDS DEVICE TEST |
| B-05 | RoomPlan capture screen + export (USDZ + room JSON) adapter | B-01 | macOS build | NEEDS DEVICE TEST |
| B-06 | Photo capture with tags (room, item, element, wall, GPS, pose when in a scan) | A-01 | macOS build | NEEDS DEVICE TEST |
| B-07 | Voice notes: hold to record, on-device transcript | A-01 | macOS build | NEEDS DEVICE TEST |
| B-08 | Typed measurement entry (feet-inches keypad) tied to a wall | L-03 | unit (parsing) | - |

## Phase 3: screens (Agent C). Owns `ios/App/Screens/`, `ios/App/AppShell/`

| ID | Task | Depends | Device check |
|---|---|---|---|
| C-01 | Sign-in (email code) + offline signed-in state + stand-in banner | L-05 | NEEDS DEVICE TEST |
| C-02 | Project list + offline download (files, checklist, questions) | C-01 | NEEDS DEVICE TEST |
| C-03 | Drawings viewer (PDFKit) | C-02 | NEEDS DEVICE TEST |
| C-04 | Visit flow: arrive, building setup, rooms, wall types (measured at an opening of a scanned wall), structure, site, utilities, measurements, plan gen questions, review | A-01, B-* | NEEDS DEVICE TEST |
| C-05 | Structured forms: walls/openings, members, foundation, sheathing, hardware, chimney, roofing, site values | L-03 | - |
| C-06 | Plan gen question forms (member, dimensions, choice, yes_no, unknown→text); assumed_now after answer | E-02 | - |
| C-07 | Review gate + reason entry; seal visit | E-03 | - |
| C-08 | Upload status (Saved on iPad / Uploading % / Uploaded), free-space prompt | A-04 | NEEDS DEVICE TEST |
| C-09 | Start a correction from an earlier visit | A-03 | - |

## Phase 4: server (Agent D). Owns `server/` except `server/src/checklist/`

| ID | Task | Depends | Tests |
|---|---|---|---|
| D-01 | Skeleton: config, structured logs, error responses, health, stand-in guard | L-05 | unit |
| D-02 | Auth: email-code relay with allow-list, own sessions, refresh | D-01 | fake Hub |
| D-03 | Hub read-only client: projects, project, files; strips client fields | D-02 | fake Hub fixtures |
| D-04 | Visits + signed PUT URLs (generation-match 0), our bucket only | D-01 | fake storage |
| D-05 | Verify (size, MD5) + finalize (schema check, manifest last, immutable) | D-04 | fake storage |
| D-06 | Monitoring: per-file tracking, stuck-visit sweep, alerts with dedupe | D-05 | clock-driven tests |
| D-07 | App log intake (scrub again server-side) | D-01 | unit |

## Phase 5: checklist (Agent E). Owns `Checklist/`, `shared/checklists/`, `server/src/checklist/`

| ID | Task | Depends | Tests |
|---|---|---|---|
| E-01 | Standard lists per job type (ADU, garage conversion, addition, remodel), DRAFT | L-03 | coverage of plan gen values |
| E-02 | Site question reader (format 0.2-draft, version check, unknown types → text) + stand-in source | L-04 | Utsav's sample |
| E-03 | Merge rules: never remove a standard item; review gate rules | E-01 | unit |
| E-04 | Fable prompt + call (Bedrock) + output schema validation + token/cost log | D-01 | fake model client |
| E-05 | Fallback when Fable fails or is a stand-in | E-04 | unit |

## Phase 6: review (Agent F, after 1-5 are merged)

| ID | Task |
|---|---|
| R-01 | Review against the spec, plan gen requirements and this doc; report gaps |
| R-02 | Try to break offline, crash and upload behaviour in tests; add failing tests for each break |

## Phase 7: device test (Talha). Status becomes WAITING FOR DEVICE TEST

T-01..T-12 in `docs/TEST_PLAN.md` §4. Done when Talha reports results and the lead has fixed what failed.

## Phase 8: field validation (after v1 device test)

3 accuracy sites with as-builts, 5 pilot visits through psdraft, EOR sign-off on 3 jobs. Owners: Talha, US engineers,
Utsav, Aakash.

## v2 (after Talha confirms v1)

V-01 ARKit mesh scans (exterior, attic, crawlspace) with USDZ + PLY · V-02 video with per-frame pose (AVAssetWriter
from ARKit frames), Wi-Fi-only upload by default · V-03 shared scan frame for photos and notes · V-04 resumable
uploads for large files.

Design and work split: `docs/V2_ARCHITECTURE.md`, `docs/V2_IMPLEMENTATION_BRIEF.md` (task IDs V-A1..V-A10 for Agent
A, V-B1..V-B8 for Agent B, exact names), `docs/V2_TEST_PLAN.md`. Package additions: `docs/PACKAGE_SCHEMA.md` §7.

| Owner | Folders |
|---|---|
| Agent A (CaptureKit + server) | `Sources/Capture3D/` (new), `Sources/CaptureCore/`, `Sources/VisitFlow/`, `CaptureModels/V2Files.swift` + the listed additive edits (lead-approved), `Package.swift`, `Tests/`, `server/` |
| Agent B (iOS app) | `ios/App/Capture3D/` (new), v2 edits in `ios/App/Capture/`, `Screens/`, `AppShell/`, `Platform/`, `ios/project.yml` |
| Lead | `contracts/`, `tools/`, `samples/`, `CLAUDE.md`, the rest of `CaptureModels/` |

Done when: `make test` green with every U/I test of `docs/V2_TEST_PLAN.md`, the app compiles on macOS CI with the v2
setting on and off, and Talha has run V-T01..V-T14 (until then everything on a device is NEEDS DEVICE TEST).
