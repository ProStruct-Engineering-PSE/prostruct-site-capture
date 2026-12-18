import CaptureModels
import Foundation

// Made-up data for the local demo server (STAND-IN). Nothing here is real: projects, addresses and questions are
// fictional and say "(made up)". Generated once from docs/CHECKLIST.md §1 and samples/site_questions_SAMPLE_v2.json;
// a test checks the questions still match the sample file.

public enum DemoData {
    /// Utsav's sample site questions (samples/site_questions_SAMPLE_v2.json), bundled so the demo works offline.
    public static let sampleQuestionsJSON = #"""
{
  "_note": "SAMPLE with made-up data. Draft format: field names may still change before the first real export.",
  "format": "site-questions",
  "format_version": "0.2-draft",
  "project_number": "0000000001",
  "question_set_id": "QS-0000000001-001",
  "created_at": "2026-12-16T09:00:00Z",
  "units": {
    "lengths": "decimal feet",
    "member_and_footing_sizes": "decimal inches"
  },
  "questions": [
    {
      "key": "stage1:Q1",
      "question": "What are the actual size, spacing and span of the existing second floor joists over the kitchen?",
      "step": 2,
      "step_name": "Existing building and site",
      "who_can_answer": "site visit",
      "answer_type": "member",
      "answer_fields": [
        "width_in",
        "depth_in",
        "spacing_in",
        "span_ft",
        "direction",
        "species_grade"
      ],
      "choices": null,
      "assumed_now": "2x8 at 16 in on center",
      "photo_required": true
    },
    {
      "key": "stage1:Q2",
      "question": "What are the width and depth of the existing footing under the north exterior wall?",
      "step": 2,
      "step_name": "Existing building and site",
      "who_can_answer": "site visit",
      "answer_type": "dimensions",
      "answer_fields": [
        "footing_width_in",
        "footing_depth_in"
      ],
      "choices": null,
      "assumed_now": "12 in wide, 18 in deep",
      "photo_required": true
    },
    {
      "key": "stage1:Q3",
      "question": "Which way do the ceiling joists run above the wall between the kitchen and the living room?",
      "step": 2,
      "step_name": "Existing building and site",
      "who_can_answer": "site visit",
      "answer_type": "choice",
      "answer_fields": [
        "value"
      ],
      "choices": [
        "Parallel to the wall",
        "Perpendicular to the wall, resting on it",
        "Perpendicular to the wall, passing over it"
      ],
      "assumed_now": null,
      "photo_required": true
    },
    {
      "key": "stage1:Q4",
      "question": "What is the spacing of the existing anchor bolts along the garage side wall?",
      "step": 2,
      "step_name": "Existing building and site",
      "who_can_answer": "site visit",
      "answer_type": "dimensions",
      "answer_fields": [
        "anchor_bolt_spacing_in"
      ],
      "choices": null,
      "assumed_now": null,
      "photo_required": true
    },
    {
      "key": "stage1:Q5",
      "question": "Is the existing roof covering clay or concrete tile?",
      "step": 2,
      "step_name": "Existing building and site",
      "who_can_answer": "site visit",
      "answer_type": "yes_no",
      "answer_fields": [
        "value"
      ],
      "choices": [
        "Yes",
        "No"
      ],
      "assumed_now": "No, asphalt shingles",
      "photo_required": true
    }
  ]
}
"""#

    /// The standard items from docs/CHECKLIST.md §1 (DRAFT): id, section, title, how, required, required if present.
    static let standardRows: [(String, String, String, ChecklistFile.How, Bool, Bool)] = [
        ("ARR-1", "Arrive", "Street-front photo", .photo, true, false),
        ("ARR-2", "Arrive", "Address number photo", .photo, true, false),
        ("ARR-3", "Arrive", "GPS, date, time (automatic)", .auto, true, false),
        ("BLD-1", "Building", "Origin, x and y directions per building", .form, true, false),
        ("BLD-2", "Building", "North angle per building", .form, false, false),
        ("BLD-3", "Building", "Two or more overall tape dimensions per building", .measurement, true, false),
        ("BLD-4", "Building", "Exterior wall finish per building", .form, true, false),
        ("WT-1", "Wall types", "Each wall type: thickness at an opening, finishes included?, stud size and spacing if visible", .form, true, false),
        ("RM-1", "Rooms", "Scan every room in the work area, named from the pick list", .scan, true, false),
        ("RM-2", "Rooms", "Ceiling height per room (scan, or taped)", .scan, true, false),
        ("RM-3", "Rooms", "Doors and windows: width, height, sill height", .scan, true, false),
        ("FL-1", "Floors", "Floor level, floor depth per floor", .form, true, false),
        ("FL-2", "Floors", "Plate height per floor (top of the wall plate above the floor)", .form, true, false),
        ("FR-1", "Framing", "Floor joists under/over the work area: size, spacing, span, direction, condition", .form, true, false),
        ("FR-2", "Framing", "Ceiling joists and rafters over the work area", .form, true, false),
        ("FR-3", "Framing", "Beams, girders, headers and posts in the load path", .form, true, false),
        ("FR-4", "Framing", "Bearing walls: only those confirmed on site", .form, false, false),
        ("FN-1", "Foundation", "Type; footing width, depth and bars; stem wall height and thickness; concrete strength if a record exists", .form, true, false),
        ("FN-2", "Foundation", "Crawl space height, cripple wall height, outside ground height; sill plate size and wood species", .form, true, false),
        ("FN-3", "Foundation", "Anchor bolts: diameter, spacing, edge distance", .form, true, false),
        ("LT-1", "Lateral", "Wall sheathing where visible", .form, false, false),
        ("LT-2", "Lateral", "Hold-downs and straps where visible", .form, false, false),
        ("RF-1", "Roof", "Roofing material (tile especially), layers, roof sheathing panel (plywood, OSB or boards)", .form, true, false),
        ("RF-2", "Roof", "Roof slope", .form, true, false),
        ("RF-3", "Roof", "Chimney: material, plan size, height above roof, condition", .form, true, true),
        ("ST-1", "Site", "Ground slope near the building: direction, drop over a taped distance", .form, true, false),
        ("ST-2", "Site", "Distance to each property line + how the line was identified", .measurement, true, false),
        ("ST-3", "Site", "Structures within about 10 ft: distance", .measurement, true, true),
        ("ST-4", "Site", "Yard photos and note", .photo, true, false),
        ("UT-1", "Utilities", "Electrical panel + label: photo, which wall", .photo, true, false),
        ("UT-2", "Utilities", "Water heater: photo, which wall", .photo, true, false),
        ("UT-3", "Utilities", "Gas meter: photo, which wall", .photo, true, false),
        ("DM-1", "Damage", "Cracks, rot, settlement, water damage", .photo, false, false),
        ("WA-1", "Work area", "Planned work area photos from 4 sides", .photo, true, false),
    ]
}
