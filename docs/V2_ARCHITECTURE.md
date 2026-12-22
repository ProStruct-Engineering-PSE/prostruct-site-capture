# v2 architecture: mesh scans, video with pose, shared scan frame, resumable uploads

**Status: DESIGN, written before any v2 code.** Nothing here has run on a device. Every camera, LiDAR, mesh, video,
relocalisation, thermal, battery, background and upload behaviour below is **NEEDS DEVICE TEST** until Talha has tried
it (`docs/DEVICE_TEST.md`, section "v2 device tests"). Every number marked "initial pick" is a starting value to be
tuned after the device test, not a measured fact.

Read with: `docs/ARCHITECTURE.md` (v1 parts, unchanged), `docs/PACKAGE_SCHEMA.md` §7 (v2 package fields),
`docs/V2_TEST_PLAN.md`, `docs/V2_IMPLEMENTATION_BRIEF.md` (who builds what, exact names), decisions D-23..D-30 (D-30: v2 data only in new files).

| Task | What | Section |
|---|---|---|
| V-01 | ARKit mesh scans (exterior, attic, crawl space) saved as USDZ + PLY, with range guidance and coverage | §5 |
| V-02 | Video written from ARKit frames with one camera pose per frame; real resolution and frame rate recorded | §6 |
| V-03 | One shared scan frame for rooms, meshes, photos, video and notes | §4 |
| V-04 | Resumable uploads for large files (GCS resumable sessions, chunks, resume from the offset storage reports) | §7 |

Terms used below, explained once:

- **ARKit**: Apple's framework that tracks where the iPad is in 3D while the camera runs. An **AR session** is one run
  of it. **Scene reconstruction** is the ARKit feature that builds a 3D surface mesh from the LiDAR sensor.
- **Mesh**: a 3D surface made of small triangles (vertices = corner points, faces = triangles).
- **USDZ**: Apple's 3D file format (opens in Quick Look on a Mac or iPad). **PLY**: a simple, widely read 3D file
  format (vertices and faces), used by most 3D and point-cloud tools.
- **Pose**: where the camera was and which way it pointed, as a 4x4 **transform** matrix (a rotation plus a shift).
- **Frame** (coordinate frame): the zero point and axes that positions are measured from.
- **AVAssetWriter**: Apple's API that encodes images into a video file. **HEVC** (H.265) is the video codec it uses.
- **Thermal state**: iOS's own reading of how hot the device is: nominal, fair, serious, critical.
- **Resumable upload**: an upload that can stop half-way and later carry on from the last byte storage confirmed.
- **Actor**, **protocol**, **struct**, **enum** (Swift): an actor is an object that runs one call at a time; a
  protocol is an interface; a struct is a plain value type; an enum is a fixed list of cases.

## 1. What stays the same

- Every v1 endpoint, the v1 package fields, the v1 visit flow and v1 sample output. v2 only adds.
- Offline-first: every v2 capture is saved to disk as it happens and survives a crash (journal rules of
  `docs/OFFLINE_AND_UPLOAD.md` §1: write to `files/.tmp/`, fsync, rename, then the journal line).
- Manifest last, objects never overwritten (generation-match 0), the review gate, the stand-in rules.
- v2 capture is behind the setting **3D scans and video** (`V2Features.enabledByDefault(debugBuild:)`, D-29,
  D-SPEC-2): on by default in Debug builds (Xcode, Expo preview), off in Release until Talha's device test passes. With it off, the app behaves exactly like v1.

## 2. Components and data flow

