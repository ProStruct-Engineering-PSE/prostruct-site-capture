# Test plan

Kinds: **U** unit test on Linux (`make test`) · **I** integration test on Linux (server + fakes, app core +
validator) · **B** macOS CI build · **D** device test by Talha (`NEEDS DEVICE TEST`) · **F** field test · **M** manual
review. Test names are file paths or test IDs; "planned" until the task lands.

## 1. Spec requirements

| Requirement | Test | Kind |
|---|---|---|
| Project list from Hub | `server/test/hub.test.ts` (fake Hub), T-03 | I, D |
| Pull files and info; client fields stripped | `server/test/hub.test.ts` "strips client fields" | I |
| Fable checklist on server, versioned JSON | `server/test/checklist.fable.test.ts` schema + version | I |
| Required vs nice to have; Fable adds, never replaces | `ChecklistMergeTests.testNeverRemovesStandard` | U |
| Download before leaving, works offline | T-04 (airplane mode after download) | D |
| Drawings open on site | T-05 | D |
| Item links to captures; review blocks missing required | `ReviewGateTests` | U |
| Link back to Hub project | validator `hub_project_link` check | U |
| Job types ADU, garage, addition, remodel | `StandardListTests.testEveryJobTypeHasList` | U |
| Arrive: GPS, date, time, 2 photos | `StandardListTests` (ARR-1..3), T-06 | U, D |
| Room scans named from pick list, walls/doors/windows shown | T-07 | D |
| Guided structure photos | T-08 | D |
| Voice notes tied to room and photo | `NoteRecordTests`, T-09 | U, D |
| 2-3 tape measurements check scale | `ScaleCheckTests` | U |
| Review with reasons | `ReviewGateTests.testReasonClosesRequired` | U |
| Upload with progress | `UploadQueueTests.testProgress`, T-10 | U, D |
| Wall lengths within 1 in or 2% | acceptance A-1 | F |
| Photos full resolution, tagged | `PhotoRecordTests`, T-08 (check `width_px`) | U, D |
| Typed measurement tied to wall | `MeasurementTests` | U |
| Metadata (project, engineer, address, GPS, times, device, app) | validator manifest schema | U |
| Never mix captures between projects | `VisitStoreTests.testFilesStayInVisitFolder`; validator checks project number in every file | U |
| Fully offline; stays signed in | `SessionTests.testOfflineStartFinish`, T-04 | U, D |
| Saved as taken; survives crash | `JournalTests.testTornWrite`, `RecoveryTests`, T-11 | U, D |
| Upload by itself, resume, check every file | `UploadQueueTests` (drop, resume, md5), T-10 | U, D |
| Status: Saved / Uploading % / Uploaded | `VisitStatusTests` | U |
| Keep until server confirms; free space with OK; low storage warning | `StorageGuardTests`, `DeletionRuleTests` | U |
| Versioned manifest read with no person | validator on samples; acceptance A-6 | U, F |
| List of what was missed and why | validator `checklist.json` reasons | U |

## 2. Plan gen requirements

