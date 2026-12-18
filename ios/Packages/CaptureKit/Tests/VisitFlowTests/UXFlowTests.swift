import CaptureModels
import Foundation
import FloorPlan
import XCTest
@testable import VisitFlow

/// The UX fixes in the visit flow (UX-S<n>).
final class UXFlowTests: XCTestCase {
    func startedVisit() throws -> VisitWriter {
        let starter = VisitStarter(cache: ProjectCache(root: tempDir()), checklists: DemoChecklistProvider(),
                                   device: testDevice, standins: [])
        let who = SignedInEngineer(engineer: testEngineer, email: "engineer@example.com", server: .demo,
                                   signedInAt: "2026-12-18T16:00:00Z")
        return try starter.start(origin: .address("100 Example Street (made up)"), jobType: .remodel, signedIn: who,
                                 repository: MemoryVisitRepository(), now: TestClock().now)
    }

    // UX-S5
    func testAVisitStartsWithMainHouseButNothingGuessed() throws {
        let w = try startedVisit()
        let b = try XCTUnwrap(w.draft.floorplan.buildings.first)
        XCTAssertEqual(b.values.name, "Main house")
        XCTAssertEqual(b.values.floorIDs, [.first])
        XCTAssertEqual([b.values.origin, b.values.xAxis, b.values.yAxis], ["", "", ""], "never invented")
        XCTAssertNil(b.values.northAngleDeg)
        try AutoProgress.apply(w)
        XCTAssertNotEqual(w.draft.progress["BLD-1"]?.status, .done, "BLD-1 waits for the origin words")
        let outcome = BasicReviewGate().evaluate(w.draft).addingFloorPlanChecks(w.draft)
        XCTAssertTrue(outcome.blocking.contains("Main house: pick the origin corner and the x and y directions (Building setup)."))
        XCTAssertFalse(outcome.canSeal)

        var f = BuildingForm(editing: b)
        f.fillOriginForTest(); f.northAngleDeg.value = 30
        try FormSaver(writer: w, engineerID: "ENG-0007").save(f, itemIDs: ["BLD-1"])
        XCTAssertEqual(w.draft.floorplan.buildings.count, 1, "edited, not a second building")
        XCTAssertEqual(w.draft.progress["BLD-1"]?.status, .done)
        XCTAssertTrue(BuildingSetup.missingOrigin(w.draft).isEmpty)
    }

    // UX-S1
    func testDeleteAnOpeningAddedByMistake() throws {
        let w = MemoryVisitWriter(sampleDraft())
        let saver = FormSaver(writer: w, engineerID: "ENG-0007")
        var o = OpeningForm(kind: .door, wallID: "W-1")
        o.offsetFt.value = 2; o.widthFt.value = 3; o.heightFt.value = 6.75
        let id = try saver.save(o, itemIDs: ["RM-3"]).id
        XCTAssertEqual(w.draft.progress["RM-3"]?.status, .done)
        XCTAssertNil(Removal.blocker(id, in: w.draft))
        try Removal.remove(id, writer: w)
        XCTAssertTrue(w.draft.floorplan.openings.isEmpty)
        XCTAssertEqual(w.draft.progress["RM-3"]?.captures, [], "no ID left pointing at nothing")
        XCTAssertEqual(w.draft.progress["RM-3"]?.status, .notDone, "the item goes back to not done")
    }

    func testDeletingIsRefusedWhereItWouldBreakSomething() throws {
        let w = MemoryVisitWriter(sampleDraft())
        let saver = FormSaver(writer: w, engineerID: "ENG-0007")
        var wt = WallTypeForm(); wt.thicknessIn.value = 4.5; wt.measuredAtWallID = "W-1"
        wt.studWidthIn = .cantCheck("Studs not visible"); wt.studDepthIn = .cantCheck("Studs not visible")
        wt.studSpacingIn = .cantCheck("Studs not visible")
        let typeID = try saver.save(wt).id
        let wall = try FloorPlan.WallTypes.assign(typeID, to: w.draft.floorplan.walls[0], types: w.draft.floorplan.wallTypes)
        try w.apply(.upsertWall(wall))
        XCTAssertEqual(Removal.blocker(typeID, in: w.draft), "1 wall uses this type. Give it another type first.")
        XCTAssertNotNil(Removal.blocker("W-1", in: w.draft), "walls come from the scan")
        XCTAssertEqual(Removal.blocker("B-1", in: w.draft), "Every visit needs a building. Edit this one instead.")
        XCTAssertThrowsError(try Removal.remove(typeID, writer: w))
        try w.apply(.seal(endedAt: "2026-12-18T18:00:00Z"))
        XCTAssertNotNil(Removal.blocker(typeID, in: w.draft))
    }

