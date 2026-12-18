# Site checklist: DRAFT

**Standard lists are DRAFT until Aakash and a US engineer approve them.** Data lives in `shared/checklists/*.json`;
the app bundles a copy so it works offline. The lists start from Hub's field inspection checklist
(`ProStruct-Affiliate-Hub-Backend/src/constants/fieldInspectionChecklist.ts`: 25 items in 5 sections, plus an
"addition and remodel" guide, nothing for ADUs or garage conversions) and add every value plan gen asked for.

Terms: **joist** = horizontal framing under a floor or ceiling; **rafter** = sloped roof framing; **stem wall** =
short concrete wall on top of the footing; **sill plate** = the wood board bolted to the foundation; **anchor bolt** =
bolt tying the sill plate to the concrete; **hold-down** = steel bracket tying a wall end down to the foundation;
**sheathing** = boards or panels nailed to the studs; **bearing wall** = a wall that carries load from above.

## 1. Standard items (all job types)

R = required, O = optional. "How": photo, scan, measurement, form (structured values), note.

| ID | Section | Item | How | R/O |
|---|---|---|---|---|
| ARR-1 | Arrive | Street-front photo | photo | R |
| ARR-2 | Arrive | Address number photo | photo | R |
| ARR-3 | Arrive | GPS, date, time (automatic) | auto | R |
| BLD-1 | Building | Origin, x and y directions per building | form | R |
| BLD-2 | Building | North angle per building | form | O |
| BLD-3 | Building | Two or more overall tape dimensions per building | measurement | R |
| WT-1 | Wall types | Each wall type: thickness at an opening, finishes included?, stud size if visible | form + photo | R |
| RM-1 | Rooms | Scan every room in the work area, named from the pick list | scan | R |
| RM-2 | Rooms | Ceiling height per room (scan, or taped) | scan / measurement | R |
| RM-3 | Rooms | Doors and windows: width, height, sill height | scan + form | R |
| FL-1 | Floors | Floor level, floor depth per floor | form | R |
| FR-1 | Framing | Floor joists under/over the work area: size, spacing, span, direction, condition | form + photo | R |
| FR-2 | Framing | Ceiling joists and rafters over the work area | form + photo | R |
| FR-3 | Framing | Beams, girders, headers and posts in the load path | form + photo | R |
| FR-4 | Framing | Bearing walls: only those confirmed on site | form | O |
| FN-1 | Foundation | Type; footing width and depth; stem wall height and thickness | form + photo | R |
| FN-2 | Foundation | Crawl space height; sill plate size | form + photo | R |
| FN-3 | Foundation | Anchor bolts: diameter, spacing, edge distance | form + photo | R |
| LT-1 | Lateral | Wall sheathing where visible | form + photo | O |
| LT-2 | Lateral | Hold-downs and straps where visible | form + photo | O |
| RF-1 | Roof | Roofing material (tile especially), layers, roof sheathing | form + photo | R |
| RF-2 | Roof | Roof slope | form | R |
| RF-3 | Roof | Chimney: material, plan size, height above roof, condition | form + photo | R if present |
| ST-1 | Site | Ground slope near the building: direction, drop over a taped distance | form | R |
| ST-2 | Site | Distance to each property line + how the line was identified | measurement + form | R |
| ST-3 | Site | Structures within about 10 ft: distance | measurement | R if present |
| ST-4 | Site | Yard photos and note | photo | R |
| UT-1 | Utilities | Electrical panel + label: photo, which wall | photo + wall | R |
| UT-2 | Utilities | Water heater: photo, which wall | photo + wall | R |
| UT-3 | Utilities | Gas meter: photo, which wall | photo + wall | R |
| DM-1 | Damage | Cracks, rot, settlement, water damage | photo + note | O |
| WA-1 | Work area | Planned work area photos from 4 sides | photo | R |

"R if present" items are closed with "not present" (a reason) when there isn't one.

## 2. Extra items per job type

| Job type | Extra required items |
|---|---|
| ADU (detached) | Distance from main house and to every property line near the ADU pad; utility routes (photo); ground slope at the pad |
| ADU (attached) / addition | Tie-in wall: framing, sheathing, foundation at the joining wall (Hub item `ex-tiein`); roof framing where the new roof joins |
| Garage conversion | Garage slab: thickness at an edge if visible, cracks; garage door header size and span; stem wall / curb height; wall framing (often unsheathed); ceiling joist direction and size |
| Remodel | Walls to be removed (scope or plan sheet named); framing above each; headers over openings to be widened |

## 3. Adding plan gen questions and Fable items (never removing)

Merge order, in `Checklist/ChecklistMerge.swift` and `server/src/checklist/merge.ts`:

1. Standard list for the job type, plus that job type's extras.
2. Plan gen site questions (only `who_can_answer: "site visit"`). Each becomes its own item, `source: plan_gen`,
   always **required**. It is closed by an answer or by null with a reason. `photo_required` is enforced: no photo
   means a reason. `assumed_now` is hidden until the engineer answers; then it's shown, and the app asks for a re-check
   if the two differ. It is never copied into the answer. Unknown `answer_type` or field: plain text answer + log
   `checklist.question_unknown_type`. A question is never dropped.
