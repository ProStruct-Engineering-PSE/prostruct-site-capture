# Job types

Decided by Talha on 2026-12-20 (`docs/DECISIONS.md` D-JT-1..8). Branch `claude/site-capture-job-types`.

The engineer sees Design Hub's exact wording. The package stores the internal key. The first four keys did not change,
so every package written before still reads the same.

| On screen (Hub wording) | Key in the package | Hub text that maps to it | Extra checklist items | Suggested visit type |
|---|---|---|---|---|
| ADU | `adu` | "ADU", "JADU", "accessory dwelling" | ADU-1..6 | Structure only |
| Addition | `addition` | "Addition" | ADD-1..2 | Structure only |
| Remodel | `remodel` | "Remodel", "renovation" | REM-1..4 | Everything |
| Addition/Remodel | `addition_remodel` (new) | "Addition/Remodel" (was "engineer picks") | ADD-1..2 + REM-1..4 (the same items, each once) | Everything |
| Load-Bearing Wall Removal(LBWR) | `lbwr` (new) | "Load-Bearing Wall Removal(LBWR)", "Load Bearing Wall", "LBWR" (was mapped to remodel) | REM-1..4 (the same items) | Everything |
| Deck/Patio/Porch | `deck_patio_porch` (new) | "Deck/Patio/Porch", "Outdoor Living Space (Deck/Patio/Porch)", "Outdoor Living Space (Decks/Patios/Pergolas etc.)", "Deck/Patio/Patch" | **DCK-1..7 (DRAFT)** | Structure only |
| Retaining Wall | `retaining_wall` (new) | "Retaining Wall" | **RW-1..6 (DRAFT)** | Structure only |
| Legalization | `legalization` (new) | "Legalization" | **LEG-1 (DRAFT)** | Everything |
| Garage Conversion | `garage_conversion` | Hub never sends it; the engineer can pick it | GC-1..7 (unchanged) | Everything |

Text naming two kinds of work (for example "ADU + Remodel") gets no job type: the engineer picks. A wall removal named
with a remodel is Remodel; with an addition it is Addition/Remodel.

Hub types **not set up** (the app says so; the engineer can still start a visit with the closest job type): New Home,
New Custom Home, Ground Up Construction, Civil Engineering, OSE, OSE (Structural), Special Inspection (inspections have
their own Hub checklist). **Unknown** (the engineer picks from the list, as before): Foundation, Retrofit, Anchorage,
Roof, Redline and Calcs, T24, Other, Pool, Commercial, As-Builts, and anything else.

## What a deck or retaining-wall visit does not need (D-JT-6)

A deck, patio or porch, or a retaining wall, is outside the house. These standard items become **optional for the job
type**, in every visit type: rooms, walls and wall types (RM-, WT-1), floors (FL-1, FL-2), the house's framing,
foundation, lateral and roof (FR-, FN-, LT-, RF-), utilities (UT-) and the two tape checks (BLD-3). A retaining wall
also drops the outside wall finish (BLD-4); a deck keeps it because the ledger is fixed through it. Arrive, the
building origin (BLD-1), Site, Damage and Work area stay as they are.

Nothing is hidden: such an item stays in the checklist under "Optional for this visit". In the package it carries
`"mode_scope": "optional_for_job_type"`, and if the engineer did not do it, it is closed with "Not needed for a
deck/patio/porch visit" or "Not needed for a retaining wall visit" (`docs/PACKAGE_SCHEMA.md` §4a).

## What is DRAFT

- The new items DCK-1..7, RW-1..6 and LEG-1 are DRAFT for the US engineer's review: `docs/CHECKLIST.md` §10.
- The list of items a deck or retaining-wall visit does not need (above) is DRAFT for the same review.
- No plan generator field path is known for the new items, so none has a `plangen_map` (questions Q-JT-1..2 for
  Utsav, `docs/RISKS_AND_QUESTIONS.md`).
- The whole standard list stays DRAFT until Aakash and a US engineer approve it (stand-in
  `standard_checklist_approval`, unchanged).

## Older app builds (D-JT-7)

App builds made before this change know only the first four job types and would refuse the whole project list if one
project had a new one. The new app sends `X-Job-Types: 2`. A request without it gets exactly what the server sent
before: Load-Bearing Wall Removal as Remodel; Addition/Remodel, decks, retaining walls and Legalization with no job
type (decks and retaining walls marked "not set up"). The new app also reads an unknown job type as "the engineer
picks" instead of failing.

Nothing here has been run on a device: the job-type picker and the deck and retaining-wall visits are **NEEDS DEVICE
TEST**.
