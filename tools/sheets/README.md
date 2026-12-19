# Draft existing-conditions sheets

`make_sheets.py` reads one capture package and draws draft sheets from it: floor plans, a foundation plan, framing
plans, and a list of everything that is not verified. It changes nothing in the package. Python 3.10+, standard
library only, no network.

```
python3 tools/sheets/make_sheets.py <package folder> --out <folder>
python3 tools/sheets/make_sheets.py <package folder> --out <folder> --check     # write nothing; fail on a difference
```

Exit code: `0` done, `1` `--check` found a difference, `2` the package could not be read (no `manifest.json`, bad
JSON). The same package always gives the same bytes (no clock, fixed number formatting, nothing compressed in the
PDF, the PDF's date is the visit date), so the sample output in `samples/sheets/<visit id>/` is checked by
`make test-tools`.

**Status: a draft to show the drafters and the plan generator's owner. Not for construction, and the title block
says so on every sheet.** Open points are questions `Q-SH-1` to `Q-SH-6` in `docs/RISKS_AND_QUESTIONS.md`; the
choices made are `D-SH-1` to `D-SH-11` in `docs/DECISIONS.md`.

The sheets never hold the address, the GPS position or a person's name (the engineer ID is shown). They do hold
room names, the building name, the words that say where the origin is, and the engineer's own reasons, as the
package does.

## What it writes

| File | What |
|---|---|
| `E-1_<floor>.svg` | Existing floor plan, one per floor |
| `E-2_foundation.svg` | Foundation plan |
| `E-3_<floor>.svg` | Framing plan, one per floor that has framing members, framing runs or a confirmed bearing wall |
| `E-3_<floor>_sketch.svg` | Only when a floor has runs on the scanned plan and also runs on the engineer's sketch |
| `N-1_not-verified.svg` | Everything not verified, with the reason (`N-2`, `N-3`, ... when the list is long) |
| `<sheet>_notes.svg` | Only when a sheet's side column is too short for its notes; nothing is cut off |
| `sheets.pdf` | The same sheets, one per page, in the same order |
| `sheets_index.json` | The sheet list: file, title, scale, and counts of what was drawn and what is unknown |

Old sheet files of this tool that are no longer made (a floor that went away) are removed from `--out` on a normal
run and reported by `--check`. Other files in the folder are left alone.

## The sheet

- **Size:** 17 x 11 in, landscape. One sheet unit is one point (1/72 in).
- **Layout:** the drawing on the left, a notes column on the right, the title block bottom right.
- **Scale:** the largest of 1/4", 3/16", 1/8", 1/16" = 1'-0" at which the plan fits; printed under the sheet
  title. It is true only when the sheet is printed at 17 x 11 in, 100%. A plan too big for 1/16" is fitted and
  marked `NOT TO SCALE (reduced to fit the sheet)`. A sketch is always `NOT TO SCALE (sketch)`.
- **Which way up:** the package's own frame, plan x to the right and plan y UP the page, the same way round as the
  app's plan preview (`ios/App/Capture/PlanPreview.swift`). Nothing is turned to the plan generator's frame here
  (that is `tools/plangen_export`). `0,0` and a small cross mark each building's origin.
- **North arrow:** only when the building's `north_angle_deg` is known. Otherwise the notes say
  "North not verified: <the package's reason>".
- **Title block:** project number, visit ID, visit date, visit mode (`full (not stated in the package)` for an
  older package), engineer ID, sheet number and title, sheet count, and "DRAFT from Site Capture, not for
  construction".
- **Unknown values:** a null is drawn as `?`. Where there is room it carries a keyed note mark such as `[2]`
  that points to the notes column, which gives the package's reason. Every null and its reason is also on `N-1`.
- **Several buildings:** each has its own origin and the package does not say how they stand to each other, so
  they are drawn side by side with their names, and a note says so. Up to eight fit in one row with their
  dimension lines clear of each other (from five on the gaps shrink); more than eight get crowded.
- **Long names:** a label on the drawing that would leave the drawing area is moved along its own line; one that
  is too long even then is cut, ends in `... [n]`, and note `[n]` gives it in full.

## What each sheet shows

**E-1 existing floor plan** (a floor = one storey)
- Walls as double lines at their recorded thickness. A wall with no thickness: one dashed line, labelled
  `thickness ?`, with the reason in the notes. A wall to be removed: dashed, labelled `(to be removed)`.
- Doors, windows and openings as gaps with a label: `D 3'-0" x 6'-8"`, `W 5'-0" x 4'-0", sill 3'-0"`,
  `OPG 3'-0" x 6'-8"` (width x height). When labels on one wall would run into each other, the plan shows the
  opening IDs and the sizes move to the notes column. An opening with no recorded place along its wall is listed
  in the notes, not drawn. So is an opening whose wall is not drawn (no usable line) or not named: on its wall's
  floor, or on the first floor sheet when the package does not say which wall it is in.
- A dimension line with the written length for each exterior wall; an interior wall's length is written along
  the wall. Lengths are worked out from the stored start and end points, in feet and inches to the nearest 1/8".
  They are **not** tape dimensions: the sheet says so, and a note names the open question of whether a stored
  wall line is the wall's centreline or one face (`Q-EXP-2`, `Q-13`).
- Room names inside each room, with the ceiling height (`CLG 8'-0"`, or `CLG ?`).
- Under the title: the floor's ceiling height, plate height (top of the wall framing) and level.
- In the notes: overall tape checks with the difference between tape and plan.
- A floor with no walls (a structure-only visit) still gets its sheet, with a labelled empty frame:
  "No room scan in this visit (structure only): no floor plan".

**E-2 foundation plan**
- The lowest floor's exterior walls as light lines. Walls that a foundation record names are drawn heavy and
  dashed with a label such as `F-1 crawlspace (W-3)`.
- Every foundation record written out at the right: type, footing width, depth and bars, stem wall (the short
  concrete wall on top of the footing), slab thickness, sill plate (the timber bolted to the concrete) and its
  species, anchor bolts, cripple wall (short framed wall between foundation and floor) height, crawl space
  height, concrete strength and where that number came from. A null is `?`; when a whole line is unknown for one
  reason, the reason is printed with it. A value the package does not carry at all (an older package) is left out.
- A foundation record with no wall is marked "not located on the plan".
- New post support points (`PS-1` ...) and chimney footings are listed. They are located in words only, so they
  are not placed.
- Girders (main beams under the floor) and posts from `framing_plan.json` runs on the lowest floor are drawn where
  the engineer placed them. Girders and posts with no placed run are listed under "not placed on the plan".

**E-3 framing plan** (one per floor)
- The scanned walls as light lines.
- Joists, ceiling joists, rafters: the area outline (dashed) and a double-headed arrow the way they run, with
  `2x8 @ 16" o.c.` above it (o.c. = on centre, the spacing) and the member ID and span below it.
- Beams, girders, headers: a heavy line with `(2) 2x10 BM (BM-1)`; `(2)` means two pieces side by side.
- Posts: a filled square with `4x4 POST (P-1)`.
- Bearing walls (walls that carry load): heavy line with cross ticks and `BRG (confirmed on site)`. Drawn for a
  `bearing_wall` run and for a wall whose record says `bearing: true`.
- Sizes, spacing and the way a member runs always come from the linked member in `structure.json` (a run stores
  none of them). A null there is `?` with its reason; a member with no known direction gets no arrow.
- A run is drawn on the floor plan the engineer placed it on, which can be another floor than its member's: the
  second-floor joists are drawn over the first-floor room they span, and the label then says
  `J-1 JOISTS, second-floor framing`. A member with no run at all is listed on its own floor's sheet.
- A bearing-wall run on a scanned floor has no points of its own; the wall's stored line is used.
- "NOT PLACED ON THE PLAN" in the notes column: every member without a run, and every run without points whose
  member is not drawn by another run, with its size, the words that say where it is, and the reason. Nothing is
  ever drawn at a guessed place. A package with no `framing_plan.json` gets framing sheets with everything in
  this list.
- A run placed on the engineer's sketch (`frame: "sketch"`) is drawn on a sheet stamped "SKETCH, NOT TO SCALE:
  positions are the engineer's sketch, not measured", without a north arrow. The rooms the engineer sketched for
  orientation (`sketch_rooms`) are light dotted outlines with their names. A bearing wall on the sketch is the
  line the engineer drew, labelled `BRG WALL (confirmed on site)`.

**N-1 not verified**
- Every `null_reasons` entry of every record in `floorplan.json`, `structure.json`, `site.json`,
  `measurements.json` and `framing_plan.json`: record, fields, reason.
- Checklist items closed with a reason (needed, could not be done) and items not done.
- Under their own heading "Not needed for this visit type": checklist items the visit mode made optional
  (`mode_scope`).
- Drawing pins marked `cant_verify`, when the package has a `drawing_pins.json`.

## What it reads

| File | Used for |
|---|---|
| `manifest.json` (must exist) | `project_number`, `visit_id`, `date`, `visit_mode`, `format_version`, `visited_by.engineer_id` |
| `floorplan.json` | buildings, floors, walls, openings, rooms |
| `structure.json` | `members`, `foundations`, `post_supports`, `chimneys` (footings only); all lists for N-1 |
| `measurements.json` | tape checks; N-1 |
| `site.json` | N-1 only |
| `checklist.json` | N-1 |
| `framing_plan.json` (optional) | `runs[]`: `id`, `member_id`, `wall_id`, `kind`, `building_id`, `floor_id`, `shape`, `points[].x_ft/y_ft`, `frame`, `null_reasons`; `sketch_rooms[]`: `id`, `name`, `building_id`, `floor_id`, `points` |
| `drawing_pins.json` (optional) | `pins[]`: `id`, `number`, `item_id`, `page`, `status`, `reason` |

Any file may be missing. Any other file in the package is ignored. Photos, scans and voice notes are not read.

## Deliberately not drawn

- **Site plan** (property lines, setbacks, nearby structures, utilities, ground slope): `site.json` holds distances
  from walls, not positions, so a site plan would mean guessing. Its unknowns are on N-1.
- **Elevations, sections, roof plan:** the package has no data to draw them from (roof slope and covering are
  values, not geometry).
- **Demolition and proposed plans:** the tool draws what exists; a wall to be removed is only marked.
- **Sheathing, hardware, roofing, damage:** values without a position; not on a sheet (their unknowns are on N-1).
- **Photos.**
- Wall corners are not cleaned up (each wall is its own rectangle), there are no door swings, and labels are kept
  apart by simple rules, not by a full layout engine. Simple and correct was chosen over pretty.

## How it is built

Package -> a small scene per sheet (lines, outlines, text, arrows in sheet units, on named layers) -> two writers:
an SVG writer and a minimal PDF writer (PDF 1.4, built-in Helvetica, no embedded font, no compression). Text is
limited to Latin-1; any other character becomes `?`. The tests (`test_make_sheets.py`) check the scene ("the
dimension text for wall W-1 is 40'-0"") and the structure of both outputs.

## Tests

```
python3 -m unittest discover -s tools/sheets -p 'test_*.py'
```

Placed framing is tested on the sample packages (the first sample places framing on the scanned plan, the
structure-only sample on the sketch) and on made-up packages built inside the tests for the cases the samples do
not have (angled direction, doubled beams, several buildings, bad points).
