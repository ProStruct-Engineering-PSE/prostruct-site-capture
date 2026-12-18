# Plan generator export for visit V20261218-K7Q2M9XA

Made by `tools/plangen_export/export.py` from the capture package (project 0000000001, visit mode `full`). Made-up or real, this folder holds no names, addresses or GPS positions.

## Files

- `walls.json`: 9 wall(s). Decimal feet, x east, y south, origin at the outside face of the west and north walls. Each wall is its centreline start/end plus thickness.
- `answers.jsonl`: 16 line(s), one per captured fact that has a plan generator field path.
- `not_verified.json`: 22 fact(s) not verified (null with the reason, or values that conflict), and 1 captured value(s) with no field path yet.

## Transform used for the walls

### Building B-1 (9 wall(s))

1. Rotation: 0 degrees counter-clockwise (north in the package is at 90 degrees from its x axis). Only whole quarter turns are used, so the plan is not skewed; after it, true north points exactly up the page.
2. Mirror: y is flipped, so y grows down the page (south).
3. Move: +0.2292 ft in x and +30.2292 ft in y, so that the outside faces sit on x = 0 and y = 0. Origin taken from: outside faces of exterior walls. West face from wall(s) W-4; north face from wall(s) W-3, W-13.
   Wall(s) with unknown thickness were bounded by their centreline only: W-14.

As one formula (same for every floor of this building):

    X = 1*x + 0*y + 0.2292
    Y = 0*x + -1*y + 30.2292

and back to package coordinates:

    x = 1*(X - 0.2292) + 0*(Y - 30.2292)
    y = 0*(X - 0.2292) + -1*(Y - 30.2292)

## Assumptions

- The package does not say whether a wall's start/end points are on its centreline or on one face (a wall scanned from both sides is placed on its centreline, a wall seen from one side on that face; see question Q-13). This export ASSUMES every start/end is the centreline. If a wall was in fact stored on a face, its line and the origin are off by half that wall's thickness.
- The package frame is taken as: y is a quarter turn counter-clockwise from x when seen from above (the same sense in which north_angle_deg is measured).
- The outside face of a wall is found from its outline (centreline moved half the thickness to each side, along the wall's own normal, so angled walls are handled). The pointed tip where two angled walls meet is not added.
- Numbers are rounded to 4 decimals (`thickness_in` is copied unrounded).

## Answers

- Keys come only from `plangen_map` in the checklist file. No question ids are written.
- Values are in Site Capture's own words (for example `df_l`), not translated.
- `chimneys[n]`: n is the chimney's place in the package, starting at 0.
- One value per project but several records: equal values make one line naming every record; different values make no line and are listed as a conflict in `not_verified.json`.
- `step` is always 1.
