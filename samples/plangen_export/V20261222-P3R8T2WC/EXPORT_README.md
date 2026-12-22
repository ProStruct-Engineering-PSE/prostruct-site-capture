# Plan generator export for visit V20261222-P3R8T2WC

Made by `tools/plangen_export/export.py` from the capture package (project 0000000001, visit mode `full`, replaces visit V20261218-K7Q2M9XA). This folder holds no names, addresses or GPS positions. Full description: `docs/PLANGEN_HANDOFF.md` in the Site Capture repository.

## Files

- `walls.json`: 9 wall(s) and 2 tape check(s). Decimal feet, x left to right, y down the page, origin at the outside face of the left and top walls of the plan as drawn. Each wall has start/end, thickness and `wall_line` (centreline, face or unknown).
- `framing.json`: 6 framing entries, 5 placed on the plan, in the same frame as the walls.
- `answers.jsonl`: 23 line(s), one per captured fact that has a plan generator field path.
- `not_verified.json`: 36 fact(s) not verified (null with the reason, values that conflict, positions not known), and 12 captured value(s) with no field path yet.
- `manifest.json`: project number, visit id, the visit it replaces (or null), visit mode and date. Written last: the folder is complete only when it is there.

## Transform used for the walls

### Building B-1 (9 wall(s))

1. Rotation: none. The plan keeps the package x axis left to right. North is at 90 degrees from x (for reference only).
2. Mirror: y is flipped, so y grows down the page.
3. Move: +0.0 ft in x and +30.2292 ft in y, so that the outside faces sit on x = 0 and y = 0. Origin taken from: outside faces of exterior walls. Left face from wall(s) W-1, W-3, W-4, W-11, W-13, W-14; top face from wall(s) W-3, W-13.
   Wall(s) with unknown thickness were bounded by their line only: W-14.
   Wall(s) whose line (centreline or face) is unknown, treated as centreline for the origin only: W-2, W-3, W-5, W-11, W-12, W-13, W-14.

As one formula (same for every floor of this building):

    X = 1*x + 0*y + 0.0
    Y = 0*x + -1*y + 30.2292

and back to package coordinates:

    x = 1*(X - 0.0) + 0*(Y - 30.2292)
    y = 0*(X - 0.0) + -1*(Y - 30.2292)

## Assumptions and what is not known yet

- Some walls have wall_line 'unknown': the package does not say whether their start/end points are on the centreline or on one face. Only to find the origin, such a wall is treated as if its points were on its centreline. If it was in fact stored on a face, that wall's line (and an origin taken from it) is off by up to half its thickness.
- The package frame is taken as: y is a quarter turn counter-clockwise from x when seen from above. The plan is drawn with the package x axis left to right and is never rotated toward north.
- Wall lines in this package: face, unknown.
- Tape-check corners: picked on the plan when the app recorded them; otherwise read from the engineer's words only when they clearly name one compass corner of the outside (`B-1.SW`); otherwise null with the words in `from_text` / `to_text`.
- Framing `use`: recorded by the app, or taken from the member type (rafter = roof, ceiling joist = ceiling, joist = floor), otherwise null with the reason. `ends` of beams, girders and headers: as recorded, otherwise null with the reason.
- The outside face of a wall is found from its outline (along the wall's own normal, so angled walls are handled). The pointed tip where two angled walls meet is not added.
- Numbers are rounded to 4 decimals (`thickness_in` and member sizes are copied unrounded).

## Answers

- Keys come only from `plangen_map` in the checklist file, plus the chimney fields agreed with the plan generator (plan_width_in, plan_depth_in, height_above_roof_ft, condition). No question ids are written.
- Values are in Site Capture's own words (for example `df_l`), not translated.
- Chimneys: `chimneys[<id>].<field>` when the plan generator's chimney id is known; otherwise `chimneys[].<field>` with a `chimney` object giving its position in the walls frame (`position_from`: `plan_point` or `wall_midpoint`). Footing length, width and depth are sent together or not at all.
- One value per project but several records: equal values make one line naming every record; different values make no line and are listed as a conflict in `not_verified.json`.
- `step` is always 1 and `status` always `change`, even when the value matches the plan.
