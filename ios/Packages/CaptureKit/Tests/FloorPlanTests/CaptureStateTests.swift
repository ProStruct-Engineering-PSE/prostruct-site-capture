import CaptureModels
import XCTest
@testable import FloorPlan

final class CaptureStateTests: XCTestCase {
    func kitchen() -> ScannedRoom {
        room("R-1", "Kitchen", prefix: "k", corners: [p(0, 0), p(15, 0), p(15, 12), p(0, 12)], openings: [
            opening("dk", .door, wall: "k-w2", centre: p(15, 6), widthFt: 2.67, heightFt: 6.67, bottomFt: 0)])
    }
    func dining(frame: String = "session:A") -> ScannedRoom {
        room("R-2", "Dining room", frame: frame, prefix: "d",
             corners: [p(15.5, 0), p(30.5, 0), p(30.5, 12), p(15.5, 12)])
    }

    /// Send changes the way the app does (through a store that journals JSON), state first.
    func send(_ changes: [VisitChange], to d: inout VisitDraft) throws {
        if case .setCaptureState = changes.first {} else { XCTFail("capture state must come first") }
        for c in changes {
            let journaled = try JSONDecoder().decode(VisitChange.self, from: JSONEncoder().encode(c))
            try journaled.apply(to: &d)
        }
    }

    func testStateRoundTripsThroughTheJournalAndReMergeKeepsIDs() throws {
        var d = makeDraft()
        let (first, onPlan) = try CapturePlanner.roomScanned(kitchen(), buildingID: "B-1", in: d, engineerID: engineer,
                                                             recordedAt: at)
        XCTAssertTrue(onPlan)
        try send(first.changes, to: &d)
        let (second, _) = try CapturePlanner.roomScanned(dining(), buildingID: "B-1", in: d, engineerID: engineer,
                                                         recordedAt: at)
        try send(second.changes, to: &d)
        XCTAssertEqual(d.floorplan.walls.count, 7)

        // The state comes back from the journaled draft exactly as it was sent.
        let state = try CaptureState.load(from: d)
        XCTAssertEqual(state, second.state)
        XCTAssertEqual(try CaptureState(json: try state.json()), state)
        XCTAssertEqual(state.rooms.keys.sorted(), ["R-1", "R-2"])
        XCTAssertNotNil(state.buildings["B-1"]?.origin, "default origin saved so the plan doesn't jump")

        // "Crash": rebuild only from the draft, re-merge: same IDs, nothing to add or remove.
        let before = d.floorplan
        let again = try CapturePlanner.remerge(buildingID: "B-1", floors: nil, state: state, draft: d,
                                               engineerID: engineer, recordedAt: at)
        for c in again.changes { try c.apply(to: &d) }
        XCTAssertEqual(d.floorplan.walls.map(\.id), before.walls.map(\.id))
        XCTAssertEqual(d.floorplan.walls.map(\.values), before.walls.map(\.values))
        XCTAssertEqual(d.floorplan.openings.map(\.id), before.openings.map(\.id))
        XCTAssertFalse(again.changes.contains { if case .removeElement = $0 { return true }; return false })
    }

