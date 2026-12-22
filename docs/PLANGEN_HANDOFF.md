# Site Capture → plan generator: the export in the bucket

For Utsav (plan generator, psdraft). Agreed on 2026-12-21; the decisions are D-PG-1 to D-PG-10 in
`docs/DECISIONS.md`. Everything here is made from the package; the package itself is unchanged and still the full
record (photos, scans, voice notes).

Sample output for every sample package (all made up): `samples/plangen_export/<visit id>/`. Two to start with:

- **`samples/plangen_export/V20270119-H6G2P4ND/`**: a full visit made with the updated app (D-PG-9): wall lines,
  tape-check corners, chimney points, member use and beam ends are all recorded.
- **`samples/plangen_export/V20261218-K7Q2M9XA/`**: the same house from an app without those changes (every real
  package so far): the fallbacks of section 3 ("unknown", corners read from words, chimney at its wall's middle).

## 1. Where it is and when it is ready

| What | Value |
|---|---|
| Bucket | `prostruct-site-capture-prod` (private), Google Cloud project `pse-affiliate-dashboard` |
| Package | `<project number>/<visit id>/` (e.g. `0000000001/V20261218-K7Q2M9XA/`), its `manifest.json` written last by our server |
| Export | `<project number>/<visit id>/plangen/` |
| Ready signal | **`plangen/manifest.json`**. Our server writes it LAST, after every other export file. No manifest = not ready (still being written, or it failed and we were alerted) |

**Listing rule.** List the bucket (or one project prefix) and take every object named
`<project number>/<visit id>/plangen/manifest.json`. Read that manifest; the other files of the same folder are then
complete. Never read a `plangen/` folder that has no `manifest.json`. Objects are written once and never changed.

**Corrections.** A correction is a new, complete visit with its own visit id; its export manifest says which visit it
`replaces`. Use the newest visit of a chain; the replaced one stays in the bucket untouched.

**When it is written.** Right after the app finishes uploading a visit, in the background (usually seconds). If it
fails, our server tries 3 times (30 s and 60 s apart), then posts an alert to our Slack and we fix it and run
`npm run plangen:backfill` (server/README.md). Visits uploaded before this change get their export the same way.

## 2. Files

All JSON is UTF-8. Lengths in **decimal feet** (`_ft`), member and footing sizes in **decimal inches** (`_in`).
Positions are rounded to 4 decimals. No names, addresses, phone numbers, emails or GPS positions are in any file.

| File | What |
|---|---|
| `manifest.json` | Which visit this is (written last) |
| `walls.json` | Walls in your frame, the transform used, and the tape checks |
| `framing.json` | Every existing framing member, placed in the same frame |
| `answers.jsonl` | One line per captured fact that has one of your field paths |
| `not_verified.json` | Facts not verified (null with the engineer's reason, conflicts, positions not known) and values with no field path yet |
| `EXPORT_README.md` | The same, in plain English, for this one visit, with the transform as a formula |

### 2.1 `manifest.json`

Exactly these five fields:

```json
{"project_number": "0000000001", "visit_id": "V20261218-K7Q2M9XA", "replaces": null,
 "visit_mode": "full", "date": "2026-12-18"}
```

`visit_mode`: `full` (no drawings exist: everything captured), `structure_only` (foundation, framing, roof structure;
no room scans), `verify_drawings` (drawings exist; the engineer checked them). `date` is the visit date.

### 2.2 `walls.json`

**Frame (per building, the same for every floor):** x left to right, y **down** the page, origin at the outside face
of the left and top walls of the plan as drawn. The plan is **never rotated toward north**; `north_angle_deg` is kept
for reference only. The app asks the engineer to set x along the architect's drawing, left to right, when a drawing
exists.

```json
{"id": "W-1", "building_id": "B-1", "floor_id": "first",
 "start": {"x_ft": 0.2292, "y_ft": 30.2292}, "end": {"x_ft": 40.2292, "y_ft": 30.2292},
 "thickness_ft": 0.4583, "thickness_in": 5.5, "wall_line": "unknown", "face_side": null,
 "side": "exterior", "status": "existing", "bearing": null}
```

| Field | Meaning |
|---|---|
| `start`, `end` | The wall's stored line |
| `wall_line` | `centreline` (wall seen from both sides), `face` (seen from one side only: the line is that face), `unknown` (packages made before the app recorded it) |
| `face_side` | Only with `face`: `left` or `right`, looking from `start` to `end` as seen on the plan. The wall's body lies on the other side |
| `thickness_ft` / `thickness_in` | null when the engineer could not confirm it (listed in `not_verified.json`) |
| `side` | `exterior` / `interior`; `status` `existing` / `to_be_removed`; `bearing` true/false only if confirmed on site |

The `transform` block (one per building) says how the walls were moved, as a formula and its inverse:

```json
{"building_id": "B-1", "wall_count": 9,
 "north": {"north_angle_deg": 90, "use": "reference only: the plan is not rotated toward north"},
 "mirror_y": true, "translation_ft": {"x": 0.2292, "y": 30.2292},
 "matrix": [[1, 0], [0, -1]], "inverse_matrix": [[1, 0], [0, -1]],
 "origin_from": "outside faces of exterior walls",
 "left_face_wall_ids": ["W-4"], "top_face_wall_ids": ["W-3", "W-13"],
 "walls_bounded_without_thickness": ["W-14"], "walls_with_unknown_line": ["W-1", "..."]}
```

`target = matrix * package + translation_ft`. Where a wall's line is `unknown` it is treated as a centreline only to
find the origin; that can put the origin off by up to half that wall's thickness, and `assumptions` says so.

**Tape checks** (`tape_checks`): at least the two overall dimensions the engineer taped per building.

```json
{"id": "M-1", "building_id": "B-1",
 "from_corner": "B-1.SW", "from_corner_source": "parsed_from_text", "from_text": "South-west outside corner",
 "to_corner": "B-1.SE", "to_corner_source": "parsed_from_text", "to_text": "South-east outside corner",
 "length_ft": 40.0, "wall_id": "W-1"}
```

Corner names: `<building>.SW`, `.SE`, `.NW`, `.NE` for outside corners (compass words as the engineer used them), or
`<wall id>.start` / `<wall id>.end`. `*_corner_source`: `picked_on_plan` (the engineer tapped it in the app; then
`*_text` is null), `parsed_from_text` (read from the engineer's words, only when they clearly name one outside compass
corner), or null (not known: the corner is null and the words are in `*_text`).

### 2.3 `framing.json`

Every existing member the engineer recorded, in the walls frame (same transform as the walls).

```json
{"id": "H-1", "type": "header", "use": null, "use_source": null,
 "use_reason": "not recorded by the app yet, and the member type does not say",
 "nominal": "4x10", "width_in": 3.5, "depth_in": 9.25, "plies": 1, "spacing_in": null, "span_ft": 5.5,
 "direction": "x", "grade_stamp": null, "grade_stamp_reason": "Covered by drywall", "condition": "good",
 "member_floor_id": "first", "ends": null, "ends_reason": "not recorded by the app yet",
 "run_id": "FP-3", "building_id": "B-1", "floor_id": "first", "shape": "line", "frame": "walls",
 "points": [{"x_ft": 25.2292, "y_ft": 30.2292}, {"x_ft": 30.2292, "y_ft": 30.2292}], "position_method": "seen",
 "bears_on_wall": null, "placed": true, "placed_reason": null, "method": "estimated", "photos": ["IMG_017"]}
```

| Field | Meaning |
|---|---|
| `type` | `joist`, `ceiling_joist`, `rafter`, `beam`, `girder`, `header`, `post`, `stud`, or `bearing_wall` (a wall that carries load; `bears_on_wall` names it) |
| `use` | `roof`, `ceiling`, `floor`, `deck`. `use_source`: `recorded` (the engineer chose it), `from_member_type` (rafter = roof, ceiling joist = ceiling, joist = floor), or null with `use_reason` |
| `direction` | `x` or `y` in the walls frame, or degrees from +x toward +y, clockwise on the page |
| `grade_stamp` | Species/grade as read on the stamp, or null with `grade_stamp_reason` |
| `ends` | Beams, girders, headers only: `{"start": wall id or post id or null, "end": ...}`, what each end bears on (null = not seen). null with `ends_reason` until the app records it |
| `floor_id`, `building_id` | The plan the member is drawn on (second-floor joists are drawn over the first-floor room they span); `member_floor_id` is the member's own floor |
| `shape`, `points` | `area` (3+ corners), `line` (2 ends), `point` (a post). `frame`: `walls`, or `sketch` (drawn on a grid when the floor has no scan: not to scale, not aligned with the walls) |
| `placed` | false with `placed_reason` when it is not on the plan (also listed in `not_verified.json`) |
| `method`, `photos` | How the size was found (`measured`, `estimated`, `seen`, `scan`); `position_method` how it was placed |

A member placed in several areas has one entry per area (`run_id`).

### 2.4 `answers.jsonl`

One JSON object per line, keyed by your field paths (never question ids):

```json
{"step": 1, "key": "materials.sill_species", "status": "change", "value": "df_l", "note": "F-1; photos IMG_019, IMG_021; visit V20261218-K7Q2M9XA", "who": "site-capture"}
```

- `step` is always 1, `status` always `change` (also when the value matches the plan). Values are in our words
  (`df_l`, `one_no4_top_and_bottom`, `brittle_other`). `note`: record ids, photo ids (files in the package's `photos/`
  folder), the visit id.
- Several records with one value: one line naming all; different values: no line, a `conflict` in `not_verified.json`.

**Chimneys** are never keyed by their order in our package. When your chimney id is known (a site answer that names
the chimney and `chimneys[<id>]`), the key is `chimneys[<id>].<field>`. Otherwise the key is `chimneys[].<field>` and
the line carries a `chimney` object telling you which chimney it is by position:

```json
{"step": 1, "key": "chimneys[].serves", "status": "change", "value": "fireplace_in_use",
 "note": "CH-1; photos IMG_024; visit V20261218-K7Q2M9XA; serves as recorded: 'Living room fireplace'",
 "who": "site-capture",
 "chimney": {"id": null, "x_ft": 0.2292, "y_ft": 15.2292, "wall_id": "W-4", "position_from": "wall_midpoint"}}
```

`position_from`: `plan_point` (the engineer tapped it on the plan), `wall_midpoint` (the middle of the wall it stands
on), or null with `position_reason`. Chimney fields: `material`, `reinforced`, `anchored`, `position`, `stories`,
`affected_by_work`, `plan_width_in`, `plan_depth_in` (decimal inches), `height_above_roof_ft` (decimal feet),
`condition` (`good`, `fair`, `poor`, `damaged`), `serves` (`fireplace_in_use`, `abandoned`, `appliance`, `unknown`),
and `footing_length_in` + `footing_width_in` + `footing_depth_in`, sent together only when all three are known
(otherwise none is sent and all three are in `not_verified.json` with the reason).

### 2.5 `not_verified.json`

```json
{"not_verified": [
  {"kind": "answer", "key": "existing_footings.width_in", "checklist_item": "FN-1",
   "source": "structure.foundations.footing_width_in", "record_ids": ["F-1"], "reason": "Not visible: below grade"},
  {"kind": "wall_thickness", "key": null, "record_ids": ["W-14"], "reason": "Wall type not confirmed"}],
 "no_field_path": [
  {"hint": "roof panel type", "checklist_item": "RF-1", "source": "structure.roofing.roof_sheathing",
   "record_id": "RC-1", "value": "skip_boards", "note": "RC-1; photos IMG_023, IMG_016; visit V20261218-K7Q2M9XA"}]}
```

`kind`: `answer`, `conflict`, `wall_thickness`, `wall_line_position`, `wall_position`, `framing_position`.
`no_field_path` holds values you have no field path for yet: roof sheathing, post supports (what is under a new post
today, and its footing), cripple wall height, crawl-space height, plate height, stud spacing, attic clear height, slab
moisture barrier. Tell us the paths and they become answer lines.

## 3. What is 'unknown' until the app change reaches the engineers

Part 2 of this work (D-PG-9) makes the app record these, in a new optional package file `plangen_fields.json`
(`docs/PACKAGE_SCHEMA.md` §4d; the v0.1 files are unchanged). Packages made before it (all real ones so far) export
the fallback; new packages export the recorded value. Nothing in the export's file shapes changes. Until Talha has
tested the updated app on a device and it is released to the engineers, expect the fallbacks.

| Field | Until the app records it | After |
|---|---|---|
| `walls[].wall_line` | `unknown` (origin treats it as centreline) | `centreline` or `face` + `face_side`, from the scan merge |
| `tape_checks[].from_corner` / `to_corner` | Read from the engineer's words when clear, else null + words | Picked on the plan (`picked_on_plan`) |
| chimney `x_ft` / `y_ft` | Midpoint of its wall (`wall_midpoint`), or null when it has no scanned wall | Tapped on the plan (`plan_point`) |
| chimney `serves` | Mapped from the engineer's words when clear, else `unknown` (words in the note) | Picked from the list |
| `framing.json` `use` | From the member type for rafters, ceiling joists and joists; null for beams, girders, headers, posts | Chosen by the engineer |
| `framing.json` `ends` | null | A wall, a post, or null (not seen) for each end |
| Your chimney id | Only when a site answer names it | Same (it comes from your questions) |

## 4. What we did not change

The package format (all new package fields are optional), the upload, `site_answers.json`, the photos. The export
never writes to anything outside `plangen/`, and never to your systems.

## Wall line worked out from a tape check (D-PG-12, asked by Utsav on 2026-12-22, corrected 2026-12-23)

A wall's stored length runs between the LINES of the walls at its two ends. So when a tape check between two outside
corners of a wall equals its stored length, it proves the two END walls are on their outside faces; it says nothing
about the taped wall's own line. The export marks an end wall `wall_line: "face"` (`wall_line_from: "tape_check"`) when:

- the tape check names the wall (`wall_id`) and runs between two outside corners: `<building>.SW/SE/NW/NE`, or the
  wall's own `.start` and `.end`;
- each end of the taped wall meets exactly one other wall of the same floor, at a square corner (within 1 degree);
- both end walls are exterior with a known thickness;
- the stored length equals the tape length within min(0.5 in, a quarter of the thinner end wall's thickness), taking
  any end wall whose line the app recorded as recorded (a recorded centreline end is half its thickness shorter).

`face_side` is the side away from the building's inside. A wall with no such proof stays `unknown` (the app can
record a face for one wall and a centreline for another, so nothing else is assumed). Every wall carries
`wall_line_from`: `app`, `tape_check` or `none`.

The origin comes from the exterior walls with a known line (`app` or `tape_check`) when there are any, so a wall
whose line is only assumed cannot move it; otherwise from all exterior walls as before.

In sample `V20261218-K7Q2M9XA`: W-1 (40 ft) proves W-4 and W-2, W-4 (30 ft) proves W-1 and W-3, so all four
first-floor exterior walls are faces and the outline spans exactly 40 x 30 ft from (0, 0). The second-floor walls
(W-11 to W-14) have no tape check and stay `unknown`.
