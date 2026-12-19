import CaptureModels
import XCTest
@testable import FloorPlan

// D-R3-3 (decided by Talha): after a rescan or a re-alignment of a floor, every beam, post and dragged area placed on
// that floor is listed "check it", not only areas placed by tapping a room. Points are never moved; the engineer
// keeps each one with one tap or moves it. Made-up building and rooms.
final class FixR3RescanCheckTests: XCTestCase {
    func send(_ changes: [VisitChange], to d: inout VisitDraft) throws {
        for c in changes { try JSONDecoder().decode(VisitChange.self, from: JSONEncoder().encode(c)).apply(to: &d) }
    }

    func kitchen(shift: Double = 0) -> ScannedRoom {
        room("R-1", "Kitchen", prefix: "k", corners: [p(0, 0), p(15 + shift, 0), p(15 + shift, 12), p(0, 12)])
    }

    func scanned() throws -> VisitDraft {
        var d = makeDraft()
        let b = Record(id: "B-1", values: BuildingValues(name: "Main house", origin: "Front-left corner",
                                                         xAxis: "Along the front wall", yAxis: "Toward the back",
                                                         northAngleDeg: 90, floorIDs: [.first, .second], tapeCheckIDs: []),
                       evidence: Evidence(method: .measured, recordedBy: engineer, recordedAt: at))
        try VisitChange.upsertBuilding(b).apply(to: &d)
        try send(try CapturePlanner.roomScanned(kitchen(), buildingID: "B-1", in: d, engineerID: engineer,
                                                recordedAt: at).plan.changes, to: &d)
        return d
    }

    func run(_ id: String, _ kind: FramingKind, _ pts: [PlanPoint], floor: FloorID = .first,
             frame: FramingFrame = .floorplan) -> Record<FramingRunValues> {
        Record(id: id, values: FramingRunValues(kind: kind, memberID: "M-\(id)", buildingID: "B-1", floorID: floor,
                                                points: pts, frame: frame),
               evidence: Evidence(method: .measured, recordedBy: engineer, recordedAt: at))
    }

    func placeAll(_ d: inout VisitDraft) throws {
        try VisitChange.upsertFramingRun(run("FP-1", .post, [PlanPoint(xFt: 5, yFt: 5)])).apply(to: &d)
        try VisitChange.upsertFramingRun(run("FP-2", .beam, [PlanPoint(xFt: 1, yFt: 6), PlanPoint(xFt: 14, yFt: 6)])).apply(to: &d)
        let drag = [PlanPoint(xFt: 1, yFt: 1), PlanPoint(xFt: 8, yFt: 1), PlanPoint(xFt: 8, yFt: 8), PlanPoint(xFt: 1, yFt: 8)]
        try VisitChange.upsertFramingRun(run("FP-3", .joists, drag)).apply(to: &d)
        // Another floor and a sketch: not touched by a rescan of the first floor.
        try VisitChange.upsertFramingRun(run("FP-4", .post, [PlanPoint(xFt: 3, yFt: 3)], floor: .second)).apply(to: &d)
        try VisitChange.upsertFramingRun(run("FP-5", .post, [PlanPoint(xFt: 3, yFt: 3)], frame: .sketch)).apply(to: &d)
    }