| Requirement | Test | Kind |
|---|---|---|
| Units in field names, decimal ft/in | JSON schema (field name pattern) + `UnitsTests` | U |
| App shows feet-inches | `UnitsTests.testFeetInchesFormat` | U |
| Walls: points, type ID, thickness, height, side | schema + `FloorPlanMergeTests` | U |
| Wall status existing/to_be_removed with source; never new | validator `wall_status` | U |
| Wall types measured once, applied per type, null + reason when unsure | `WallTypeTests`; validator | U |
| Bearing only if confirmed | validator (null needs reason) | U |
| Openings: kind, wall, offset, width, height, sill | schema | U |
| Floors: ceiling height, depth, level, roof slope | schema | U |
| Members with actual sizes, spacing, span, direction, species/grade, condition | schema; `MemberFormTests` | U |
| Foundation values | schema | U |
| Sheathing, hold-downs, straps | schema | U |
| Chimneys; roofing (tile) | schema | U |
| Ground slope; property lines + identified_by; structures within 10 ft | schema; validator requires `identified_by` | U |
| Utilities name the wall | validator `utility_wall` | U |
| One origin per building, axes stated, 2+ tape checks | validator `building_axes`, `tape_checks_min2` | U |
| Evidence on every value; null needs reason; never a guess | validator `null_reasons` | U |
| `method_by_field` only lists differing fields | validator | U |
| direction x / y / degrees; `north_angle_deg` | schema | U |
| Site questions: only "site visit", all required, null + reason, photo_required, assumed_now hidden then compared, unknown type → text, never dropped | `SiteQuestionTests`, `QuestionFormModelTests` | U |
| Return project number, key, exact text, question_set_id | `SiteAnswersWriterTests`; validator vs questions file | U |
| Works with no questions | `ChecklistMergeTests.testNoQuestions` | U |
| One site_answers.json, listed in manifest | validator | U |
| Same value in answer and main JSON, else fail | validator `answer_element_mismatch` (+ broken sample) | U |
| Storage path; manifest last; never changed | `server/test/finalize.test.ts` (generation-match), `UploadQueueTests.testManifestLast` | I, U |
| Correction: new package, `replaces`, carried who/when kept | `CorrectionTests`; correction sample passes validator | U |
| Manifest fields; sizes and checksums | validator | U |
| No client names, phones, emails | validator PII scan; `ScrubberTests` | U |
| format_version check on questions/answers | `SiteQuestionTests.testRejectsUnknownMajor` | U |
| Round 3 optional values: left out when not recorded, null needs a reason, older packages stay valid | `Round3FieldsTests`; validator `OldPackagesStayValid`, `test_optional_field_present_and_null_needs_a_reason` | U |
| Round 3 values in the forms: a value or "can't check" + reason; items done only from real values; one card each | `Round3FormTests` | U |
| Concrete strength only with the record it came from | `Round3FormTests.testConcreteStrengthOnlyWithTheRecordItCameFrom`; validator `test_concrete_strength_needs_its_record` | U |
| Plan generator field paths (`plangen_map`): real fields, known paths only, never shown to the engineer | `PlanGenMapTests`; `server/test/checklist-standard.test.ts` | U |
| Round 3 form fields on a device (NEEDS DEVICE TEST) | `docs/DEVICE_TEST.md` N3-1 to N3-10 | D |

## 3. Acceptance (spec)

| # | Item | Test | Kind |
|---|---|---|---|
| A-1 | 95% of walls within 1 in (2%) on 3 sites with as-builts | `tools/accuracy/compare.py <package> <as-built CSV>` (tested by `tools/accuracy/test_compare.py`); field runs in phase 8 | F |
| A-2 | 5 visits, plan gen needs nothing more | psdraft question list after import is empty of WHO_SITE items | F |
| A-3 | Checklist catches it on 5 pilots | Same, per item source | F |
| A-4 | Engineer alone < 45 min | Visit `started_at`→`ended_at` in manifests | F |
| A-5 | No data loss: force-quit, battery dead, airplane mode | T-11, T-12 | D, F |
| A-6 | 5 packages load by manifest alone | Utsav's reader + our validator | F |
| A-7 | EOR signs off on 3 jobs | Aakash | F |
| A-8 | Cost per visit well under $400 | Engineer time + Fable cost log + storage; Aakash | F |

## 3a. Visit modes (round 3, Part B)