```
 iPad app                                                                      Our server             GCS bucket
 ┌──────────────────────────────────────────────────────────────────────────┐  ┌───────────────────┐  ┌──────────┐
 │ ios/App/Capture3D (iOS only, Agent B)                                     │  │ v1 routes (same)  │  │          │
 │  ARSessionHub ── one ARSession at a time, world maps saved per frame      │  │                   │  │          │
 │   ├ MeshScanScreen + MeshScanAdapter (scene reconstruction → buffers)     │  │ NEW resumable     │  │          │
 │   ├ VideoRecorderScreen + ARVideoWriter (AVAssetWriter, HEVC, fragments)  │  │  routes: start /  │  │          │
 │   ├ FrameTieSheet (relocalise, or tap reference points)                   │  │  status / cancel ─┼─►│ session  │
 │   └ CaptureConditionsMonitor (thermal, battery, free space, app active)  │  │  (signs nothing   │  │ URI      │
 │                    │ plain values only                                    │  │   for the bytes)  │  │          │
 │ CaptureKit (Linux-tested, Agent A)                                       │  └─────────▲─────────┘  │          │
 │  Capture3D: FrameMath, SharedFrame, ScanFrameRegistry, PlyWriter,         │            │ HTTPS      │          │
 │   CoverageGrid, RangeGuidance, PoseLogWriter/PoseLog, VideoPolicy,        │            │            │          │
 │   MeshPolicy, VideoFormatChooser, V2Records                               │            │            │          │
 │  CaptureCore: VisitStore (+ v2 journal changes), PackageAssembler (+ v2   │            │            │          │
 │   files), UploadQueue (+ resumable path, Wi-Fi rule), ResumableTransport ─┼────────────┘            │          │
 │  ios/App/Platform: BackgroundChunkTransport, NetworkMonitor ──────────────┼── chunks, straight ────►│ object   │
 └──────────────────────────────────────────────────────────────────────────┘     to GCS              └──────────┘
```

1. **Capture (offline).** A mesh scan or video runs in one AR session. The iOS adapter copies each frame's numbers
   (mesh vertices, camera transform, timestamps) into plain Swift values and hands them to CaptureKit, which writes
   the PLY and the pose log, keeps the coverage grid and decides (policy) when to warn, stop or start a new segment.
   The adapter writes the USDZ (ModelIO) and the video (AVAssetWriter). Files go to `Visits/<visit>/files/meshes/` and
   `files/video/`; the journal records `addMesh` / `addVideo` only after the files are complete.
2. **Tie to the building.** Each AR session gets a scan frame `SF-n` in the visit's `ScanFrameRegistry`. It is tied to
   the building (same session as the RoomPlan reference session, relocalised with a saved world map, or two or more
   reference points) or left untied with a reason (§4). The registry is journaled (`setScanFrames`).
3. **Photos and notes** taken while any AR session runs (a mesh scan, a video, or a RoomPlan room scan) get
   `scan_pose` in that frame and `position` in the building (computed by `FrameMath.position`), else null with a
   reason. They are journaled as `setV2Position` next to the photo/note (never inside it).
4. **Seal and assemble.** The v1 assembler also writes `capture_v2.json` (`capture_features`, only the features
   actually present, and the photo/note positions), `scan_frames.json`, the mesh and video records and their files.
   Every v0.1 file stays exactly v0.1 (D-30).
5. **Upload.** Files of 32 MiB or less: v1 signed PUT. Larger files: resumable session (§7). Video waits for Wi-Fi
   unless the engineer taps **Upload video on cellular**. Verify and finalize are the v1 calls.

## 3. Frameworks, and what is Linux-testable

| Part | Where | Framework | Linux-tested |
|---|---|---|---|
| Frame maths, two-point tie, frame registry | `CaptureKit/Sources/Capture3D` | Foundation | yes |
| PLY writer, coverage grid, range hint | `Capture3D` | Foundation | yes |
| Pose log writer/reader/reconcile | `Capture3D` | Foundation | yes |
| Video and mesh policy (storage, heat, battery, interruption, segments) | `Capture3D` | Foundation | yes |
| Video format choice (prefers 4K 30 fps, records the real one) | `Capture3D` | Foundation | yes |
| v2 package records, null + reason rules | `Capture3D` + `CaptureModels/V2Files.swift` | Foundation | yes |
| v2 journal changes, assembly, `capture_features` | `CaptureCore` | Foundation | yes |
| Resumable upload queue, Wi-Fi rule, HTTP client | `CaptureCore` | Foundation | yes (fake server and fake storage) |
| Server resumable endpoints, local stand-in bucket sessions | `server/` | Node, `@google-cloud/storage` | yes (fakes; GCS never called live) |
| AR session, scene reconstruction, `ARMeshAnchor` copy | `ios/App/Capture3D` | ARKit | no: NEEDS DEVICE TEST |
| USDZ export | `ios/App/Capture3D` | ModelIO (`MDLAsset`) | no: NEEDS DEVICE TEST |
| Video encode, movie fragments, recovery frame count | `ios/App/Capture3D` | AVFoundation (`AVAssetWriter`, `AVAssetReader`) | no: NEEDS DEVICE TEST |
| World map save/load, relocalisation | `ios/App/Capture3D` | ARKit (`ARWorldMap`) | no: NEEDS DEVICE TEST |
| Thermal, battery, app state | `ios/App/Capture3D` | Foundation `ProcessInfo`, UIKit `UIDevice`, SwiftUI scene phase | no: NEEDS DEVICE TEST |
| Network kind (Wi-Fi vs cellular) | `ios/App/Platform` | Network (`NWPathMonitor`) | no: NEEDS DEVICE TEST |
| Background chunk upload | `ios/App/Platform` | background `URLSession` | no: NEEDS DEVICE TEST |

