import CaptureModels
import XCTest
@testable import FloorPlan

// Round 3 review: moving the plan's origin re-numbers every wall. Framing placed on the plan before the move must
// stay where it was on the building (next to the same walls), not keep its old numbers in the new frame. Sketch
// runs are not in the plan's frame and are left alone. Made-up building and rooms.
final class Review3OriginMoveTests: XCTestCase {
    func send(_ changes: [VisitChange], to d: inout VisitDraft) throws {
        for c in changes { try JSONDecoder().decode(VisitChange.self, from: JSONEncoder().encode(c)).apply(to: &d) }
    }

    func scanned() throws -> VisitDraft {
        var d = makeDraft()
        let b = Record(id: "B-1", values: BuildingValues(name: "Main house", origin: "Front-left corner",
                                                         xAxis: "Along the front wall", yAxis: "Toward the back",
                                                         northAngleDeg: 90, floorIDs: [.first], tapeCheckIDs: []),
                       evidence: Evidence(method: .measured, recordedBy: engineer, recordedAt: at))
        try VisitChange.upsertBuilding(b).apply(to: &d)
        let kitchen = room("R-1", "Kitchen", prefix: "k", corners: [p(0, 0), p(15, 0), p(15, 12), p(0, 12)])
        try send(try CapturePlanner.roomScanned(kitchen, buildingID: "B-1", in: d, engineerID: engineer,
                                                recordedAt: at).plan.changes, to: &d)
        return d
    }

    /// The plan corner (feet) where two walls meet, from the floor plan as it is now.
    func corners(_ d: VisitDraft) -> [PlanPoint] {
        d.floorplan.walls.flatMap { [$0.values.start, $0.values.end] }
    }

    func run(_ id: String, _ kind: FramingKind, _ pts: [PlanPoint], frame: FramingFrame = .floorplan)
        -> Record<FramingRunValues> {
        Record(id: id, values: FramingRunValues(kind: kind, memberID: "M-\(id)", buildingID: "B-1", floorID: .first,
                                                points: pts, frame: frame),
               evidence: Evidence(method: .measured, recordedBy: engineer, recordedAt: at))
    }

    func near(_ a: PlanPoint, _ b: PlanPoint, _ tol: Double = 0.02) -> Bool {
        abs(a.xFt - b.xFt) <= tol && abs(a.yFt - b.yFt) <= tol
    }

    func testFramingFollowsTheWallsWhenTheOriginMoves() throws {
        var d = try scanned()
        let before = corners(d)
        XCTAssertFalse(before.isEmpty)
        // A post on one wall corner, a beam between two corners, and a sketch run that has nothing to do with the plan.
        let a = before[0], b = before.first { !near($0, before[0]) }!
        try VisitChange.upsertFramingRun(run("FP-1", .post, [a])).apply(to: &d)
        try VisitChange.upsertFramingRun(run("FP-2", .beam, [a, b])).apply(to: &d)
        let sketchPts = [PlanPoint(xFt: 3, yFt: 4), PlanPoint(xFt: 9, yFt: 4)]
        try VisitChange.upsertFramingRun(run("FP-3", .beam, sketchPts, frame: .sketch)).apply(to: &d)
        // Which wall ends are those corners? Remember them by the scanned wall, not by number.
        let wallA = d.floorplan.walls.first { near($0.values.start, a) }!.id
        let wallB = d.floorplan.walls.first { w in [w.values.start, w.values.end].contains { near($0, b) } }!.id
        let bIsStart = near(d.floorplan.walls.first { $0.id == wallB }!.values.start, b)

        try send(try CapturePlanner.setOrigin(.wallEnd(wallIdentifier: "k-w2", end: .start), buildingID: "B-1", in: d,
                                              engineerID: engineer, recordedAt: at).changes, to: &d)
        let newA = d.floorplan.walls.first { $0.id == wallA }!.values.start
        let wb = d.floorplan.walls.first { $0.id == wallB }!.values
        let newB = bIsStart ? wb.start : wb.end
        XCTAssertFalse(near(newA, a), "the origin move should re-number the walls (test setup)")

        let runs = Dictionary(uniqueKeysWithValues: d.runs.map { ($0.id, $0.values.points ?? []) })
        XCTAssertTrue(near(runs["FP-1"]![0], newA), "post left at \(runs["FP-1"]![0]), wall corner now \(newA)")
        XCTAssertTrue(near(runs["FP-2"]![0], newA) && near(runs["FP-2"]![1], newB), "beam did not follow the walls")
        XCTAssertEqual(runs["FP-3"], sketchPts, "a sketch run is not in the plan's frame")
    }

    func testAreaPlacedByRoomIsNotFlaggedAfterTheMove() throws {
        var d = try scanned()
        let roomID = d.floorplan.rooms[0].id
        let outline = try XCTUnwrap(FramingGeometry.outline(ofRoom: roomID, in: d.floorplan))
        var r = run("FP-1", .joists, outline)
        r.values.roomID = roomID
        try VisitChange.upsertFramingRun(r).apply(to: &d)
        XCTAssertEqual(FramingPlanChecks.toCheck(d).map(\.runID), [])
        try send(try CapturePlanner.setOrigin(.wallEnd(wallIdentifier: "k-w2", end: .start), buildingID: "B-1", in: d,
                                              engineerID: engineer, recordedAt: at).changes, to: &d)
        XCTAssertNotEqual(d.runs[0].values.points, outline, "re-numbered with the walls")
        XCTAssertEqual(FramingPlanChecks.toCheck(d).map(\.runID), [], "same room, same place: nothing to check")
    }
}
