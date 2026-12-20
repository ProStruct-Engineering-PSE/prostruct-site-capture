# Round 3 review

## Fixes after Talha's decisions (20 Dec)

Talha accepted all six recommendations of §5 (recorded as D-R3-1 to D-R3-6 in `docs/DECISIONS.md`). One fix per
commit on `claude/site-capture-round3-review`; where the logic is in CaptureKit, the server or the Python tools, a
test that failed first comes with it. Nothing here has been run on a device: everything on the phone is still
**NEEDS DEVICE TEST**.

| Commit | Fix |
|---|---|
| `f899f6b` | DECISIONS: D-R3-1..6. GO_LIVE §8: the round 3 server goes live **before** the round 3 app (the v1 server refuses every package with `visit_mode`) |
| `af7906d` | D-R3-1: changing the visit type asks first: "Change to Everything?", "N more items needed. Nothing you recorded is deleted.", **Change** / **Cancel** |
| `1bddf41` | D-R3-2: a pin can only be about a form or measurement item. The item picker, the pin sheet, the on-device check and the validator all refuse location and time, photo items, room scans and note items; parity test +4 cases (27 in all). Sample `V20270105-D7W3K9PB` changed to match (its two utility pins now a can't-verify pin on FR-4 and a note pin; the utility items closed by the engineer's reason); its sheets refreshed |
| `0365575` | D-R3-3: a rescan of a room, or a re-alignment, flags every post, beam and dragged area placed on that floor "check it". Points never move; **Keep it where it is** clears one. An origin move keeps the flags |
| `1e2c522` | D-R3-4: an optional step with nothing done says **Optional** in grey, never a green "Done" |
| — | D-R3-5: no locating dimensions added to the sheets; still a question for Utsav and the drafters (Q-SH list) |
| `5e0854d` | Visit type help text matches what each type makes optional |
| `db2a4c6` | Pins: 34 pt on screen at every zoom, number in the system font, a tap within 22 pt opens the nearest pin |
| `c4ad53f` | Photo strips (the pin sheet's and every form's) open the photo from Presenter.swift's host, not from the row |
| `66449ad` | Pin sheet: **Cancel** with anything typed asks "Discard this pin?" (**Discard changes** / **Keep editing**) |
| `abbefff` | Framing screen: "Left to right on the plan ↔", "Up and down on the plan ↕", "At an angle: 30° up from left to right". Stored data unchanged |
| `0c16cca` | Framing card: members marked "Not placed on the plan" are not counted as placed ("1 of 5 placed, 4 marked not placed") |
| `e4ea226` | REM-4: card and form both say "Under a new post" |
| `d2902dc` | Small iPhone: wall picker and "How you got these values" put the answer on its own line (no more "No walls y…room first", "Seen, not…easured"); a disabled main button is grey with readable grey text in dark mode; "···" buttons 44 x 44 pt |
| `240d841` | Demo server only: ADU-1 and ADU-2 filed under "ADU" with the real list's titles |
| `4aceaa8`, `756aa35` | iOS build fixes for the two commits above that did not compile on the Mac (`db2a4c6`, `c4ad53f`): a name clash in the pin viewer, and the photo sheet's initializer. `ios-build` now also prints every error line |
| `c450d12`, `30708b1` | Screenshot tour: member forms now get "Can't check the rest" filled in, so the tour places a beam and a post; the pin Discard question is answered |
| `e7bbcac` | Framing screen: the arrows show as plain text, not an emoji; the sketch's top line says "Left to right is the building's first direction" instead of "x runs to the right" |
| `4516498` | Screenshot tour: the visit-type sheet on iPhone (it scrolled under the bar before), the confirmation, the Optional badge, a pin opened by a tap, a beam and a post placed on the plan |

**Still open** (need a package format change or a lead decision; not touched):

