import CaptureModels
import XCTest
@testable import FloorPlan

// A4 (first iPhone test): building setup said "back-right outside corner, x along the front wall", but the plan's
// numbers used the automatic origin (start of the longest scanned wall). Made-up building and rooms.
final class OriginCheckTests: XCTestCase {
    let plannedOrigin = "Back-right outside corner of the house, as seen from the street"
    let plannedX = "Along the front wall, to the right as seen from the street"
    let plannedY = "Along the side wall, toward the back of the lot"

    func send(_ changes: [VisitChange], to d: inout VisitDraft) throws {
        for c in changes { try JSONDecoder().decode(VisitChange.self, from: JSONEncoder().encode(c)).apply(to: &d) }
    }

    func building(north: Double? = 30) -> Record<BuildingValues> {
        Record(id: "B-1", values: BuildingValues(name: "Main house", origin: plannedOrigin, xAxis: plannedX,
                                                 yAxis: plannedY, northAngleDeg: north, floorIDs: [.first],
                                                 tapeCheckIDs: []),
               evidence: Evidence(method: .measured, recordedBy: engineer, recordedAt: at,
                                  nullReasons: north == nil ? ["north_angle_deg": "No compass on this device"] : [:]))
    }

    func kitchen() -> ScannedRoom { room("R-1", "Kitchen", prefix: "k", corners: [p(0, 0), p(15, 0), p(15, 12), p(0, 12)]) }

    func scanned(north: Double? = 30) throws -> VisitDraft {
        var d = makeDraft()
        try VisitChange.upsertBuilding(building(north: north)).apply(to: &d)
        try send(try CapturePlanner.roomScanned(kitchen(), buildingID: "B-1", in: d, engineerID: engineer,
                                                recordedAt: at).plan.changes, to: &d)
        return d
    }

    func testAutomaticOriginIsProvisionalAndBlocks() throws {
        let sink = MemoryEventSink()
        var d = makeDraft()
        try VisitChange.upsertBuilding(building()).apply(to: &d)
        try send(try CapturePlanner.roomScanned(kitchen(), buildingID: "B-1", in: d, engineerID: engineer,
                                                recordedAt: at, sink: sink).plan.changes, to: &d)
        XCTAssertEqual(try CaptureState.load(from: d).buildings["B-1"]?.originProvisional, true)
        XCTAssertEqual(OriginCheck.problems(in: d), [
            "Main house: the plan's origin was picked automatically (the start of the longest scanned wall). On the "
                + "Rooms screen, pick the corner written in building setup, or say that corner isn't in the scan."])
        XCTAssertEqual(OriginCheck.problems(in: d, buildingID: "B-2"), [])
        XCTAssertEqual(sink.events.filter { $0.event == .captureOriginProvisional }.count, 1)
    }

    func testPickingTheMatchingCorner() throws {
        var d = try scanned()
        // Moving the origin is still provisional until the engineer says it is the planned corner.
        try send(try CapturePlanner.setOrigin(.wallEnd(wallIdentifier: "k-w1", end: .start), buildingID: "B-1", in: d,
                                              engineerID: engineer, recordedAt: at).changes, to: &d)
        XCTAssertEqual(OriginCheck.problems(in: d).count, 1)
        let sink = MemoryEventSink()
        let plan = try CapturePlanner.confirmOrigin(.matchesBuildingSetup, buildingID: "B-1", in: d, engineerID: engineer,
                                                    recordedAt: at, sink: sink)
        try send(plan.changes, to: &d)
        XCTAssertEqual(OriginCheck.problems(in: d), [])
        XCTAssertEqual(d.floorplan.buildings[0].values.origin, plannedOrigin, "words unchanged")
        XCTAssertEqual(d.floorplan.buildings[0].values.northAngleDeg, 30)
        XCTAssertEqual(plan.state.buildings["B-1"]?.confirmedWords,
                       OriginWords(origin: plannedOrigin, xAxis: plannedX, yAxis: plannedY))
        XCTAssertEqual(sink.events.first?.fields["matches_setup"], "true")

        // Words edited later in building setup no longer match the numbers.
        var b = d.floorplan.buildings[0]
        b.values.origin = "Front-left outside corner of the house, as seen from the street"
        try VisitChange.upsertBuilding(b).apply(to: &d)
        XCTAssertEqual(OriginCheck.problems(in: d), [
            "Main house: the origin words in building setup changed after the plan's numbers were set. Pick the "
                + "matching corner again on the Rooms screen."])
    }

