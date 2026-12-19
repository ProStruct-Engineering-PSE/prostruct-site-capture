# Risks and open questions

## Conflicts found (flagged, not chosen silently)

| # | Conflict | What we did | Needs |
|---|---|---|---|
| C-01 | Spec: manifest holds "checklist status"; plan gen: manifest lists files. | Manifest has both (summary only); full status in `checklist.json`. | Utsav OK |
| C-02 | Spec: photos tagged with "camera pose in the scan" and every item in a shared scan frame. Scope puts shared scan frame in v2. | v1 records pose only for photos taken during a room scan, else null + reason. | Aakash OK |
| C-03 | Spec: exterior walk "with a LiDAR scan running" for setbacks and roofline. Constraint: LiDAR range 5 m; property lines taped. | v1: taped values + photos; exterior mesh is v2. | - |
| C-04 | Spec: typed measurement is "number plus unit". Plan gen: unit in the field name, decimal feet/inches. | Plan gen wins for the package; the app shows feet-inches. | - |
| C-05 | Spec: "any change bumps the version" (schema). Plan gen: never change a package; corrections are new packages with `replaces`. | Both apply: schema changes bump `format_version`; package content never changes. | - |
| C-06 | Spec: a project can be "started on site from an address and linked later". Plan gen: storage path needs the project number. | An unlinked visit captures normally but can't upload until linked to a project number. | Aakash OK |
| C-07 | Spec: app pulls "client notes" and "client photos". Plan gen: no client names, phones or emails in the package. | Client notes and photos may be viewed on the iPad but never go into a package or a log. | Aakash OK |
| C-08 | Spec: "multipart" upload. | One signed PUT per file (simpler, resumable per file); multipart/resumable for big files in v2 (video). | - |
| C-09 | Spec: product is iPad only, "No iPhone capture". Dev testing on iPhone 14 Pro Max. | Decided 19 Dec 2026 (Talha): iPhone and iPad in every build (D-DEV-1). Room scans need LiDAR. | Closed |
| C-10 | Utsav's sample `visit_id` is `VISIT-001`; ours is `V<yyyymmdd>-<8 chars>`. | Ours; sample is made up. | Utsav OK |
| C-11 | Utsav's sample project number `0000000001`; Hub projects use ten-digit IDs. Same shape. | - | - |
| C-12 | Spec photos "12 MP+". ARKit high-resolution frames on some devices may be lower. | Record actual `width_px`/`height_px`. | NEEDS DEVICE TEST |

## Open questions