    func testTapeCheckPointsStoredAndRefreshedAfterOriginMove() throws {
        var d = makeDraft()
        try send(try CapturePlanner.roomScanned(kitchen(), buildingID: "B-1", in: d, engineerID: engineer,
                                                recordedAt: at).plan.changes, to: &d)
        try send(try CapturePlanner.setOrigin(.wallEnd(wallIdentifier: "k-w1", end: .start), buildingID: "B-1", in: d,
                                              engineerID: engineer, recordedAt: at).changes, to: &d)
        let south = try CaptureState.load(from: d).sources.walls.first { $0.value == ["k-w1"] }!.key
        let east = try CaptureState.load(from: d).sources.walls.first { $0.value == ["k-w2"] }!.key
        let a = WallPoint(wallID: south, end: .start), b = WallPoint(wallID: east, end: .end)
        let (m, result) = try ScaleCheck.record(tapedText: "19' 2 1/2\"", from: a, to: b, fromText: "SW corner",
                                                toText: "NE corner", wallID: nil, buildingID: "B-1",
                                                engineerID: engineer, recordedAt: at, in: d)
        XCTAssertEqual(result.planLengthFt, 19.21)
        try send(try CapturePlanner.tapeCheck(m, from: a, to: b, in: d), to: &d)
        XCTAssertEqual(try CaptureState.load(from: d).tapeChecks[m.id], TapeCheckPoints(from: a, to: b))

        // Redo the kitchen 3 inches longer: the tape check is recomputed from its stored points.
        var longer = kitchen()
        longer.walls = room("R-1", prefix: "k2", corners: [p(0, 0), p(15.25, 0), p(15.25, 12), p(0, 12)]).walls
        let plan = try CapturePlanner.roomScanned(longer, buildingID: "B-1", in: d, engineerID: engineer,
                                                  recordedAt: at).plan
        try send(plan.changes, to: &d)
        let check = d.measurements.measurements.first { $0.id == m.id }!
        XCTAssertEqual(check.values.planLengthFt, 19.41)
        XCTAssertEqual(check.values.differenceIn, Units.storeInches((19.21 - 19.41) * 12))
        XCTAssertEqual(check.evidenceProblems(), [])
        XCTAssertEqual(plan.scaleWarnings, [], "2.4 in on 19 ft is under the 2% limit")

        // The same refresh straight from the stored points (what the planner does after every merge).
        let points = try CaptureState.load(from: d).tapeChecks.mapValues { ($0.from, $0.to) }
        XCTAssertEqual(ScaleCheck.refresh(d.measurements.measurements, points: points, walls: d.floorplan.walls), [],
                       "already up to date")
    }

    func testUnalignedSessionWaitsThenJoinsThePlan() throws {
        var d = makeDraft()
        try send(try CapturePlanner.roomScanned(kitchen(), buildingID: "B-1", in: d, engineerID: engineer,
                                                recordedAt: at).plan.changes, to: &d)
        let sessionB = Transform2D(rotation: 0.4, translation: Vec2(2, -1))
        var other = dining(frame: "session:B")
        other.walls = other.walls.map { w in
            var w = w; w.start = sessionB.inverse.apply(w.start); w.end = sessionB.inverse.apply(w.end); return w
        }
        let (waiting, onPlan) = try CapturePlanner.roomScanned(other, buildingID: "B-1", in: d, engineerID: engineer,
                                                               recordedAt: at)
        XCTAssertFalse(onPlan)
        XCTAssertEqual(waiting.changes.count, 1)
        try send(waiting.changes, to: &d)
        XCTAssertEqual(try CaptureState.load(from: d).pendingRooms.keys.sorted(), ["R-2"])
        XCTAssertEqual(d.floorplan.walls.count, 4)

        let fit = try FloorAlignment.solve([
            ReferencePair(label: "SE", reference: p(30.5, 0), other: sessionB.inverse.apply(p(30.5, 0))),
            ReferencePair(label: "NE", reference: p(30.5, 12), other: sessionB.inverse.apply(p(30.5, 12)))])
        try send(try CapturePlanner.aligned(frame: "session:B", transform: fit.transform, buildingID: "B-1", in: d,
                                            engineerID: engineer, recordedAt: at).changes, to: &d)
        let s = try CaptureState.load(from: d)
        XCTAssertTrue(s.pendingRooms.isEmpty)
        XCTAssertEqual(s.rooms.keys.sorted(), ["R-1", "R-2"])
        XCTAssertEqual(d.floorplan.walls.count, 7)
    }

    func testBadStateIsRefused() {
        XCTAssertThrowsError(try CaptureState(json: .object(["version": .number(99)]))) {
            XCTAssertEqual($0 as? CaptureState.StateError, .unreadable)
        }
        var s = CaptureState()
        s.version = 2
        XCTAssertThrowsError(try CaptureState(json: try s.json())) {
            XCTAssertEqual($0 as? CaptureState.StateError, .unknownVersion(2))
        }
        XCTAssertEqual(try CaptureState.load(from: makeDraft()), CaptureState())
    }
}