Rule from v1 (D-11) still holds: device code only copies numbers in and out; every decision is in CaptureKit, behind
protocols, tested with fakes.

## 4. The shared scan frame (V-03), in plain English

### 4.1 The problem

Each AR session measures from where the iPad was when that session started: its own zero point and its own
direction. So the exterior mesh, the attic mesh and the room scans each sit in a different frame. To put them
together we need, for each session frame, the rule that turns its positions into the building's.

### 4.2 The building frame

One per building, defined by v1: the plan origin the engineer confirmed, the plan's x and y axes, and **z up with
z = 0 at the first floor's level** (`level_ft` 0). Matrices use metres (ARKit's unit); positions written for plan gen
use feet.

### 4.3 Why only four numbers

ARKit keeps every session **level**: its y axis always points straight up (it uses gravity). So between any session
frame and the building frame there is no tilt, only:

- a turn about the vertical (angle θ),
- a shift sideways (tx, ty) and a shift up or down (tz).

In ARKit a session's plan view is (X, −Z) (v1 `WorldTransform.planPoint`). The rule, for a point (X, Y, Z) in the
session frame, giving (x, y, z) in the building frame (all metres):

```
x =  cos θ · X + sin θ · Z + tx
y =  sin θ · X − cos θ · Z + ty
z =  Y + tz
```

As a 4x4 matrix in column order (the form stored in `transform_m`):

```
column 0 (multiplies X): ( cos θ,  sin θ, 0, 0)
column 1 (multiplies Y): (  0,      0,    1, 0)
column 2 (multiplies Z): ( sin θ, −cos θ, 0, 0)
column 3 (shift):        (  tx,     ty,  tz, 1)
```

The validator refuses any tie that tilts or scales (`rigid_problem(..., level=True)` in
`tools/validator/validate_package.py`).

### 4.4 Three ways to tie a session frame

Tried in this order. Each ends in a `to_building` record or null with a reason.

1. **Same session (no new frame).** If a mesh scan or video runs in the **same, still-running** ARKit session as the
   RoomPlan scan (RoomPlan shares its `ARSession`; after the room scan stops without pausing the session, the app runs
   `ARWorldTrackingConfiguration` with scene reconstruction on that session), the capture simply uses the same `SF-n`.
   Nothing to compute. NEEDS DEVICE TEST (risk R-15): it is not proven that tracking holds through doorways and up a
   ladder.
2. **Saved world map (method `world_map`).** At the end of every session (tied or not) the app saves ARKit's
   `ARWorldMap` (a record of the visual features it saw) in the visit folder (`Visits/<visit>/files/worldmaps/SF-n.arworldmap`,
   local only, never uploaded: it is not package data). A new session is started with that map
   (`initialWorldMap`). When ARKit reports it has relocalised (tracking state goes from "relocalizing" to "normal"),
   the new session's frame **is** the saved frame, so the tie is copied from it (`via_frame_id`). The app waits up to
   30 s (initial pick) for relocalisation, then falls back. Likely to work indoors near the saved area; unlikely in a
   dark crawl space (risk R-12). The same mechanism lets the engineer place an **older, untied** scan later: **Place
   in building** on its row starts a session with that scan's own map ("Finding where this scan was…"); once
   relocalised, the live session is in the old scan's frame, so reference points tapped now tie that old frame.