| # | Question | Who |
|---|---|---|
| Q-01 | Where will the site question export live (URL, bucket path), and how does our server authenticate to it? | Utsav |
| Q-02 | **Answered (product owner, 2026-12-17):** site engineers are Hub CPs; any Hub CP can sign in and sees the projects Hub associates with them (`projects_v2`, CRM associations). Built as `ENGINEER_ACCESS=hub_cp`. Still to confirm in Hub: every site-visit CP has the `project_read` role that `projects_v2` needs (HANDOFF H-2). | Aakash |
| Q-03 | May our server relay Hub's email-code sign-in? Partly settled: we now relay only for emails Hub's own login gate `POST /v1/cp/verify` calls a CP (or on our optional extra list), so we don't make Hub create records for strangers. A CP's first sign-in creates their Firebase user if missing, as a normal delivery-hub login does. Hub owner's OK still needed (HANDOFF H-1). | Aakash / Hub owner |
| Q-04 | With no question set: write `site_answers.json` with `question_set_id: null` and empty answers, or omit the file? | Utsav |
| Q-05 | Is a photo-only `yard` enough, and is the utilities `wall_id` enough for psdraft? | Utsav |
| Q-06 | Does psdraft want `bearing: false` (confirmed non-bearing) distinguished from null? We send both. | Utsav |
| Q-07 | Who approves the standard checklists? | Aakash |
| Q-08 | Where does our server run (same VM as psdraft-server, Cloud Run, other)? Costs to be confirmed by Aakash. | Aakash |
| Q-09 | Which AWS account/role runs Fable for us (plancheck's, or a new one)? | Aakash |
| Q-10 | Photo format: we use JPEG (quality 0.92) so psdraft reads it without extra libraries. OK? | Utsav |
| Q-11 | `photo_required` with no photo possible: we add `photo_null_reason` to the answer (not in his 0.2-draft). OK, or another name? | Utsav |
| Q-13 | Wall position: a wall seen from two rooms is placed on its centreline, a wall seen from one side on that face (the sample puts exterior walls on the outside face). Which does psdraft want: outside face, centreline, or stated per wall? | Utsav |
| Q-18 | Hub has 12 project types (Hub backend `src/data/projectFileTypes.ts`); the app and the package know 4 job types (`adu`, `garage_conversion`, `addition`, `remodel`). Mapped now: ADU; Addition/Remodel (engineer picks); Load-Bearing Wall Removal -> remodel. **Not set up** (the app says so and lets the visit start with the closest job type): Deck/Patio/Porch and Outdoor Living Space, Retaining Wall, New Home / New Custom Home / Ground Up Construction, Civil Engineering, OSE (Structural), Special Inspection. Which of these should Site Capture cover, in what order? Each needs its own checklist (approved, Q-07), steps that fit (an empty lot has no rooms to scan), and a new `job_type` value in the package, which is a format change for plan gen. Should construction inspections stay in Hub's field-inspection tool? | Talha / Aakash (which types), Utsav (new `job_type` values) |
| Q-MODE-1 | New optional manifest field `visit_mode` (`full`, `structure_only`, `verify_drawings`; left out = full) and optional checklist item field `mode_scope: "optional_for_mode"` (`docs/PACKAGE_SCHEMA.md` §4a, sample `V20261229-S5N4H8ZD`). A structure-only package has no rooms, walls or scans. Can psdraft take such a package (structure values with no floor plan), and does it want the mode anywhere else? | Utsav |
| Q-MODE-2 | In a structure-only package a building may have fewer than 2 tape checks, and floors may be listed with every value null ("Not needed for a structure-only visit"). OK, or should the floors be left out? | Utsav |
| Q-MODE-3 | Site distances name the scanned wall they are taped from (`from_wall_id` on property lines and nearby structures, `near_wall_id` on ground slopes). A visit with no room scan has no wall, so these may now be `null` with a reason in `null_reasons` ("No room scan in this visit"); the engineer says in the note where the tape started. Packages written before are unchanged. Is a distance without a wall usable for you, or do you need something else to place it (a side of the house, a corner)? | Utsav |
| Q-MODE-4 | "Structure only" is suggested for ADU and addition. The product owner also named legalization jobs: there is no legalization job type in Hub's list that we map (Q-18), so nothing suggests it there. Add a job type, or is picking by hand enough? Also: should any job type suggest "Check existing drawings"? | Talha / Aakash |
| Q-MODE-5 | Which checklist items should "Check existing drawings" need? Today: everything except room scans, wall types and the tape checks. | Talha / US engineer |
| Q-CL-1 | Round 3 adds optional fields to `floorplan.json` and `structure.json` and an optional list `structure.post_supports` (`docs/PACKAGE_SCHEMA.md` §3 "Optional values" and §4). A key that is missing means "not recorded"; present and null means "could not be checked" with a reason. `format_version` is still `0.1`. Does your reader accept unknown keys, or does it need a version bump to see them? | Utsav |
| Q-CL-2 | Words stored for the mapped paths. Are they what the plan generator expects, or which words should the export translate them to? `finishes.exterior_wall`: `stucco` / `brittle_other` / `flexible`. `materials.sill_species`: `df_l` / `hem_fir` / `other`. `existing_footings.bars`: `none` / `one_no4_top_and_bottom` / `two_no4_top_and_bottom`. `existing_footings.width_in`, `.depth_in`: inches as numbers. `materials.concrete_fc_existing_psi`: psi as a number, only when a record exists. | Utsav |
| Q-CL-3 | Chimneys: we map our fields to `chimneys[].<same name>` (`material`, `reinforced`, `anchored`, `position`, `stories`, `footing_width_in`, `footing_length_in`, `footing_depth_in`, `serves`, `affected_by_work`). What are your real field names under `chimneys[..]`, their value words (`position`: `exterior_wall` / `interior`; `material` now also `concrete`), and how do you index chimneys: in our package order (`CH-1` first), or matched to chimneys you already found on the plan? `serves` is free words now: do you need fixed choices? | Utsav |
| Q-CL-4 | Roof sheathing: the product owner called the target "roof panel type" but no field path is known. Which path takes it, and which words (`plywood` / `osb` / `boards` / `skip_boards`)? | Utsav |
| Q-CL-5 | The package has one footing record per foundation location and one exterior finish per building; the plan generator paths (`existing_footings.*`, `finishes.exterior_wall`, `materials.*`) look like one value per project. Which record should the export send when a package has several (the first, the worst case, or one answer per location)? | Utsav |
| Q-CL-6 | `structure.post_supports` (what exists today under each new post location: slab / footing with size / girder) has no plan generator path yet. Do you want it, and keyed how: by the wall being removed (`wall_id`), by position on the plan, or in words? | Utsav |
| Q-CL-7 | The new and changed checklist items need a US engineer's approval: review list in `docs/CHECKLIST.md` §8 (13 rows). Who reviews, and by when? | Aakash |
| Q-EXP-1 | The export (`tools/plangen_export/`, sample in `samples/plangen_export/`) writes `answers.jsonl` lines with a field path as `key`: `{"step":1,"key":"materials.sill_species","status":"change","value":"df_l","note":"F-1; photos IMG_019; visit V...","who":"site-capture"}`. Do you accept this file as it is, and where should it be put? | Utsav |
| Q-EXP-2 | Walls (`walls.json`): decimal feet, x east, y south, origin at the outside face of the west and north walls, each wall `start`/`end` `{x_ft, y_ft}` + `thickness_ft`. Is that your convention, with these key names? Is the line the centreline for every wall, also exterior ones? Our package does not say whether a wall's points are on the centreline or a face (Q-13); the export assumes centreline, which can be off by half a wall thickness. Do you need us to record it per wall? | Utsav |
| Q-EXP-3 | Values are exported in our words (`df_l`, `one_no4_top_and_bottom`, `brittle_other`; list in Q-CL-2). Should the export translate them, and to which words? | Utsav |
| Q-EXP-4 | `chimneys[n]`: n is the chimney's place in our package, from 0. Is that right, or must it match chimneys you already found on the plan (then how)? | Utsav |
| Q-EXP-5 | `step` is always 1 and `status` always `change`. Which step number should site facts carry, and should a value that confirms the plan be `ok`? | Utsav |
| Q-EXP-6 | Photos: the answer's `note` names photo IDs (`IMG_019`); the files stay in the package's `photos/` folder. How should photos reach you: the package folder next to the export, copies in the export folder, or links? | Utsav |
| Q-EXP-7 | North: when the house is not square to true north the export turns the plan by quarter turns only and reports the angle left over (so "x east" is within 45 degrees). When north was not checked, nothing is rotated. Is that acceptable, or do you need the exact angle applied? | Utsav |
| Q-EXP-8 | What else should the export carry in your frame: openings, rooms, floor levels, framing positions (`framing_plan.json`), drawing pins? Facts that are null are listed in `not_verified.json` with reasons; values without a field path (roof sheathing, Q-CL-4) under `no_field_path`. Do you read that file? | Utsav |
| Q-FP-1 | New optional package file `framing_plan.json` (`docs/PACKAGE_SCHEMA.md` §4b, samples `V20261218-K7Q2M9XA` scanned and `V20261229-S5N4H8ZD` sketched): framing runs that link to `structure.members` by `member_id` and add where they are (area / line / point, in the same frame as `floorplan.json`). Does the plan generator want it, in this shape? | Utsav |
| Q-FP-2 | Direction is on the member only, not on the run (D-FP-2). Is one lookup per run acceptable, or do you want the direction repeated on each run? | Utsav |
| Q-FP-3 | Runs on a floor with no scan are in a not-to-scale sketch (`frame: "sketch"`, `method: "estimated"`). They show the arrangement only. Is that useful to you at all, or should a reader skip them? | Utsav |
| Q-FP-4 | Positions are where the engineer's finger landed (method `seen`), not snapped to walls: a post "under the wall" can sit a few inches off the wall line. Should taps snap to wall lines and corners (stored with the ID they snapped to), and within what distance? | Utsav / Talha |
| Q-FP-5 | A run's `floor_id` is the plan it is drawn on (second-floor joists over the first-floor kitchen say `first`); the member's `floor_id` says which level it frames. Is that the convention your framing plans use? | Utsav |
| Q-FP-6 | Placing framing is optional for now (D-FP-6). After the device test: should floor joists, ceiling joists/rafters and beams/posts (FR-1..FR-3) need a place on the plan, or "position unknown" with a reason, before a visit can be finished? | Talha / US engineer |
| Q-FP-7 | Sizes on the plan read `2x8 @ 16"`; a member with no recorded size reads `size ?`. Is that the label a drafter expects, and should span or plies show too? | US engineer |
| Q-12 | The repo was made public to attach it. It holds company code (no secrets). Switch back to private once the Claude app is installed? | Talha |

## Risks

| # | Risk | Effect | Mitigation |
|---|---|---|---|
| R-01 | RoomPlan wall accuracy is not proven to 1 in. | Plan scale wrong | Tape checks (2+ per building), warning over 1 in / 2%; field test on 3 sites |
| R-02 | RoomPlan doesn't keep one origin across floors (or across separate sessions). | Floors misaligned | Measured fallback: two taped reference points per floor (B-02). NEEDS DEVICE TEST |
| R-03 | RoomPlan doesn't report wall thickness. | Missing thickness | Wall types measured at an opening, applied per type |
| R-04 | Hub tokens last 2 d / refresh 7 d (`src/utils/jwt.ts`). | Offline > 7 days | Our own 30-day session; captures never need sign-in |
| R-05 | Background upload behaviour differs by iOS version and power state. | Slow uploads | Foreground resume + launch resume; NEEDS DEVICE TEST |
| R-06 | 45-minute target with many forms. | Engineers skip items | Fast forms, defaults from last value, voice notes; field timing |
| R-07 | One-week v1. | Not field-proven | See `docs/PHASES.md`: code-complete + device test in week 1 |
| R-08 | Debug builds on a free Apple team expire after 7 days on the phone. | Re-install needed | Get the company Apple Developer team (HANDOFF §5) |
| R-10 | Hub scope text sent to Fable may contain a client's name; we mask emails and phones but can't reliably remove names. | Privacy | Data stays in our AWS account (Bedrock); ask Aakash if scope text may be sent |
| R-11 | Only the Visits/ and Logs/ folders get file protection; the app-wide data-protection entitlement is not set (may not be allowed on a free Apple ID team). | Cached project files less protected | Add the entitlement once the company Apple team exists (`apple_team`) |
| R-12 | An engineer picks "Structure only" on a job that needed the full set. | Missing floor plan, second visit | The package says which items were out of scope and why; the visit type shows on the visit screen and can be changed before finishing (nothing is deleted); the office sees `visit_mode` in the manifest |
| R-12 | Round 3 made the new values part of the existing forms (Building setup, floor, wall type, foundation, chimney). A visit started with an older build asks for them the next time one of those records is edited. | A few more taps on an old visit | "Can't check the rest" closes them in one tap; records that are not edited stay valid as they are |
| R-13 | The foundation form now has 17 values (18 on a garage conversion) and the chimney form 14. | Slower forms (see R-06) | Fields that can't apply are closed for the engineer when the type is picked; concrete strength starts closed; "Can't check the rest". Watch the time in the field test |
| R-09 | macOS CI minutes on a private GitHub repo are billed at a higher rate than Linux. | Cost | While the repo is public the iOS build runs on every push to claude/** (free). If it goes private: remove the `push` trigger in `ios.yml` and the Intel runner from the matrix |
