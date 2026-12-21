# Plan generator export

`export.py` reads one capture package and writes it in the plan generator's conventions: the walls and the existing
framing in its coordinate frame, and the captured facts that have a plan generator field path as answer lines. It
changes nothing in the package. Python 3.10+, standard library only, no network.

**Status: agreed with Utsav on 2026-12-21** (D-PG-1 to D-PG-10 in `docs/DECISIONS.md`). The full description for the
plan generator side, with every field and an example, is **`docs/PLANGEN_HANDOFF.md`**. This file is for us.

```
python3 tools/plangen_export/export.py <package folder> --out <folder>
python3 tools/plangen_export/export.py <package folder> --out <folder> --check     # write nothing; fail on a difference
python3 tools/plangen_export/export.py <package folder> --out <folder> --checklist <checklist file>
python3 tools/plangen_export/samples.py [--check]       # every sample package -> samples/plangen_export/<visit id>/
```

Exit code: `0` done, `1` `--check` found a difference, `2` the package could not be read (no `manifest.json`, bad
JSON) or the checklist file is wrong. The same package always gives the same bytes (no clock, fixed rounding), so the
stored sample output is checked by `make test-tools`, and the server can retry safely.

## Who runs it

- **Our server**, after every finalize (`server/src/plangen/exporter.ts`): downloads only the JSON files listed in
  `INPUT_FILES` into a temp folder, runs this script as a child process (`python3 -I export.py ... --checklist
  shared/checklists/standard-v0.1.json`), uploads `OUTPUT_FILES` to `<project>/<visit>/plangen/` in that order
  (`manifest.json` last), deletes the temp folder. Retries, logs, Slack alert: D-PG-1, `server/README.md`.
- **`npm run plangen:backfill`** (in `server/`) for visits already in the bucket.
- **By hand**, for a package folder on disk.

`INPUT_FILES` and `OUTPUT_FILES` exist in this script and in `exporter.ts`; a server test keeps them equal.

## What it writes

| File | What |
|---|---|
| `walls.json` | Every wall: start/end, thickness, `wall_line` (`centreline` / `face` + `face_side` / `unknown`), the transform used per building, and `tape_checks` |
| `framing.json` | Every member of `structure.json` and every run of `framing_plan.json`, with `use`, `ends`, `direction`, `grade_stamp`, points in the walls frame, `placed` |
| `answers.jsonl` | One line per captured fact that has a field path (`plangen_map` in the checklist file, plus the agreed chimney fields) |
| `not_verified.json` | Facts that are null (with the reason), conflicts, positions not known, and values with no field path yet |
| `EXPORT_README.md` | What was done for this package, in plain English, with the transform as a formula |
| `manifest.json` | `project_number`, `visit_id`, `replaces`, `visit_mode`, `date` only |

## The walls frame (D-PG-3)

Package: one origin per building, y a quarter turn counter-clockwise from x seen from above (y up on the plan).
Export: x left to right, y down the page, origin at the outside face of the left and top walls. Per building:

1. **No rotation.** `north_angle_deg` is copied for reference only.
2. **Mirror y**, so y grows down the page. (The plan as seen is not mirrored, so left/right of a wall stay the same.)
3. **Move** so the smallest x and y over the outside faces of the exterior walls are 0. A wall's outline is its line
   plus its thickness: half to each side for `centreline` (and, as an assumption, for `unknown`), wholly on the far
   side of the line for `face`. If a building has no exterior wall, all its walls are used.

```
target  = [[1, 0], [0, -1]] * package + translation_ft
package = [[1, 0], [0, -1]] * (target - translation_ft)
```

## Fallbacks until the app records a value (D-PG-4..6, D-PG-9)

| Value | Recorded by the app (`plangen_fields.json`, D-PG-11) | Fallback for older packages |
|---|---|---|
| Wall line | `walls[]`: `wall_line`, `face_side` | `unknown` |
| Tape-check corners | `tape_checks[]`: `from_corner`, `to_corner` (`B-1.SW`, `W-1.start`) | `corner_from_text`: one compass corner + the word "corner", no "inside"; else null + the words |
| Chimney point | `chimneys[]`: `plan_point` `{x_ft, y_ft}` (package frame) + `building_id` | Midpoint of `wall_id`'s wall; else null |
| Chimney serves | the chimney's own `serves` = `fireplace_in_use` / `abandoned` / `appliance` / `unknown` | `map_serves`: mapped only when the words clearly mean one; else `unknown`; the words always in the note |
| Member use | `members[]`: `use` | rafter = roof, ceiling_joist = ceiling, joist = floor; else null + reason |
| Beam ends | `members[]`: `ends` `{start, end}` | null + reason |
| Plan generator chimney id | a `site_answers.json` answer with `element_ids` [the chimney] and `field_path`/`path`/`key` containing `chimneys[<id>]` | key `chimneys[].<field>` + `chimney` position object |

`apply_plangen_fields` copies the entries onto the records they name before anything else runs, so every rule reads
them in one place. The server downloads `plangen_fields.json` with the other JSON files (`INPUT_FILES`).

## answers.jsonl rules

- Keys come from `plangen_map` in the checklist file (`shared/checklists/standard-v0.1.json`); a question id as a path
  is refused. Chimney fields add `plan_width_in`, `plan_depth_in` (from `_ft` x 12), `height_above_roof_ft` and
  `condition`. Footing length/width/depth: all three or none.
- Values in our words. `note`: record ids, photo ids, visit id, "carried from visit ..." for carried values.
- `step` 1, `status` `change`.
- Several records, one path: equal values = one line naming every record; different values = no line, a conflict.
- `NO_FIELD_PATH_YET` (in `export.py`): facts with no field path yet go to `no_field_path` (value) or `not_verified`
  (null with its reason), never to an answer line. Roof sheathing does the same through `path: null` in the map.

| In the package | In the export |
|---|---|
| Field has a value | A line in `answers.jsonl` |
| Field is there and null | `not_verified` with the reason from `null_reasons` |
| Field is not there, and its checklist item was on this visit's `checklist.json` | `not_verified`, reason "not recorded in this visit" |
| Field is not there, and the item was not on this visit's checklist | Nothing |
| No record at all for a one-per-project path, item on the checklist | `not_verified` with the checklist item's reason |

## Tests

`python3 -m unittest discover -s tools/plangen_export -p 'test_*.py'` (part of `make test-tools`): the frame (no
rotation for any north, mirror, origin from centreline / face / unknown lines, angled walls, several floors and
buildings, round trip through the stated inverse), tape-check corners, framing (use, ends, direction, several runs,
bearing walls, sketch), chimneys (no package order, position, plan generator id, units, footing all-or-none, serves),
the export manifest, facts with no field path, every answers rule, no private data in the output, every sample
package, and the stored sample output. `test_review3_numbers.py`: NaN/Infinity refused.

After a change to the samples, the checklist map or this script, refresh the stored output:

```
python3 tools/plangen_export/samples.py
```