    func testDeleteAPhotoShowsWhereItIsUsedFirst() throws {
        let w = MemoryVisitWriter(sampleDraft())
        try w.apply(.addPhoto(photo("IMG_004", items: ["ARR-1"])))
        try AutoProgress.apply(w)
        var y = w.draft.site.yard; y.photos = ["IMG_004"]; try w.apply(.setYard(y))
        let uses = Removal.uses(ofMedia: "IMG_004", in: w.draft)
        XCTAssertEqual(uses, ["Yard", "Checklist: Street-front photo"])
        XCTAssertTrue(Removal.confirmMessage(ofMedia: "IMG_004", in: w.draft).hasPrefix("Photo 4 is used in: Yard"))
        let sink = MemoryEventSink()
        let before = CaptureEvents.sink
        CaptureEvents.sink = sink
        defer { CaptureEvents.sink = before }
        try Removal.removeMedia("IMG_004", writer: w)
        XCTAssertEqual(sink.events.map(\.event), [.captureMediaRemoved])
        XCTAssertEqual(sink.events.first?.fields["kind"], "photo")
        XCTAssertTrue(w.draft.photos.isEmpty)
        XCTAssertTrue(w.draft.site.yard.photos.isEmpty)
        XCTAssertEqual(w.draft.progress["ARR-1"]?.status, .notDone)
    }

    // UX-S4
    func testGPSIsRecordedByItselfAndOnlyRetriedByHand() async throws {
        struct Fix: LocationProviding { let fix: GPSFix?; func currentFix() async -> GPSFix? { fix } }
        let w = MemoryVisitWriter(emptyDraft())
        XCTAssertTrue(ArrivalGPS.shouldRecordAutomatically(w.draft))
        let failed = await ArrivalGPS.record(w, location: Fix(fix: nil))
        XCTAssertFalse(failed)
        XCTAssertNil(w.draft.arrivalGPSNullReason, "a failed try writes nothing: never a guessed position or reason")
        let s = ArrivalGPS.status(w.draft, locating: false, lastTryFailed: true)
        XCTAssertEqual(s, .failed)
        XCTAssertTrue(ArrivalGPS.offersNoGPS(s))
        XCTAssertEqual(ArrivalGPS.retryTitle(s), "Try again")
        let ok = await ArrivalGPS.record(w, location: Fix(fix: GPSFix(lat: 37, lon: -122, accuracyM: 7.6)))
        XCTAssertTrue(ok)
        XCTAssertFalse(ArrivalGPS.shouldRecordAutomatically(w.draft))
        XCTAssertEqual(ArrivalGPS.text(ArrivalGPS.status(w.draft, locating: false, lastTryFailed: false)),
                       "GPS, date and time recorded (accuracy about 8 m).")
        XCTAssertEqual(w.draft.progress["ARR-3"]?.status, .done)
    }

    // UX-S9
    func testNextStepAndHeadline() {
        XCTAssertEqual(VisitStep.arrive.nextButtonTitle, "Next: Building setup →")
        XCTAssertNil(VisitStep.review.next)
        let p = VisitSteps.progress(emptyDraft())
        XCTAssertEqual(p.filter { $0.state == .done }.map(\.step), [.questions], "no office questions: nothing to do")
        XCTAssertEqual(VisitSteps.headline(p), "1 of 10 steps done")
    }

    // UX-S13
    func testStepChecklistShowsOnlyItemsNoFormCovers() {
        let d = emptyDraft()
        let structure = StepItems.uncovered(.structure, in: d).map(\.id)
        XCTAssertFalse(structure.contains("FN-1"), "the foundation form covers it")
        XCTAssertTrue(structure.contains("DM-1"), "damage photos have no form")
        let todo = StepItems.todo(.structure, in: d)
        XCTAssertTrue(todo.contains { $0.itemID == "FN-1" }, "still closable with a reason from Still to do")
        XCTAssertFalse(todo.contains { $0.itemID == "DM-1" }, "listed once, below")
        XCTAssertTrue(StepItems.uncovered(.questions, in: d).isEmpty)
    }

    // UX-S10
    func testReviewListsWhatIsMissingWithItsStep() throws {
        let w = try startedVisit()
        let model = ReviewModel(draft: w.draft, gate: BasicReviewGate())
        let todo = model.todo(in: w.draft)
        XCTAssertFalse(todo.isEmpty)
        XCTAssertTrue(todo.contains { $0.step == .building && $0.message.hasPrefix("Main house: pick the origin") })
        XCTAssertTrue(todo.contains { $0.itemID == "ARR-1" && $0.step == .arrive })
        XCTAssertTrue(todo.allSatisfy { !$0.message.contains("B-1") }, "no internal IDs")
        XCTAssertEqual(Set(todo.map(\.message)).count, todo.count, "each once")
        XCTAssertTrue(model.finished.isEmpty)
    }