| What | Severity |
|---|---|
| Two buildings: floor IDs are shared, so a pin can't say which building | later (contract change, lead) |
| The server does not run the full validator at finalize | later (lead) |
| Validator: `serves: ""`, a strength of 0 and duplicate IDs not reported; a `null` list crashes it (older than round 3) | later |
| Sheets: no locating dimensions (D-R3-5) | waits for Utsav and the drafters |
| Utsav's questions: Q-EXP-1..8, Q-SH-1..5, Q-PIN-2, RF-1's plan generator field | waits for Utsav |
| A rescan can remove a record a pin points at; finishing is then refused with the checker's own words | later (known from round 3) |
| `VisitMode.help` in CaptureModels (lead-owned) still holds the old words; it is no longer shown (the screen reads `VisitModes.help`) | lead may delete it |

CI on the last code commit `e7bbcac`: `ci` green, `ios-build` green on both Macs, screenshot tour green on iPhone,
iPhone dark and iPad (all 15 tour parts passed; pictures committed as `1df33d7`, `df8bd51`, `9bef5e5`).

**Verdict:** **ready to merge into v1** as far as code review can tell: both "blocks merge" items and every "fix soon"
item are fixed, `make test` passes, and `ci`, `ios-build` (both Macs) and the screenshot tour (iPhone, iPhone dark,
iPad: all 15 tour parts pass) are green. Nothing is proven on a phone: do the phone test in §6 first, then Talha decides
on the merge. Deploy order when it goes live: the round 3 server first, then the app (GO_LIVE §8).

Screenshots of the new behaviour (`docs/screenshots/site-capture-round3-review/`): `*-structure-*-visit-type-sheet`
and `*-visit-type-confirm` (iPhone now too), `*-structure-*-step-rooms-optional` ("Optional" in grey),
`*-drawings-*-check-drawings-pins` (three round pins with plain numbers), `*-structure-*-framing-on-plan-post-and-beam`
(joists, a beam and a post placed on the sketch grid). The tour's "tap beside a pin" picture did not come out: in the
simulator the tour can't tell where a pin ends up on screen after the drawing scrolls. The 22 pt rule is covered by
a unit test; check it on the phone (§6 step 7).


Independent review of round 3 (`claude/site-capture-round3`, head `9a36c27`). Everything below is on branch
`claude/site-capture-round3-review`. Written 2026-12-19 by a reviewer who did not write round 3.

Nothing here has been run on a device. Everything on the phone is **NEEDS DEVICE TEST**.

## 1. Verdict

**Merge into v1 after these fixes.** The data side is sound now: the four data defects I found are fixed on this
branch, each with a test that failed first. Two screen problems should be fixed before Talha's device test:

- changing the visit type has no confirmation
- pins on a drawing are too small to tap on an iPhone

Neither problem can lose or invent data. Both need Xcode, so I did not fix them blind.

## 2. Part by part

How I checked, for every part: I ran `make test` on round 3 and on this branch's head. That covers Swift on Linux
with a 6.0.3 toolchain, the server, the validator, the export, the sheets and the contract checks. I read the code
and the new tests. I wrote failing tests for whatever looked weak.

Baseline at `9a36c27`: 632 Swift tests, 227 server tests and every Python suite passed.
On this branch: `make test` passes locally (637 Swift tests, 227 server tests, every Python suite). On GitHub, `ci`
passed on `cb8636a`. `ios-build` passed on both macOS runners on `7acb44b`, the last commit that changed `ios/`; it
does not run for docs-only commits.

### A. Nine checklist items

| | |
|---|---|
| Asked | Exterior wall finish, roof sheathing panel, sill plate species, stud spacing, crawl space cripple wall and outside ground height, chimney extras, what is under each new post at a removed bearing wall, garage slab moisture barrier and attic clear height, plate height per floor. Each with a hidden plan generator field map |
| Delivered | All nine, read from `shared/checklists/standard-v0.1.json`. BLD-4 wall finish. RF-1 roof sheathing. FN-2 sill species, crawl space, cripple wall, outside ground. WT-1 stud spacing. RF-3 chimney extras. REM-4 under each new post. GC-6 slab moisture barrier. GC-7 attic clear height. FL-2 plate height. `plangen_map` is on BLD-4, FN-1, FN-2, RF-1 and RF-3. It is not shown on screen |
| Verified how | Read the checklist file. Tests pass. The server's `standard.ts` strips `plangen_map` before it sends items (server test) |
| Problems | Open from round 3: an office answer giving a concrete strength cannot name its source. Card "Under each new post" but form "Under a new post" (wording). RF-1's `plangen_map` entry has a null path (no plan generator field yet; it is listed in `no_field_path`) |