3. **Reference points (method `two_point`).** The v1 `FloorAlignment` method, extended with a height. The engineer
   taps, in the live AR view, two or more points that are also on the plan (for example two outside corners, or door
   thresholds), and for each picks the plan point and its height: "at floor level" (z = the floor's `level_ft`),
   "at ceiling level" (`level_ft` + ceiling height) or a typed height. The turn and the sideways shift come from
   `FloorAlignment.solve` on the plan points; the up/down shift is the average of (building z − session Y) over the
   points. The fit is refused, with the reason, if the points are closer than 3 m (about 10 ft) or misfit by more
   than 2 in (v1 defaults; the vertical misfit counts too). `residual_in` stores the worst misfit.
   Without any height reference the tie can still be stored with `vertical_tied: false`; then every position from that
   frame has `z_ft` null with a reason.
4. **Not tied.** `to_building: null` with a reason such as "Could not relocalise in the crawl space and no reference
   point could be seen from the hatch". The capture is still in the package, with its own frame.

**RoomPlan sessions (as built, review C).** With the setting on, each RoomPlan session (`ScannedRoom.frame`,
"session:<uuid>") is a `roomplan_session` frame, opened at scan start (`RoomPlanFrames.frame(forSession:)`; the
session → `SF-n` map is kept in the journaled capture state). After every plan change (room saved, origin set or
confirmed, session aligned) `RoomPlanFrames.sync` lists in each frame the plan's rooms scanned in its session, ties the
building's **reference session** (method `reference_frame`) with the v1 origin transform (the plan merge's move so the
origin corner is (0, 0) and the chosen wall runs along +x), and recomputes every photo/note position from its
`scan_pose` and the current ties (so a moved origin never leaves a stale position). Photos and voice notes during a
room scan get their pose in the session's frame. Kept simple: RoomPlan's floor height is not read, so the reference
tie has `vertical_tied: false` (`z_ft` null with a reason); other RoomPlan sessions stay untied with the reason "Room
scan session aligned on the plan only (2D), not tied in 3D" (their v1 2D alignment has no residual, point count or
height to write). NEEDS DEVICE TEST (V-T08).

### 4.5 From a pose to a position

A photo's `scan_pose` is the camera-to-frame transform P (ARKit's `ARCamera.transform`). With the frame's tie T:

- position = T applied to P's shift (P's column 3), divided by 0.3048 to give feet;
- heading = the direction of T·(−P's column 2) in plan, in degrees counter-clockwise from x (the camera looks along its
  own −z axis), or null with the reason "The iPad was pointing straight down" when that direction is less than 0.2
  horizontal (about 78° or more from level).

`FrameMath.position(tie:pose:)` in CaptureKit and `expected_position` in the validator are the same rule; the
validator checks the stored position within 0.1 ft and 1°.

## 5. Mesh scans (V-01)

### 5.1 Flow

1. Visit step **3D scans and video** → **Scan exterior** / **Scan attic** / **Scan crawl space** / **Scan other area**.
2. Mesh scan screen opens; `MeshPolicy.canStart` checks space, heat and battery (§6.2). Not supported (no LiDAR or
   `ARWorldTrackingConfiguration.supportsSceneReconstruction(.mesh)` false) → `CAPTURE_NOT_SUPPORTED`.
3. **Start scan**: session runs with `sceneReconstruction = .meshWithClassification` when supported, else `.mesh`;
   if a tied world map exists for the visit, it is given as `initialWorldMap` (§4.4 step 2).
4. While scanning, every 0.5 s (initial pick) the adapter copies new or updated `ARMeshAnchor` geometry (vertices
   moved into the session frame with the anchor's transform, triangle indices, optional classification) into
   `MeshBuffers` values, and feeds the vertices to `CoverageGrid`. ARFrames are never kept (ARKit stalls if frames are
   retained).
5. **Range guidance.** LiDAR reaches about 5 m. Each frame the adapter raycasts from the screen centre; the distance
   goes to `RangeGuidance.hint`: under 4.5 m "Good distance", over 4.5 m or no hit "Move closer: LiDAR reaches about
   5 m (16 ft)" / "Point at a wall, floor or roof". Property lines stay **taped** (`site.json`); the mesh is evidence.
6. **Coverage.** `CoverageGrid` is a plan-view grid of 0.5 m cells over the session's X/Z. A cell is **covered** when
   at least 30 mesh vertices fall in it (initial picks). A **hole** is an uncovered cell with at least 3 of its 4
   neighbours covered. The screen shows a mini-map (covered green, holes orange) and "Covered: N cells · Holes: M".
   Saved as `coverage` in the mesh record.
7. **Stop and save**: the adapter writes `meshes/MESH-n.ply` with `PlyWriter` (binary little-endian, header comments
   `units m` and `frame SF-n`) and `meshes/MESH-n.usdz` with ModelIO (`MDLAsset` of one `MDLMesh` per anchor,
   exported as `.usdz`; NEEDS DEVICE TEST), both to `files/.tmp/` then renamed; then the journal gets `addMesh`.
   USDZ units: the numbers are metres and the up axis is set to y, but neither `MDLAsset` nor `SCNScene` has a public
   setting for USD's `metersPerUnit` (USD's default without it is centimetres), so whether a viewer shows true size is
   NEEDS DEVICE TEST (open it in Quick Look and check a known length). The PLY states its units (`comment units m`).
