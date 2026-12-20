# v2 test plan

Kinds as in `docs/TEST_PLAN.md`: **U** unit test on Linux (`make test`) · **I** integration test on Linux (server +
fakes, app core + validator) · **B** macOS CI build · **D** device test by Talha (`NEEDS DEVICE TEST`, steps in
`docs/DEVICE_TEST.md` "v2 device tests", IDs V-T01..V-T14) · **F** field test. Test names are the file or test
class the build agents must create ("planned" until the task lands). Task IDs from `docs/V2_IMPLEMENTATION_BRIEF.md`.

Already done in the docs-first step: package schemas, validator rules and 52 validator tests for the v2 additions
(`tools/validator/test_v2_additions.py`), and the made-up v2 sample `samples/packages/0000000001/V20261218-M3SH8VD2`.

## 1. Package format (done)

| Requirement | Test | Kind |
|---|---|---|
| v2 fields additive and optional; v0.1 samples unchanged and valid | `SamplePasses.test_v01_samples_have_no_v2_fields`; `make test-contracts` byte-compares generated samples | U |
| D-30: v2 data only in new files; a strict v0.1 reader accepts the v2 sample and an assembled v2 visit | `test_review_c_attacks.V01ReaderAttack.*` (pre-v2 validator in `tools/validator/compat/pre-v2/`, D-V2M-3), `SamplePasses.test_v2_sample_photos_and_notes_are_plain_v01`, `CaptureFeatures.test_v2_keys_in_a_photo_are_refused`; Swift `assertV01Files` in `V2AssemblyTests` | U |
| v2 sample valid with Utsav's questions | `SamplePasses.test_v2_sample_valid_with_questions`; `make test-validator` | U |
| `capture_features` (in `capture_v2.json`) matches contents both ways | `CaptureFeatures.*`, `V01PackageWithV2Things.*` | U |
| Every v2 file listed with correct size and SHA-256 | generic manifest check; `Meshes.test_listed_mesh_file_with_wrong_checksum_fails` | U |
| Mesh = `.json` + `.usdz` + `.ply`; PLY header counts and `units m` | `Meshes.*` | U |
| Pose log: well formed, index without gaps, rising time, nulls with reasons, rigid transforms, count vs `frame_count` within max(2, 1%) | `Videos.*` | U |
| Not more frames than `fps_nominal` allows | `Videos.test_more_frames_than_fps_allows_fails` | U |
| Frame ties level and rigid, method rules, one reference frame per building, room in one frame | `ScanFrames.*` | U |
| Positions recomputed from pose and tie (0.1 ft, 1°); nested nulls need dotted reasons | `Positions.*` | U |
| A v2 field missing its reason fails | `Meshes.test_scan_frame_null_without_reason_fails`, `Positions.test_position_null_without_reason_fails`, `ScanFrames.test_untied_frame_without_reason_fails`, `Videos.test_intrinsics_null_without_reason_fails` | U |
| Sample says it is made up; never claims 4K | `SamplePasses.test_v2_sample_says_it_is_made_up`, `test_v2_sample_never_claims_4k` | U |

## 2. V-03 shared scan frame (Agent A: V-A1, V-A2, V-A7; Agent B: V-B1, V-B3)

| Requirement | Test | Kind |
|---|---|---|
| Models round-trip the v2 sample byte-for-byte (scan_frames, mesh, video, photo/note with and without v2 fields) | `Tests/CaptureModelsTests/V2FilesTests.swift` | U |
| v1 photo/note/manifest encode exactly as before when v2 fields are nil | `V2FilesTests.testV1RecordsUnchanged` | U |
| Tie matrix matches the §4.3 formula; inverse; refuses tilt/scale | `Tests/Capture3DTests/FrameMathTests.swift` | U |
| Position/heading equal to the validator's on every sample photo and note | `FrameMathTests.testMatchesValidatorOnSample` (reads the v2 sample) | U |
| Heading null with reason when looking straight down; `z_ft` null when not vertically tied | `FrameMathTests` | U |
| Two-point tie: exact on made-up points; refuses < 2 points, points < 3 m apart, misfit > 2 in incl. vertical | `SharedFrameTests.swift` | U |
| Reference tie from the v1 origin; world-map tie copies its source | `SharedFrameTests` | U |
| Registry: IDs never reused, room in one frame, untie needs a reason, survives journal replay | `ScanFrameRegistryTests.swift` | U |
| Photos/notes taken with no AR session get both fields null + reason | `V2RecordsTests.swift` | U |
| Same-session capture shares the RoomPlan frame | V-T08 | D |
| Relocalisation with a saved world map (indoors, attic, outdoors, crawl space) | V-T09 | D |
| Reference points: tap two corners, fit within 2 in | V-T10 | D |
| Photo taken during a mesh scan lands at the right place on the plan | V-T11 | D |

