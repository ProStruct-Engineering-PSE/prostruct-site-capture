# Site checklist: DRAFT

**Standard lists are DRAFT until Aakash and a US engineer approve them.** Data lives in `shared/checklists/*.json`;
the app bundles a copy so it works offline. The lists start from Hub's field inspection checklist
(`ProStruct-Affiliate-Hub-Backend/src/constants/fieldInspectionChecklist.ts`: 25 items in 5 sections, plus an
"addition and remodel" guide, nothing for ADUs or garage conversions) and add every value plan gen asked for.

Terms: **joist** = horizontal framing under a floor or ceiling; **rafter** = sloped roof framing; **stem wall** =
short concrete wall on top of the footing; **sill plate** = the wood board bolted to the foundation; **anchor bolt** =
bolt tying the sill plate to the concrete; **hold-down** = steel bracket tying a wall end down to the foundation;
**sheathing** = boards or panels nailed to the studs; **bearing wall** = a wall that carries load from above.

Terms added in round 3: **stud** = an upright board inside a wall; **stud spacing** = centre of one stud to the centre
of the next (usually 16 or 24 inches); **top plate** = the board lying on top of the wall studs; **plate height** =
floor to the top of that board (it can differ from the ceiling height of a room, e.g. under a dropped or sloped
ceiling); **cripple wall** = a short wood stud wall between the top of the foundation and the first floor, around a
crawl space; **grade stamp** = the ink stamp a sawmill puts on a board, naming its wood species and grade
(**DF-L** = Douglas Fir-Larch, **Hem-Fir** = hemlock and fir); **rebar** = steel reinforcing bars cast into concrete;
**"#4" bar** = a rebar half an inch across (the number counts eighths of an inch); **top and bottom** = one layer of
bars near the top of the footing and one near the bottom; **concrete strength (psi)** = how much squeezing the
concrete was specified to take, in pounds per square inch, found only on old drawings or a test report;
**moisture barrier** (also "vapor barrier") = a plastic sheet under a concrete slab that keeps ground damp out;
**stucco** = a hard cement plaster on outside walls; **brick veneer** = one layer of brick used as a wall finish;
**OSB** = panels of pressed wood chips; **skip sheathing** = roof boards laid with gaps between them (under old wood
shingles); **girder** = a main beam under a floor; **post** = an upright member that holds up a beam;
**anchored chimney** = tied to the roof or floor framing with steel straps; **reinforced chimney** = has steel bars
inside the masonry.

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
| BLD-4 | Building | Exterior wall finish per building: stucco, other brittle (brick veneer, stone) or flexible (siding, panel) | form | R |
| WT-1 | Wall types | Each wall type: thickness at an opening, finishes included?, stud size and stud spacing if visible | form + photo | R |
| RM-1 | Rooms | Scan every room in the work area, named from the pick list | scan | R |
| RM-2 | Rooms | Ceiling height per room (scan, or taped) | scan / measurement | R |
| RM-3 | Rooms | Doors and windows: width, height, sill height | scan + form | R |
| FL-1 | Floors | Floor level, floor depth per floor | form | R |
| FL-2 | Floors | Plate height per floor (top of the wall plate above the floor; not the room ceiling height) | form | R |
| FR-1 | Framing | Floor joists under/over the work area: size, spacing, span, direction, condition | form + photo | R |
| FR-2 | Framing | Ceiling joists and rafters over the work area | form + photo | R |
| FR-3 | Framing | Beams, girders, headers and posts in the load path | form + photo | R |
| FR-4 | Framing | Bearing walls: only those confirmed on site | form | O |
| FN-1 | Foundation | Type; footing width, depth and bars; stem wall height and thickness; concrete strength if a record exists | form + photo | R |
| FN-2 | Foundation | Crawl space height, cripple wall height, outside ground height; sill plate size and wood species (photo of the stamp) | form + photo | R |
| FN-3 | Foundation | Anchor bolts: diameter, spacing, edge distance | form + photo | R |
| LT-1 | Lateral | Wall sheathing where visible | form + photo | O |
| LT-2 | Lateral | Hold-downs and straps where visible | form + photo | O |
| RF-1 | Roof | Roofing material (tile especially), layers, roof sheathing panel (plywood, OSB or boards) | form + photo | R |
| RF-2 | Roof | Roof slope | form | R |
| RF-3 | Roof | Chimney: material, plan size, height above roof, condition, reinforcing, anchorage, position, storeys, footing, what it serves, touched by the work? | form + photo | R if present |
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
| Garage conversion | Garage slab: thickness at an edge if visible, cracks; garage door header size and span; stem wall / curb height; wall framing (often unsheathed); ceiling joist direction and size; **GC-6** slab moisture barrier visible (yes / no / can't tell); **GC-7** attic clear height above the ceiling joists |
| Remodel | Walls to be removed (scope or plan sheet named); framing above each; headers over openings to be widened; **REM-4** (R if present) what is under each new post location today: slab, footing (with size) or girder, with a photo |
| Addition/Remodel (2026-12-20) | The Addition items and the Remodel items (ADD-1..2, REM-1..4), each once |
| Load-Bearing Wall Removal(LBWR) (2026-12-20) | The Remodel items REM-1..4 |
| Deck/Patio/Porch (2026-12-20, DRAFT) | DCK-1..7: see §10 |
| Retaining Wall (2026-12-20, DRAFT) | RW-1..6: see §10 |
| Legalization (2026-12-20, DRAFT) | LEG-1: see §10 |

Job type names on screen are Design Hub's wording (`docs/JOB_TYPES.md`). Garage Conversion is never sent by Hub; the
engineer can pick it.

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
questions, and the standard list (so it adds only what is missing). Since 21 Dec 2026 also the project's **files**
(§4a) and, once Hub sends them, the **client notes** (Hub request H-7; masked like the scope). Prompt:
`server/src/checklist/prompt.md`, reviewed by Utsav.

When Fable runs: **once per project**, not on every download. The server stores Fable's items per project number and
job type and reuses them for every engineer until the input above (or the prompt, schema or model) changes; then it
asks again and replaces them. Loading the project list starts the call in the background, so the items are usually
ready before the engineer downloads the project. Details: `docs/ARCHITECTURE.md` §8.

## 4a. Fable reads the project's files (spec: "Fable reads the project")

What is sent, in this order, through the engineer's Hub session (the same path as a drawing download):

| Hub file kind | Sent as | Order when a cap is hit |
|---|---|---|
| Architectural plans | PDF document | 1st (newest first) |
| Existing drawings (as-builts, structural plans, topo) | PDF document | 2nd |
| Plan gen drafts | PDF document | 3rd |
| Permit documents (plan check, city forms, red marks) | PDF document | 4th |
| Client photos, survey photos | Image (JPEG, PNG, GIF, WebP; HEIC is skipped) | after all PDFs |
| Other | never sent | - |

A drawing saved as an image is sent as an image. Each file is named to Fable by its neutral label ("Architectural
plans 1"), never Hub's file name; the prompt asks Fable to name that label and the sheet in `where` / `why`.

Caps (server settings, all optional; defaults in brackets): `FABLE_FILES` on/off [on], `FABLE_FILES_MAX_PDFS` [6],
`FABLE_FILES_MAX_PAGES` over all PDFs [60], `FABLE_FILES_MAX_IMAGES` [12], `FABLE_FILES_MAX_FILE_MB` per PDF [10],
`FABLE_FILES_MAX_IMAGE_MB` per photo [3], `FABLE_FILES_MAX_TOTAL_MB` [15], `FABLE_FILES_FETCH_SEC` [30]. The defaults keep
one request at about 20 MB after base64, under the 32 MB request limit and far under the 600-page PDF limit.

Rules:

- A file over a cap, not a PDF or supported image, not fetched in time, or failing to download is **skipped**; the
  checklist never fails because of a file. If no file can be read, Fable runs on the text alone, as before. If Fable
  fails, the standard list and plan gen questions go out exactly as before (§5).
- The files are held in memory for that one request only: never written to disk, the store or a log. The log line
  `checklist.fable_call` carries counts only (`files_pdfs`, `files_pages`, `files_images`, `files_skipped`).
- Files are read only when Fable is actually called (no stored items for this project). The stored items' key includes
  every readable file's id + size + Hub `updated_at`, so a new or changed drawing or photo makes Fable run again; a
  change to a file Fable never reads ("Other") does not.
- Known limit: when a file fails to download, the items Fable made without it are still stored, and Fable runs again
  only when something in the project changes.

### Cost note (estimate; check the real numbers in `checklist.fable_call`)

- Anthropic's PDF guide estimates **about 1,500 to 3,000 input tokens per PDF page** (text plus the page as an image),
  more for dense drawing sheets. A photo is roughly width x height / 750 tokens after the API scales it down, about
  1,600 tokens at most for a large photo.
- A typical project (one plan set of about 15 sheets, a few photos): about **25,000 to 55,000 extra input tokens** per
  Fable call. The worst case at the default caps (60 pages + 12 photos) is about **200,000 to 300,000**.
- Cost = tokens / 1,000,000 x the Bedrock input price (`FABLE_PRICE_INPUT_PER_MTOK`, from the AWS Bedrock price page;
  we don't fill it in). For scale only: Anthropic's own list price for Claude Fable 5.2 is $8 per million input tokens,
  which would make the typical project about $0.20 to $0.45 extra per call; Bedrock's price is what we pay.
- It is paid **once per project**, not per download: the items are stored and reused until the project changes (a
  new drawing, a new scope). The warm-up on the project list (`FABLE_WARMUP_MAX` [20] per list load) now also reads
  files, so the first list load after this change can make up to 20 such calls. Lower `FABLE_FILES_MAX_PAGES` or set
  `FABLE_FILES=off` to cut cost.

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

## 7. Round 3 additions (nine items the product owner asked for) and plan generator field paths

Added in round 3. All of it is DRAFT like the rest of the list. In the package every new value is **optional**: a
package written before round 3 is still valid. "Unknown", "can't see", "can't tell" and "no stamp visible" are never
stored as a value: the value is `null` and the engineer's reason is stored next to it (`null_reasons`). Yes/no facts
are stored as true/false.

Some values feed a named field of the plan generator. That link is stored with the checklist item as `plangen_map`
(in `shared/checklists/standard-v0.1.json`). The engineer never sees it, and it is not sent to the app's checklist or
to Fable. A test checks that every entry names a real package field of that item, and that only the paths below are
used. Where the product owner named the target only in words, the path is empty and the words are kept as a hint.

| Item | Package field (`file.list.field`) | Plan generator path |
|---|---|---|
| BLD-4 | `floorplan.buildings.exterior_wall_finish` | `finishes.exterior_wall` |
| FN-1 | `structure.foundations.footing_width_in` | `existing_footings.width_in` |
| FN-1 | `structure.foundations.footing_depth_in` | `existing_footings.depth_in` |
| FN-1 | `structure.foundations.footing_bars` | `existing_footings.bars` |
| FN-1 | `structure.foundations.concrete_strength_psi` | `materials.concrete_fc_existing_psi` |
| FN-2 | `structure.foundations.sill_species` | `materials.sill_species` |
| RF-1 | `structure.roofing.roof_sheathing` | none yet; hint "roof panel type" |
| RF-3 | `structure.chimneys.material`, `reinforced`, `anchored`, `position`, `stories`, `footing_width_in`, `footing_length_in`, `footing_depth_in`, `serves`, `affected_by_work` | `chimneys[].<same field name>` (the export fills in which chimney) |

Not mapped (no plan generator path was given): stud spacing, plate height, cripple wall height, outside ground
height, slab moisture barrier, attic clear height, what is under each new post.

## 8. Review list for the US engineer

One row per new or changed item. Please mark each row **Approve**, or write what to change. Until every row is
approved the list stays DRAFT (`approved: false`, stand-in `standard_checklist_approval`).

| # | Item | New or changed | What the engineer is asked | Choices stored | Please confirm | Approve / change |
|---|---|---|---|---|---|---|
| 1 | BLD-4 Exterior wall finish (all jobs, required) | New | What covers most of the outside walls of each building | `stucco`, `brittle_other` (brick veneer, stone), `flexible` (siding, panel); or can't check + reason | Are three groups enough? Is "most of the walls" the right rule for a house with mixed finishes? | |
| 2 | RF-1 Roofing: roof sheathing panel | Changed (title and help; value existed) | Roof sheathing seen from the attic | `plywood`, `osb`, `boards` (solid boards), `skip_boards` (boards with gaps); or can't check + reason | Should solid boards and skip boards stay separate? Is thickness needed too? | |
| 3 | FN-2 Sill plate wood species | Changed (new value) | Species from the grade stamp on the sill plate, with a photo of the stamp | `df_l`, `hem_fir`, `other`; "no stamp visible" = can't check + reason | Are DF-L and Hem-Fir the two that matter? Should "other" name the species? Is pressure-treated wood a separate fact to record? | |
| 4 | WT-1 Stud spacing | Changed (new value) | Stud spacing of each wall type, with the stud size | Inches: 16, 24 or another number typed; or can't check + reason | One spacing per wall type: enough? | |
| 5 | FN-2 Crawl space: cripple wall height, outside ground height | Changed (two new values) | Height of the cripple wall (0 = none); how much higher the ground outside is than the ground inside the crawl space | Inches, 0 or more; or can't check + reason | Where to measure the cripple wall (shortest, tallest, typical)? If the outside ground is LOWER, the app stores no number, only the reason: acceptable? | |
| 6 | RF-3 Chimney extras | Changed (nine new values, `concrete` added as a material) | Reinforced; anchored to the roof or floors; on an outside wall or inside; storeys it passes; footing width, length, depth if visible; what it serves; does the work touch it | Yes/no for reinforced, anchored, touched; `exterior_wall` / `interior`; storeys 1 to 4; footing in inches; "serves" in words (Fireplace, Furnace flue, Water heater flue, Wood stove, Not in use, or typed) | Is this the right list for a seismic check of a masonry chimney? Should "serves" be fixed choices only? | |
| 7 | REM-4 Under each new post location (remodel, required if present) | New | For each place the plans put a new post under the new beam: what is there today, with a photo | `slab`, `footing`, `girder`; footing width, length, depth in inches if a footing can be seen; or can't check + reason | Are slab / footing / girder the right three? Is anything else needed at a post location (soil, slab thickness, a wall below)? | |
| 8 | GC-6 Slab moisture barrier (garage conversion, required) | New | Is a moisture barrier visible under the garage slab | Yes / no; "can't tell" = can't check + reason | Is "visible at an edge or crack" a fair test on site? | |
| 9 | GC-7 Attic clear height (garage conversion, required) | New | Clear height from the top of the ceiling joists to the underside of the roof framing, at the highest point | Feet; or can't check + reason | Highest point, or at a set distance from the wall? | |
| 10 | FL-2 Plate height per floor (all jobs, required) | New | Floor to the top of the wall's top plate, per floor; kept apart from each room's ceiling height | Feet; or can't check + reason | One plate height per floor: enough, or per wall where they differ? | |
| 11 | FN-1 Footing bars | Changed (new value) | Steel bars in the existing footing, only if seen or on a record | `none`, `one_no4_top_and_bottom`, `two_no4_top_and_bottom`; unknown = can't check + reason | Are these three the cases that matter? What should the engineer pick for other bar sizes? | |
| 12 | FN-1 Concrete strength | Changed (new value) | Concrete strength, only when a record exists (old drawings, a test report), and which record | psi, plus the record in words; no record = can't check + reason (this is the starting state) | Should a strength ever be taken from anything but a record? | |
| 13 | FN-1 Footing width and depth | Unchanged values, now linked to the plan generator's existing-footing fields | As before | Inches; or can't check + reason | Nothing to change in the question; listed so the link is known. | |

How each new item is completed in the app:

| Item | Where in the app | Counts as done when |
|---|---|---|
| BLD-4 | Building setup, the building's card, **Outside wall finish** | Every building has a finish or a reason, and at least one has a finish |
| FL-2 | Building setup, each floor's card, **Plate height** | Every floor has a plate height or a reason, and at least one has a height |
| WT-1 | Wall types, **Stud spacing** | As before (a thickness on every wall type) |
| FN-1, FN-2 | Structure, **Foundation** | As before (a real value in one of the item's fields) |
| RF-1, RF-3 | Structure, **Roofing** and **Chimney** | As before |
| GC-6 | Structure, **Foundation**, **Moisture barrier visible under the slab?** (garage conversions only) | A foundation record says yes or no |
| GC-7 | Structure, **Attic clear height** card (garage conversions only) | A floor has an attic clear height |
| REM-4 | Structure, **Under a new post** card (remodels only) | A record says slab, footing or girder |

Any of them can be closed with a reason from the card's **...** menu, **Can't do this**.

## 9. Visit modes: what each kind of visit needs

Not every job needs everything. A study of 31 past site-survey deliverables found three kinds: a full drawing set, a
structure-only set (foundation and framing plans), and markups on drawings that already exist. So the engineer picks a
**visit type** when the visit starts (the app suggests one from the job type; one tap changes it, also later during
the visit):

| On screen | Stored as | Suggested for | Needed | Optional for this visit |
|---|---|---|---|---|
| Everything | `full` | garage conversion, remodel, addition/remodel, LBWR, legalization | every required item in §1 and §2 | nothing |
| Structure only | `structure_only` | ADU, addition, deck/patio/porch, retaining wall | Arrive, Building origin (BLD-1), outside wall finish (BLD-4), plate height per floor (FL-2), Framing, Foundation, Roof, Work area, the job-type extras | Rooms (RM-1..3), Wall types (WT-1), Floor levels (FL-1), Site (ST-1..4), Utilities (UT-1..3), the two tape checks (BLD-3) |
| Check existing drawings | `verify_drawings` | (never suggested yet) | as "Everything", except what needs a room scan | Rooms (RM-1..3), Wall types (WT-1), the two tape checks (BLD-3) |

Rules (one place in the code: `VisitModeRules` in `CaptureModels/VisitMode.swift`):

- Only **standard** items of the sections above become optional. Office (plan gen) questions, Fable items, a standard
  item that plan gen or Fable also asked for, and the job-type extras (ADU-, GC-, ADD-, REM-) stay as they are in every
  mode. Nothing is ever removed from the list (§3).
- Items that are optional in every visit (Lateral, Damage, north angle, bearing walls) are not touched.
- FL-2 (plate height) sits in the Floors section but is a structure fact the plan generator asks for, so it stays
  needed in a structure-only visit. The floor card then asks only for plate height and roof slope; level, ceiling
  height and floor depth left empty are saved as "not needed".
- Site distances (property lines, ground slope, nearby structures, and the ADU extras ADU-1 and ADU-2 that use the
  same records) are taped from a scanned wall. With no room scan there is no wall: the record is saved without one,
  with the reason "No room scan in this visit". Once a room is scanned, a wall must be picked as before.
- BLD-3 (two tape checks) is optional in both modes because the tape checks exist to check a room scan's scale.
- Optional steps are listed under **Optional for this visit**; they are never counted in "x of y steps done", the
  progress bar or "what's left". The review shows one line, "Not needed for this visit: N items".
- Changing the visit type never deletes anything: items only move between needed and optional.
- In the package, each such item says so (`mode_scope`) with a reason that names the mode
  (`docs/PACKAGE_SCHEMA.md` §4a), so the office can tell "not needed" from "missed".
- "Check existing drawings" also has its own step, **Check drawings**, where findings are pinned onto the
  downloaded drawings (next section).

### Check drawings: pins on the downloaded drawings (round 3, Part C)

A **pin** is a numbered marker the engineer drops on a drawing, at the place they checked. The step **Check
drawings** exists only in a "Check existing drawings" visit and comes third (Arrive, Building setup, Check drawings,
Structure, ...), so its pins can close items of the later steps.

1. The step shows one card per downloaded drawing (PDFs and images), button **Open drawing**. With no downloaded
   drawing the step says so in one line and the visit is finished with the other steps, as before.
2. In the drawing: **Add pin**, then tap the place. A tap outside the page makes no pin.
3. A sheet asks: which checklist item (a search list of the items still open, by their plain titles, or "Note only"),
   then **As drawn** / **Different** / **Can't verify**, then a photo (or why there is none).
4. The numbered marker stays on the drawing. Tapping it opens the pin to change or delete it.

What each answer does to the checklist item (one rule in the code: `PinClosing` in `VisitFlow/DrawingPins.swift`):

| Answer | The item | Why |
|---|---|---|
| As drawn | Closed, with the reason "Confirmed as drawn: pin 3 on drawing ..., page 2". Its card reads "Closed by pin 3" with a tick. | The package holds no value for it: the drawing does, and nobody typed it in. So the item is not "done", it is closed, and says by which pin. |
| Different | The engineer taps **Enter what you found**: the item's usual form opens (the same fields as on its own step). What they save is a normal record, and the item is done by it. The pin points at that record. | The corrected values live in one place, the record. |
| Different, for an item with no form (a photo item, a hand-ticked extra) | Closed, with "Different from the drawing: pin 5 ..., see the pin's note and photo". A note is required. | There are no typed fields to fill. |
| Can't verify | Closed, with the engineer's reason. | Same as "can't do this", but tied to a place on the drawing. |

- **Evidence wins.** If the item's values are recorded the normal way (before or after the pin), the item is done and
  the pin is only linked to it. If that record is deleted again, the pin closes the item again.
- A reason the engineer gave by hand ("No chimney") is never replaced by a pin.
- Deleting a pin reopens its item unless another pin, or a record, still closes it. Changing a pin's item or answer
  moves the closure with it. A record saved through "Different" stays when the pin is deleted (it is a real
  measurement); it can't be deleted while a pin points at it.
- One item may have several pins (joists checked in two rooms). One pin is about one item, or about none ("Note
  only", for something no item asks for, such as damage seen; a note is required).
- Office questions are answered on their own step and are not in the pin list.
- Every pin asks for a photo. With none, a reason is required (three ready-made ones, or the engineer's own).
- The other steps list nothing twice: an item closed by a pin only shows "Closed by pin 3" on its usual card. "Undo
  skip" is not offered for it; the pin is changed on the drawing instead.
- Review shows the count apart: "12 done · 3 skipped · 4 closed by a pin".
- Changing the visit type away from "Check existing drawings" keeps every pin and what it closed: only the step
  **Check drawings** leaves the step list (change the type back to reach the pins again). The pins are still written
  to the package.
- In the package: `drawing_pins.json` and the item field `closed_by_pins` (`docs/PACKAGE_SCHEMA.md` §4c).

**There is no "legalization" job type yet** (Hub has none that maps to it, see RISKS Q-18), so nothing suggests
"Structure only" for it; the engineer picks it by hand.

## 10. New job types (2026-12-20): review list for the US engineer

**DRAFT.** Talha decided the job types and the topics of these items on 2026-12-20 (`docs/DECISIONS.md` D-JT-1..8,
`docs/JOB_TYPES.md`). The wording, what counts as done, and which house items a deck or retaining-wall visit does not
need are proposals for the US engineer. Please mark each row **Approve**, or write what to change.

Terms: **ledger** = the board bolted to the house that carries one end of the deck joists; **flashing** = a metal strip
over the ledger that keeps rain out of the house wall; **lag screw** = a heavy wood screw with a hex head; **footing** =
the concrete pad under a post; **guardrail** = the rail around the edge of a raised deck; **stair stringer** = the
sloped board that carries the steps; **pergola** = an open roof of beams over a patio; **exposed height** = the part of
a retaining wall you can see above the ground in front; **weep hole** = a small hole near the bottom of a wall that
lets water out; **out of plumb** = leaning away from upright; **unpermitted work** = work built without a building
permit.

### 10.1 New items

All new items are required; "R if present" items are closed as "not present" when the thing does not exist. No new
package field was added: each item uses fields that already exist (D-JT-4). The engineer marks each one done by hand,
like the other job-type extras; photos and voice notes tagged to the item are its evidence.

| # | Item | Required | Recorded as (existing package fields) | Please confirm | Approve / change |
|---|---|---|---|---|---|
| 1 | DCK-1 Ledger on the house: board size, bolts or screws and their spacing, flashing, what it is fixed to | R if present | Ledger = a `beam` member (location "Deck ledger", actual size); bolts or screws = a `hardware` record (kind `other`, size and spacing in the label); flashing and what it is fixed to = voice note; photo | Should the ledger be its own member type instead of a beam? Is the fastener label enough, or are size and spacing separate values? | |
| 2 | DCK-2 Deck height above the ground at its highest point | R | A `height` measurement | Highest point only, or also the lowest? | |
| 3 | DCK-3 Posts and footings: post size and spacing, footing type and size if visible | R | A `post` member (size, spacing); a post support record (`footing` or `slab`, footing width, length, depth); photo | One typical post enough, or every post? Is post height needed? | |
| 4 | DCK-4 Joists and beams: size, spacing, span and direction | R | `joist` and `beam` members | Are joist hangers a separate question? | |
| 5 | DCK-5 Guardrail and stairs: height, and how they are attached | R if present | A `height` measurement for the guardrail; photos of the attachments; number of steps in a voice note | Stair rise and run too? Baluster spacing? | |
| 6 | DCK-6 Condition: rot, rusted hangers or connectors, loose boards | R | Photos and voice notes | Required, or optional like the house's damage item (DM-1)? | |
| 7 | DCK-7 Patio cover or pergola: how it attaches to the house wall or roof, post and beam sizes | R if present | `post` and `beam` members; the attachment in a voice note with a photo | When it is fixed to the roof, should the roof framing items (RF-) become required again? | |
| 8 | RW-1 Length, and exposed height at the start, the middle and the end | R | One measurement for the length (kind `other`) and three `height` measurements ("from" says which point) | Three heights enough? Should the footing be dug to? | |
| 9 | RW-2 Material (concrete, block, wood, stone) and thickness | R | Thickness = a measurement (kind `other`); material in a voice note; photos | Should material be a fixed choice (a new package field)? Reinforcing steel if visible? | |
| 10 | RW-3 Ground behind the wall: level or sloping up, and anything on top close to the wall (driveway, building, pool, fence) | R | A ground slope record; each thing near the top = a nearby structure (kind, description, distance) | "Close" = within the wall's height of the top: right rule? | |
| 11 | RW-4 Ground in front: slope, and distance to the property line and to buildings | R | A ground slope; a property line (side, distance, how identified); nearby structures | Anything else in front that matters (a pool, a slope down)? | |
| 12 | RW-5 Drainage: weep holes, drain pipe, wet patches | R | Photos (and a voice note) | Is "none seen" a valid answer with one photo? | |
| 13 | RW-6 Condition: cracks, lean measured over the height, bulging | R | Photos; lean in a voice note ("1 in over 4 ft") | Should the lean be a measured value (a new package field)? | |
| 14 | LEG-1 The unpermitted work: where it is, what was built, spots where the framing can be seen or checked | R | Photos and voice notes | Should Legalization make any standard item optional (for example when only a garage was converted), or always the whole house? | |

Where these items sit in the app: DCK-1..7, RW-1, RW-2, RW-5, RW-6 and LEG-1 on the **Structure** step; RW-3 and RW-4
on the **Site** step. Not mapped to the plan generator: no field path is known yet (`docs/RISKS_AND_QUESTIONS.md`
Q-JT-1).

### 10.2 What a deck or retaining-wall visit does not need

| # | Job type | Optional for the job type (marked `optional_for_job_type`, "Not needed for a ... visit") | Stays as before | Please confirm | Approve / change |
|---|---|---|---|---|---|
| 15 | Deck/Patio/Porch | Rooms (RM-1..3), wall types (WT-1), floor levels and plate height (FL-1, FL-2), the house's framing (FR-1..4), foundation (FN-1..3), lateral (LT-1..2), roof (RF-1..3), utilities (UT-1..3), tape checks (BLD-3) | Arrive, building origin (BLD-1), north (BLD-2), outside wall finish (BLD-4), site (ST-1..4), damage (DM-1), work area (WA-1) | Is the house's floor framing at the ledger (FR-1) or the house foundation needed for a deck? Is the floor level (FL-1) needed for the deck height? | |
| 16 | Retaining Wall | As for a deck, plus the outside wall finish (BLD-4) | Arrive, building origin (BLD-1), north, site, damage, work area | Is a building origin needed at all when the wall is far from the house? | |
| 17 | Addition/Remodel, LBWR, Legalization | Nothing (as a remodel) | Everything | Agree? | |

The engineer can still do any optional item; it is then "done" like any other. The visit type (Everything, Structure
only, Check existing drawings) works as before on top of this.