### B. Visit modes

| | |
|---|---|
| Asked | Full, structure only or check drawings, chosen at visit start. Steps and counts follow the mode. The package says what was out of scope |
| Delivered | `visit_mode` in the manifest; `mode_scope` on the items a mode makes optional; two sample packages. The validator refuses `mode_scope` on an item that mode does not make optional |
| Verified how | Tests. Screenshots of all three tours: Everything 10 steps; Structure only 6 steps plus 4 optional; Check drawings 8 steps plus 3 optional |
| Problems | **No confirmation when the visit type is changed** (one tap saves it; `VisitModes.changeSummary` is written and tested but never shown). Nothing recorded is deleted, and changing back restores the reasons. **An optional step with nothing done shows a green "Done"** (Rooms, structure only). The visit-type help text does not match the steps: Site is still needed in "Structure only", and "Check drawings" also makes wall types and tape checks optional. The server checks `visit_mode` by schema only, not with the full validator. The iPhone screenshot of the visit-type sheet is a copy of the previous picture (same file), so that sheet was never photographed on iPhone |

### C. Pins on an existing drawing

| | |
|---|---|
| Asked | Numbered pins: confirmed, different (with typed corrections), or can't verify (with reason). Each with a photo. An additive package file |
| Delivered | `drawing_pins.json` (optional file). Pins close items as "closed with reason" with `closed_by_pins`, never as typed values. Sample `V20270105-D7W3K9PB` |
| Verified how | Tests. A new parity test: 11 pin cases, both the on-device check and the validator accept or refuse each one, and they agree on all. Screenshots |
| Problems | **Pins are about 10 pt on an iPhone** and only the marker takes a tap (screenshot `iphone-drawings-19`); the number is unreadable. The "Pins" list is the only fallback. **A pin can close items a drawing can't confirm**: "Location and time", "House front", "Scan the rooms". The item reads "closed by pins", not done, so nothing is invented, but required GPS or photo evidence can be skipped. Cancel on a pin throws away what was typed unless photos were taken. Known from round 3: a pin on a floor can't say which building; a rescan can remove a record a pin points at, and finishing is then refused with raw checker text |

### D1. Framing on the plan

| | |
|---|---|
| Asked | Framing runs, beams, posts and direction placed on the floor plan, linked to the framing records |
| Delivered | `framing_plan.json` (optional). Direction lives on the member only. A sketch grid for floors with no scan. Placing is optional and never blocks finishing |
| Verified how | Tests, plus the new parity test (12 framing cases, all agree). New tests on origin moves and on numbers that are not numbers |
| Problems | **Fixed: moving the plan's origin left framing behind** (see §3). **Fixed: NaN and Infinity positions were saved.** Still open: the screen says "Along x →", "Along y ↑" and "N° from x toward y" (see §5). After a rescan, beams, posts and dragged areas are not flagged "check it"; only areas placed by tapping a room are. "Not placed" runs count as placed on the card. No screenshot shows framing actually placed on the plan |

### D2. Plan generator export

| | |
|---|---|
| Asked | Python export: walls as centreline plus thickness, decimal feet, x east, y south, origin at the outside face of the west and north walls; `answers.jsonl` |
| Delivered | `tools/plangen_export/export.py` writes `walls.json`, `answers.jsonl` and `not_verified.json`, plus a README. Sample in `samples/plangen_export/` |
| Verified how | Checked by hand on wall W-1 of the sample. Package (0,0) to (40,0), 5.5 in thick, north is +y. Exported (0.2292, 30.2292) to (40.2292, 30.2292). That is half the thickness (0.2292 ft) inside the west face, and y flipped so the south wall is 30.2292 ft down from the north face. Correct. Also probed with NaN, Infinity and 1e300 |
| Problems | **Fixed: NaN and Infinity** were taken as "point missing" and the run ended with code 0. Now the export stops with code 2 and writes nothing. Open: it assumes every wall line is a centreline (stated in the file). A wall with no thickness is used as its own face (listed in `walls_bounded_without_thickness`). Questions Q-EXP-1 to 8 wait for Utsav |

