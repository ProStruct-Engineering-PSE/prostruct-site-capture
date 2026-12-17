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
        try Removal.removeMedia("IMG_004", writer: w)
        XCTAssertTrue(w.draft.photos.isEmpty)
        XCTAssertTrue(w.draft.site.yard.photos.isEmpty)
        XCTAssertEqual(w.draft.progress["ARR-1"]?.status, .notDone)
    }
}
