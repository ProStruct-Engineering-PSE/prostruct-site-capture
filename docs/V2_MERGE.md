# v2 merged onto main (branch `claude/site-capture-v2-on-main`)

2026-12-20. Branch `claude/site-capture-v2-on-main` = `main` (`0a4c3ef`: v1 + round 3 + review fixes + go-live config)
with `claude/site-capture-v2` (`d8206f6`: video, LiDAR mesh, scan frames, resumable upload) merged in with a real
merge commit (`cef5b17`). Not merged into `main`; no pull request. Talha's lead merges after reading this.

## 1. In one paragraph

The merge had the 13 expected conflicts. All are resolved with main's behaviour kept and v2 adapted to it. v2 stays
behind the Settings switch **3D scans and video (v2 test)**, now **off by default in every build** (D-V2M-2).
(Update 21 Dec 2026, D-SPEC-2: the switch is now called **3D scans and video** and is **on by default in Debug and
preview builds**, still off in Release until the v2 device tests pass.) With the
switch off the app, the package and the server behave as on `main`. `make test` passes on Linux (Swift 750 tests,
server 238, every Python suite, contract checks). The app compiled on the macOS `ios-build` workflow. None of the v2
capture screens has run on a phone: **NEEDS DEVICE TEST**.

## 2. What conflicted and how it was resolved

| File | Resolution |
|---|---|
| `contracts/log-events.json` | Both sides' events kept (round 3: framing/pin/mode; v2: mesh, frame tie, relocalise, Wi-Fi wait), sorted. `LogEvents.swift` **regenerated** with `tools/contracts/gen_swift.py`, not hand-merged. |
| `tools/schema/build_schemas.py` | Round 3 schemas (`framing_plan`, `drawing_pins`, new optional fields) and v2 schemas (`v2-additions/`) both kept; schemas regenerated. `v0.1/` output is byte-identical to main's. |
| `tools/validator/validate_package.py` | Round 3 checks and v2 checks both run. In `check_evidence` main's rule is kept (absent optional field = no reason needed; present and null = reason needed; `x-null-reason` links). v2's checklist-captures loop now survives `captures: null` (a round 3 robustness test caught a crash). |
| `tools/samples/make_samples.py` | Both sides added a "package 3". Main's keep their numbers (3 structure-only, 4 check-drawings); v2's sample is now **package 5** (same visit ID `V20261218-M3SH8VD2`, rebuilt on main's package 1, so it also has `framing_plan.json`). New **package 6** `V20270112-C4M8V2QX`: a structure-only visit with framing on the sketch grid **and** v2 files (exterior + crawl-space mesh, one video, `scan_frames.json`, `capture_v2.json`). All made up. Samples regenerated. |
| `CaptureModels/VisitDraft.swift` | Round 3 fields (`visitMode`, `drawingPins`, `framingRuns`, ...) and v2 fields (`meshes`, `videos`, `scanFrames`, `v2Positions`) both kept. |
| `FloorPlan/CaptureState.swift` | Both `framingRecheck` (D-R3-3) and `roomPlanFrames` (v2) kept, both decoded with defaults. |
| `CaptureCore/PackageAssembler.swift` | Both: `drawing_pins.json` when there are pins, then photos/notes as v0.1, then v2 files only when present. |
| `VisitFlow/Steps.swift`, `StepNavigation.swift` (+ `VisitModes.swift`) | Main's mode-based step plan kept. "3D scans and video" added to it as an optional step in every mode, only with the switch on (**D-V2M-1**). v2's `visible(v2Enabled:)` and `next(in: [VisitStep])` removed; `steps(for:v2Enabled:)`, `plan(_:v2Enabled:)`, `next(in:v2Enabled:)`, `progress(_:review:v2Enabled:)` take the switch, default off. |
| `ios/App/Screens/StepScreen.swift` | Main's header badge (D-R3-4), "Step n of N" / "Optional step" title and Next kept; Next passes the switch. |
| `ios/App/Screens/TaskCard.swift` | Main's progress-bar label kept. |
| `docs/PROGRESS.md` | Both histories kept, plus the merge entry. |

Also changed (not conflicts): v2's tests adapted to visit modes; main's mode tests ignore the v2-only step; the
"old reader accepts v2" test now uses main's pre-merge validator (`tools/validator/compat/pre-v2/`, **D-V2M-3**,
replacing the v1-era copy that round 3 had already outgrown); Swift/Python parity test extended with 7 v2 scan-frame
cases next to framing and pins; new `AllSamplesCheckerTests` (the on-device check accepts the draft behind every
sample); new server test `render-config.test.ts` (main's `render.yaml` settings load in development mode with v2's
defaults; every sample's manifest and paths pass the server's checks).