| Requirement | Test | Kind |
|---|---|---|
| Mode chosen at start, default suggested from the job type | `VisitModeTests.testSuggestionFromTheJobType`, `VisitModeStepTests.testPickerChoices`, `VisitModeFlowTests.testStartStoresTheModeAndScopesTheChecklist` | U |
| One rule says what each mode makes optional; plan gen, Fable and job-type extras never | `VisitModeTests` (rule), `VisitModeStepTests.testJobTypeExtrasPlanGenAndStructureStayRequiredInEveryMode`, `...testOptionalStepsAgreeWithTheItemRuleForEveryJobType` | U |
| Step list, "x of y steps", Next, cards and "what's left" follow the mode | `VisitModeStepTests.testStepsForEachMode`, `testAStepCanExistInOneModeOnly` (the hook for Part C's step), `testNextAndPositionFollowTheMode`, `testProgressAndHeadlineCountOnlyWhatTheModeNeeds`, `testCardsTheModeDroppedSitUnderOneHeader` | U |
| Review: "Still to do" from the mode's required set; one line "Not needed for this visit: N items" | `VisitModeStepTests.testReviewCountsAndTheNotNeededLine` | U |
| Structure only, no room scan: finish, seal, package passes the Python validator; optional items done anyway stay done | `VisitModeFlowTests.testStructureOnlyVisitWithNoScansFinishesSealsAndValidates` | I |
| The same visit as "Everything" is blocked | `VisitModeFlowTests.testTheSameVisitInFullModeIsBlocked` | I |
| Check existing drawings: finish, seal, validator | `VisitModeFlowTests.testVerifyDrawingsVisitWithNoScansFinishesSealsAndValidates` | I |
| Mode survives a crash; old drafts open as full; changing it never deletes data; locked after finishing | `VisitModeTests.testSetVisitModeIsJournaledAndNeverDeletesData`, `testOldDraftWithoutAModeDecodesAsFull`, `VisitModeFlowTests.testChangingTheModeDuringAVisitKeepsEverythingCaptured`, `testModeCannotChangeAfterTheVisitIsFinished` | U, I |
| A correction keeps the original's mode | `VisitModeFlowTests.testCorrectionCarriesTheModeOfTheOriginalAndCanChangeIt` | I |
| Package: `visit_mode` optional (absent = full), unknown mode refused, `mode_scope` rules, summary counts, tape checks | `tools/validator/test_visit_modes.py` (3 modes pass, 11 broken copies fail), `VisitModeStepTests.testPackageCheckerMirrorsTheValidatorsModeRules` | U |
| Plate height (FL-2) stays needed in structure only; the floor form asks only for structure facts | `VisitModeTests.testStructureOnlyKeepsStructureAndDropsRoomsSiteUtilitiesFloors`, `VisitModeFlowTests.testFloorFormInAStructureOnlyVisitAsksOnlyForStructureFacts` | U |
| Site distances with no scanned wall: null wall with a reason, ADU-1/ADU-2 can be done | `VisitModeFlowTests.testSiteDistancesCanBeRecordedWithNoScannedWall`, `test_visit_modes.py` (`test_site_record_without_a_wall_needs_a_reason`, `test_null_wall_with_a_reason_is_fine_in_any_mode_and_asks_for_no_method`) | U |
| Server accepts the optional field and refuses an unknown mode | `server/test/visits.test.ts` (integration uploads the structure-only sample; finalize rejects `visit_mode: "quick_look"`) | I |
| Picker, "Optional for this visit" header, review line on a phone | DEVICE_TEST "Visit type" | D |

## 3b. Framing on the plan (round 3, Part D1)

| Requirement | Test | Kind |
|---|---|---|
| The file's shape; a run holds where, not what (no size, spacing or direction) | `FramingPlanModelTests.testRunHoldsWhereNotWhat`, `PackageRoundTripTests` and `FramingPlanModelTests.testSketchSampleRoundTripsToo` (the samples round-trip), `test_framing_plan.py::SamplesPass` | U |
| Rules: IDs, member exists and matches the kind, shape and point counts, null position needs a reason, method, bearing wall rules, floor/building/room exist | `FramingPlanModelTests.testEveryBrokenRunIsCaught` (25 broken copies), `test_framing_plan.py::BrokenFramingFails` (23 tests) | U |
| Sketch frame: required where a floor has no walls, forbidden where it has; always `estimated`; never mixed | `FramingPlanModelTests.testEveryBrokenSketchIsCaught`, `testFrameFollowsTheFloorsWalls`, `test_framing_plan.py::BrokenSketchFails` | U |
| Old packages (no file) still pass; nothing placed writes no file | `test_old_package_without_the_file_still_passes`, `FramingPlanPackageTests.testNothingPlacedWritesNoFile`, `FramingPlanModelTests.testDraftSavedBeforeFramingExistedStillOpens` | U / I |
| Warnings only: point far outside the walls; line across its member's direction | `test_framing_plan.py::Warnings` | U |
| A touch lands on the same plan point at every zoom; plan y up, screen y down | `FramingPlanTests.testPlanYRunsUpAndScreenYRunsDown`, `testTapLandsWhereTouchedAtEveryZoom` | U (and D) |
| Direction from two taps: degrees counter-clockwise from x, order of taps does not matter, 5 degree snap said on screen, never otherwise | `FramingPlanTests.testDirectionFromTwoTaps`, `testAxisSnapIsFiveDegreesAndIsSaidOutLoud` | U |
| Room outline from walls longer than the room; no outline when walls don't close; tap finds the room and the wall | `FramingPlanTests.testRoomOutlineCutsLongSharedWalls`, `testRoomWithAGapHasNoOutline`, `testCornersThatAlmostMeetStillClose`, `testTapFindsTheRoomAndTheWall` | U |
| What is drawn: arrow along the member's direction, labels like `2x8 @ 16"`, unknown size `size ?` | `FramingPlanTests.testMarksForTheFirstFloor`, `testArrowFollowsTheMembersDirection`, `testLabelsNeverGuessASize` | U |
| Placing: tap a room, drag a line / area, tap a post; stored where drawn; nothing entered twice | `FramingPlacementTests.testTapARoomCopiesItsOutlineAndLinksTheMember`, `testDragLinePointAndRectangleAreStoredWhereDrawn`, `testGestureToPlace`, `testWrongShapeAndBadInputAreRefusedInPlainWords` | U |
| Direction set on the plan is written to the member only | `FramingPlacementTests.testDirectionSetOnThePlanIsWrittenToTheMemberOnly`, `testSameDirectionWritesNothingSoACarriedValueKeepsItsOrigin` | U |
| Bearing wall: "Confirmed bearing on site" marks the wall and adds a run with no geometry; the wall form keeps both in step | `FramingPlacementTests.testConfirmedBearingGoesThroughTheWallAndAddsARunWithNoGeometry`, `testWallFormKeepsThePlanInStep` | U |
| Position unknown with a reason; "mark the rest" only when asked | `FramingPlacementTests.testPositionUnknownIsARunWithAReasonAndIsReplacedByARealPlacement`, `testMarkTheRestNotPlacedOnlyWhenAsked` | U |
| Rescan: points never move; the run is flagged; the engineer chooses the new outline | `FramingPlanTests.testRescanThatMovesAWallFlagsTheRunAndMovesNothing`, `FramingPlacementTests.testUseTheRoomsOutlineNowIsTheEngineersChoice`, `FramingPlanModelTests.testRemovingARoomKeepsThePointsAndAsksForACheck` | U |
| Deleting a member removes its runs; a removed wall takes its bearing run | `FramingPlacementTests.testDeletingAMemberRemovesItsRuns`, `FramingPlanModelTests.testRemovingAMemberRemovesItsRuns`, `testRemovingABearingWallRemovesItsRun` | U |
| Sketch: no scan gives the sketch frame; not offered on a scanned floor; a floor scanned later blocks finishing until the sketch is removed | `FramingPlacementTests.testNoScanMeansSketchFrameAndEstimated`, `testSketchIsNotOfferedOnAScannedFloor`, `testFloorScannedAfterASketchBlocksFinishingUntilTheSketchIsRemoved` | U |
| Card on Structure is optional and never counted; review line "Framing not placed on the plan: N" never blocks | `FramingPlacementTests.testCardOnTheStructureStepIsOptionalAndCountsPlacedMembers`, `testReviewSaysWhatIsNotPlacedAndNeverBlocksOnIt` | U |
| Journaled (survives a crash), carried into a correction, written to the package, passes the Python validator | `FramingPlanPackageTests` (6 tests), `FramingPlanModelTests.testChangesAreJournaledAndApplied` | I |
| Server stores the optional file like any other | `server/test/visits.test.ts` (integration upload of the sample packages) | I |
| Log events carry IDs and words only, never positions | `FramingPlacementTests.testDragLinePointAndRectangleAreStoredWhereDrawn`, `testDeletingARunLeavesTheMember` | U |
| Touch accuracy, arrows against the real house, the sketch grid, sheets one at a time | DEVICE_TEST "Framing on the plan" | D |

## 3c. Drawing pins (round 3, Part C)

| Requirement | Test | Kind |
|---|---|---|
| A tap becomes fractions of the page; a tap outside is refused, never moved onto the page; the same place at any zoom | `PinGeometryTests.testTapBecomesFractionsOfThePageFromItsTopLeft`, `testTapOutsideThePageIsRefusedNeverMovedOntoIt`, `testFractionsGoBackToTheSamePointAtAnyZoom` | U |
| PDF page space (origin bottom-left), a box not at 0,0, rotated pages (90, 180, 270), and back | `PinGeometryTests.testPDFPageSpaceStartsAtTheBottomLeft`, `testRotatedPDFPageGivesFractionsOfThePageAsShown`, `testPDFPointRoundTripsForEveryRotation` | U |
| A place outside the page can't be journaled or saved | `DrawingPinClosingTests.testAPinIsOnlyEverOnThePage` | U |
| Pin numbers are stable and never reused | `DrawingPinClosingTests.testNumbersAreStableAndNeverUsedAgain`, `DrawingPinPackageTests.testPinsSurviveAnAppKill` | U, I |
| As drawn: closed with a reason that names the pin, `closed_by_pins`, no value typed; card says "Closed by pin 3" | `DrawingPinClosingTests.testConfirmedPinClosesTheItemWithAReasonThatNamesThePin` | U |
| Can't verify needs a reason | `testCantVerifyNeedsAReasonAndClosesWithIt` | U |
| Different: the item's own form, a normal record, item done by it, the pin's values follow the record | `testDifferentPinSavesANormalRecordAndTheItemIsDoneByIt`, `testWhichTypedFormADifferentPinUses` | U |
| Different with no typed form: a note | `testDifferentWithoutATypedFormIsSaidInWords` | U |
| Evidence beats a pin, both ways | `testEvidenceBeatsAPinAndComesBackWhenTheEvidenceGoes` | U |
| Removing a pin reopens the item unless another pin closes it; editing a pin moves the closure | `testRemovingAPinReopensItsItemUnlessAnotherPinStillClosesIt`, `testEditingAPinMovesItsClosureToTheNewItemOrStatus` | U |
| A hand-written reason is never replaced; "Undo skip" refused on a pin-closed item | `testAReasonTheEngineerGaveIsNeverReplacedByAPin` | U |
| Note pin; photo or a reason on every pin; a deleted photo blocks finishing with the pin named | `testFreeNotePinNeedsANoteAndTouchesNoItem`, `testEveryPinAsksForAPhotoOrWhyThereIsNone` | U |
| Item picker: open items, items with a pin, search; no office questions | `testItemPickerListsOpenItemsAndOnesThatAlreadyHaveAPin` | U |
| The step: third in the mode, never blocks, cards per downloaded drawing, version without the file name | `testDrawingCardsAndTheStep`, `VisitModeStepTests.testStepsForEachMode` | U |
| Logs: IDs and counts only | `testLogsCarryIDsAndCountsOnly` | U |
| Pins survive an app kill (journal replay) | `DrawingPinPackageTests.testPinsSurviveAnAppKill` | I |
| A visit with pins seals, assembles and passes the Python validator; a correction carries the pins | `DrawingPinPackageTests.testVisitWithPinsSealsAssemblesAndPassesTheValidator` | I |
| No pins: no file; old drafts and old packages unchanged | `testVisitWithoutPinsWritesNoPinFile`, `testModelsReadAndWriteTheFileShape`, `test_drawing_pins.py` (`test_packages_without_the_file_still_pass`) | U |
| Package rules, in the validator and mirrored on the device | `tools/validator/test_drawing_pins.py` (sample passes, 48 broken copies fail, wrong shapes never crash it), `DrawingPinPackageTests.testPackageCheckerMirrorsTheValidatorsPinRules` | U |
| Server stores the optional file | `server/test/visits.test.ts` (integration uploads the pinned sample and validates what was stored) | I |
| Plan generator export does not trip over the new file | `tools/plangen_export/test_export.py` (`test_sample_packages_export` runs on every sample) | U |
| A pin lands where tapped: zoomed in and out, page 2 and later, a rotated PDF page, an image; survives an app kill | DEVICE_TEST "Check drawings" | D |
## 3d. Plan generator export and draft sheets (round 3, Parts D2 and E)

Both are Python tools that read a finished package. Nothing of them runs on the phone, so there is no device test.

| Requirement | Test | Kind |
|---|---|---|
| Export: wall transform and its inverse, north unknown, unknown thickness, no walls; answer lines only from `plangen_map`, nulls and conflicts to `not_verified.json`; no private data | `tools/plangen_export/test_export.py` (`WallTests`, `NoWallTests`, `AnswerTests`, `SampleAndCliTests`) | U |
| Export: the stored sample output is what the tool writes today | `make test-tools` (`export.py ... --check`) | U |
| Sheets: floor plan, foundation, framing and not-verified sheets; nulls drawn as `?` with the reason; nothing drawn at a guessed place; sketch runs on their own stamped sheet | `tools/sheets/test_make_sheets.py` (`FloorPlanSheet`, `FoundationSheet`, `FramingSheet`, `StructureOnly`, `NotVerified`, `Robustness`, `Outputs`) | U |
| Sheets: the stored sample output is what the tool writes today | `make test-tools` (`make_sheets.py ... --check` for each folder in `samples/sheets/`) | U |

## 4. Device checks for Talha (iPhone 14 Pro Max first, then the iPad)

T-01 app installs and opens · T-02 sign in (stand-in account) · T-03 project list · T-04 download, then airplane mode,
everything still opens · T-05 drawings viewer · T-06 arrive photos + GPS · T-07 RoomPlan scan of 2 rooms, merged plan
shows both · T-08 photos with tags, full resolution · T-09 voice note + transcript offline · T-10 upload with progress
(to the dev server) · T-11 force-quit during a photo and during upload, then relaunch: nothing lost · T-12 low-battery
shutdown mid-visit, then relaunch: nothing lost.

Linux tests that mirror the device checks as closely as plain Swift allows (they do not replace them; the camera,
LiDAR, microphone, Keychain, airplane mode and background upload still need the device): `testDevice_*` in
`Tests/CaptureCoreTests/DeviceCaptureCrashTests.swift` (T-11/T-12 kills and full disk while saving a photo, voice
note, room scan, starting a visit), `DeviceUploadTests.swift` (T-10/T-11 kills and full disk while saving upload state,
server restarts and outages, duplicate runs) and `Tests/VisitFlowTests/DeviceFlowTests.swift` (T-04 cold start
offline, expired sign-in with visits waiting, duplicate queue and finalize).

## 5. v2

v2 tests (mesh scans, video with pose, shared scan frame, resumable uploads) are planned in `docs/V2_TEST_PLAN.md`;
Talha's v2 device steps are the section "v2 device tests" at the end of `docs/DEVICE_TEST.md` (V-T01..V-T14).