    func testRescanFlagsEveryBeamPostAndDraggedAreaOnThatFloor() throws {
        var d = try scanned()
        try placeAll(&d)
        XCTAssertEqual(FramingPlanChecks.toCheck(d).map(\.runID), [], "nothing to check before the rescan")
        let pointsBefore = d.runs.map(\.values.points)

        try send(try CapturePlanner.roomScanned(kitchen(shift: 0.5), buildingID: "B-1", in: d, engineerID: engineer,
                                                recordedAt: at).plan.changes, to: &d)
        let check = FramingPlanChecks.toCheck(d)
        XCTAssertEqual(check.map(\.runID).sorted(), ["FP-1", "FP-2", "FP-3"])
        XCTAssertTrue(check.allSatisfy { $0.why == FramingPlanChecks.planChanged })
        XCTAssertEqual(d.runs.map(\.values.points), pointsBefore, "points are never moved for the engineer")

        // Keeping one where it is clears it; moving another clears it too.
        try send([try FramingPlanChecks.keep(runID: "FP-1", in: d)], to: &d)
        var moved = try XCTUnwrap(d.runs.first { $0.id == "FP-2" })
        moved.values.points = [PlanPoint(xFt: 1, yFt: 7), PlanPoint(xFt: 14, yFt: 7)]
        try VisitChange.upsertFramingRun(moved).apply(to: &d)
        XCTAssertEqual(FramingPlanChecks.toCheck(d).map(\.runID), ["FP-3"])
        // Deleting it clears it.
        try VisitChange.removeFramingRun(id: "FP-3").apply(to: &d)
        XCTAssertEqual(FramingPlanChecks.toCheck(d).map(\.runID), [])
    }

    func testAFirstScanOfANewRoomFlagsNothing() throws {
        var d = try scanned()
        try placeAll(&d)
        let dining = room("R-2", "Dining", prefix: "d", corners: [p(15, 0), p(30, 0), p(30, 12), p(15, 12)])
        try send(try CapturePlanner.roomScanned(dining, buildingID: "B-1", in: d, engineerID: engineer,
                                                recordedAt: at).plan.changes, to: &d)
        XCTAssertEqual(FramingPlanChecks.toCheck(d).map(\.runID), [])
    }

    func testReAlignmentFlagsTheFloorAndAnOriginMoveKeepsTheFlag() throws {
        var d = try scanned()
        // A second session, aligned once, then aligned again (a re-alignment).
        let sessionB = Transform2D(rotation: 0.4, translation: Vec2(2, -1))
        var other = room("R-2", "Dining", frame: "session:B", prefix: "d", corners: [p(15, 0), p(30, 0), p(30, 12), p(15, 12)])
        other.walls = other.walls.map { w in
            var w = w; w.start = sessionB.inverse.apply(w.start); w.end = sessionB.inverse.apply(w.end); return w
        }
        try send(try CapturePlanner.roomScanned(other, buildingID: "B-1", in: d, engineerID: engineer,
                                                recordedAt: at).plan.changes, to: &d)
        try send(try CapturePlanner.aligned(frame: "session:B", transform: sessionB, buildingID: "B-1", in: d,
                                            engineerID: engineer, recordedAt: at).changes, to: &d)
        try placeAll(&d)
        XCTAssertEqual(FramingPlanChecks.toCheck(d).map(\.runID), [], "a first alignment brings new rooms only")

        let again = Transform2D(rotation: 0.41, translation: Vec2(2.05, -1))
        try send(try CapturePlanner.aligned(frame: "session:B", transform: again, buildingID: "B-1", in: d,
                                            engineerID: engineer, recordedAt: at).changes, to: &d)
        XCTAssertEqual(FramingPlanChecks.toCheck(d).map(\.runID).sorted(), ["FP-1", "FP-2", "FP-3"])

        // Moving the origin re-numbers the runs with the walls; that is not the engineer moving them.
        try send(try CapturePlanner.setOrigin(.wallEnd(wallIdentifier: "k-w2", end: .start), buildingID: "B-1", in: d,
                                              engineerID: engineer, recordedAt: at).changes, to: &d)
        XCTAssertEqual(FramingPlanChecks.toCheck(d).map(\.runID).sorted(), ["FP-1", "FP-2", "FP-3"])
    }

    func testOlderSavedStateWithoutTheListStillLoads() throws {
        let d = try scanned()
        guard case .object(var o)? = d.captureState else { return XCTFail("no state") }
        o["framingRecheck"] = nil
        XCTAssertEqual(try CaptureState(json: .object(o)).framingRecheck, [:])
    }
}