    // UX-S6
    func testSetOneTypeOnAllOutsideWallsThenFixExceptions() throws {
        let w = MemoryVisitWriter(sampleDraft())
        var wt = WallTypeForm(); wt.thicknessIn.value = 6.5; wt.measuredAtWallID = "W-1"
        wt.studWidthIn = .cantCheck("Studs not visible"); wt.studDepthIn = .cantCheck("Studs not visible")
        wt.studSpacingIn = .cantCheck("Studs not visible")
        let typeID = try FormSaver(writer: w, engineerID: "ENG-0007").save(wt).id
        XCTAssertEqual(WallBulk.title(typeID: typeID, side: .exterior, in: w.draft, includeAssigned: false),
                       "Set Wall type 1, 6 1/2\" thick on 4 outside walls")
        XCTAssertNil(WallBulk.title(typeID: typeID, side: .interior, in: w.draft, includeAssigned: true))
        let n = try WallBulk.apply(typeID: typeID, side: .exterior, includeAssigned: false, writer: w, stamp: stamp)
        XCTAssertEqual(n, 4)
        XCTAssertTrue(w.draft.floorplan.walls.allSatisfy { $0.values.wallTypeID == typeID && $0.values.thicknessIn == 6.5 })
        XCTAssertTrue(w.draft.floorplan.walls.allSatisfy { $0.evidenceProblems().isEmpty })
        XCTAssertEqual(WallBulk.plan(typeID: typeID, side: .exterior, in: w.draft), .init(unassigned: [], assignedOtherwise: []))
        XCTAssertEqual(WallBulk.groups(w.draft).map(\.title), ["Walls"])
        XCTAssertEqual(WallBulk.typeText(w.draft.floorplan.walls[0], in: w.draft), "Wall type 1, 6 1/2\" thick")
    }

    // UX-S7
    func testCantCheckTheRestKeepsWhatWasEntered() throws {
        var f = FoundationForm()
        f.setType(.crawlspace); f.footingWidthIn.value = 12; f.location = "under the north wall"
        XCTAssertGreaterThan(f.cantCheckTheRest("Covered by finishes, can't see"), 8)
        XCTAssertEqual(f.footingWidthIn.value, 12)
        XCTAssertTrue(f.anchorBoltSpacingIn.cantCheck)
        let r = try f.build(id: "F-1", stamp: stamp)
        XCTAssertEqual(r.evidenceProblems(), [])
        XCTAssertEqual(f.cantCheckTheRest("again"), 0, "nothing left to close")
        var copy = f
        XCTAssertEqual(copy, f, "forms compare, so a sheet knows when it has changes")
        copy.location = "under the porch"
        XCTAssertNotEqual(copy, f)
    }

    // UX-S15
    func testUploadStatusSaysWhyItWaits() {
        let offline = UploadAdvice.of(.savedOnDevice, online: false)
        XCTAssertEqual(offline.title, "Waiting to upload")
        XCTAssertTrue(offline.detail!.hasPrefix("No connection"))
        XCTAssertFalse(offline.offersUploadNow)
        XCTAssertTrue(UploadAdvice.of(.savedOnDevice, online: true).offersUploadNow)
        XCTAssertTrue(UploadAdvice.of(.blocked(.visitNotLinked), online: true).offersLink)
        XCTAssertEqual(UploadAdvice.of(.needsSignIn, online: true).title, "Waiting to upload: sign in")
        XCTAssertEqual(UploadAdvice.of(.uploaded, online: false).tone, .good)
    }

    // UX-S18, S19
    func testListsLeadWithTheAddressAndCanBeSearched() {
        let row = ProjectRow(projectNumber: "1234567890", address: "100 Example Street (made up)", jobType: .adu,
                             scopeSummary: "Detached ADU", offline: .notDownloaded)
        XCTAssertEqual(row.headline, "100 Example Street (made up)")
        XCTAssertTrue(row.matches("example adu"))
        XCTAssertTrue(row.matches("4567"))
        XCTAssertFalse(row.matches("elm"))
        XCTAssertTrue(row.matches("  "))
        let rows = [StandInRow(name: "fable_checklist", replaces: "x")]
        XCTAssertEqual(StandInBannerText.short(rows, demoServer: false), "Test build · 1 stand-in active · tap for details")
        XCTAssertNil(StandInBannerText.short([], demoServer: true))
    }
}
