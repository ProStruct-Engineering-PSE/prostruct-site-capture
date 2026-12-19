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
| C-13 | Spec video "4K, 30 fps". ARKit's video formats on a given iPad may be lower (and 4K with tracking may be heavier or unsupported). | Prefer a 4K 30 fps ARKit format when the device lists one, else the largest at 30 fps; record the real `width_px`, `height_px`, `fps_nominal`; the spec's ask goes in `requested`. Never claim 4K. | NEEDS DEVICE TEST |
| C-14 | Spec: exterior walk "with a LiDAR scan running" for setbacks. LiDAR reaches about 5 m. | Exterior mesh is evidence of walls, roofline and ground near the house; property lines stay taped (`site.json`). | - |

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
| Q-14 | v2 data is now only in new files (D-30): `capture_v2.json` (feature list, photo/note positions), `scan_frames.json`, `meshes/`, `video/`. Every v0.1 file stays exactly v0.1, so psdraft keeps loading v2 packages as they are (our v0.1 validator accepts the v2 sample `V20261218-M3SH8VD2`). Does psdraft want the v2 data (3D meshes, video with poses, photo positions in plan feet)? If yes, which files first, and is `capture_v2.json`'s `format_version` "0.2-draft" a good label? | Utsav |
| Q-15 | Video without sound (D-26): OK, or do engineers need audio in the video? | Aakash |
| Q-16 | Mesh export: we send USDZ + PLY (spec allows PLY or E57). Does psdraft or anyone downstream want E57, or a point cloud instead of a mesh? | Utsav |
| Q-17 | Is the photo/note `position` (plan feet, height above the first floor, heading) what psdraft wants, or does it need the full 4x4 only? | Utsav |
| Q-18 | Hub has 12 project types (Hub backend `src/data/projectFileTypes.ts`); the app and the package know 4 job types (`adu`, `garage_conversion`, `addition`, `remodel`). Mapped now: ADU; Addition/Remodel (engineer picks); Load-Bearing Wall Removal -> remodel. **Not set up** (the app says so and lets the visit start with the closest job type): Deck/Patio/Porch and Outdoor Living Space, Retaining Wall, New Home / New Custom Home / Ground Up Construction, Civil Engineering, OSE (Structural), Special Inspection. Which of these should Site Capture cover, in what order? Each needs its own checklist (approved, Q-07), steps that fit (an empty lot has no rooms to scan), and a new `job_type` value in the package, which is a format change for plan gen. Should construction inspections stay in Hub's field-inspection tool? | Talha / Aakash (which types), Utsav (new `job_type` values) |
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
| R-09 | macOS CI minutes on a private GitHub repo are billed at a higher rate than Linux. | Cost | While the repo is public the iOS build runs on every push to claude/** (free). If it goes private: remove the `push` trigger in `ios.yml` and the Intel runner from the matrix |
| R-12 | ARKit relocalisation with a saved world map may fail outdoors, in attics and crawl spaces (dark, few features). | Mesh/video/photos not placed in the building | Fallback: two reference points; else `to_building` null + reason. NEEDS DEVICE TEST |
| R-13 | Scene reconstruction and 4K video heat the iPad; iOS may throttle or stop the camera. | Short or broken captures | Thermal policy (`docs/V2_ARCHITECTURE.md` §6): warn at serious, stop and save at critical; one heavy capture at a time. NEEDS DEVICE TEST |
| R-14 | Video files are large (about 1 GB per 10 minutes at an assumed 12-16 Mbit/s); cellular data cost and storage. | Slow uploads, full iPad | Wi-Fi only by default; segments; storage policy with stop at 1.5 GB free. Bitrate NEEDS DEVICE TEST |
| R-15 | Running the RoomPlan session and a mesh session in one continuous ARKit session (same frame) is not proven. | More frames need ties | World map or two-point fallback. NEEDS DEVICE TEST |
