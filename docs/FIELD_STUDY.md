# Field study: what past site surveys delivered

A study of the site-survey deliverables of 31 past projects, done on 19 Dec 2026. Numbers only: no project numbers,
addresses or client details are kept here. The aim was to see what a surveyor really hands over today, so the app
collects that and not more.

Terms: **CAD sheets** = the drawings a drafter produces on a computer. **Framing** = the wood skeleton of the house
(joists under floors, rafters under the roof, beams, posts). **Foundation** = the concrete the house sits on.
**Setback** = the distance from the building to the property line. **V.I.F.** = "verify in field", a note meaning
"nobody has checked this on site yet".

## 1. How it works today

A surveyor visits the house, then draws CAD sheets. That takes about 4 days per project.

## 2. Three kinds of deliverable

| Kind | What it contains | How many of 31 |
|---|---|---|
| Full set | Site plan with property lines and setbacks, existing floor and roof plans, elevations, demolition and proposed plans, foundation plan, framing plans | 11 |
| Structure only | Foundation plan and framing plans only. Typical for ADUs (backyard homes), additions and legalizations (getting a permit for work already built) | 12 |
| Markups on existing drawings | Coloured notes, numbered site photos and "verify in field" tags drawn over an architect's plan or an old approved plan | 7 |

These three counts add up to 30. The study notes do not say which kind the remaining project was.

## 3. What the sheets carry

| On the sheets | How many of 31 |
|---|---|
| Framing member sizes, spacing and the direction they run | 30 |
| Foundation type and layout | 29 |
| "V.I.F." or "unknown" notes | 15 |
| Footing sizes (the widened concrete base under a wall) | 4 |
| Photos | 4 |
| Written room dimensions | 3 (none on the 23 sets drawn in-house in CAD) |
| Spans (the distance a joist or beam covers between supports) | 3 |
| Anchor bolts (bolts holding the wood wall to the concrete) | 3 |
| Door and window sizes | 2 |
| Bearing wall marked (a wall that carries load from above) | 2 |
| Roof pitch (how steep the roof is) | 1 |

## 4. What the plan generator can take today

- The plan generator reads only a plan PDF plus typed answers to its own questions. It has no intake for a site
  visit yet.
- Its drawing convention: decimal feet, x pointing east, y pointing **south**, the zero point at the outside face of
  the west and north walls, each wall stored as its centreline (start and end) plus a thickness.
- Its open questions about the existing building are labelled as answerable by "Site visit, photos or the original
  drawings". It accepts answers as lines of JSON, one per fact. A few facts have exact field names (for example the
  sill plate wood species or the existing footing size); answers on those need no paid AI rerun.

## 5. What this means for the app

| Finding | What the app does about it (round 3) |
|---|---|
| Two of three deliverables are not a full survey (12 structure-only + 7 markups, against 11 full sets) | **Visit modes**: Everything, Structure only, Check existing drawings. The mode decides which steps are required; the package says which items were not needed, so "not needed" is never confused with "missed" |
| About a quarter of jobs (7 of 31) are notes over drawings that already exist | **Check existing drawings**: the engineer drops numbered pins on the downloaded drawing: confirmed as drawn, different (with the corrected value), or can't verify (with the reason), each with a photo or the reason there is none |
| Almost every set (30 of 31) shows framing sizes, spacing and direction **on the plan**, but the app only stored them as a list | **Framing on the plan**: each framing run is placed on the floor plan with its direction; posts are points, beams are lines |
| Foundation type and layout on 29 of 31 | The foundation items stay required in every mode. Footing size was already a field; reinforcing bars and concrete strength are now fields too |
| Half the sets (15 of 31) carry "V.I.F." or "unknown" | The app already stores every unknown as "empty, with a reason". The draft sheets list every one of them in a notes box, so the unknowns are visible, not hidden |
| Room dimensions, spans, bolt and opening sizes are rare on today's sheets (2 to 4 of 31) | The app records them when they can be seen, but a structure-only visit does not require room scans. The draft sheets write wall dimensions and opening sizes, which today's sheets mostly lack |
| The plan generator has no site-visit intake | An export tool writes the walls in the plan generator's own convention and the captured facts as answer lines it can already read. What Utsav must confirm is in `docs/PLANGEN_HANDOFF_PROPOSAL.md` |
| Drawing takes about 4 days | A tool draws first-draft existing-conditions sheets (floor plan, foundation plan, framing plan) straight from a package, marked "DRAFT, not for construction". It is a starting point for drafters, not a replacement |

## 6. Limits of the study

- 31 projects from one company; the split between the three kinds may differ in other years or offices.
- It counted what is on the sheets, not whether it was right.
- It says what was delivered, not what the engineers wished they had.
