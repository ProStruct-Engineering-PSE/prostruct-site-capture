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
| `VisitScreen.swift` | C-04 steps (split view), step frame, checklist item rows, close with a reason |
| `StepViews.swift` | C-04 each step's content; C-07 review and seal |
| `RecordForms.swift` | C-05 every structured form sheet |
| `FormKit.swift` | Value rows: value or "can't check" + reason, per-field method, wall pickers, evidence |
| `QuestionFormView.swift` | C-06 plan gen question form |
| `VisitListScreen.swift` | C-08 upload status, free up space; C-09 start a correction; link to a project |
| `SettingsScreen.swift` | Version, engineer, stand-ins, server (Debug only), log and crash info |
| `VisitViewModel.swift` | The open visit for SwiftUI (wraps the visit writer) |
| `CaptureBridge.swift` | The only file naming Agent B's capture views |
| `DeviceServices.swift` | HTTPS file download, CoreLocation fix, device model |

Wiring to the other modules is in `AppShell/AppWiring.swift` (the only file naming CaptureCore / Checklist /
Platform types).

NEEDS DEVICE TEST: sign-in against the dev server, offline after download (airplane mode), drawings viewer, GPS fix,
camera and voice note buttons (Agent B views), RoomPlan launch, upload status from the real queue, iPhone layout.