8. **Place in building** sheet (while the session is still running, so reference points can be tapped): shows
   "Placed: same place as SF-2" when relocalised, else **Use reference points** or **Skip (keep without position)**.
9. Auto-stop and save on critical heat, low space, low battery, interruption or backgrounding (§6), with
   `ended_because` set.

Size: a typical house exterior is expected to give some hundreds of thousands of vertices (not measured; NEEDS
DEVICE TEST). At 1.5 million vertices (initial pick) the screen asks the engineer to stop and start a new scan for the
next area.

## 6. Video with pose (V-02) and the capture policy

### 6.1 Recording

- **One camera session.** Video frames come from ARKit (`ARFrame.capturedImage`), so no second camera session fights
  ARKit. During video, scene reconstruction is **off** (heat; one heavy job at a time).
- **Format.** `VideoFormatChooser.choose` picks from `ARWorldTrackingConfiguration.supportedVideoFormats`: the 4K
  format (`recommendedVideoFormatFor4KResolution`) if the device offers one at 30 fps, else the largest resolution at
  30 fps, else the largest at any rate. The screen states the real format ("Recording at 1920 x 1440, 30 fps"); the
  record stores the real `width_px`, `height_px`, `fps_nominal` and the spec's ask in `requested` (3840 x 2160, 30).
  **Never claim 4K**: the numbers are read back from the finished file (`AVAsset` track size). Conflict C-13.
- **Writer.** `AVAssetWriter` (`.mov`), one HEVC video input with `expectsMediaDataInRealTime = true`, a pixel buffer
  adaptor, average bit rate 16 Mbit/s up to 1920 x 1440 and 40 Mbit/s for 4K (initial picks), no audio (D-26),
  `movieFragmentInterval` 2 s so a killed recording stays playable up to the last fragment (D-28, NEEDS DEVICE TEST).
  Timestamps: `ARFrame.timestamp` minus the first **written** frame's, at timescale 600, so pose row 0 (`t_s` 0) is
  the first frame in the file even when the first frame offered was dropped. If `AVAssetWriter` fails mid-recording
  (status `failed`), the recorder stops and tells the engineer ("The iPad stopped writing the video..."); the file is
  left for `VideoRecovery`. If the finished file's track size can't be read, the size is never replaced by the
  requested one: the file is left for `VideoRecovery`, which treats it as unreadable (`recovered/`,
  `CAPTURE_VIDEO_UNREADABLE`). The measured frame rate (frames written / duration) goes into the record's `note` (the
  schema has no field for it).
- **Pose log.** For every frame **actually appended** to the writer, one row goes to `PoseLogWriter`
  (`video/VID-n.poses.jsonl`): index, seconds since the first frame, tracking state and reason, camera transform (or
  null with a reason when tracking is not available). A frame the writer is not ready for is dropped together with its
  row, so rows = frames. Rows are flushed to disk every 30 rows (about 1 s; initial pick).
- **Intrinsics** (camera focal length and centre in pixels) from the first frame's `ARCamera.intrinsics`, scaled to
  the recorded resolution.

### 6.2 Storage, heat, battery and interruptions: the policy

`VideoPolicy` and `MeshPolicy` (CaptureKit, pure) take a `CaptureConditions` snapshot every 5 s and on every change
reported by the device (`CaptureConditionsMonitor`), and return an action: carry on, warn, refuse to start, finish the
segment (with a reason), or finish and immediately continue in a new segment. **All thresholds are initial picks,
NEEDS DEVICE TEST.** They sit in `VideoPolicyThresholds` / `MeshPolicyThresholds` so they can be tuned in one place.