### E. Draft sheets

| | |
|---|---|
| Asked | Floor plan with written dimensions, foundation plan, framing plan, DRAFT title block, list of unverified items. SVG and PDF |
| Delivered | `tools/sheets/make_sheets.py`. Six pages per sample, on 17 x 11 in |
| Verified how | Turned every page of all three sample PDFs into pictures and looked at them. `pdfinfo` reads every PDF without an error. Dimension text checked against the package: W-1 is 40.0 ft and the sheet says 40'-0"; W-4 is 30.0 ft and the sheet says 30'-0". Probed with NaN, Infinity, huge positions and 3000 items |
| Problems | **Fixed:** a beam 1e12 ft long made the tool use all the memory, and the process was killed. NaN was drawn as "?" without a word. Both are now refused with code 2. **Fixed:** label placement was slow (3000 posts: 11 s, now 0.6 s). Earlier reports of 26 s for 300 items did not reproduce; 300 posts took 2.9 s, so the fix is a speed-up, not a rescue. **Open (content):** only overall wall lengths are dimensioned. Nothing locates the partition (W-5), the doors and windows, the posts or the beams. The foundation and framing plans have no dimensions. The sample house is only two rooms, so a real plan is unproven. In the 31 past survey sets, located dimensions are rare too (written room dimensions on 3 of 31; `docs/FIELD_STUDY.md` §3). The sheets do carry what those sets carry: member sizes, spacing, direction, foundation type and unknowns. The N-1 list shows every null value with its reason and every item closed with a reason. Its text is small and uses package field names (`footing_width_in`). The made-up sample disagrees with itself: wall W-1 is 40'-0" but its tape check says "plan 39'-11 1/2"". The sheet faithfully shows both |

### F. Documents

| | |
|---|---|
| Delivered | `FIELD_STUDY.md`, `PLANGEN_HANDOFF_PROPOSAL.md`, and round 3 sections in GO_LIVE, DECISIONS and DEVICE_TEST |
| Problems | **Fixed:** DEVICE_TEST said the pin screens were "not compiled on this machine". They are compiled by `ios-build`. **Fixed:** PACKAGE_SCHEMA now says `mode_scope` is the marker a reader goes by. The validator checks only that a reason exists, not that it names the mode |

### Did round 3 break v1?

- **Server:** the only change is `server/src/checklist/standard.ts` (the `plangen_map` filter). No new routes. Sign-in,
  project download and the refusal of stand-ins in production are untouched; their tests pass.
- **App:** the v1 screens changed only where round 3 hooks in (StepScreen, VisitScreen, TaskCard, RecordForms,
  Presenter). Sign-in, Face ID, scanning, sealing and upload logic in CaptureKit pass every v1 test. The screens
  themselves are only compiled (`ios-build`), never run.
- **Packages, checked with the real schemas (ajv) and the validator:**
  - Both v1 samples still pass the round 3 validator and are accepted by the round 3 server.
  - The v1 server refuses the two round 3 samples that carry `visit_mode` (`additionalProperties`).
  - The app always writes `visit_mode` (`d.mode` falls back to `full`), so the v1 server would refuse every package
    from a round 3 app.
  - The round 3 server accepts all six samples (v1 and round 3).

## 3. What I fixed (one commit each, test failing first)

