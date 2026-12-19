# Capture package schema v0.1: DRAFT

**Status: DRAFT until Utsav has loaded a sample package in psdraft and confirmed it.** Any change after that bumps
`format_version`. Machine-readable schemas: `contracts/package-schema/v0.1/*.schema.json`. Validator:
`tools/validator/validate_package.py`. Full made-up example: `samples/packages/0000000001/V20261218-K7Q2M9XA/`
(a full visit), its correction `V20261222-P3R8T2WC/`, a structure-only visit `V20261229-S5N4H8ZD/` (§4a), and a
check-existing-drawings visit with drawing pins `V20270105-D7W3K9PB/` (§4b).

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
  drawing_pins.json    OPTIONAL: numbered pins on downloaded drawings (only when the visit has pins, §4b)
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

**Plan generator frame:** the package keeps the frame above. `tools/plangen_export/export.py` writes the walls in the plan
generator's frame (x east, y south, origin at the outside face of the west and north walls) and states the transform it
used; see `tools/plangen_export/README.md`. The package does not say whether a wall's points are on its centreline or
on one face (Q-13, Q-EXP-2); the export assumes centreline and says so.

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

**Optional values (added in round 3).** The fields marked *optional* in §4 were added after format 0.1 first
shipped. They are never `required` in the schema, so a reader written for 0.1 still works and older packages stay
valid. For each of them, three states are possible:

| In the record | Meaning |
|---|---|
| The key is not there | Nothing was recorded (an older package, or a job that doesn't ask for it). No reason needed |
| The key is there with a value | Recorded |
| The key is there and `null` | Could not be checked. `null_reasons` must give the reason, as for every other value |

"Unknown", "can't see", "can't tell" and "no stamp visible" are never enum words in these fields: they are `null`
plus the reason. A reason for a key that is not in the record fails validation.

## 4. The files

### manifest.json
`format` ("site-capture-package"), `format_version` ("0.1"), `project_number`, `visit_id`, `replaces` (null or a
visit ID), `date` (local date of the visit), `started_at`, `ended_at`, `visited_by` (`{engineer_id, name}`),
`job_type` (`adu`, `garage_conversion`, `addition`, `remodel`), `address` (street address of the property only),
`gps` (`{lat, lon, accuracy_m}` at arrival, or null + `null_reasons`), `device` (`{model, os_version, app_version,
app_build}`), `checklist_summary` (`{required_total, required_done, required_closed_with_reason, optional_total,
optional_done}`), `standins_active` (names of stand-ins in use during this visit, e.g. `["question_source"]`),
`hub_project_link` (Hub project ID), `files` (every file except the manifest: `{path, bytes, sha256, content_type}`).
Optional: `visit_mode` (`full`, `structure_only`, `verify_drawings`; left out = `full`), see §4a.

### floorplan.json
- `buildings[]`: `id`, `name`, `origin` (words), `x_axis` (words), `y_axis` (words), `north_angle_deg`,
  `floor_ids`, `tape_check_ids` (at least 2 overall tape dimensions, see measurements.json; fewer only when the
  visit mode made them optional, §4a). *Optional:*
  `exterior_wall_finish` (`stucco`, `brittle_other` = brick veneer or stone, `flexible` = siding or panel; what covers
  most of the outside walls).
- `floors[]`: `id` (`basement`, `first`, `second`, `third`, `attic`), `building_id`, `level_ft` (top of this floor
  above the first floor), `ceiling_height_ft`, `floor_depth_in` (floor structure depth), `roof_slope_in_per_ft`
  (null + reason where a floor has no roof directly above). *Optional:* `plate_height_ft` (this floor to the top of
  the wall's top plate, the board on top of the studs; not the same as a room's ceiling height),
  `attic_clear_height_ft` (top of the ceiling joists above this floor to the underside of the roof framing, at the
  highest point; asked on garage conversions).
- `wall_types[]`: `id` (`WT-1`), `thickness_in`, `includes_finishes` (true/false), `measured_at_wall_id`,
  `measured_at_opening_id`, `stud_width_in`, `stud_depth_in` (null + reason if not visible). Thickness is measured
  once per type, at an opening. *Optional:* `stud_spacing_in` (centre of one stud to the centre of the next).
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
  *Optional:* `footing_bars` (steel bars in the existing footing: `none`, `one_no4_top_and_bottom`,
  `two_no4_top_and_bottom`; a "#4" bar is half an inch across), `concrete_strength_psi` (only copied from a record,
  never estimated) with `concrete_strength_source` (words naming the record; required with a strength, not allowed
  without one; not a value field), `sill_species` (from the sill plate's grade stamp: `df_l`, `hem_fir`, `other`),
  `cripple_wall_height_in` (the short stud wall between foundation and first floor; 0 = none),
  `exterior_grade_above_crawl_in` (how much higher the outside ground is than the crawl-space ground; 0 = level; if
  the outside is lower the value is null with that reason), `slab_moisture_barrier_visible` (true/false; asked on
  garage conversions).
- `sheathing[]`: `wall_ids`, `material` (`none`, `diagonal_boards`, `horizontal_boards`, `plywood`, `osb`,
  `let_in_brace`, `other`), `thickness_in`, `seen_at`.
- `hardware[]`: `kind` (`holddown`, `strap`, `tie`, `other`), `label` (stamp, e.g. "HDU5"), `wall_id`, `location`.
- `chimneys[]`: `material` (`brick`, `block`, `stone`, `concrete` (added in round 3), `metal_flue`, `other`),
  `plan_width_ft`, `plan_depth_ft`, `height_above_roof_ft`, `condition`, `wall_id`. *Optional:* `reinforced`
  (true/false: steel bars inside), `anchored` (true/false: tied to the roof or floor framing), `position`
  (`exterior_wall`, `interior`), `stories` (whole number, how many storeys it passes), `footing_width_in`,
  `footing_length_in`, `footing_depth_in`, `serves` (words, e.g. "Fireplace", "Furnace flue", "Not in use"),
  `affected_by_work` (true/false: does the planned work touch it).
- `roofing[]`: `building_id`, `material` (`asphalt_shingle`, `tile_clay`, `tile_concrete`, `metal`, `wood_shake`,
  `built_up`, `other`), `layers`, `roof_sheathing` (`skip_boards`, `plywood`, `osb`, `boards`, `unknown`). From
  round 3 the app no longer writes `unknown`: it writes null with a reason. `unknown` stays in the schema so 0.1
  packages remain valid.
- `post_supports[]` (*optional list*, added in round 3; left out of the file when empty): what exists TODAY at a
  place where the scope puts a new post, e.g. under the ends of a new beam where a bearing wall is removed. It never
  describes the new post (the package holds existing conditions only). `id` (`PS-1`), `location` (words), `wall_id`
  (the wall being removed, or null), `support_kind` (`slab`, `footing`, `girder`; null + reason if it can't be seen),
  `footing_width_in`, `footing_length_in`, `footing_depth_in` (null + reason when it is not a footing or the footing
  can't be seen), plus the evidence fields (photos included).

### site.json
- `ground_slopes[]`: `building_id`, `near_wall_id`, `direction` (downhill way, as for members), `drop_ft`,
  `over_distance_ft` (taped).
- `property_lines[]`: `side` (`front`, `rear`, `left`, `right`), `from_wall_id`, `distance_ft` (taped),
  `identified_by` (`survey_marker`, `fence`, `owner`, `plans`, `other`), `identified_note`. A fence is not always the
  line, so `identified_by` is required.
- `nearby_structures[]`: `kind`, `description`, `from_wall_id`, `distance_ft` (anything within about 10 ft).
- `near_wall_id` and `from_wall_id` name a scanned wall. When the visit has no room scan they are `null`, with the
  reason in `null_reasons` (e.g. `{"from_wall_id": "No room scan in this visit"}`). A null without a reason fails
  validation. They are links, not values: a record that holds nothing else needs no `method`.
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
`reason`, `captures` (IDs of photos, notes, scans, elements). Optional per item: `mode_scope`
(`"optional_for_mode"`), only on an item the visit mode made optional, see §4a; `closed_by_pins` (pin IDs), only on an
item that drawing pins closed, see §4b (then `captures` holds those pin IDs too).

## 4a. Visit modes (optional fields, added after the first draft)

A **visit mode** says what kind of visit it was. The engineer picks it when the visit starts.

| `visit_mode` | Meaning | Items the mode makes optional |
|---|---|---|
| `full` (or left out) | No drawings of the house exist yet: everything | none |
| `structure_only` | Foundation, framing, roof structure, damage and the job-type extras | room scans, wall types, floor levels, site plan, utilities, the 2 tape checks |
| `verify_drawings` | Drawings exist; the engineer checks them on site | room scans, wall types, the 2 tape checks |

How a reader tells **"not needed" from "missed"**:

- An item the mode made optional carries `"mode_scope": "optional_for_mode"` and `"required": false`.
- If the engineer did not do it, its `status` is `closed_with_reason` and the `reason` names the mode, e.g.
  `"Not needed for a structure-only visit"`. It is never `not_done`.
- If the engineer did it anyway, it is `done` like any other item (it keeps `mode_scope`).
- An item **without** `mode_scope` that is `closed_with_reason` was needed and could not be done: the reason is the
  engineer's own ("No attic access").
- Office (plan gen) questions, Fable items and the job-type extras never get a `mode_scope`.

```json
{"id": "RM-1", "source": "standard", "section": "Rooms", "title": "Scan every room in the work area", "how": "scan",
 "required": false, "status": "closed_with_reason", "reason": "Not needed for a structure-only visit",
 "captures": [], "mode_scope": "optional_for_mode"}
```

What else differs in such a package (everything else is as in a full visit):

- `checklist_summary` counts these items under `optional_total` / `optional_done` (they are `required: false`).
- `floorplan.json` may have no `rooms`, `walls`, `openings` or `wall_types`, and there are no `scans/` files. Records
  that normally point at a wall then have an empty `wall_ids`, or `wall_id: null` (with a reason where the schema
  marks it as a value).
- A building may list fewer than 2 `tape_check_ids`, but only when checklist item `BLD-3` carries `mode_scope`.
- Every floor in a building's `floor_ids` still has a `floors[]` record (members point at it). Where floor levels
  were not needed, `level_ft`, `ceiling_height_ft` and `floor_depth_in` are null and each reason is the mode's ("Not
  needed for a structure-only visit"). `plate_height_ft` and `roof_slope_in_per_ft` are structure facts and are
  recorded as in a full visit (plate height is item FL-2, which stays required).
- Site distances taped with no scanned wall have `from_wall_id` / `near_wall_id` null with a reason (see site.json).

A reader that knows nothing about modes still reads the package correctly: it sees normal items closed with a
reason. Validator rules: an unknown `visit_mode` fails; `mode_scope` on an item fails when the mode is `full` or left
out; an item with `mode_scope` fails if it is `required: true`, `not_done`, or closed without a reason.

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

## 4b. Drawing pins: `drawing_pins.json` (optional file, added after the first draft)

For jobs where drawings of the house already exist. The engineer opens a drawing that was downloaded with the project
and drops a numbered **pin** (a marker) on the place they checked. Each pin says one of three things: the house is
**as drawn**, it is **different** (with the corrected values), or it **can't be verified** (with a reason), plus a
photo. The app makes pins in a "Check existing drawings" visit (`visit_mode: "verify_drawings"`), but the file is
valid in any visit mode.

- The file is **optional**. It is written only when the visit has at least one pin, and is then listed in
  `manifest.json` `files` like every other file. A package without it is a package without pins.
- **The drawing itself is not in the package.** `drawings[]` says which Design Hub file was pinned and which version
  of it: `file_id` (Hub's file ID, never the file's name: names can contain client names), `kind` (`pdf` or
  `image`), `pages`, and `bytes` + `updated_at` (the size and Hub's "last changed" time when the drawing was
  downloaded). A value that is not known is null with a reason in the drawing's `null_reasons`.
- **A pin is only ever where the engineer tapped.** `x_frac` and `y_frac` are fractions of the page **as shown**:
  0,0 is the top-left corner, 1,1 the bottom-right corner (so 0.5, 0.5 is the middle). For a PDF this is the page's
  visible box (the "crop box") after the page's own rotation is applied, which is what any PDF viewer shows. `page`
  starts at 1. Nothing computes, snaps or guesses a place.

Each pin in `pins[]`:

| Field | Meaning |
|---|---|
| `id`, `number` | `PIN-3` and 3. A deleted pin's number is never used again in the visit, so numbers can have gaps. |
| `drawing_file_id`, `page`, `x_frac`, `y_frac` | Where the pin is (see above). |
| `item_id` | The checklist item the pin is about, or null for a **note pin** (something seen that no item asks for). One pin is about at most one item; one item may have several pins. Office (plan gen) questions are never pinned. |
| `status` | `confirmed` (as drawn), `different`, `cant_verify`. Null only on a note pin. |
| `values`, `element_ids` | Only for `different`: `element_ids` names the record that holds the corrected values (e.g. `F-2` in `structure.json`), and `values` is a copy of the fields entered in that correction, with the record's field names. **Same value, two places:** each `values` field that exists on the record must be equal to it (the same rule as for site answers); the validator fails the package otherwise. For an item with no typed form, both are empty and `note` says what differs. |
| `reason` | Only for `cant_verify`: why. |
| `photos`, `photo_null_reason` | Photo IDs. Every pin asks for a photo; with none, `photo_null_reason` says why (the field is left out when there is a photo). |
| `note` | Free words, or null. Required on a note pin. |
| `recorded_by`, `recorded_at`, `carried_from_visit` | Who and when; `carried_from_visit` only in a correction, as on records. |

**How a pin closes a checklist item** (`checklist.json`), so an old reader still reads the item correctly and a new
reader can tell "confirmed against the drawing" from "could not check":

- `confirmed`: the drawing's value is **not** typed into the package (nobody entered it, and we never copy values
  from a drawing). The item is therefore not `done`: it is `closed_with_reason`, the reason names the pin
  ("Confirmed as drawn: pin 3 on drawing FILE-1, page 2"), and the item carries the optional field
  **`closed_by_pins`** with the pin IDs. Look the pins up here to see their `status`.
- `cant_verify`: the same, with the engineer's reason in the text ("Can't verify against the drawing: pin 4 on
  drawing FILE-1, page 1: Closet was locked").
- `different`: the corrected values are saved as a normal record, so the item is `done` the normal way. It has no
  `closed_by_pins`; the pin's ID is in the item's `captures` next to the record's ID.
- An item that has a pin but is `done` by its own evidence, or that the engineer closed with a reason of their own,
  has no `closed_by_pins`. Evidence always wins over a pin.
- Floor levels confirmed as drawn (item FL-1): the floors are still listed in `floorplan.json` (members point at
  them), with the level values null and the pin's reason, never a value from the drawing.

```json
{"id": "PIN-2", "number": 2, "drawing_file_id": "FILE-SAMPLE-1", "page": 2, "x_frac": 0.18, "y_frac": 0.47,
 "item_id": "FN-3", "status": "different", "values": {"anchor_bolt_spacing_in": 48}, "reason": null,
 "photos": ["IMG_020"], "element_ids": ["F-2"], "recorded_by": "ENG-0007",
 "recorded_at": "2027-01-05T17:33:00Z", "note": "Drawing S1 shows 72 in on centre at this wall"}
```

Validator rules: the schema; `x_frac` and `y_frac` within 0..1; `page` at least 1 and not past `pages` when that is
known; pin IDs and numbers unique, `id` = `PIN-<number>`; the drawing is in `drawings[]`; `item_id` is in
`checklist.json`; photos exist; `confirmed` has no values, `cant_verify` has a reason, `different` has values with
their record (or a note); a note pin has a note and nothing else; an item's `closed_by_pins` names pins of this file
that are about that item, and only on a `closed_with_reason` item; a `PIN-` ID in `captures` exists; a manifest that
lists the file must have it, and a file on disk must be listed (the rule for every file); no phone numbers or
emails in any text. Sample: `samples/packages/0000000001/V20270105-D7W3K9PB/`.

## 5. ID prefixes

`B-` building · `WT-` wall type · `W-` wall · `O-` opening · `R-` room · `J-` joist · `CJ-` ceiling joist · `RF-`
rafter · `BM-` beam · `H-` header · `G-` girder · `P-` post · `ST-` stud · `F-` foundation · `SH-` sheathing · `HW-`
hardware · `CH-` chimney · `RC-` roofing · `PS-` what is under a new post location · `GS-` ground slope · `PL-` property line · `NS-` nearby structure · `U-`
utility · `M-` measurement · `IMG_` photo · `NOTE_` voice note · `PIN-` drawing pin.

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
