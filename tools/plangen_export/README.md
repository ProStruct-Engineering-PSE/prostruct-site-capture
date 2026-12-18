# Plan generator export

`export.py` reads one capture package and writes it in the plan generator's conventions: the walls in its
coordinate frame, and the captured facts that have a plan generator field path as answer lines. It changes nothing
in the package. Python 3.10+, standard library only, no network.

```
python3 tools/plangen_export/export.py <package folder> --out <folder>
python3 tools/plangen_export/export.py <package folder> --out <folder> --check     # write nothing; fail on a difference
python3 tools/plangen_export/export.py <package folder> --out <folder> --checklist <checklist file>
```

Exit code: `0` done, `1` `--check` found a difference, `2` the package could not be read (no `manifest.json`, bad
JSON) or the checklist file is wrong. The same package always gives the same bytes (no clock, fixed rounding), so
the sample output in `samples/plangen_export/V20261218-K7Q2M9XA/` is checked by `make test-tools`.

**Status: draft, not agreed with the plan generator's owner.** The shapes below follow what the product owner
wrote. The open points are questions `Q-EXP-1` to `Q-EXP-8` in `docs/RISKS_AND_QUESTIONS.md`.

The output never holds the address, the GPS position or a person's name. It does hold the engineer's own reasons
("Not visible: below grade") and free-text values (what a chimney serves), as the package does.

## What it writes

| File | What |
|---|---|
| `walls.json` | Every wall as centreline start/end + thickness, with the transform used |
| `answers.jsonl` | One line per captured fact that has a field path |
| `not_verified.json` | Facts that are null (with the reason), conflicts, and captured values with no field path |
| `EXPORT_README.md` | What was done for this package, in plain English, with the transform as a formula |

## (a) Walls

**From** (the package, `docs/PACKAGE_SCHEMA.md` §2): one origin per building, x and y described in words,
`north_angle_deg` = angle from our x axis to true north, counter-clockwise.

**To** (the plan generator): decimal feet, x east, y south, origin at the outside face of the west and north walls.

```
   package (example: x east, y north)          export (x east, y SOUTH)

   y                                           (0,0)----------------------> x
   ^   +----------------+                        |  outside face of the north wall on y = 0
   |   |   north wall   |                        |   +----------------+
   |   |                |                        |   |   north wall   |
   |   |   south wall   |                        |   |                |
   |   +----------------+                        |   |   south wall   |
   +------------------------> x                  v   +----------------+
 (0,0)                                           y   ^ outside face of the west wall on x = 0
```

Per building, in this order, the same for every floor of that building:

1. **Rotate** by a whole number of quarter turns (0, 90, 180 or 270 degrees counter-clockwise), the one that brings
   north closest to "up the page". Houses are rarely square to true north, so the rest is not rotated away (that
   would put every wall at a slant); it is reported as `north_after_deg_clockwise_from_up` (between -45 and 45).
   **If north is not known** (`north_angle_deg` is null): no rotation, the transform says so, and "north direction"
   is listed in `not_verified.json` with the package's reason. x is then not known to be east.
2. **Mirror y**, so y grows down the page (south).
3. **Move** so that the smallest x and the smallest y over the outside faces of the exterior walls are 0. The outside
   face is found from each wall's outline: its centreline moved half its thickness to each side, along the wall's own
   normal (the direction square to the wall), so a wall at an angle is bounded correctly. If a building has no
   exterior wall, all its walls are used and the transform says so.

The transform block gives this as one formula and its inverse, with whole-number matrices:

```
target  = matrix * package + translation_ft
package = inverse_matrix * (target - translation_ft)
```

Numbers are rounded to 4 decimals (about 1/800 inch). `thickness_in` is copied as it is; `thickness_ft` is
`thickness_in / 12`, rounded.

```json
{"id": "W-1", "building_id": "B-1", "floor_id": "first", "start": {"x_ft": 0.2292, "y_ft": 30.2292},
 "end": {"x_ft": 40.2292, "y_ft": 30.2292}, "thickness_ft": 0.4583, "thickness_in": 5.5,
 "side": "exterior", "status": "existing"}
```

```json
{"building_id": "B-1", "wall_count": 9,
 "north": {"known": true, "north_angle_deg": 90, "rotation_deg_ccw": 0, "north_after_deg_clockwise_from_up": 0.0},
 "mirror_y": true, "translation_ft": {"x": 0.2292, "y": 30.2292},
 "matrix": [[1, 0], [0, -1]], "inverse_matrix": [[1, 0], [0, -1]],
 "origin_from": "outside faces of exterior walls",
 "west_face_wall_ids": ["W-4"], "north_face_wall_ids": ["W-3", "W-13"],
 "walls_bounded_without_thickness": ["W-14"]}
```