3. Fable items: `source: fable`, required or optional as Fable marks them, each with where, how and why.
4. Rules: items are only ever added. A Fable item can't change or remove a standard item; if it repeats one, it's
   linked to that item (shown as "also asked by Fable") instead of duplicated. Final list = standard ∪ questions ∪ Fable.

## 4. Fable output schema (v1)

`contracts/checklist-output.schema.json`, versioned by `schema_version`:

```json
{"schema_version": "1", "project_number": "0000000001",
 "items": [{"title": "Attic over the kitchen: ceiling joists", "where": "Attic, above kitchen",
            "how": "photo", "values": ["width_in", "depth_in", "spacing_in", "direction"],
            "why": "Needed for the new beam's load path", "required": true,
            "duplicates_standard_id": "FR-2"}]}
```

Input to Fable: scope of work (emails and phone numbers masked), job type, city only (no street, no client names,
phones or emails; names inside Hub's scope text can't be removed reliably, see RISKS R-10), file list, plan gen
questions, and the standard list (so it adds only what is missing). Prompt: `server/src/checklist/prompt.md`, reviewed
by Utsav.

When Fable runs: **once per project**, not on every download. The server stores Fable's items per project number and
job type and reuses them for every engineer until the input above (or the prompt, schema or model) changes; then it
asks again and replaces them. Loading the project list starts the call in the background, so the items are usually
ready before the engineer downloads the project. Details: `docs/ARCHITECTURE.md` §8.

## 5. If Fable fails

Timeout, API error, refusal, invalid JSON or wrong schema, or the stand-in is active:

1. Retry once on network or 5xx errors only.
2. Otherwise return the standard list + plan gen questions with `fable.status: "failed"` (or `"standin"`). The app
   shows a yellow banner "Extra items from Fable are missing for this project", and the visit can still go ahead.
3. Log `checklist.fable_failed` with the reason code, alert after 3 failures in an hour (`docs/OBSERVABILITY.md`).
4. A failure is never stored. The engineer can retry the download while online; for 5 minutes after a failure the
   server answers "failed" for that project without calling Fable again (reason `backoff`), then it tries again.

## 6. Output in the package

`checklist.json` (see `docs/PACKAGE_SCHEMA.md`): every item with source, status (`done`, `closed_with_reason`,
`not_done`), reason, captures. Answers to plan gen questions go in `site_answers.json`.

## 7. Visit modes: what each kind of visit needs

Not every job needs everything. A study of 31 past site-survey deliverables found three kinds: a full drawing set, a
structure-only set (foundation and framing plans), and markups on drawings that already exist. So the engineer picks a
**visit type** when the visit starts (the app suggests one from the job type; one tap changes it, also later during
the visit):

| On screen | Stored as | Suggested for | Needed | Optional for this visit |
|---|---|---|---|---|
| Everything | `full` | garage conversion, remodel | every required item in §1 and §2 | nothing |
| Structure only | `structure_only` | ADU, addition | Arrive, Building origin (BLD-1), Framing, Foundation, Roof, Work area, the job-type extras | Rooms (RM-1..3), Wall types (WT-1), Floors (FL-1), Site (ST-1..4), Utilities (UT-1..3), the two tape checks (BLD-3) |
| Check existing drawings | `verify_drawings` | (never suggested yet) | as "Everything", except what needs a room scan | Rooms (RM-1..3), Wall types (WT-1), the two tape checks (BLD-3) |

Rules (one place in the code: `VisitModeRules` in `CaptureModels/VisitMode.swift`):

- Only **standard** items of the sections above become optional. Office (plan gen) questions, Fable items, a standard
  item that plan gen or Fable also asked for, and the job-type extras (ADU-, GC-, ADD-, REM-) stay as they are in every
  mode. Nothing is ever removed from the list (§3).
- Items that are optional in every visit (Lateral, Damage, north angle, bearing walls) are not touched.
- BLD-3 (two tape checks) is optional in both modes because the tape checks exist to check a room scan's scale.
- Optional steps are listed under **Optional for this visit**; they are never counted in "x of y steps done", the
  progress bar or "what's left". The review shows one line, "Not needed for this visit: N items".
- Changing the visit type never deletes anything: items only move between needed and optional.
- In the package, each such item says so (`mode_scope`) with a reason that names the mode
  (`docs/PACKAGE_SCHEMA.md` §4a), so the office can tell "not needed" from "missed".
- "Check existing drawings" today only makes the room scans optional. Pinning findings onto the drawings, and closing
  an item by a pin, is a separate piece of work (round 3, Part C).

**There is no "legalization" job type yet** (Hub has none that maps to it, see RISKS Q-18), so nothing suggests
"Structure only" for it; the engineer picks it by hand.
