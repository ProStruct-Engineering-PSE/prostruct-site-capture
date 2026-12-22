# Spec trace

Every sentence of `docs/SPEC.md` (Aakash's email), in order, quoted exactly. Under each: status, where it lives,
how it is tested. Written 21 Dec 2026 on branch `claude/site-capture-spec-align`.

Status words: **built** (code done), **partly** (some of it, says what is missing), **not done**, **not ours** (someone
else's job, or not code). **NEEDS DEVICE TEST**: nothing on the phone counts as working until Talha has tested it.

Paths: `CK` = `ios/Packages/CaptureKit/Sources`. Swift tests run on Linux with `make test`; the app itself compiles
only on the macOS `ios-build` workflow.

## Summary

1. > You will build an iPad Pro app that records a site's existing conditions in one walk.

   - **partly** · **NEEDS DEVICE TEST**
   - Where: Whole app: `ios/App`, `ios/Packages/CaptureKit`. iPhone Pro also allowed (see differences).
   - Tested: `make test` (Swift on Linux), `ios-build` CI compiles the app.

2. > Those records feed AI plan gen in place of hand-drawn as-builts.

   - **partly**
   - Where: Package format `contracts/package-schema/v0.1/`; export draft `tools/plangen_export/`. Plan gen reading it is Utsav's side.
   - Tested: `tools/validator`, `tools/plangen_export/test_*.py`.

3. > Today we pay an engineer about $800 per site visit to measure, then draw as-builts by hand.

   - **not ours**
   - Where: Business context. No code.

4. > With the app, the engineer pulls the project from ProStruct Design Hub, gets a checklist from Fable of exactly what to capture, walks the site recording video, photos and a LiDAR scan, and uploads.

   - **built** · **NEEDS DEVICE TEST**
   - Where: Project list `ios/App/Screens/ProjectListScreen.swift`; checklist `server/src/checklist/`; capture `ios/App/Capture*`; upload `CK/CaptureCore/UploadQueue.swift`.
   - Tested: Server `server/test/*.test.ts`; Swift `CaptureCoreTests`, `ChecklistTests`.

5. > Plan gen reads that package to learn the existing conditions.

   - **not ours**
   - Where: Plan gen (psdraft) is Utsav's. Our side: `docs/PLANGEN_HANDOFF_PROPOSAL.md`, `tools/plangen_export/`.
   - Tested: `make test-tools`.

6. > Goal: a site visit with no as-built drafting, and a capture complete enough that plan gen never needs a second visit.

   - **partly** · **NEEDS DEVICE TEST**
   - Where: Goal. Draft sheets stopgap `tools/sheets/`. Proven only by the acceptance tests below.

## Your role

7. > You own the capture app end to end: build it, test it on real sites, and deliver capture packages that AI plan gen can read.

   - **partly** · **NEEDS DEVICE TEST**
   - Where: Build: done. Testing on real sites and delivering packages plan gen reads: not yet.

8. > iOS app: design, build and ship the iPad app (Swift, native).

   - **partly** · **NEEDS DEVICE TEST**
   - Where: Native Swift app `ios/App`, `ios/Packages/CaptureKit`. Ship: TestFlight via Expo (`eas.json`, `docs/EXPO.md`).
   - Tested: `ios-build` CI.

9. > Design Hub and Fable checklist: pull each project from Design Hub and have Fable list what to capture on site.

   - **built**
   - Where: Hub read-only `server/src/hub/`; Fable `server/src/checklist/fable.ts`, `index.ts`, `projectFiles.ts`.
   - Tested: `server/test/hub*.test.ts`, `checklist-*.test.ts`.

10. > Field testing: ride along on site visits, or run them yourself, until engineers can capture without help.

   - **not done** · **NEEDS DEVICE TEST**
   - Where: Field work by people. Prepared: `docs/DEVICE_TEST.md`, `docs/FIELD_STUDY.md`.

11. > Upload and storage: packages reach cloud storage complete, with nothing lost when the signal is bad.

   - **built** · **NEEDS DEVICE TEST**
   - Where: Signed PUT per file + resumable chunks: `server/src/visits/`, `CK/CaptureCore/UploadQueue.swift`, `Resumable.swift`, `ios/App/Platform/Background*Transport.swift`.
   - Tested: `server/test/visits.test.ts`, `resumable.test.ts`; Swift `UploadQueueTests`, `ResumableUploadTests`, `DeviceUploadTests`.

12. > Handoff to plan gen: agree the package format with Utsav and confirm plan gen reads it.

   - **partly**
   - Where: Proposal `docs/PLANGEN_HANDOFF_PROPOSAL.md`, `docs/PACKAGE_SCHEMA.md`, `tools/plangen_export/`. Utsav has not confirmed yet (Q-EXP-1..8).
   - Tested: `make test-tools`.

13. > Feedback loop: track what plan gen gets wrong from each capture, and fix the capture steps or checklist that caused it.

   - **not done**
   - Where: No tracking of plan gen errors yet (needs plan gen output). Wall accuracy tool `tools/accuracy/compare.py` helps.
   - Tested: `tools/accuracy/test_*.py`.

14. > Works with: me (priorities, sign-off), Utsav (plan gen and what it needs from a site), and the engineers who do site visits (field feedback).

   - **not ours**
   - Where: Who works with whom.

15. > Done means: an engineer captures a real site alone in one visit, plan gen produces existing-conditions sheets from it, and an EOR accepts them without a return visit.

   - **not done** · **NEEDS DEVICE TEST**
   - Where: The real-site proof. Needs the device test, plan gen and an EOR.

## Site checklist from Design Hub

16. > Before each visit, the app pulls the project from ProStruct Design Hub, and Fable reads it to list exactly what the engineer must capture on site.

   - **built**
   - Where: Project pull `server/src/routes/projects.ts`; Fable reads scope, client notes (when Hub sends them, H-7), drawings and photos: `server/src/checklist/projectFiles.ts`.
   - Tested: `server/test/checklist-fable-files.test.ts`.

17. > Pick the project: the project list comes from Design Hub.

   - **built** · **NEEDS DEVICE TEST**
   - Where: `GET /v1/projects` (`server/src/routes/projects.ts`, Hub `projects_v2`); app `ios/App/Screens/ProjectListScreen.swift`.
   - Tested: `server/test/hub.test.ts`, `hub-cp.test.ts`.

18. > Pull the project: the app pulls the files and info: scope of work, address, client notes, existing drawings or permits, client photos, and any plan gen drafts.

   - **partly** · **NEEDS DEVICE TEST**
   - Where: Scope, address, files (plans, existing drawings, permits, client photos): `server/src/hub/map.ts`, `CK/VisitFlow/ProjectCache.swift`. Client notes: Hub does not send them yet (request H-7, our server is ready). Plan gen drafts: kind exists, no Hub classification maps to it yet.
   - Tested: `server/test/hub.test.ts`, `checklist-fable-files.test.ts` (client notes fixture); Swift `VisitFlowTests`.

19. > Fable writes the site checklist: Fable reads the project and returns what to capture, where, how (scan, photo, measurement or note) and why plan gen needs it.

   - **built**
   - Where: `server/src/checklist/prompt.md`, `fable.ts`, schema `contracts/checklist-output.schema.json`. Fable names the drawing label and sheet in where/why.
   - Tested: `server/test/checklist-fable.test.ts`, `checklist-fable-files.test.ts`.

20. > Example: "Attic over the kitchen: photo of the ceiling joists, size and spacing. Needed for the new beam's load path."

   - **built**
   - Where: Same shape as the example: `server/test/checklist-fable-fake.ts` (valid output).
   - Tested: `checklist-fable.test.ts`.

21. > Required or nice to have: each item is marked.

   - **built**
   - Where: `required` on every item: `server/src/checklist/merge.ts`, `CK/Checklist/ChecklistMerge.swift`.
   - Tested: Swift `ChecklistMergeTests`; server `checklist-provider.test.ts`.

22. > Fable's items add to the standard job-type checklist; they never replace it.

   - **built**
   - Where: Merge never removes a standard item: `server/src/checklist/merge.ts`, `ChecklistMerge.swift`.
   - Tested: `checklist-provider.test.ts`; Swift `ChecklistMergeTests`.

23. > Download before leaving: the files and checklist go to the iPad before the visit, so they work offline.

   - **built** · **NEEDS DEVICE TEST**
   - Where: `CK/VisitFlow/ProjectCache.swift`, `ProjectAutoSync.swift` (downloads by themselves on Wi-Fi).
   - Tested: Swift `VisitFlowTests` (cache, auto sync).

24. > The engineer can open the project drawings on site.

   - **built** · **NEEDS DEVICE TEST**
   - Where: `ios/App/Screens/DrawingViewer.swift`, pins `DrawingPinViews.swift`.
   - Tested: Compiles on `ios-build`; pins: Swift `DrawingPinModelTests`, validator `test_drawing_pins.py`.

25. > Capture against it: each checklist item links to its captures.

   - **built** · **NEEDS DEVICE TEST**
   - Where: Evidence links: `CK/VisitFlow/ItemEvidence.swift`, `CK/FloorPlan/EvidenceRules.swift`.
   - Tested: Swift `VisitFlowTests`, `FloorPlanTests`.

26. > The review screen blocks finishing while a required item is missing.

   - **built** · **NEEDS DEVICE TEST**
   - Where: `CK/Checklist/ReviewGate.swift`, `CK/VisitFlow/Review.swift`.
   - Tested: Swift `ReviewGateTests`.

27. > Link back: after upload, the package links to its Design Hub project.

   - **partly**
   - Where: Our side ready: per visit Hub project id, visit type, status, package link at `GET /v1/hub/site-visits` (`server/src/routes/hubLink.ts`); `hub_project_link` in the manifest. The Hub side needs its owner (H-5, `docs/HANDOFF.md` §3.1).
   - Tested: `server/test/hub-link.test.ts`.

28. > The Fable call runs on a server, never on the iPad.

   - **built**
   - Where: Server only: `server/src/checklist/fable.ts` (Bedrock). The app has no AI key.
   - Tested: `checklist-fable.test.ts`.

29. > It returns structured JSON with a versioned schema.

   - **built**
   - Where: `contracts/checklist-output.schema.json` (`schema_version` "1"), checked in `server/src/checklist/schema.ts`.
   - Tested: `checklist-fable.test.ts`.

30. > You own the call; Utsav reviews the prompt and what it asks for.

   - **partly**
   - Where: Prompt `server/src/checklist/prompt.md`. Utsav's review: not done yet.

## Field workflow

31. > Before the visit: pick the project, pulled from Design Hub.

   - **built** · **NEEDS DEVICE TEST**
   - Where: As sentence 16.
   - Tested: As 16.

32. > The app downloads the project files and the Fable site checklist, on top of the standard checklist for the job type (ADU, garage conversion, addition or remodel).

   - **built** · **NEEDS DEVICE TEST**
   - Where: Standard lists `shared/checklists/`, merged with Fable and plan gen questions. Job types: ADU, garage conversion, addition, remodel.
   - Tested: Swift `StandardChecklistsTests`; `make test-contracts` (sync check).

33. > Arrive: the app records GPS, date and time.

   - **built** · **NEEDS DEVICE TEST**
   - Where: Arrival GPS and time: `CK/VisitFlow/VisitStart.swift`, `ios/App/Screens/DeviceServices.swift`.
   - Tested: Swift `VisitFlowTests`.

34. > Take a street-front photo and a photo of the address number.

   - **built** · **NEEDS DEVICE TEST**
   - Where: Arrive step items: `CK/VisitFlow/Steps.swift`, standard list.
   - Tested: Swift `VisitFlowTests`, `StandardChecklistsTests`.

35. > Exterior walk: walk the outside with a LiDAR scan running: each wall face, the roofline, yard and setbacks, and the planned work area.

   - **built** · **NEEDS DEVICE TEST**
   - Where: v2 mesh scan, card Outside of the house: `ios/App/Capture3D/MeshScanScreen.swift`, `MeshScanAdapter.swift`, `CK/Capture3D/`. On by default in Debug builds only (D-SPEC-2).
   - Tested: Swift `Capture3DTests`.

36. > Interior, room by room: scan each room, name it from a pick list, and see the walls, doors and windows found.

   - **built** · **NEEDS DEVICE TEST**
   - Where: RoomPlan: `ios/App/Capture/RoomScanScreen.swift`, `RoomPlanAdapter.swift`; names `CK/VisitFlow/Forms/FloorplanForms.swift`; result `ScanResultScreen.swift`.
   - Tested: Swift `FloorPlanTests`.

37. > Structure and systems: guided photos of what plan gen can't infer: foundation, attic framing, beam and post sizes, electrical panel and label, water heater, gas meter, visible damage or cracks.

   - **built** · **NEEDS DEVICE TEST**
   - Where: Structure, Utilities forms and guided photos: `CK/VisitFlow/Forms/`, `ios/App/Capture/PhotoCaptureView.swift`.
   - Tested: Swift `VisitFlowTests`, `StandardChecklistsTests`.

38. > Voice notes: hold a button and talk ("joists are 2x8 at 16 inches").

   - **built** · **NEEDS DEVICE TEST**
   - Where: Hold to talk; a short tap also starts and stops (D-SPEC-1): `ios/App/Capture/VoiceNoteButton.swift`, `CK/VisitFlow/VoiceNotePress.swift`.
   - Tested: Swift `VoiceNotePressTests`.

39. > Each note is tied to the room and the active photo or scan.

   - **built** · **NEEDS DEVICE TEST**
   - Where: Room and the photo just taken (`NoteTie`); scan through the note's scan pose (v2).
   - Tested: Swift `VoiceNotePressTests`, `V2RecordsTests`.

40. > Measurements to confirm: tape-measure 2 or 3 key spans and type them in, to check the LiDAR scale.

   - **built** · **NEEDS DEVICE TEST**
   - Where: Tape checks: `CK/FloorPlan/MeasurementEntry.swift`, `ScaleCheck.swift`.
   - Tested: Swift `MeasurementEntryTests`, `ScaleCheckTests`.

41. > Review before leaving: the checklist shows each item as done or missing.

   - **built** · **NEEDS DEVICE TEST**
   - Where: `CK/VisitFlow/Review.swift`, `CK/Checklist/ReviewGate.swift`.
   - Tested: Swift `ReviewGateTests`.

42. > The engineer can't finish while required items are missing, unless they give a reason ("no attic access").

   - **built** · **NEEDS DEVICE TEST**
   - Where: Close with a reason: `CK/Checklist/ReviewGate.swift`.
   - Tested: Swift `ReviewGateTests`; validator checks reasons.

43. > Upload: on site, or later on Wi-Fi, with progress shown until the whole package lands.

   - **built** · **NEEDS DEVICE TEST**
   - Where: `CK/VisitFlow/UploadStatus.swift`, `UploadCoordinator.swift`, `CK/CaptureCore/UploadQueue.swift`.
   - Tested: Swift `UploadQueueTests`, `WiFiRuleTests`.

## Capture requirements

44. > LiDAR room scan: walls, doors, windows, openings and ceiling height per room.

   - **built** · **NEEDS DEVICE TEST**
   - Where: RoomPlan walls, doors, windows, openings, ceiling height: `CK/FloorPlan/ScannedRoom.swift`.
   - Tested: Swift `FloorPlanTests`.

45. > Floor plan per room, stitched into one plan.

   - **built** · **NEEDS DEVICE TEST**
   - Where: `CK/FloorPlan/FloorPlanMerger.swift`, `FloorAlignment.swift`.
   - Tested: Swift `FloorPlanMergerTests`, `FloorAlignmentTests`.

46. > Wall lengths within 1 inch, or 2% on long walls.

   - **partly** · **NEEDS DEVICE TEST**
   - Where: Checked against tape spans (`ScaleCheck.swift`) and by `tools/accuracy/compare.py`. The accuracy itself is not proven.
   - Tested: Swift `ScaleCheckTests`; `tools/accuracy`.

47. > LiDAR mesh / point cloud: exterior, attic, crawlspace and odd shapes.

   - **built** · **NEEDS DEVICE TEST**
   - Where: v2 mesh: exterior, attic, crawl space, other area: `ios/App/Capture3D/MeshScanScreen.swift`.
   - Tested: Swift `MeshPolicyTests`.

48. > Real-world scale, exported as USDZ plus PLY or E57.

   - **partly** · **NEEDS DEVICE TEST**
   - Where: USDZ + PLY (`CK/Capture3D/PlyWriter.swift`). No E57 (see differences).
   - Tested: Swift `PlyWriterTests`.

49. > Photos: full resolution (12 MP+), each tagged with room, checklist item, GPS and camera pose in the scan.

   - **partly** · **NEEDS DEVICE TEST**
   - Where: Room, checklist item, GPS, pose tags: `ios/App/Capture/PhotoCaptureView.swift`, `PhotoMeta`. 12 MP+ is not promised: the real size is recorded.
   - Tested: Swift `CaptureMetaTests`; validator.

50. > Video: 4K, 30 fps, camera pose logged each frame.

   - **built** · **NEEDS DEVICE TEST**
   - Where: v2 video: `ios/App/Capture3D/ARVideoWriter.swift`, `VideoRecorderScreen.swift`, format `CK/Capture3D/VideoFormatChooser.swift`, pose log `PoseLog.swift`. 4K when the device offers it.
   - Tested: Swift `VideoFormatChooserTests`, `PoseLogTests`.

51. > Voice notes: audio plus automatic transcript, tied to room and time.

   - **built** · **NEEDS DEVICE TEST**
   - Where: `ios/App/Capture/VoiceNoteButton.swift` (on-device Speech), `NoteMeta` room and time.
   - Tested: Swift `CaptureMetaTests`.

52. > Typed measurements: number plus unit, tied to the scan wall it measures.

   - **built** · **NEEDS DEVICE TEST**
   - Where: `CK/FloorPlan/MeasurementEntry.swift` (number, unit, wall id).
   - Tested: Swift `MeasurementEntryTests`.

53. > Metadata: project ID, engineer, address, GPS, start and end time, device and app version.

   - **built**
   - Where: Manifest: `CK/CaptureCore/PackageAssembler.swift`, schema `contracts/package-schema/v0.1/manifest.schema.json`.
   - Tested: Swift `PackageAssemblerTests`; `tools/validator`.

54. > Keep originals (no heavy compression), record every item's position in the shared scan frame, and never mix captures between projects.

   - **partly** · **NEEDS DEVICE TEST**
   - Where: Originals kept; one shared scan frame for v2 records (`CK/Capture3D/SharedFrame.swift`, `ScanFrameRegistry.swift`); visits tied to one project (server refuses others). Frame positions for v1 records only where a scan exists.
   - Tested: Swift `SharedFrameTests`, `ScanFrameRegistryTests`; server `visits.test.ts`.

## Offline mode

55. > The app works fully offline.

   - **built** · **NEEDS DEVICE TEST**
   - Where: Offline first design: `docs/OFFLINE_AND_UPLOAD.md`.
   - Tested: Swift `VisitStoreTests`, `DeviceCaptureCrashTests`.

56. > An engineer can finish a whole visit with no signal, and the app uploads later by itself.

   - **built** · **NEEDS DEVICE TEST**
   - Where: Upload queue runs by itself: `CK/CaptureCore/UploadQueue.swift`, `ios/App/Platform/UploadScheduler.swift`.
   - Tested: Swift `UploadQueueTests`.

57. > Before the visit: the project list, Design Hub files and the Fable checklist download ahead of time and stay cached.

   - **built** · **NEEDS DEVICE TEST**
   - Where: `CK/VisitFlow/ProjectCache.swift`, `ProjectAutoSync.swift`; Fable items stored per project on the server.
   - Tested: Swift `VisitFlowTests`; server `checklist-fable-once.test.ts`.

58. > A new project can be started on site from an address and linked later.

   - **built** · **NEEDS DEVICE TEST**
   - Where: Visit without a project number, linked later (`VisitDraft.project.projectNumber` nil, `linkProject`).
   - Tested: Swift `VisitDraftTests`; server refuses upload until linked (`VISIT_NOT_LINKED`).

59. > Every capture works offline: RoomPlan, LiDAR mesh, photos, video, voice notes, on-device transcription, measurements and checklist review.

   - **built** · **NEEDS DEVICE TEST**
   - Where: All capture runs on the device; transcription `requiresOnDeviceRecognition`.

60. > Stays signed in: no connection needed to start or finish a visit.

   - **built** · **NEEDS DEVICE TEST**
   - Where: Stored tokens: `CK/VisitFlow/Auth.swift`, `TokenProvider.swift`, `ios/App/Platform/KeychainTokenStore.swift`.
   - Tested: Swift `VisitFlowTests`.

61. > Saved as taken: each capture goes to disk immediately and survives a crash or dead battery.

   - **built** · **NEEDS DEVICE TEST**
   - Where: Journal with fsync and rename: `CK/CaptureCore/VisitStore.swift`.
   - Tested: Swift `VisitStoreTests`, `ReviewCrashSafetyTests`.

62. > Finished visits wait in an upload queue.

   - **built** · **NEEDS DEVICE TEST**
   - Where: `CK/CaptureCore/UploadQueue.swift`.
   - Tested: Swift `UploadQueueTests`.

63. > Upload by itself: starts when a connection returns, resumes after interruptions, checks every file.

   - **built** · **NEEDS DEVICE TEST**
   - Where: Resume and SHA-256/MD5 checks: `UploadQueue.swift`, `Resumable.swift`; server verify `server/src/visits/service.ts`.
   - Tested: Swift `UploadQueueTests`, `ResumableUploadTests`; server `visits.test.ts`.

64. > Video waits for Wi-Fi by default.

   - **built** · **NEEDS DEVICE TEST**
   - Where: `CK/CaptureCore/TransportPolicy.swift` (v2; with the switch off nothing waits).
   - Tested: Swift `WiFiRuleTests`.

65. > Clear status: each visit shows Saved on iPad, Uploading (with percent) or Uploaded.

   - **built** · **NEEDS DEVICE TEST**
   - Where: `CK/VisitFlow/UploadStatus.swift`.
   - Tested: Swift `VisitFlowTests`.

66. > Never lose a copy: the iPad keeps a visit until the server confirms every file, and frees space only after that, with the engineer's OK.

   - **built** · **NEEDS DEVICE TEST**
   - Where: Kept until the server confirms; delete with OK: `CK/VisitFlow/StorageAdvice.swift`, `CK/CaptureCore/StorageGuard.swift`.
   - Tested: Swift `StorageGuardTests`.

67. > It warns before storage runs low.

   - **built** · **NEEDS DEVICE TEST**
   - Where: `CK/CaptureCore/StorageGuard.swift` (STORAGE_LOW, STORAGE_CRITICAL).
   - Tested: Swift `StorageGuardTests`.

## Output and handoff to AI plan gen

68. > One capture package per visit: a folder with a versioned manifest that plan gen reads with no person in between.

   - **built**
   - Where: `manifest.json` written last on the server: `server/src/visits/service.ts`; `format_version`.
   - Tested: Server `visits.test.ts`; `tools/validator`.

69. > Pipeline: Design Hub project and Fable checklist, iPad capture, upload, cloud storage, AI plan gen, draft existing-conditions sheets, India CP, EOR.

   - **partly**
   - Where: Our parts up to cloud storage: built. Plan gen, CP and EOR: not ours. Stopgap draft sheets `tools/sheets/`.
   - Tested: `make test-tools`.

70. > Package contents: manifest.json (project, engineer, address, GPS, times, device, checklist status), floorplan.json and floorplan.usdz, scans/, photos/ (with per-photo JSON), video/ (with pose log), notes/ (audio and transcripts), measurements.json.

   - **built**
   - Where: Package layout: `docs/PACKAGE_SCHEMA.md`, `CK/CaptureCore/PackageAssembler.swift`, samples `samples/packages/` (made up).
   - Tested: Validator on every sample (`make test-validator`); Swift `AllSamplesCheckerTests`.

71. > Plan gen needs: a dimensioned floor plan with ceiling heights, door and window sizes and locations, framing, foundation and roof details where the work is, site context (setbacks, yard, slope, nearby structures), and a list of what was missed and why.

   - **partly** · **NEEDS DEVICE TEST**
   - Where: Captured fields cover these; framing on the plan `framing_plan.json`; missed items with reasons in `checklist.json`. Whether plan gen gets all it needs: not proven.
   - Tested: `tools/validator`, `tools/plangen_export`.

72. > You and Utsav agree the schema before the first field test; any change bumps the version.

   - **partly**
   - Where: Schema versioned (`format_version`, `contracts/package-schema/`). Utsav's agreement: still open.
   - Tested: `make test-contracts`.

## Technical approach

73. > Native Swift on Apple frameworks, LiDAR iPad Pro only, offline first.

   - **partly** · **NEEDS DEVICE TEST**
   - Where: Native Swift, offline first. iPhone Pro allowed too (see differences).
   - Tested: `ios-build` CI.

74. > Room floor plans: RoomPlan (multi-room capture and merge).

   - **built** · **NEEDS DEVICE TEST**
   - Where: `ios/App/Capture/RoomPlanAdapter.swift`, merge `CK/FloorPlan/FloorPlanMerger.swift`.
   - Tested: Swift `FloorPlanMergerTests`.

75. > Everything else in 3D: ARKit scene reconstruction (mesh and scene depth).

   - **built** · **NEEDS DEVICE TEST**
   - Where: v2: `ios/App/Capture3D/MeshScanAdapter.swift`, `ARSessionHub.swift`.
   - Tested: Swift `Capture3DTests`.

76. > Photos with position: ARKit high-resolution frame capture.

   - **partly** · **NEEDS DEVICE TEST**
   - Where: During a scan: pose from the AR frame. Outside a scan: the normal camera with pose from the AR session when one runs.
   - Tested: Swift `V2RecordsTests`.

77. > Video with position: ARKit frames written with AVAssetWriter, so a second camera session doesn't fight ARKit.

   - **built** · **NEEDS DEVICE TEST**
   - Where: `ios/App/Capture3D/ARVideoWriter.swift`.
   - Tested: Swift `VideoPolicyTests`.

78. > Voice notes: AVAudioRecorder plus the on-device Speech framework.

   - **built** · **NEEDS DEVICE TEST**
   - Where: `ios/App/Capture/VoiceNoteButton.swift`.

79. > Local storage: app container files plus a small local database, resumable after a crash.

   - **partly** · **NEEDS DEVICE TEST**
   - Where: Files plus a journal (`CK/CaptureCore/VisitStore.swift`), no database. Resumes after a crash.
   - Tested: Swift `VisitStoreTests`.

80. > Upload: background URLSession, multipart, pre-signed URLs, checksums.

   - **partly** · **NEEDS DEVICE TEST**
   - Where: Background URLSession, pre-signed URLs, checksums. One signed PUT per file and resumable chunks, not multipart (see differences).
   - Tested: Swift `UploadQueueTests`; server `visits.test.ts`, `resumable.test.ts`.

81. > Distribution: TestFlight first, then a private App Store app.

   - **partly**
   - Where: TestFlight through Expo (`eas.json`, `docs/EXPO.md`). Private App Store: later.

82. > Test on the exact iPad model engineers will carry.

   - **not done** · **NEEDS DEVICE TEST**
   - Where: Needs the engineers' device.

83. > Plan a spare iPad and battery pack per engineer.

   - **not ours**
   - Where: Purchasing.

84. > Target: a typical 1,500 sq ft house plus yard captured in under 45 minutes.

   - **not done** · **NEEDS DEVICE TEST**
   - Where: Timed field test.

## Non-goals

85. > No drawing or CAD in the app; plan gen makes the sheets.

   - **built**
   - Where: No drawing in the app. The server-side draft sheets tool is a stopgap (see differences).

86. > No AI analysis on the iPad beyond what RoomPlan does.

   - **built**
   - Where: No AI on the device; Fable runs on the server.

87. > No Android, iPhone or web capture.

   - **partly**
   - Where: No Android or web. iPhone Pro is allowed (see differences).

88. > No client-facing features.

   - **built**
   - Where: Engineer app only.

89. > No scan editing on site beyond renaming rooms and redoing a scan.

   - **built** · **NEEDS DEVICE TEST**
   - Where: Rename rooms and rescan only (plus placing framing on the plan).
   - Tested: Swift `FixR3RescanCheckTests`.

## Acceptance

90. > Accuracy: on 3 sites with existing as-builts, at least 95% of scanned walls within 1 inch (or 2%).

   - **not done** · **NEEDS DEVICE TEST**
   - Where: Tool ready: `tools/accuracy/compare.py`.
   - Tested: `tools/accuracy/test_*.py`.

91. > Completeness: on 5 real visits, plan gen gets everything it needs with no second visit.

   - **not done** · **NEEDS DEVICE TEST**
   - Where: Needs real visits and plan gen.

92. > Checklist catches it: on the 5 pilot jobs, plan gen needs nothing from site that the Fable checklist missed.

   - **not done** · **NEEDS DEVICE TEST**
   - Where: Needs the pilot jobs.

93. > Engineer alone: an engineer who didn't build the app captures a typical house from the checklist alone in under 45 minutes.

   - **not done** · **NEEDS DEVICE TEST**
   - Where: Needs a timed field test.

94. > No data loss: force-quit, run the battery down, and capture a full visit in airplane mode.

   - **partly** · **NEEDS DEVICE TEST**
   - Where: Built for it (journal, queue). Not run on a device.
   - Tested: Swift `DeviceCaptureCrashTests`, `ReviewCrashSafetyTests`.

95. > Every capture survives and uploads later.

   - **partly** · **NEEDS DEVICE TEST**
   - Where: As 93.
   - Tested: As 93.

96. > Plan gen reads it: 5 packages load by the manifest alone, no hand fixes.

   - **partly**
   - Where: Validator `tools/validator/validate_package.py` loads by the manifest alone; plan gen not confirmed.
   - Tested: `make test-validator`.

97. > EOR accepts: existing-conditions sheets from capture packages signed off on at least 3 jobs.

   - **not done**
   - Where: Needs an EOR.

98. > Cost: cost per visit well under $400 instead of $800 today.

   - **not ours**
   - Where: Business result; Fable cost note in `docs/CHECKLIST.md` §4a.

## Differences from the spec

- **iPhone allowed.** The spec says iPad Pro only ("No Android, iPhone or web capture"). Aakash's later message
  mentions iPhone Pro, so iPhone Pro models with LiDAR are allowed too (dev builds on an iPhone 14 Pro Max).
- **Draft sheets on the server side (stopgap).** The spec says plan gen makes the sheets and the app draws nothing.
  The app still draws nothing. `tools/sheets/make_sheets.py` draws draft existing-conditions sheets from a package
  until plan gen reads packages. Marked draft, not for construction.
- **Visit types and extra job types.** The spec has one kind of visit and four job types. We added visit types
  (Everything, Structure only, Check existing drawings) and Hub project types from past project data (decks,
  retaining walls and others are listed as "not set up"). More job types are on a separate branch
  (`claude/site-capture-job-types`), not merged here.
- **Upload without multipart.** The spec says multipart. We send one signed PUT per file (with its MD5 checked by
  the bucket) and resumable chunked uploads for big files (video, mesh). Same goals: pre-signed URLs, checksums,
  resume after interruptions.
- **PLY, no E57.** The spec says "USDZ plus PLY or E57". We write USDZ and PLY. E57 is not written.
- **Voice notes: tap kept.** Hold to talk is the main way, as the spec says; a short tap also starts and stops
  (D-SPEC-1).
- **3D scans and video behind a switch.** On by default in Debug and preview builds, off in Release until the v2
  phone tests pass (D-SPEC-2).
- **Client notes and link back wait for the Hub owner.** Our server is ready for both (Hub requests H-7 and H-5 in
  `docs/HANDOFF.md`).