## 3. V-01 mesh scans (Agent A: V-A3, V-A4, V-A6, V-A7; Agent B: V-B2, V-B5)

| Requirement | Test | Kind |
|---|---|---|
| PLY binary little-endian: header, counts, index offsets across chunks, classification optional, bounds | `PlyWriterTests.swift` (incl. reading back with a tiny parser and running the Python validator's header check on the output) | U |
| PLY write is atomic (kill before rename leaves no file) | `PlyWriterTests.testCrashBeforeRename` | U |
| Coverage grid: covered threshold, holes rule, summary | `CoverageGridTests.swift` | U |
| Range hint at 4.5 m / no surface; exact strings | `CoverageGridTests.testRangeHints` | U |
| Mesh policy: start refused below 1.5 GB, hot, battery < 10 %; stop at 1.2 GB, critical, battery < 5 %, interrupted, background | `MeshPolicyTests.swift` | U |
| Mesh record null + reason rules | `V2RecordsTests` | U |
| Assembled v2 visit passes the Python validator | `Tests/CaptureCoreTests/V2AssemblyTests.swift` | I |
| A v1 visit assembles byte-for-byte as before | `V2AssemblyTests.testV1VisitUnchanged` | I |
| Crash: mesh files in `.tmp` are not journaled; orphans listed as recovered | `V2AssemblyTests.testDevice_killDuringMeshSave` | U |
| Screen compiles with the setting on and off | macOS CI | B |
| Scene reconstruction runs; mesh visible; USDZ opens in Quick Look; PLY opens in a 3D viewer | V-T03, V-T04 | D |
| Range hint and coverage map behave as described | V-T03 | D |
| Attic and crawl space scans (dark, tight) | V-T05 | D |
| Heat: long exterior scan; serious banner; critical stop saves the scan | V-T12 | D |

## 4. V-02 video with pose (Agent A: V-A5, V-A6, V-A7; Agent B: V-B4, V-B5, V-B6)

| Requirement | Test | Kind |
|---|---|---|
| Format choice prefers 4K 30 fps when offered, else largest at 30 fps; describe never says 4K below 3840 | `VideoFormatChooserTests.swift` | U |
| Pose log writer: one row per append, refuses gaps and non-rising time, flushes every 30 rows | `PoseLogTests.swift` | U |
| Torn last line dropped on read | `PoseLogTests.testTornTail` | U |
| Reconcile: extra rows dropped, missing rows added as not_available with reason | `PoseLogTests.testReconcile` | U |
| Count tolerance equals the validator's | `PoseLogTests.testToleranceMatchesValidator` | U |
| Video policy: thresholds of `docs/V2_ARCHITECTURE.md` §6.2, each row a test (start, warn, stop, segment limit, interruption, background) | `VideoPolicyTests.swift` | U |
| Minutes left formula | `VideoPolicyTests.testMinutesLeft` | U |
| Video record: real format stored, `requested` 3840 x 2160 at 30, segments linked by `continues_video_id` | `V2RecordsTests` | U |
| Crash during recording: recovered segment passes the validator | `V2AssemblyTests.testDevice_killDuringVideo` (fake frame count) | I |
| What format the iPad really gives (resolution, fps); is 4K offered with tracking | V-T06 | D |
| Video plays on the Mac; pose rows = frames | V-T06 | D |
| Phone call / app switch / lock during video: file playable, Continue video starts part 2 | V-T07 | D |
| Force-quit during video: recovered on relaunch and playable | V-T13 | D |
| Storage: recording stops and saves at 1.5 GB free | V-T12 (optional, needs a nearly full device) | D |

## 5. V-04 resumable uploads (Agent A: V-A8, V-A9; Agent B: V-B7)

| Requirement | Test | Kind |
|---|---|---|
| Files ≤ 32 MiB use the v1 PUT; larger use resumable; v1 queue tests unchanged | `Tests/CaptureCoreTests/ResumableUploadTests.swift` | U |
| Offset always from storage (308 Range, lower than sent → resend from there; no Range = 0) | `ResumableUploadTests.testOffsetFromStorage` | U |
| Kill after every chunk → resume from `queue.json` offset, never from 0 unless the session is gone | `ResumableUploadTests.testDevice_killAfterEachChunk` | U |
| Session expired (404/410, `expires_at` near) → new session, not a failure | `ResumableUploadTests.testSessionExpired` | U |
| Three short commits in a row → `UPLOAD_OFFSET_MISMATCH` | `ResumableUploadTests` | U |
| Old `queue.json` without v2 fields still loads | `ResumableUploadTests.testOldQueueFileLoads` | U |
| Video waits for Wi-Fi; other files go; "Upload video on cellular" lets it go | `WiFiRuleTests.swift` | U |
| Server: start (201), same file again (200, same upload_id), different body for a verified path (PACKAGE_INVALID), over max (413), after manifest (409) | `server/test/resumable.test.ts` | I |
| Server: status asks storage; 410 when expired; cancel | `server/test/resumable.test.ts` | I |
| Local stand-in bucket: Content-Range/308/Range semantics, wrong start offset refused, MD5 checked at completion, only-if-absent | `server/test/resumable.test.ts` | I |
| End to end on Linux: app core uploads a v2 visit with a 100 MiB fake video through the server and local bucket, killed mid-way; stored package passes the validator | `Tests/VisitFlowTests/V2UploadEndToEndTests.swift` | I |
| `session_url` never in a log line (app and server scrubbers) | `ResumableUploadTests.testSessionURLNotLogged`, `server/test/resumable.test.ts` | U, I |
| GCS adapter calls (`createResumableUpload`, status PUT, DELETE) with a fake bucket and fake fetch | `server/test/gcs.test.ts` (extended) | U |
| Real GCS resumable session, MD5 refusal of a wrong final object | `npm run check:gcs` against the real bucket when it exists (HANDOFF §4) | live check, not CI |
| Large upload on Wi-Fi, drop Wi-Fi mid-way, resumes; cellular waits; background chunks continue | V-T14 | D |

## 6. Visit flow and wiring (Agent A: V-A10; Agent B: V-B8)

| Requirement | Test | Kind |
|---|---|---|
| Step "3D scans and video" hidden with the setting off; v1 step list unchanged | `Tests/VisitFlowTests/Scans3DStepTests.swift` | U |
| Step rows: placement text, Place in building only when not placed | `Scans3DStepTests` | U |
| Upload status text with Wi-Fi wait; cellular action | `Scans3DStepTests.testWaitingForWiFiText` | U |
| Release build refused while stand-ins are active (unchanged) | macOS CI | B |
| Setting toggle shows/hides the step; device without LiDAR shows the "can't" text | V-T01, V-T02 | D |

## 7. Device tests (Talha), summary

V-T01 setting and step · V-T02 unsupported device text (if an iPad without LiDAR is at hand, else skip) · V-T03
exterior mesh scan (range hint, coverage, save) · V-T04 open USDZ/PLY on the Mac · V-T05 attic or crawl-space scan ·
V-T06 video format and playback · V-T07 interruptions during video · V-T08 same-session placement · V-T09 world-map
placement · V-T10 reference-point placement · V-T11 photo position during a mesh scan · V-T12 heat (and optionally
space) stops · V-T13 force-quit during video · V-T14 resumable upload with Wi-Fi drop and cellular rule. All are
NEEDS DEVICE TEST. Steps: `docs/DEVICE_TEST.md` "v2 device tests".
