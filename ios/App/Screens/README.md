# Screens (Agent C)

SwiftUI screens. All screen logic lives in `CaptureKit/Sources/VisitFlow` (Linux-tested); these files only show it.
iOS 17, iPad first, also runs on an iPhone in Debug builds.

| File | What |
|---|---|
| `SignInScreen.swift` | C-01 email → code → signed in; Debug-only server picker (demo STAND-IN server) |
| `HomeScreen.swift` | Tabs: Projects, Visits, Settings |
| `ProjectListScreen.swift` | C-02 project list with "Ready offline"; start a visit from an address |
| `ProjectDetailScreen.swift` | C-02 confirm job type, download for offline use, files, start visit |
| `DrawingViewer.swift` | C-03 PDFKit for PDFs, Quick Look for other files |
| `VisitScreen.swift` | C-04 steps (split view), "Step n of 10" header, Still to do, Next button, checklist item rows, close with a reason |
| `StepViews.swift` | C-04 each step's content (records by plain name, swipe to delete, bulk wall types); C-07 review and finish & lock |
| `RecordForms.swift` | C-05 every structured form sheet (origin diagram, Delete, Can't check the rest) |
| `FormKit.swift` | Value rows: value or "can't check" + reason, "Needed", per-field method behind More, problems under fields, wall pickers by room, FormSheet (discard confirm, Done key, end editing before Save) |
| `MediaViews.swift` | Photo thumbnails and detail, voice notes that play, delete with where-used; Photos and notes sheet |
| `QuestionFormView.swift` | C-06 office (plan gen) question form |
| `VisitListScreen.swift` | C-08 upload status, free up space; C-09 start a correction; link to a project |
| `SettingsScreen.swift` | Version, engineer, stand-ins, server (Debug only), log and crash info |
| `FramingPlanScreen.swift` | Round 3 D1: framing on the plan (full screen from the Structure card): tap a room, drag a line, direction by arrows or two taps, sketch grid when the floor has no scan. Logic in `VisitFlow/FramingPlacement.swift` and `FloorPlan/FramingPlan.swift` |
| `VisitViewModel.swift` | The open visit for SwiftUI (wraps the visit writer) |
| `CaptureBridge.swift` | The only file naming Agent B's capture views |
| `DeviceServices.swift` | HTTPS file download, CoreLocation fix, device model |

Wiring to the other modules is in `AppShell/AppWiring.swift` (the only file naming CaptureCore / Checklist /
Platform types).

UX (UX-S1 to S20): words on screen come from VisitFlow's `DisplayNames` (no internal IDs, raw values or "plan gen",
"Fable", "seal"); text to read is `.body`/`.callout`; tap targets at least 44 pt; colours only from `Brand`.

NEEDS DEVICE TEST: automatic GPS on visit open, photo thumbnails, voice note playback, offline line (airplane mode),
keyboard Done key on iPhone, swipe to delete, sign-in against the dev server, offline after download (airplane mode), drawings viewer, GPS fix,
camera and voice note buttons (Agent B views), RoomPlan launch, upload status from the real queue, iPhone layout.
