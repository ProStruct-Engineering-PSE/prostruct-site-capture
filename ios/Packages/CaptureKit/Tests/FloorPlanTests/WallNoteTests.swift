import CaptureModels
import XCTest
@testable import FloorPlan

// A5 (first iPhone test): two walls saved as interior still carried the old automatic note "no scanned room on the
// other side". The automatic note must follow the side; the engineer's own note and side are never touched.
final class WallNoteTests: XCTestCase {
    let origin = OriginChoice.points(origin: .zero, xToward: Vec2(1, 0))
    func kitchen() -> ScannedRoom { room("R-1", "Kitchen", prefix: "k", corners: [p(0, 0), p(15, 0), p(15, 12), p(0, 12)]) }
    func dining() -> ScannedRoom {
        room("R-2", "Dining room", prefix: "d", corners: [p(15.5, 0), p(30.5, 0), p(30.5, 12), p(15.5, 12)])
    }

    func eastWall(_ d: VisitDraft, _ sources: ScanSourceMap) -> Record<WallValues> {
        let id = sources.walls.first { $0.value.contains("k-w2") }!.key
        return d.floorplan.walls.first { $0.id == id }!
    }

    func testAutomaticNoteGoesWhenTheWallBecomesInterior() throws {
        var d = makeDraft()
        let first = try FloorPlanMerger().merge(input([kitchen()], origin: origin))
        try apply(first, to: &d)
        XCTAssertEqual(eastWall(d, first.sources).values.side, .exterior)
        XCTAssertEqual(eastWall(d, first.sources).evidence.note, AutoNotes.exteriorFromScan)

        let second = try FloorPlanMerger().merge(input([kitchen(), dining()], origin: origin, existing: d.floorplan,
                                                       sources: first.sources))
        try apply(second, to: &d)
        let east = eastWall(d, second.sources)
        XCTAssertEqual(east.values.side, .interior)
        XCTAssertNil(east.evidence.note, "the outdated automatic note is removed with the side change")
    }

    func testAutomaticNoteComesBackWhenTheRoomBehindIsGone() throws {
        var d = makeDraft()
        let both = try FloorPlanMerger().merge(input([kitchen(), dining()], origin: origin))
        try apply(both, to: &d)
        XCTAssertEqual(eastWall(d, both.sources).values.side, .interior)
        // The dining room redone far away (it was scanned in the wrong place): nothing behind the kitchen wall now.
        var moved = dining()
        moved.walls = room("R-2", prefix: "d2", corners: [p(40, 0), p(50, 0), p(50, 12), p(40, 12)]).walls
        let again = try FloorPlanMerger().merge(input([kitchen(), moved], origin: origin, existing: d.floorplan,
                                                      sources: both.sources))
        try apply(again, to: &d)
        let east = eastWall(d, again.sources)
        XCTAssertEqual(east.values.side, .exterior)
        XCTAssertEqual(east.evidence.note, AutoNotes.exteriorFromScan)
    }

    func testEngineerNoteIsKept() throws {
        var d = makeDraft()
        let first = try FloorPlanMerger().merge(input([kitchen()], origin: origin))
        try apply(first, to: &d)
        var east = eastWall(d, first.sources)
        east.evidence.note = "Old brick wall behind the drywall, checked from the yard"
        try VisitChange.upsertWall(east).apply(to: &d)

        let second = try FloorPlanMerger().merge(input([kitchen(), dining()], origin: origin, existing: d.floorplan,
                                                       sources: first.sources))
        try apply(second, to: &d)
        XCTAssertEqual(eastWall(d, second.sources).values.side, .interior)
        XCTAssertEqual(eastWall(d, second.sources).evidence.note,
                       "Old brick wall behind the drywall, checked from the yard")
    }

    func testEngineerSideIsKept() throws {
        var d = makeDraft()
        let (plan, _) = try CapturePlanner.roomScanned(kitchen(), buildingID: "B-1", in: d, engineerID: engineer,
                                                       recordedAt: at)
        for c in plan.changes { try c.apply(to: &d) }
        let eastID = plan.state.sources.walls.first { $0.value.contains("k-w2") }!.key
        // The engineer knows the kitchen's east wall is between two units: interior, whatever the scan says.
        for c in try CapturePlanner.setWallSide(.interior, wallID: eastID, in: d, engineerID: engineer, recordedAt: at) {
            try c.apply(to: &d)
        }
        var east = d.floorplan.walls.first { $0.id == eastID }!
        XCTAssertEqual(east.values.side, .interior)
        XCTAssertNil(east.evidence.note, "the automatic exterior note went with the engineer's change")

        // A re-merge (a redo of the kitchen) keeps the engineer's side.
        var redo = kitchen()
        redo.walls = room("R-1", prefix: "k2", corners: [p(0, 0), p(15.1, 0), p(15.1, 12), p(0, 12)]).walls
        let (again, _) = try CapturePlanner.roomScanned(redo, buildingID: "B-1", in: d, engineerID: engineer,
                                                        recordedAt: at)
        for c in again.changes { try c.apply(to: &d) }
        east = d.floorplan.walls.first { $0.id == eastID }!
        XCTAssertEqual(east.values.side, .interior)
        XCTAssertNil(east.evidence.note)
    }
}
