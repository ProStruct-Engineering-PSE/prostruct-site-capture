# Proposal for Utsav: how Site Capture hands a visit to the plan generator

Status: **proposal, nothing here is agreed.** Written 19 Dec 2026 after a study of 31 past survey deliverables
(`docs/FIELD_STUDY.md`). All examples are made-up samples in this repository. Nothing was changed in psdraft.

## 1. What the app now delivers

| What | Where to look |
|---|---|
| **Visit types**: Everything / Structure only / Check existing drawings. The package says which type it was (`visit_mode`) and marks every item that the type did not need, so "not needed" is never mistaken for "missed" | `docs/PACKAGE_SCHEMA.md` §4a, sample `V20261229-S5N4H8ZD` |
| **Pins on existing drawings**: numbered pins on a project drawing, each "as drawn", "different" (with the corrected value) or "can't verify" (with the reason), each with a photo or the reason there is none | `drawing_pins.json`, §4c, sample `V20270105-D7W3K9PB` |
| **Framing positions**: where each joist run, beam, post and bearing wall sits on the floor plan, linked to the member record that holds its size, spacing and direction | `framing_plan.json`, §4b, sample `V20261218-K7Q2M9XA` |
| **Nine more facts** your open questions ask for: exterior wall finish, roof sheathing panel, sill plate species, stud spacing, cripple wall and crawl-space heights, chimney details, what is under each new post, garage slab moisture barrier and attic height, plate height; plus footing bars and concrete strength | `docs/CHECKLIST.md` §7 |
| **Export in your conventions** (a small script, no AI): `walls.json` (decimal feet, x east, y south, origin at the outside face of the west and north walls, centreline start/end + thickness, with the exact transform written out), `answers.jsonl` (one line per captured fact that has one of your field paths), `not_verified.json` (every fact that is empty, with the engineer's reason) | `tools/plangen_export/`, sample output in `samples/plangen_export/` |
| **Draft existing-conditions sheets** drawn from a package: floor plans with dimensions, foundation plan, framing plans, and a list of everything not verified. Marked "DRAFT from Site Capture, not for construction" | `tools/sheets/`, sample output in `samples/sheets/` |

An answer line looks like this (your shape, with a field path as the key; we never make up a question id):

```json
{"step": 1, "key": "materials.sill_species", "status": "change", "value": "df_l", "note": "F-1; photos IMG_019, IMG_021; visit V20261218-K7Q2M9XA", "who": "site-capture"}
```

All package changes are additions, and every one is optional; `format_version` is still `0.1`. The full-visit sample
keeps the meaning it had. Two things a reader written for the first 0.1 draft should know: it must ignore keys and
files it does not know (Q-CL-1), and a structure-only package has no rooms or walls, may have fewer than two tape
checks, and may have a site distance with no wall named (Q-MODE-1 to Q-MODE-3).

## 2. Questions only you can answer

1. **Do you accept `answers.jsonl` with field paths as keys?** Paths used today: `finishes.exterior_wall`,
   `materials.sill_species`, `materials.concrete_fc_existing_psi`, `existing_footings.width_in / depth_in / bars`,
   `chimneys[n].*`. Which `step` number should site facts carry, and should a value that agrees with the plan be
   `ok` instead of `change`? (Q-EXP-1, Q-EXP-5)
2. **Is the wall convention right?** Decimal feet, x east, y south, origin at the outside face of the west and north
   walls, centreline start/end plus thickness; and which key names do you want? Our scans store a wall seen from one
   side on that face, not on its centreline, and the package does not yet say which; the export assumes centreline
   and says so. If you need true centrelines we add a per-wall "which line is this" field. (Q-EXP-2, Q-13, Q-EXP-7)
3. **Which words for the values?** We store `df_l`, `hem_fir`, `one_no4_top_and_bottom`, `stucco`,
   `brittle_other`... Tell us your words and the export translates. Which path takes the roof sheathing panel type?
   How are chimneys numbered on your side? (Q-CL-2..5, Q-EXP-3, Q-EXP-4)
4. **How should photos arrive?** Today an answer's note names photo IDs and the files stay in the package's `photos/`
   folder in the bucket. Folder next to the export, copies, or links? Do you want the pinned drawing itself in the
   package? (Q-EXP-6, Q-PIN-2)
5. **Who draws the existing-conditions sheets?** Drafters starting from our draft sheets, the plan generator from
   the package, or neither? Would DXF (the CAD exchange format) be more useful than PDF? (Q-SH-1, Q-SH-2)
6. **Do you want more in your frame?** Openings, rooms, floor levels, framing positions and pins are in the package
   but not yet in the export. Is a framing sketch that is not to scale (structure-only visits with no room scan) of
   any use to you? (Q-EXP-8, Q-FP-1..5, Q-PIN-1, Q-PIN-3)

The full list with details is in `docs/RISKS_AND_QUESTIONS.md` (Q-MODE, Q-CL, Q-PIN, Q-FP, Q-EXP, Q-SH).

## 3. What you would need to build

1. **A site-visit intake**: read `answers.jsonl` the way you read typed answers today. Lines keyed by a field path
   need no paid AI rerun, by your own design.
2. **A way to use `not_verified.json`**: keep those questions open, or show them as "verify in field" on the plans.
3. **Optionally, read `walls.json`** to check or replace the walls you extract from the plan PDF, once the convention
   in question 2 is confirmed.
4. **The site-question export** already asked for (Q-01), so the engineer answers your project-specific questions on
   site too.

Nothing on our side needs psdraft to change before the pilot: the export is a script that runs on a finished package.

## 4. Suggested next step

Load the sample export (`samples/plangen_export/V20261218-K7Q2M9XA/`) and look at the three sample sheet sets
(`samples/sheets/`), and tell us what breaks. A 30-minute call on questions 1 to 3 would settle most of it.