## 3. What changed for main's behaviour (switch off)

Nothing intended, and the tests say nothing:

- **Steps:** every visit type's step list, numbers, "n of N steps done", Next and Review are main's
  (`testStepHiddenWithTheSettingOffAndOptionalInEveryModeWithItOn`, all `VisitModeStepTests`).
- **Upload:** single PUT as in main, no Wi-Fi rule (`UploadQueue(v2Enabled:)`, `V2GatedNetwork`, v2's tests).
- **Package:** a visit without v2 captures assembles exactly as before (`testV1VisitUnchanged`); room scans open no
  scan frame with the switch off.
- **Server:** v2 adds the resumable upload routes and three optional settings (`MAX_RESUMABLE_FILE_BYTES` 4 GiB,
  `RESUMABLE_CHUNK_BYTES` 16 MiB, `RESUMABLE_SESSION_TTL_SEC` 6 days). No new required variable; `render.yaml`,
  `contracts/standins.json`, the Release server URL (`https://site-capture-test.onrender.com/v1`) and
  `check_standins.py --release/--store` results are unchanged.
- **One deliberate change:** Debug builds no longer have v2 on by default (D-V2M-2). Release was already off.

## 4. Risks

1. **Never run on a device.** Mesh scan, video, placing scans, the Wi-Fi rule and background upload: NEEDS DEVICE TEST.
   The merged room-scan screen (main's scan screen + v2's scan frame) also only compiled on CI.
2. **Real Google Cloud bucket.** The resumable upload was tested against the local stand-in bucket and with recorded
   GCS answers, never against `prostruct-site-capture-prod`. Big videos on Render are the first real test.
3. **Render disk/time.** Video uploads go straight to the bucket (resumable session URLs), not through the 5 GB Render
   disk, but a slow phone link can keep a session open for days (6-day limit).
4. **psdraft.** Packages with v2 files have extra files that psdraft ignores today (D-30, Q-14). A pre-v2 reader
   accepts them (tested), but nobody downstream uses meshes or video yet.
5. **Pre-existing on main, not from v2:** `render.yaml` sets `POSTHOG_HOST`, and the server refuses to start when
   `POSTHOG_HOST` is set without `POSTHOG_API_KEY`. The comment in `render.yaml` says the key may be left empty; it
   may not. Fine as long as the key is set on Render. Not changed here (main wins).
6. **Sheets.** Visit-level sheets all open from `Presenter.swift`. v2's capture screens open their own "Place in
   building" sheet inside the full-screen capture, the same way main's room scan opens its alignment sheet.
7. **Server deploy order.** Merging into `main` redeploys Render. The new server accepts every older package (tests),
   so deploy-before-app (D-R3-6) still holds.

## 5. Recommendation

Merge into `main` after Talha's short phone test in §6 (at least steps 1 to 4). The switch-off path is covered by tests
and is main's code; the switch-on path is new on a phone and only Talha can check it.

## 6. Phone test order for Talha

Full steps: `docs/DEVICE_TEST.md`, section "v2 device tests (merged app...)". In this order:

1. **V-T00** switch off: the app is the live app (each visit type, one upload).
2. **V-T01** switch on: the optional step appears in each visit type, numbers unchanged.
3. **V-T03 + V-T04** an exterior mesh scan, upload to the dev server, open the `.usdz` on the Mac, validator `VALID`.
4. **V-T06** record one minute of video; write down the format line; it plays in QuickTime.
5. A **Structure only** visit with one framing run placed and one attic or crawl-space scan (**V-T05**); upload;
   validator `VALID` (the round 3 + v2 package on a real phone).
6. Then the rest: V-T07 interruptions, V-T08 to V-T11 placing, V-T12 heat, V-T13 force-quit, V-T14 Wi-Fi rule.
