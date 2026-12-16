import CaptureModels
import FloorPlan
import Foundation
import XCTest
@testable import VisitFlow

// A3 and A4 in the visit flow (first iPhone test): RM-1 was marked done although a room outline was not closed, and
// the plan's origin was never checked against the building setup words. Made-up rooms and building.
final class RoomOutlineStepTests: XCTestCase {
    let engineer = "ENG-0007"
    let at = "2026-12-18T17:12:00Z"
    let ft = WorldTransform.metresPerFoot
    func p(_ x: Double, _ y: Double) -> Vec2 { Vec2(x * ft, y * ft) }

    func wall(_ id: String, _ a: Vec2, _ b: Vec2) -> ScannedWall {
        ScannedWall(identifier: id, start: a, end: b, heightM: 8 * ft)
    }

    /// A bedroom whose east side was captured for 5 ft of 12.
    func partlyCaptured() -> ScannedRoom {
        ScannedRoom(roomID: "R-1", name: "Bedroom", floor: .first, frame: "session:A", walls: [
            wall("b-s", p(0, 0), p(10, 0)), wall("b-e", p(10, 0), p(10, 5)),
            wall("b-n", p(10, 12), p(0, 12)), wall("b-w", p(0, 12), p(0, 0)),
        ], openings: [], scanFile: PackageFormat.roomScan("R-1"))
    }

    func scan(_ r: ScannedRoom, _ w: MemoryVisitWriter) throws {
        try w.apply(.addRoomScan(roomID: r.roomID))
        for c in try CapturePlanner.roomScanned(r, buildingID: "B-1", in: w.draft, engineerID: engineer,
                                                recordedAt: at).plan.changes { try w.apply(c) }
    }

    func testRM1WaitsForEveryGapAndGoesBackIfANewGapAppears() throws {
        let w = MemoryVisitWriter(emptyDraft())
        try scan(partlyCaptured(), w)
        try AutoProgress.apply(w)
        XCTAssertNotEqual(w.draft.progress["RM-1"]?.status, .done, "a room outline is not closed")
        let missing = VisitSteps.progress(of: .rooms, in: w.draft).missing
        XCTAssertTrue(missing.contains { $0.hasPrefix("R-1 Bedroom: outline not closed, gap of about 7' 0\" between ") },
                      "\(missing)")

        let gap = RoomGaps.all(in: w.draft)[0].gap
        for c in try CapturePlanner.decideGap(.reason("Furniture in the way"), gapKey: gap.key, buildingID: "B-1",
                                              in: w.draft, engineerID: engineer, recordedAt: at).changes {
            try w.apply(c)
        }
        try AutoProgress.apply(w)
        XCTAssertEqual(w.draft.progress["RM-1"]?.status, .done)
        XCTAssertFalse(VisitSteps.progress(of: .rooms, in: w.draft).missing.contains { $0.contains("outline not closed") })

        // A second room scanned later with a gap: RM-1 goes back to not done.
        let office = ScannedRoom(roomID: "R-2", name: "Office", floor: .first, frame: "session:A", walls: [
            wall("o-s", p(30, 0), p(40, 0)), wall("o-e", p(40, 0), p(40, 10)), wall("o-n", p(40, 10), p(30, 10)),
        ], openings: [], scanFile: PackageFormat.roomScan("R-2"))
        try scan(office, w)
        try AutoProgress.apply(w)
        XCTAssertEqual(w.draft.progress["RM-1"]?.status, .notDone)
        XCTAssertEqual(w.draft.progress["RM-1"]?.captures, ["R-1"], "captures are kept")

        // Closed with a reason by the engineer: left alone even with a gap open.
        try ReviewModel.close("RM-1", reason: "Office not in the work area", writer: w)
        try AutoProgress.apply(w)
        XCTAssertEqual(w.draft.progress["RM-1"]?.status, .closedWithReason)
    }

    func testClosedRoomsStillMarkRM1() throws {
        let w = MemoryVisitWriter(emptyDraft())
        let r = ScannedRoom(roomID: "R-1", name: "Kitchen", floor: .first, frame: "session:A", walls: [
            wall("k1", p(0, 0), p(12, 0)), wall("k2", p(12, 0), p(12, 10)), wall("k3", p(12, 10), p(0, 10)),
            wall("k4", p(0, 10), p(0, 0)),
        ], openings: [], scanFile: PackageFormat.roomScan("R-1"))
        try scan(r, w)
        try AutoProgress.apply(w)
        XCTAssertEqual(w.draft.progress["RM-1"]?.status, .done)
    }

    // MARK: A4 origin in the review gate

    func building(x: String = "Along the front wall, to the right as seen from the street",
                  y: String = "Along the side wall, toward the back of the lot") -> Record<BuildingValues> {
        Record(id: "B-1", values: BuildingValues(name: "Main house",
                                                 origin: "Back-right outside corner of the house, as seen from the street",
                                                 xAxis: x, yAxis: y, northAngleDeg: nil, floorIDs: [.first],
                                                 tapeCheckIDs: []),
               evidence: Evidence(method: .measured, recordedBy: engineer, recordedAt: at,
                                  nullReasons: ["north_angle_deg": "No compass on this device"]))
    }

    func testProvisionalOriginBlocksSealingUntilConfirmed() throws {
        let w = MemoryVisitWriter(emptyDraft())
        try w.apply(.upsertBuilding(building()))
        let r = ScannedRoom(roomID: "R-1", name: "Kitchen", floor: .first, frame: "session:A", walls: [
            wall("k1", p(0, 0), p(12, 0)), wall("k2", p(12, 0), p(12, 10)), wall("k3", p(12, 10), p(0, 10)),
            wall("k4", p(0, 10), p(0, 0)),
        ], openings: [], scanFile: PackageFormat.roomScan("R-1"))
        try scan(r, w)
        let originProblem = OriginCheck.problems(in: w.draft)
        XCTAssertEqual(originProblem.count, 1)
        let model = ReviewModel(draft: w.draft, gate: BasicReviewGate())
        XCTAssertTrue(model.outcome.blocking.contains(originProblem[0]))
        XCTAssertFalse(model.outcome.canSeal)
        XCTAssertThrowsError(try ReviewModel.seal(w, gate: BasicReviewGate(), now: Date())) { e in
            XCTAssertTrue((e as? ReviewModel.Blocked)?.blocking.contains(originProblem[0]) ?? false)
        }

        for c in try CapturePlanner.confirmOrigin(.differentCorner(xTurnDeg: 0), buildingID: "B-1", in: w.draft,
                                                  engineerID: engineer, recordedAt: at).changes { try w.apply(c) }
        XCTAssertEqual(OriginCheck.problems(in: w.draft), [])
        XCTAssertFalse(ReviewModel(draft: w.draft, gate: BasicReviewGate()).outcome.blocking.contains(originProblem[0]))
    }

    func testAxisWordsThatDisagreeBlockSealing() throws {
        var d = emptyDraft()
        try VisitChange.upsertBuilding(building(y: "Along the side wall, toward the street")).apply(to: &d)
        let model = ReviewModel(draft: d, gate: BasicReviewGate())
        XCTAssertTrue(model.outcome.blocking.contains { $0.hasPrefix("Main house: y must run 90 degrees counter-clockwise") })
    }
}
