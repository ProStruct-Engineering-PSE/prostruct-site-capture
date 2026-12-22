# Release 1 (branch `claude/site-capture-release-1`)

Combines three finished branches and one export fix. Built 22 Dec 2026 on the Mac (GitHub was not connected for a
cloud run). Nothing here has been run on a device: every screen change is NEEDS DEVICE TEST.

## What is in it

- **Job types in Hub wording** (D-JT-*): ADU, Addition, Remodel, Addition/Remodel, Load-Bearing Wall Removal(LBWR),
  Deck/Patio/Porch, Retaining Wall, Legalization, plus Garage Conversion. Approved by Aakash for the pilot. Visit type
  stays separate: the job type only suggests one.
- **Spec alignment** (`docs/SPEC_TRACE.md`): Fable reads the project's drawings and photos (with caps), client notes
  when the Hub sends them, hold-to-talk voice notes, 3D scans and video on in Debug/preview builds, a Hub link record
  per uploaded visit.
- **Plan gen hand-off** (`docs/PLANGEN_HANDOFF.md`, D-PG-1..11): after every upload the server writes the plan gen
  export to `<project>/<visit>/plangen/` (manifest last); framing.json, chimneys, tape checks with corner names; the app
  records wall line, corners, member use and ends, chimney point and "serves".
- **Utsav's fix** (D-PG-12): an exterior wall whose stored length matches an outside-corner tape check is marked
  `face` (`wall_line_from: "tape_check"`).
- **Merge fixes:** the plan gen sample is now visit 9 (`V20270119-H6G2P4ND`) next to the deck (7) and retaining wall
  (8) samples; an old test that compared a fixed time with the real clock now sets its own start time.

## What changes on Render when merged into main

- The image gains `python3` (runs the export). The export runs after each finalize; a failure is alerted to Slack and
  never blocks an upload.
- Optional settings, all with defaults: `PLANGEN_EXPORT` (on), `PLANGEN_PYTHON`, `PLANGEN_ATTEMPTS`,
  `PLANGEN_RETRY_MS`; Fable file caps (see `docs/CHECKLIST.md`); `HUB_LINK_KEY` (empty = the Hub link endpoint is off).
- Fable now reads drawings and photos once per project: a higher cost per new project (see `docs/CHECKLIST.md`).

## Still waiting for others

- Hub owner: send client notes in the CP project list (branch `feat/cp-project-description` in the Hub backend, not
  pushed) and show the visit link on the Hub project.
- Utsav: field paths for the `no_field_path` items; his site-questions link.
- App Store Connect access for TestFlight.
