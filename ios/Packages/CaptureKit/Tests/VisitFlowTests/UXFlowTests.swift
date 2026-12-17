import CaptureModels
import Foundation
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
}
