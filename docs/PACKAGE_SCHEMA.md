# Capture package schema v0.1: DRAFT

**Status: DRAFT until Utsav has loaded a sample package in psdraft and confirmed it.** Any change after that bumps
`format_version`. Machine-readable schemas: `contracts/package-schema/v0.1/*.schema.json`. Validator:
`tools/validator/validate_package.py`. Full made-up example: `samples/packages/0000000001/V20261218-K7Q2M9XA/`.

Where this differs from `docs/SPEC.md`, the plan gen requirements win (listed in `docs/DECISIONS.md` D-02..D-09).

## 1. Folder and delivery rules

```
<project number>/<visit id>/            e.g. 0000000001/V20261218-K7Q2M9XA/
  manifest.json        index of every other file; uploaded LAST; its presence = package complete
  floorplan.json       buildings, floors, wall types, walls, openings, rooms, tape checks
  structure.json       joists, rafters, beams, posts, foundation, sheathing, hardware, chimneys, roofing
  site.json            ground slope, property lines, nearby structures, utilities (panel, water heater, gas meter), yard
  measurements.json    every typed tape measurement
  checklist.json       every checklist item: status, reason if missed, linked captures
  site_answers.json    answers to plan gen's site questions (Utsav's format "site-answers" 0.2-draft)
  photos/IMG_001.jpg   full-resolution photo   + photos/IMG_001.json (its tags)
  scans/R-1.usdz       one RoomPlan room scan  + scans/R-1.json (Apple's raw room data, evidence only)
  floorplan_first.usdz merged 3D plan per floor (evidence only)
  notes/NOTE_001.m4a   voice note              + notes/NOTE_001.json (transcript and tags)
```

- **Project number**: Hub's ten-digit project ID. **Visit ID**: `V<yyyymmdd>-<8 letters/digits>`, made on the iPad,
  unique, never reused.