Things it does not guess:

- **Centreline or face.** The package does not say whether a wall's points are on its centreline or on one face.
  The app puts a wall scanned from both sides on its centreline and a wall seen from one side on that face
  (question Q-13); the sample package puts its exterior walls on the outside face. The export **assumes centreline
  for every wall**, says so in `walls.json` (`assumptions`), in `EXPORT_README.md` and in `not_verified.json`
  (`wall_line_position`). Where a wall was really stored on a face, its line and the origin are off by half that
  wall's thickness (2 3/4 in for a 5 1/2 in wall). See `Q-EXP-2`.
- **Unknown thickness.** The wall stays in the list with `thickness_ft: null`, is listed in `not_verified.json`, and
  is bounded by its centreline only when the origin is found (named in `walls_bounded_without_thickness`).
- **Angled corners.** Where two walls meet at an angle that is not square, the pointed tip of the corner is not added
  to the outline.
- **No walls** (a structure-only visit, or a package without `floorplan.json`): `walls: []` and `walls_reason` says why.
- A wall without a usable start or end point is left out and listed in `not_verified.json`.

Openings, rooms, floor levels and framing positions are not exported yet.

## (b) answers.jsonl

Driven only by `plangen_map` in the checklist file (`shared/checklists/standard-v0.1.json`, see
`docs/CHECKLIST.md` §7). No path is written in the tool. For each map entry that has a `path`, and each record in
that package list:

```json
{"step": 1, "key": "materials.sill_species", "status": "change", "value": "df_l", "note": "F-1; photos IMG_019, IMG_021; visit V20261218-K7Q2M9XA", "who": "site-capture"}
```

- `key` is always a field path. A question id (`stage1:Q5`) is never written; a checklist file that has one as a
  path is refused.
- `value` is in Site Capture's own words (`df_l`, `one_no4_top_and_bottom`, `brittle_other`). Nothing is translated
  into guessed plan generator words (`Q-EXP-3`).
- `note`: the record ID(s), the record's photo IDs, the visit ID, and "carried from visit ..." for a value taken
  over from an earlier visit.
- `step` is always 1 and `status` always `change`, as the product owner wrote it (`Q-EXP-5`).
- `chimneys[].x` becomes `chimneys[0].x`, `chimneys[1].x`: the number is the chimney's place in the package,
  starting at 0 (`Q-EXP-4`).
- **Several records, one path** (two foundations, one `existing_footings.width_in`): if all values are equal, one
  line naming every record. If they differ, **no line**: the key goes to `not_verified.json` as
  `conflict: differs between F-1 and F-3` with each value. The export never picks one. A record whose value is null
  does not make a conflict; it is listed as not verified next to the line from the other records.

## not_verified.json

```json
{"not_verified": [
   {"kind": "answer", "key": "existing_footings.width_in", "checklist_item": "FN-1",
    "source": "structure.foundations.footing_width_in", "record_ids": ["F-1"], "reason": "Not visible: below grade"},
   {"kind": "wall_thickness", "key": null, "record_ids": ["W-14"], "reason": "Wall type not confirmed"}],
 "no_field_path": [
   {"hint": "roof panel type", "checklist_item": "RF-1", "source": "structure.roofing.roof_sheathing",
    "record_id": "RC-1", "value": "skip_boards", "note": "RC-1; photos IMG_023, IMG_016; visit V20261218-K7Q2M9XA"}]}
```

`kind` is one of `answer`, `conflict`, `north_direction`, `wall_thickness`, `wall_line_position`, `wall_position`.

| In the package | In the export |
|---|---|
| Field has a value | A line in `answers.jsonl` |
| Field is there and null | `not_verified` with the reason from `null_reasons` |
| Field is not there, and its checklist item was on this visit's `checklist.json` | `not_verified`, reason "not recorded in this visit" |
| Field is not there, and the item was not on this visit's checklist | Nothing |
| No record at all for a one-per-project path, item on the checklist | `not_verified` with the checklist item's reason (for example "Not needed for a structure-only visit") |
| Map entry with `path: null` and a `hint` (roof sheathing) | Never an answer line. A captured value goes to `no_field_path` so it is not lost |

## Tests

`python3 -m unittest discover -s tools/plangen_export -p 'test_*.py'` (part of `make test-tools`): the transform
(known rectangle, all four quarter turns, lengths kept, back through the stated inverse), north unknown, unknown
thickness, angled walls, several floors and buildings, every answers rule above, no private data in the output, both
sample packages, and the stored sample output.

After a change to the samples or the checklist map, refresh the stored output:

```
python3 tools/plangen_export/export.py samples/packages/0000000001/V20261218-K7Q2M9XA --out samples/plangen_export/V20261218-K7Q2M9XA
```