    func testPlannedCornerNotInTheScan() throws {
        var d = try scanned(north: 30)
        try send(try CapturePlanner.setOrigin(.wallEnd(wallIdentifier: "k-w2", end: .start), buildingID: "B-1", in: d,
                                              engineerID: engineer, recordedAt: at).changes, to: &d)
        // The kitchen's east wall runs along y in the scan; the planned x ran along the front (south) wall, so the x
        // used is turned 90 degrees counter-clockwise from the planned one.
        let plan = try CapturePlanner.confirmOrigin(.differentCorner(xTurnDeg: 90), buildingID: "B-1", in: d,
                                                    engineerID: engineer, recordedAt: at)
        try send(plan.changes, to: &d)
        let b = d.floorplan.buildings[0]
        let east = plan.state.sources.walls.first { $0.value == ["k-w2"] }!.key
        XCTAssertEqual(b.values.origin, "Corner at the start of wall \(east) (Kitchen, R-1), as placed on the plan")
        XCTAssertEqual(b.values.xAxis, "Along wall \(east), away from that corner")
        XCTAssertEqual(b.values.yAxis, OriginWords.yFromX)
        XCTAssertEqual(b.values.northAngleDeg, 300, "north turned with x so it stays measured from the x used")
        XCTAssertEqual(b.evidence.note,
                       "Automatic note: The origin used differs from the one planned in building setup (that corner is "
                       + "not in the scan). Planned: \(plannedOrigin); x \(plannedX); y \(plannedY). Used: \(b.values.origin); "
                       + "x \(b.values.xAxis); y \(b.values.yAxis). North angle turned from 30.0 to 300.0 degrees to match "
                       + "the x used (x turned 90 degrees counter-clockwise from the planned x).")
        XCTAssertEqual(b.evidenceProblems(), [])
        XCTAssertEqual(plan.state.buildings["B-1"]?.plannedWords,
                       OriginWords(origin: plannedOrigin, xAxis: plannedX, yAxis: plannedY), "the screen shows both")
        XCTAssertEqual(OriginCheck.problems(in: d), [])
        // The words describe the numbers: the named wall starts at (0, 0) and runs along +x.
        let w = d.floorplan.walls.first { $0.id == east }!
        XCTAssertEqual(w.values.start, PlanPoint(xFt: 0, yFt: 0))
        XCTAssertEqual(w.values.end.yFt, 0, accuracy: 0.01)
        XCTAssertGreaterThan(w.values.end.xFt, 0)
        XCTAssertEqual(OriginCheck.describeCurrentOrigin(buildingID: "B-1", in: d), OriginWords(b.values))
    }

    func testBadInputs() throws {
        var d = makeDraft()
        try send(try CapturePlanner.roomScanned(kitchen(), buildingID: "B-1", in: d, engineerID: engineer,
                                                recordedAt: at).plan.changes, to: &d)
        XCTAssertThrowsError(try CapturePlanner.confirmOrigin(.matchesBuildingSetup, buildingID: "B-1", in: d,
                                                              engineerID: engineer, recordedAt: at)) {
            XCTAssertEqual($0 as? MergeError, .noBuildingSetup("B-1"))
        }
        try VisitChange.upsertBuilding(building()).apply(to: &d)
        XCTAssertThrowsError(try CapturePlanner.confirmOrigin(.differentCorner(xTurnDeg: 45), buildingID: "B-1", in: d,
                                                              engineerID: engineer, recordedAt: at)) {
            XCTAssertEqual($0 as? MergeError, .badXTurn(45))
        }
    }

    func testYMustBeCounterClockwiseFromX() {
        XCTAssertNil(OriginCheck.axisProblem(OriginWords(origin: "o", xAxis: plannedX, yAxis: plannedY)))
        XCTAssertNil(OriginCheck.axisProblem(OriginWords(origin: "o", xAxis: "Along the front wall, to the left as seen from the street",
                                                         yAxis: "Along the side wall, toward the street")))
        XCTAssertNotNil(OriginCheck.axisProblem(OriginWords(origin: "o", xAxis: plannedX,
                                                            yAxis: "Along the side wall, toward the street")))
        XCTAssertNil(OriginCheck.axisProblem(OriginWords(origin: "o", xAxis: "Along the garage", yAxis: "Up the hill")),
                     "free text is not guessed at")
    }

    func testOldSavedStateLoadsWithDefaults() throws {
        // A capture state saved before these fields existed: an origin already chosen counts as not confirmed.
        var s = CaptureState()
        s.buildings["B-1"] = CaptureState.Building(referenceFrame: "session:A",
                                                   origin: .points(origin: .zero, xToward: Vec2(1, 0)))
        guard case .object(var o) = try s.json(), case .object(var b) = o["buildings"],
              case .object(var b1) = b["B-1"] else { return XCTFail() }
        for k in ["openSpaceParts", "separateRooms", "gapDecisions", "stubDecisions", "engineerSides"] { o[k] = nil }
        for k in ["originProvisional", "plannedWords", "confirmedWords"] { b1[k] = nil }
        b["B-1"] = .object(b1); o["buildings"] = .object(b)
        let loaded = try CaptureState(json: .object(o))
        XCTAssertEqual(loaded.buildings["B-1"]?.originProvisional, true)
        XCTAssertEqual(loaded.gapDecisions, [:])
        XCTAssertEqual(loaded.separateRooms, [])
    }
}