- `manifest.json` is written last, and nothing in the folder ever changes after that (objects are written with "only if
  it does not exist"). A **correction** is a new, complete package with a new visit ID and `"replaces": "<old visit
  id>"`. Values not rechecked keep their original `recorded_by`, `recorded_at` and get `carried_from_visit`. The old
  package stays as it is.
- All values live in the JSON files. USDZ, photos and audio are **evidence for the engineer** only.
- No client names, phones or emails anywhere. The validator scans every JSON text field for email and phone patterns.

## 2. Units and coordinates

| Kind | Unit | Field name ends in | Example |
|---|---|---|---|
| Lengths, positions, heights, spans, distances | decimal feet | `_ft` | `span_ft: 12.1` |
| Member, footing, wall, slab, bolt sizes and spacing | decimal inches | `_in` | `depth_in: 7.25` |
| Roof slope | inches of rise per foot of run | `_in_per_ft` | `roof_slope_in_per_ft: 4` (a "4 in 12" roof) |
| Angles | degrees, counter-clockwise from the plan's x axis | `_deg` | `north_angle_deg: 90` |

The app still shows feet-and-inches (`12' 1 1/4"`) to the engineer. Conversion is in `CaptureModels/Units.swift`.

**Coordinates:** one origin per building, used on every floor. Each building states in words where the origin is and
which way x and y run, and `north_angle_deg` (angle from x to true north, counter-clockwise; null with a reason if not
checked). Points are `{"x_ft": .., "y_ft": ..}` in plan view. Floors stack by `level_ft`.

**direction** is the way a member runs: `"x"` or `"y"`, or a number of degrees counter-clockwise from x (e.g. `30`).

## 3. Evidence on every value (all records)

Every record that holds measured values carries:

| Field | Meaning |
|---|---|
| `id` | Stable within the package: `W-3`, `J-1`, `F-1`... Prefixes in §5 |
| `method` | Main method: `measured` (tape/hand), `scan` (LiDAR), `seen` (looked, not measured), `estimated`. Null only when every value is null |
| `method_by_field` | Only fields whose method differs, e.g. `{"span_ft": "scan"}`. `{}` when none |
| `photos` | Photo IDs, e.g. `["IMG_014"]` |
| `notes` | Voice note IDs |
| `recorded_by` | Engineer ID of who recorded it (e.g. `ENG-0007`) |
| `recorded_at` | When, ISO 8601 UTC |
| `null_reasons` | For each value that is null, why: `{"species_grade": "No grade stamp visible"}`. A null value without a reason fails validation. Never a guess |
| `note` | Free text or null |
| `carried_from_visit` | Only in a correction: the visit the value came from |

## 4. The files

### manifest.json
`format` ("site-capture-package"), `format_version` ("0.1"), `project_number`, `visit_id`, `replaces` (null or a
visit ID), `date` (local date of the visit), `started_at`, `ended_at`, `visited_by` (`{engineer_id, name}`),
`job_type` (`adu`, `garage_conversion`, `addition`, `remodel`), `address` (street address of the property only),
`gps` (`{lat, lon, accuracy_m}` at arrival, or null + `null_reasons`), `device` (`{model, os_version, app_version,
app_build}`), `checklist_summary` (`{required_total, required_done, required_closed_with_reason, optional_total,
optional_done}`), `standins_active` (names of stand-ins in use during this visit, e.g. `["question_source"]`),
`hub_project_link` (Hub project ID), `files` (every file except the manifest: `{path, bytes, sha256, content_type}`).

### floorplan.json
- `buildings[]`: `id`, `name`, `origin` (words), `x_axis` (words), `y_axis` (words), `north_angle_deg`,
  `floor_ids`, `tape_check_ids` (at least 2 overall tape dimensions, see measurements.json).
- `floors[]`: `id` (`basement`, `first`, `second`, `third`, `attic`), `building_id`, `level_ft` (top of this floor
  above the first floor), `ceiling_height_ft`, `floor_depth_in` (floor structure depth), `roof_slope_in_per_ft`
  (null + reason where a floor has no roof directly above).
- `wall_types[]`: `id` (`WT-1`), `thickness_in`, `includes_finishes` (true/false), `measured_at_wall_id`,
  `measured_at_opening_id`, `stud_width_in`, `stud_depth_in` (null + reason if not visible). Thickness is measured
  once per type, at an opening.
- `walls[]`: `id`, `building_id`, `floor_id`, `start` `{x_ft, y_ft}`, `end`, `wall_type_id` (null + reason if the
  engineer isn't sure it's that type), `thickness_in` (from its type), `height_ft`, `side` (`exterior` / `interior`),
  `status` (`existing` or `to_be_removed`; never `new`), `removal_source` (required with `to_be_removed`:
  `{kind: "scope_text" | "plan_sheet", ref}`), `bearing` (true/false only if confirmed on site, otherwise null +
  reason).
- `openings[]`: `id`, `kind` (`door`, `window`, `opening`), `wall_id`, `offset_ft` (from the wall's start point to the
  opening's near edge), `width_ft`, `height_ft`, `sill_height_ft` (0 for doors).
- `rooms[]`: `id`, `name` (from the pick list), `floor_id`, `scan_file`, `wall_ids`, `ceiling_height_ft`.

### structure.json
- `members[]`: `type` (`joist`, `ceiling_joist`, `rafter`, `beam`, `header`, `girder`, `post`, `stud`), `floor_id`,
  `location` (words) and `room_id`, `nominal` (e.g. "2x8"), `width_in`, `depth_in` (actual measured, e.g. 1.5 x 7.25),
  `plies` (built-up members), `spacing_in`, `span_ft`, `direction`, `species_grade` (only if stamped), `condition`
  (`good`, `fair`, `poor`, `damaged`), `condition_note`.
- `foundations[]`: `type` (`slab_on_grade`, `crawlspace`, `basement`, `pier_and_beam`, `other`), `location`,
  `wall_ids`, `footing_width_in`, `footing_depth_in`, `stem_wall_height_in`, `stem_wall_thickness_in`,
  `crawl_space_height_in`, `slab_thickness_in`, `sill_plate_width_in`, `sill_plate_depth_in`,
  `anchor_bolt_diameter_in`, `anchor_bolt_spacing_in`, `anchor_bolt_edge_distance_in` (bolt to footing edge).
- `sheathing[]`: `wall_ids`, `material` (`none`, `diagonal_boards`, `horizontal_boards`, `plywood`, `osb`,
  `let_in_brace`, `other`), `thickness_in`, `seen_at`.
- `hardware[]`: `kind` (`holddown`, `strap`, `tie`, `other`), `label` (stamp, e.g. "HDU5"), `wall_id`, `location`.
- `chimneys[]`: `material` (`brick`, `block`, `stone`, `metal_flue`, `other`), `plan_width_ft`, `plan_depth_ft`,
  `height_above_roof_ft`, `condition`, `wall_id`.
- `roofing[]`: `building_id`, `material` (`asphalt_shingle`, `tile_clay`, `tile_concrete`, `metal`, `wood_shake`,
  `built_up`, `other`), `layers`, `roof_sheathing` (`skip_boards`, `plywood`, `osb`, `boards`, `unknown`).

### site.json
- `ground_slopes[]`: `building_id`, `near_wall_id`, `direction` (downhill way, as for members), `drop_ft`,
  `over_distance_ft` (taped).
- `property_lines[]`: `side` (`front`, `rear`, `left`, `right`), `from_wall_id`, `distance_ft` (taped),
  `identified_by` (`survey_marker`, `fence`, `owner`, `plans`, `other`), `identified_note`. A fence is not always the
  line, so `identified_by` is required.
- `nearby_structures[]`: `kind`, `description`, `from_wall_id`, `distance_ft` (anything within about 10 ft).
- `utilities[]`: `kind` (`electrical_panel`, `water_heater`, `gas_meter`), `wall_id` (the wall it is on), `photos`,
  `note`.
- `yard`: `photos`, `note`.

### measurements.json
`measurements[]`: `kind` (`tape_check`, `span`, `height`, `opening`, `other`), `length_ft`, `from`, `to` (words),
`wall_id`, `building_id`, `used_for` (element IDs). For `tape_check`, also `plan_length_ft` (the same distance on the
merged plan) and `difference_in`.

### checklist.json
`job_type`, `standard_list_version`, `question_set_id` (or null), `fable` (`{status: "ok" | "failed" | "standin",
schema_version}`), `items[]`: `id`, `source` (`standard`, `plan_gen`, `fable`), `section`, `title`, `how`
(`scan`, `photo`, `measurement`, `note`, `form`), `required`, `status` (`done`, `closed_with_reason`, `not_done`),
`reason`, `captures` (IDs of photos, notes, scans, elements).

### site_answers.json
Exactly Utsav's format (`samples/site_answers_SAMPLE_v2.json`, `format_version` "0.2-draft"): top level
`format`, `format_version`, `project_number`, `question_set_id`, `visit_id`, `answers[]`. Each answer: `key`,
`question` (exact text), `element_ids`, `answer` (object or null), `null_reason` (when the whole answer is null) or
`null_reasons` (per field), `method`, `method_by_field`, `photos`, `answered_by`, `answered_at`, `note`.
Every question with `who_can_answer: "site visit"` gets an answer or a null with a reason. When no questions were
available: `question_set_id: null`, `answers: []` (open question Q-04).

**Same value, two places:** where an answer names `element_ids`, each answer field that also exists on that element
must hold the same value. The app writes both from one record. The validator fails the package if they differ.

### photos/IMG_nnn.json
`id`, `file`, `taken_at`, `taken_by`, `room_id`, `checklist_item_ids`, `element_ids`, `wall_id`, `gps`
(`{lat, lon, accuracy_m}` or null + reason), `pose` (camera position in the room scan, or null + reason; the shared
scan frame is v2), `width_px`, `height_px`.

### notes/NOTE_nnn.json
`id`, `audio_file`, `recorded_at`, `recorded_by`, `duration_s`, `room_id`, `photo_id`, `checklist_item_id`,
`transcript` (on-device, or null + reason), `locale`.

## 5. ID prefixes

`B-` building · `WT-` wall type · `W-` wall · `O-` opening · `R-` room · `J-` joist · `CJ-` ceiling joist · `RF-`
rafter · `BM-` beam · `H-` header · `G-` girder · `P-` post · `ST-` stud · `F-` foundation · `SH-` sheathing · `HW-`
hardware · `CH-` chimney · `RC-` roofing · `GS-` ground slope · `PL-` property line · `NS-` nearby structure · `U-`
utility · `M-` measurement · `IMG_` photo · `NOTE_` voice note.

## 6. Example (abridged; the full package is in `samples/`)

```json
{
  "format": "site-capture-package", "format_version": "0.1",
  "project_number": "0000000001", "visit_id": "V20261218-K7Q2M9XA", "replaces": null,
  "date": "2026-12-01", "started_at": "2026-12-01T17:02:00Z", "ended_at": "2026-12-01T17:51:00Z",
  "visited_by": {"engineer_id": "ENG-0007", "name": "Sample Engineer (fictional)"},
  "job_type": "remodel", "address": "100 Example Street, Sampletown, CA",
  "gps": {"lat": 37.0, "lon": -122.0, "accuracy_m": 8.0},
  "device": {"model": "iPad Pro (sample)", "os_version": "18.0", "app_version": "0.1.0", "app_build": "1"},
  "checklist_summary": {"required_total": 24, "required_done": 22, "required_closed_with_reason": 2,
                        "optional_total": 6, "optional_done": 4},
  "standins_active": ["question_source", "fable_checklist"],
  "hub_project_link": "0000000001",
  "files": [{"path": "floorplan.json", "bytes": 5120, "sha256": "<64 hex>", "content_type": "application/json"}]
}
```

```json
{"id": "J-1", "type": "joist", "floor_id": "second", "location": "Over the kitchen", "room_id": "R-2",
 "nominal": "2x8", "width_in": 1.5, "depth_in": 7.25, "plies": 1, "spacing_in": 16, "span_ft": 12.1,
 "direction": "x", "species_grade": null, "condition": "good", "condition_note": null,
 "method": "measured", "method_by_field": {"span_ft": "scan"}, "photos": ["IMG_014", "IMG_015"], "notes": [],
 "recorded_by": "ENG-0007", "recorded_at": "2026-12-01T17:20:00Z",
 "null_reasons": {"species_grade": "No grade stamp visible"}, "note": null}
```

## 7. v2 additions (optional)

**Status: DRAFT, same as the rest of this file.** Decisions D-23 and D-30 (`docs/DECISIONS.md`); open question Q-14
for Utsav (`docs/RISKS_AND_QUESTIONS.md`). Design and maths: `docs/V2_ARCHITECTURE.md`. Made-up example:
`samples/packages/0000000001/V20261218-M3SH8VD2/` (tiny placeholder media, fictional house).

### 7.1 Rules

- **Additive at the file level (D-30).** Every v2 addition is a **new file**. The v0.1 files (`manifest.json`,
  `floorplan.json`, ..., `photos/IMG_nnn.json`, `notes/NOTE_nnn.json`) stay exactly v0.1: same schema, **no new keys**,
  `format_version` `"0.1"`. So a v0.1 reader that checks strictly (`additionalProperties: false`, like our own v0.1
  validator) still accepts a v2 package: it sees extra files listed in `manifest.files` and nothing else. Proven by a
  test that runs the v0.1-era validator (`tools/validator/compat/v0.1/`, a copy of the one on branch
  `claude/site-capture-v1`) on the v2 sample. A package with no v2 file is a plain v0.1 package, checked as before.
- **One file says what is inside: `capture_v2.json`.** `format: "site-capture-v2-additions"`,
  `format_version: "0.2-draft"`, `project_number`, `visit_id`, `capture_features` (any of `"mesh"`, `"video"`,
  `"scan_frame"`, never empty), and the photo/note v2 fields keyed by ID (§7.6). A reader that only reads this list
  knows which extra files to expect. The validator fails a package where the list and the contents disagree (a feature
  listed with nothing behind it, or v2 files or entries that the list doesn't name), and a package with v2 files but
  no `capture_v2.json`.
- **Files are listed like every other file** in `manifest.files` with `bytes` and `sha256`, uploaded before the
  manifest, never changed afterwards.
- **Null needs a reason**, as everywhere: a v2 field that can be null is marked `"x-needs-reason": true` in its
  schema (capture metadata, not a plan gen value) and needs an entry of at least 3 characters (not blank) in that
  record's `null_reasons`. In a `capture_v2.json` entry a null inside `position` uses a dotted key:
  `"position.z_ft"`, `"position.heading_deg"` (only there; never in a v0.1 file).
- **Schemas** of the new files are in `contracts/package-schema/v2-additions/` (`capture_v2`, `scan_frames`, `mesh`,
  `video`, `video_pose_row`); `contracts/package-schema/v0.1/` is byte-for-byte the v0.1 set.
- **Units:** 3D transforms and mesh files are in **metres** (Apple's ARKit unit), and the field names say so
  (`transform_m`, `bounds_m`, `range_limit_m`). Positions meant for plan gen are in **decimal feet** in the building's
  plan coordinates (`x_ft`, `y_ft`, `z_ft`), like the rest of the package.
- **Evidence only.** Meshes and video are evidence for the engineer and for 3D tools. Values plan gen uses stay in the
  JSON files of §4 (for example property lines stay **taped**: LiDAR reaches about 5 m).

New ID prefixes: `MESH-` mesh scan · `VID-` video segment · `SF-` scan frame (one AR session's coordinate frame).

```
<project number>/<visit id>/
  capture_v2.json             capture_features + scan_pose/position of every photo and note (any feature)
  scan_frames.json            every AR session frame and how it is tied to a building        (feature scan_frame)
  meshes/MESH-1.json          one mesh scan: kind, frame, counts, coverage                    (feature mesh)
  meshes/MESH-1.usdz          the mesh for Apple Quick Look / 3D viewers (metres)
  meshes/MESH-1.ply           the same mesh as PLY (metres; header says "comment units m")
  video/VID-1.json            one video segment: real resolution and frame rate, frame count (feature video)
  video/VID-1.mov             the video (HEVC or H.264, QuickTime)
  video/VID-1.poses.jsonl     one camera pose per video frame (JSON Lines)
  photos/IMG_nnn.json         unchanged v0.1 (its scan_pose/position are in capture_v2.json)
  notes/NOTE_nnn.json         unchanged v0.1 (its scan_pose/position are in capture_v2.json)
```

Content types: `.ply` `application/x-ply`, `.mov` `video/quicktime`, `.jsonl` `application/x-ndjson`, `.usdz`
`model/vnd.usdz+zip`, `.json` `application/json`.

### 7.2 Frames (plain English)

Every AR session (a RoomPlan room scan session, a mesh scan, a video) measures positions from wherever the iPad was
when that session started. That is the session's **scan frame** (`SF-n`). Each building has one **building frame**:
the plan's origin, x and y axes (§2), z up, z = 0 at the first floor's level (`level_ft` 0). `scan_frames.json` says,
for each scan frame, how to turn its positions into the building frame (`to_building`), or `null` with a reason.
ARKit frames are level (they use gravity), so the turn is only about the vertical: the transform is a turn plus a
shift, never a tilt or a scale. The validator checks that.

### 7.3 scan_frames.json

Header `format_version`, `project_number`, `visit_id`, optional `_note`, then `frames[]`:

| Field | Meaning |
|---|---|
| `id` | `SF-1`, `SF-2`... |
| `label` | Words, e.g. "Exterior walk (mesh and video)" |
| `kind` | `roomplan_session` or `ar_session` |
| `started_at` | ISO 8601 UTC |
| `room_ids` | Rooms whose RoomPlan scan was made in this frame (a room is in at most one frame) |
| `to_building` | `null` + `null_reasons.to_building`, or `{building_id, method, transform_m, vertical_tied, residual_in, reference_point_count, via_frame_id}` |
| `null_reasons`, `note` | As in §3 |

`to_building.method`:

- `reference_frame`: the RoomPlan session the building's origin was chosen in (v1 plan merge). At most one per
  building. `via_frame_id` and `reference_point_count` null.
- `two_point`: tied by two or more reference points found in both frames (the v1 `FloorAlignment` method, extended
  with a height). Needs `residual_in` (worst misfit, inches) and `reference_point_count` (≥ 2).
- `world_map`: the session relocalised with a saved ARKit world map of frame `via_frame_id`, so it shares that frame;
  `transform_m` and `vertical_tied` must equal those of `via_frame_id`.

`transform_m`: 16 numbers, a 4x4 matrix in column order (column-major), metres, session frame to building frame.
`vertical_tied`: false when only the plan position is known (then positions from this frame have `z_ft` null with a
reason).

### 7.4 meshes/MESH-n.json

`format_version`, `id`, `kind` (`exterior`, `attic`, `crawlspace`, `other`), `label`, `usdz_file`
(`meshes/<id>.usdz`), `ply_file` (`meshes/<id>.ply`), `recorded_by`, `started_at`, `ended_at`, `room_id` (or null),
`checklist_item_ids`, `scan_frame_id` (or null + reason), `thermal_state_max` (`nominal`, `fair`, `serious`,
`critical`: the hottest the iPad got), `vertex_count`, `face_count` (must match the PLY header), `has_classification`
(faces carry ARKit's wall/floor/ceiling labels), `bounds_m` (`{min: [x,y,z], max: [x,y,z]}` in its scan frame),
`coverage` (`{cell_size_m, cells_covered, holes}` or null + reason), `range_limit_m` (the guidance distance used, 5.0),
`ended_because` (`stopped`, `interrupted`, `app_backgrounded`, `thermal`, `storage_low`, `battery_low`,
`app_killed_recovered`), `null_reasons`, `note`, `carried_from_visit`.

The PLY is `binary_little_endian 1.0` (the app) or `ascii 1.0` (samples); header comments `units m` (required) and
`frame SF-n` (if present, must match `scan_frame_id`). Vertices are float x, y, z in the scan frame; faces are
triangles (`vertex_indices`); with classification each face also has a `uchar classification` (ARKit's
`ARMeshClassification` raw value; `has_classification` must match whether the faces have it). The body must hold
exactly what the header says (one line per vertex and face with the right number of values for ascii; for
binary_little_endian the bytes add up to the end of the file), and face indices name existing vertices. A mesh is
always the three files together.

### 7.5 video/VID-n.json and its pose log

`format_version`, `id`, `file` (`video/<id>.mov`), `pose_log` (`video/<id>.poses.jsonl`), `recorded_by`,
`started_at`, `ended_at`, `room_id`, `checklist_item_ids`, `scan_frame_id` (or null + reason), `thermal_state_max`,
`width_px`, `height_px`, `fps_nominal` (what the device **really** recorded; the app writes the measured frame rate,
frames written / duration, into `note`), `frame_count`, `duration_s`, `codec`
(`hevc`, `h264`), `has_audio` (false in v2: voice notes carry speech), `requested` (`{width_px, height_px, fps}`, what
the spec asked: 3840 x 2160 at 30), `intrinsics` (`{fx_px, fy_px, cx_px, cy_px}` at the video's resolution, or null +
reason), `ended_because` (as meshes, plus `segment_limit`), `continues_video_id` (the segment this one continues after
an interruption or the segment limit, else null), `null_reasons`, `note`, `carried_from_visit`.

**Never 4K by claim:** `width_px`/`height_px` are read from the written file. The spec's 4K is in `requested`.

Pose log: JSON Lines, one object per line, **one line per video frame, in order**:

```
{"i":0,"t_s":0.0,"tracking":"normal","transform_m":[1,0,0,0, 0,1,0,0, 0,0,1,0, 0,0,0,1]}
{"i":8,"t_s":0.2667,"tracking":"not_available","tracking_reason":null,"transform_m":null,"null_reason":"Tracking lost (camera covered)"}
```

`i` frame index from 0, no gaps · `t_s` seconds since the first frame, always rising · `tracking` `normal`,
`limited`, `not_available` · `tracking_reason` optional (`initializing`, `relocalizing`, `excessive_motion`,
`insufficient_features`, `unknown` or null) · `transform_m` camera-to-frame 4x4 column-major in metres in the video's
scan frame (ARKit camera: x right, y up, looking along -z, in the sensor's landscape orientation), or null with
`null_reason` (required then, and only then). The number of lines must equal `frame_count` within
max(2 frames, 1%). No other fields (nothing personal can be added to a row).

### 7.6 Photos and notes: scan_pose and position (in capture_v2.json)

Not in the photo or note JSON (D-30): `capture_v2.json` has `photos` and `notes`, objects keyed by the photo / note ID
(`"IMG_001"`, `"NOTE_001"`), each entry `{scan_pose, position, null_reasons}` with both fields always written (each a
value or null + reason). When `capture_features` has `scan_frame`, every photo and note of the package has an entry;
an entry for an ID the package doesn't have is an error.

```
"photos": {
  "IMG_001": {"scan_pose": null, "position": null,
              "null_reasons": {"scan_pose": "Taken with the plain camera, outside an AR session",
                               "position": "Taken with the plain camera, outside an AR session"}},
  "IMG_010": {"scan_pose": {"frame_id": "SF-1", "transform_m": [16 numbers]},
              "position": {"building_id": "B-1", "x_ft": 9.3, "y_ft": 12.6, "z_ft": 4.6, "heading_deg": 90.0},
              "null_reasons": {}}
}
```

- `scan_pose`: `{frame_id, transform_m}`: camera-to-frame transform in that scan frame (metres). For a note: the iPad
  when recording started. A photo or note taken during a RoomPlan room scan has its pose in that session's
  `roomplan_session` frame.
- `position`: `{building_id, x_ft, y_ft, z_ft, heading_deg}`: where the camera was in the building's plan
  coordinates; `z_ft` above the first floor's level; `heading_deg` the way the camera looked, counter-clockwise from x
  (null + `position.heading_deg` reason when it pointed nearly straight up or down). It is computed from `scan_pose`
  and the frame's `to_building`, and the validator recomputes it (within 0.1 ft and 1°). A frame with
  `to_building: null` gives `position: null` with a reason.
- `null_reasons` keys: only `scan_pose`, `position`, `position.z_ft`, `position.heading_deg`.

The v0.1 `pose` field of a photo (room scan frame `scan:R-n`) is kept unchanged for v0.1 readers.

### 7.7 What the validator checks (v2)

v0.1 files exactly v0.1 (no new keys: the v0.1 schemas refuse them); `capture_v2.json` present when anything v2 is,
its `capture_features` matches the contents, its entries name real photos/notes and cover all of them with
`scan_frame`; every v2 file listed with the right size and SHA-256 (as all files); mesh = `.json` + `.usdz` + `.ply`,
PLY header counts and `units m`, PLY body matches the header, `has_classification` matches the PLY; video record names its `.mov` and pose log; pose rows
well formed, index without gaps, time rising, count = `frame_count` within tolerance, nulls with reasons, rigid
transforms; not more frames than `fps_nominal` allows; scan frames: unique, rooms exist and appear once, ties level and
rigid, method rules, one reference frame per building; every `scan_frame_id`/`frame_id` exists; positions agree with
pose and tie; checklist captures naming `MESH-`/`VID-` exist; same project and visit; no emails or phones in text.
Tests: `tools/validator/test_v2_additions.py`, `tools/validator/test_review_c_attacks.py` (v0.1-era validator on the v2
sample).