| Commit | Fix | Severity it had |
|---|---|---|
| `b90f373` | Moving the plan's origin now moves placed framing with the walls. Before, a post on a corner at (0, 0) stayed at (0, 0) while that corner moved to (0, 15). That is the wrong place on the building, unflagged, in a package that still validated. Sketch runs are left alone. An area placed by tapping a room is not flagged after the move | blocks merge |
| `279835e` | A framing position that is not a number or is infinite is never saved. This covers posts, lines, dragged areas, sketch bearing walls and sketch rooms. All five accepted NaN before | blocks merge |
| `4aadff2` | Validator: refuses NaN, Infinity, -Infinity and 1e999 (which Python reads as Infinity) and names the file. Export: the same, stopping with code 2 and writing nothing | fix soon |
| `afd0958` | Sheets: the same refusal (code 2), plus positions more than 10,000 ft from the plan's zero (memory exhaustion before). Faster label placement; the sample sheets come out byte-identical | fix soon |
| `7acb44b` | New parity test: the on-device check and the validator agree on 23 framing and pin cases. It needs python3, so it is skipped in the Linux Swift CI container and runs on macOS and locally | test only |
| `987ede0` | Docs (DEVICE_TEST, PACKAGE_SCHEMA) | later |

Also already on this branch (earlier review session): `dd3c25f` (demo server items) and `993905e` (screenshot tour).

### Left open

| What | Severity |
|---|---|
| No confirmation when the visit type changes | blocks merge (small: show `changeSummary` in a confirmation) |
| Pins about 10 pt on iPhone; tap only on the marker | blocks merge (give pins a fixed size of at least 30 pt on screen, and accept a tap within 22 pt) |
| A pin can close GPS, photo and scan items | fix soon (needs a rule decision, Q2) |
| Optional step with nothing done shows "Done" | fix soon |
| Mode help text doesn't match the steps | fix soon |
| The pin sheet's photo strip opens a sheet from inside a form row (`MediaViews.swift:34`), against the Presenter rule | fix soon |
| Demo data files ADU-1 under "Site" and ADU-2 under "Utilities", so the structure-only screenshots show them as optional. The real checklist files them under "ADU" | fix soon (demo only) |
| Cancel on a pin throws away typed values | fix soon |
| Framing words "x", "y" and "N° from x toward y" | fix soon |
| Text cut off on a small iPhone ("No walls y…room first", "Seen, not…easured"); dark mode contrast of a disabled "Next" | fix soon |
| After a rescan, beams, posts and dragged areas are not flagged "check it" | fix soon (Q3) |
| Sheets: no locating dimensions | later (Q5, Utsav and the drafters) |
| Two buildings: floor IDs are shared, so a pin can't say which building | later (contract change, lead) |
| The server does not run the full validator at finalize | later |
| Validator: `serves: ""`, a strength of 0 and duplicate IDs are not reported; a `null` list crashes it (older than round 3) | later |
| "···" buttons 28 pt and 36 pt wide; pin numbers in a serif font | later |

## 4. Risks to v1 if merged

- **Server compatibility:** the v1 server refuses every package a round 3 app makes. Deploy the round 3 server before
  or with the round 3 app, never after. The round 3 server accepts old packages, so deploying the server first is
  safe.
- **Untested screens:** all round 3 screens are compiled but have never been run on a device. The v1 flow gains a
  "Visit type" choice at start and new cards on Structure. If they misbehave, the "Everything" visit should still
  work, but that is unproven on a phone.
- **Checklist growth:** the standard list goes from 32 to 34 items, plus job-type extras. Older drafts in progress
  keep their own list.
- **Low data risk:** the new package files are optional and additive. A v0.1 reader ignores them.

## 5. Decisions needed

From Talha (my recommendation in bold):

1. **Visit type change:** confirm with "N more items needed. Nothing you recorded is deleted." **Yes, add it before
   the device test.**
2. **Which items can a pin close?** **Only items a drawing can show (forms and measurements). Not "Location and
   time", photo-only items or room scans.**
3. **After a rescan or alignment, flag every beam, post and dragged area on that floor "check it"?** **Yes. A false
   "check it" costs one tap; a silent wrong position costs a redraw.**
4. **Should an optional step with nothing done show "Done"?** **No: show "Optional" in grey.**
5. **Sheets: add located dimensions** (partitions, openings, posts, beams) before drafters use them? **Ask the
   drafters (Utsav) first; they are rare on today's sheets.**