| Condition | Video | Mesh scan |
|---|---|---|
| Free space to start | Stop line + 5 minutes at the format's bit rate, at least 2.5 GB: **3.0 GB at 4K** (40 Mbit/s), 2.5 GB at 1920 x 1440 (16 Mbit/s); else refuse (`STORAGE_LOW` message) | ≥ 1.5 GB, else refuse |
| Free space while recording | Warn when under 5 minutes left at the **chosen format's** bit rate (`(free − 1.5 GB) / bitrate`); **stop and save** below 1.5 GB (`CAPTURE_SPACE_STOP`) | Stop and save below 1.2 GB |
| v1 rules still apply | Photos/notes warn at 1 GB, only notes and typed values at 300 MB (`docs/OFFLINE_AND_UPLOAD.md` §4) | same |
| Thermal fair | Carry on | Carry on |
| Thermal serious | Banner "iPad is getting hot"; refuse **new** recordings | Banner; refuse new scans |
| Thermal critical | **Stop and save** at once (`CAPTURE_TOO_HOT`, `ended_because: thermal`) | Stop and save |
| Battery (unplugged) | Warn under 20 %; refuse new under 10 %; stop and save under 5 % (`CAPTURE_BATTERY_STOP`) | same |
| Segment limit | At 10 minutes or 2 GiB: finish this file and start the next segment at once (`segment_limit`, `continues_video_id`) | (no segments) |
| AR session interrupted (call, camera taken by another app, Split View) | Finish the segment (`interrupted`); on return show `CAPTURE_INTERRUPTED` with **Continue video** | Stop and save (`interrupted`) |
| App going to background / screen lock | Finish the segment inside a background task (`app_backgrounded`) | Stop and save |
| App killed (crash, force-quit, battery dead) | On next launch `VideoRecovery`: count frames in the fragmented file (`AVAssetReader`), `PoseLog.reconcile` the rows (drop extra rows; add null rows "Pose not saved before the app stopped" for missing ones), record `app_killed_recovered`. Unreadable file → kept in `recovered/`, `CAPTURE_VIDEO_UNREADABLE`, never silently deleted | Mesh buffers are in memory only: a killed scan is lost; the screen says so up front ("Stop and save often; a crash loses the scan in progress") |

Why these: 1.5 GB keeps room for the rest of the visit's photos (v1 warns at 1 GB). The policy uses the bit rate the
recorder really writes for the chosen format (`VideoPolicy(format:)`, `VideoFormatChooser.bitrateBps`; review C found
the screen assumed 16 Mbit/s while recording 4K at 40 Mbit/s, so "minutes left" was 2.5 times too optimistic). Without
a format the policy assumes 40 Mbit/s (never optimistic). At 40 Mbit/s (5 MB per second, 300 MB per minute) 5 minutes
are 1.5 GB, so 4K needs 3.0 GB to start: the engineer is not warned the moment recording starts. At 16 Mbit/s (2 MB per
second, 120 MB per minute) 5 minutes are 0.6 GB, so the 2.5 GB floor applies (about 8 minutes before the stop line).
Segment limit: 10 minutes is about 1.2 GB at 16 Mbit/s; at 4K the 2 GiB limit comes first (about 7 minutes). Both are
well under the 4 GiB resumable limit. The real bit rate is NEEDS DEVICE TEST.

### 6.3 One AR session at a time

`ARSessionHub` owns the single `ARSession`. RoomPlan, mesh scan and video ask it for the session; photos and voice
notes ask it for the current camera transform and frame ID (this replaces v1's `ActiveScan`). While a video is
recording, **Take photo** is disabled ("Stop recording to take a photo"): a high-resolution still from ARKit can drop
video frames.

## 7. Resumable uploads (V-04)

### 7.1 Which files

`ResumablePolicy.thresholdBytes` = 32 MiB (initial pick). Files at or below it use the v1 signed PUT, unchanged.
Larger files (videos, large meshes, large USDZ) use a resumable session. Chunk size 16 MiB (a multiple of 256 KiB,
as GCS requires). The server refuses files over `MAX_RESUMABLE_FILE_BYTES` (default 4 GiB) with
`UPLOAD_FILE_TOO_LARGE`.

### 7.2 Protocol (exact)

```
App                                   Our server                                GCS
 │ POST /v1/visits/{id}/resumable-uploads                                        │
 │   {path, bytes, sha256, md5_base64, content_type}                             │
 │──────────────────────────────────────►│ registers file (state url_issued)     │
 │                                       │ bucket.file(name).createResumableUpload({
 │                                       │   metadata: {contentType, md5Hash},    │
 │                                       │   preconditionOpts: {ifGenerationMatch: 0}})
 │                                       │──────────────────────────────────────►│
 │                                       │◄──────────── session URI ─────────────│
 │◄── 201 {upload_id, session_url, bytes, offset_bytes: 0, chunk_bytes, state, expires_at}
 │ PUT session_url  Content-Range: bytes 0-16777215/<bytes>   (chunk 1)          │
 │──────────────────────────────────────────────────────────────────────────────►│
 │◄────────────────────────────────── 308  Range: bytes=0-16777215 ──────────────│
 │ ... connection drops ...                                                      │
 │ PUT session_url  Content-Range: bytes */<bytes>   (empty body: "how far?")    │
 │──────────────────────────────────────────────────────────────────────────────►│
 │◄────────────────────────────────── 308  Range: bytes=0-33554431 ──────────────│
 │ PUT next chunk from byte 33554432 ... last chunk                              │
 │◄────────────────────────────────── 200/201 (object created, MD5 checked) ─────│
 │ POST /v1/visits/{id}/verify {paths:[path]}   (v1, unchanged: size + MD5)      │
 │ ... all files verified ... POST /v1/visits/{id}/finalize (v1, manifest last)   │
```

- **The offset always comes from storage.** After every chunk the app sets its offset from the `Range` header of the
  308 (no `Range` header = 0 bytes). It may be lower than what was sent; the app re-sends from there. After a drop, a
  restart, or a background resume, the app asks storage first (empty PUT with `bytes */<total>`). If the app lost its
  session details, `GET /v1/visits/{id}/resumable-uploads/{uploadId}` asks storage on the app's behalf, and a repeated
  `POST` with the same file returns the same session (idempotent).
- **Checksum at the end.** The server gives GCS the file's MD5 when the session starts, so GCS refuses a finished
  object whose bytes differ (NEEDS LIVE CHECK against a real bucket: like all GCS calls so far it is tested with fakes
  only). The unchanged v1 verify step then compares GCS's stored MD5 and size with the registered ones. The manifest
  carries SHA-256 as for every file.
- **No overwrite.** `ifGenerationMatch: 0` on the session: if the object already exists, the session fails; the
  server's `POST` answers `state: complete` when an object with the right size and MD5 is already there.
- **Session gone.** GCS forgets a session after a week; we treat it as expired after 6 days (`expires_at`). A 404/410
  from GCS, or `GET` answering 410 `UPLOAD_SESSION_EXPIRED`, means: `POST` again and start from 0. Not a failure.
- **Cancel.** `DELETE /v1/visits/{id}/resumable-uploads/{uploadId}` (for example the local file changed size, which
  should never happen after sealing). The server cancels the GCS session.
- **Secret.** The session URI lets anyone holding it upload that one object. It is never logged (app and server
  scrubbers drop `session_url`), stored only in the visit's `upload/queue.json` (file protection as v1) and in the
  server's state store.
- **Retries.** Network errors use the v1 backoff (5 s, 15 s, 45 s ... 30 min). Storage committing less than sent
  three times in a row for one file → `UPLOAD_OFFSET_MISMATCH` (retry auto, alert Talha after 3 in 24 h).

### 7.3 Server side (`server/`)

New endpoints (contract: `contracts/api/openapi.yaml` 0.2.0; every 0.1.0 endpoint unchanged):

| Method + path | What |
|---|---|
| `POST /v1/visits/{visitId}/resumable-uploads` | Start, or return the live, session for one file. 201 new / 200 existing or already complete |
| `GET /v1/visits/{visitId}/resumable-uploads/{uploadId}` | Session with the offset storage has now; 410 `UPLOAD_SESSION_EXPIRED` |
| `DELETE /v1/visits/{visitId}/resumable-uploads/{uploadId}` | Cancel; 204 |

The storage backend interface gets three methods (`startResumable`, `resumableState`, `cancelResumable`). GCS uses
`@google-cloud/storage`'s `createResumableUpload`; status and cancel are plain HTTPS calls to the session URI (no
credentials needed). The local stand-in bucket (`storage_bucket`) serves its own session URLs under
`/v1/_local-bucket/resumable/<token>` with the same `Content-Range` / `308` / `Range` behaviour and an MD5 check on
completion, so the whole flow is tested end to end on Linux. The same per-engineer ownership, rate limits, path rules
and "refused once the manifest exists" rules as `upload-urls`.