6. **Deploy order:** **round 3 server first, then the app.**

From Utsav: Q-EXP-1 to 8 (export conventions, especially whether thickness includes finishes, Q-EXP-2), Q-SH-1 to 5
(sheets), Q-PIN-2 (a pin's drawing version), and which plan generator field RF-1's roof sheathing should map to.

## 6. Phone test for Talha (in this order)

Deploy order first: the round 3 dev server must be running (the v1 server refuses round 3 visits; GO_LIVE §8). Write
down what you see at each step. The full lists are in `docs/DEVICE_TEST.md` ("Visit type", "Check drawings",
"Framing on the plan").

1. Sign in and open a project. Under **Visit type** pick **Everything**, then tap **Start visit**. Check the 10 steps
   are there as before.
2. On the visit screen tap the **Visit type** row, then **Structure only**. A question appears: "Change to Structure
   only?" with a line like "N items become optional. Nothing you recorded is deleted." Tap **Cancel**: nothing
   changes. Do it again and tap **Change**. Open **Rooms**: the title says "Optional step" and the right side says
   **Optional** in grey (not "Done"). Change back to **Everything** (the question says how many more items are
   needed) and check nothing you entered is gone.
3. **Rooms**: **Start scan**, scan two rooms. On the plan, set the origin corner.
4. **Structure**: open **Framing on the plan**. Tap a room to place joists. Drag to place a beam; tap to place a post.
   In the sheet **On the plan** the direction buttons read **Left to right on the plan ↔** and **Up and down on the
   plan ↕**.
5. Go back to **Rooms** and set a *different* origin corner. Open **Framing on the plan** again: the post and the beam
   must still sit at the same place on the building.
6. Scan one of the two rooms again. Open **Framing on the plan**: the post and the beam on that floor say "This floor
   was scanned again or re-aligned after this was placed. Check it." Open each and tap **Keep it where it is**.
7. Start a new visit with **Check existing drawings** picked under **Visit type**. Open a downloaded PDF. Tap **Add
   pin**, tap the page. The item list does not offer **Location and time**, photo items or room scans. Choose an
   item, pick **Different**, type a value, take a photo, **Save**. The pin is a round marker about a fingertip wide
   with a plain number. Zoom in and out: it keeps its size. Tap just beside it: **Pin 1** opens.
8. In **Pin 1** type a note and tap **Cancel**: "Discard this pin?" asks first (**Discard changes** / **Keep
   editing**). Tap a photo thumbnail in the pin: the photo opens; close it: the pin sheet is still open.
9. Add a pin with **Can't verify** and a reason. Finish the visit. Check the review lists the items closed by pins.
10. On a remodel, Structure shows a card **Under a new post**; its form has the same title.
11. Finish and upload one visit of each type. Tell the reviewer the visit IDs.

## 7. Where things are

- App screenshots: `docs/screenshots/site-capture-round3-review/`, 355 pictures (iphone, iphone-dark, ipad; one tour
  per visit type). Made by `.github/workflows/screenshots.yml` from the demo server.
- Sheet pictures: `docs/review3-sheets/` (every page of the three sample PDFs, 60 dpi). Sheets themselves:
  `samples/sheets/`.
- New tests:
  - `tools/validator/test_review3_numbers.py`
  - `tools/plangen_export/test_review3_numbers.py`
  - `tools/sheets/test_review3_numbers.py`
  - `ios/Packages/CaptureKit/Tests/FloorPlanTests/Review3OriginMoveTests.swift`
  - `ios/Packages/CaptureKit/Tests/VisitFlowTests/Review3FramingNumbersTests.swift`
  - `ios/Packages/CaptureKit/Tests/CaptureCoreTests/Review3ParityTests.swift` (with `tools/validator/parity_helper.py`)

### What I could not verify

- Anything on a device.
- That the screens behave as the screenshots suggest beyond the frames captured.
- The ADU demo-data claim and the dark mode contrast come from the screen reviewer's look at the pictures. I
  checked the pin size, the "Done" on an empty optional step and the duplicate visit-type picture myself.