### 7.4 App side

- `UploadQueue` (CaptureCore) picks the path per file by size. `QueuedFile` gains an optional `resumable` progress
  (upload ID, session URL, committed offset, expiry), saved to `queue.json` after every chunk, so a kill at any point
  resumes from disk; old queue files without it still load.
- **Wi-Fi rule.** A `NetworkStatusSource` reports `unmetered` (Wi-Fi or Ethernet and not marked expensive), `metered`
  (cellular, personal hotspot) or `none`. Files whose content type starts with `video/` upload only on `unmetered`,
  unless the engineer tapped **Upload video on cellular** for that visit (stored in the queue). Pose logs, meshes,
  photos and JSON go on any network. The status line says "Uploading 40% · video waits for Wi-Fi"
  (`UPLOAD_WAITING_FOR_WIFI`). The background `URLSession` task also sets `allowsExpensiveNetworkAccess = false` for
  video, so iOS enforces the rule too.
- **Background.** A background `URLSession` can only upload from a file, so `BackgroundChunkTransport` copies each
  16 MiB chunk to `upload/chunks/<upload id>-<offset>-<uuid>.part` (unique per attempt, so a late answer for an old
  attempt never deletes a newer upload's chunk), uploads it, and deletes it after the answer. Storage's answer is read
  by the same pure function as the foreground transport (`HTTPUploadTransport.chunkOutcome(status:rangeHeader:body:)`):
  400 BadDigest / 412 = `UPLOAD_CHECKSUM_MISMATCH`, other errors `STORAGE_UNAVAILABLE`, only a request without an
  answer is `UPLOAD_NETWORK`; a short read of the local file is `UPLOAD_FILE_MISSING`. NEEDS DEVICE TEST.
- **Never re-send forever (review C).** When the final chunk fails in any way, a checksum is refused, the local file
  reads short, or a session vanishes after the final chunk may have been sent, the queue compares the local file with
  the manifest (size, SHA-256). Changed or missing: `PACKAGE_INVALID` (alert), never another multi-GB upload that can't
  succeed.
- **Setting off = v1 (D-29, review C).** With "3D scans and video" off, `UploadQueue(v2Enabled:)` uses no resumable
  session and no Wi-Fi rule (`V2GatedNetwork` reports unmetered): every file goes by the v1 single signed PUT.

## 8. Package assembly

`PackageAssembler` additionally writes, only when present and only as new files (D-30): `capture_v2.json`
(`capture_features` sorted as `mesh`, `video`, `scan_frame`, only those present, and `scan_pose`/`position` of every
photo and note when the visit used the shared frame), `scan_frames.json`, `meshes/MESH-n.{json,usdz,ply}`,
`video/VID-n.{json,mov,poses.jsonl}`. The photo and note JSON and the manifest are exactly v0.1. A visit with no v2
captures assembles byte-for-byte as in v1; a test runs the v0.1-era validator on an assembled v2 visit. The Swift package checker runs the same v2 rules as the Python validator
(`docs/PACKAGE_SCHEMA.md` §7.7); a test assembles a v2 visit and runs the Python validator on it.

## 9. Logs and errors

New event names in `contracts/log-events.json` (`capture.mesh_*`, `capture.video_*`, `capture.thermal_changed`,
`capture.battery_low`, `capture.frame_tied`, `capture.frame_tie_failed`, `capture.relocalise_*`,
`capture.ar_format_chosen`, `upload.resumable_*`, `upload.waiting_for_wifi`, `upload.cellular_allowed`). New codes in
`contracts/errors.json`: `UPLOAD_SESSION_EXPIRED`, `UPLOAD_OFFSET_MISMATCH`, `UPLOAD_WAITING_FOR_WIFI`,
`CAPTURE_NOT_SUPPORTED`, `CAPTURE_TOO_HOT`, `CAPTURE_SPACE_STOP`, `CAPTURE_BATTERY_STOP`, `CAPTURE_INTERRUPTED`,
`CAPTURE_VIDEO_UNREADABLE`, `FRAME_TIE_FAILED`, `RELOCALISE_FAILED`.

Logged fields are IDs and numbers only: `MESH-n`, `VID-n`, `SF-n`, counts, sizes, durations, thermal level, battery
percent rounded to 5, resolution and frame rate. Never logged: transforms or positions (they locate the house's
rooms), session URLs, file contents, GPS, addresses.
