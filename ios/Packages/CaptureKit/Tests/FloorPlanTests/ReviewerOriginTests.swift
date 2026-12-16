import CaptureModels
import XCTest
@testable import FloorPlan

// Independent review of A4: "written origin and numbers must always match in the package; block sealing while they
// don't". Made-up building and rooms.
final class ReviewerOriginTests: XCTestCase {
    func send(_ changes: [VisitChange], to d: inout VisitDraft) throws {
        for c in changes { try JSONDecoder().decode(VisitChange.self, from: JSONEncoder().encode(c)).apply(to: &d) }
    }

    func building() -> Record<BuildingValues> {
        Record(id: "B-1", values: BuildingValues(name: "Main house",
                                                 origin: "Back-right outside corner of the house, as seen from the street",
                                                 xAxis: "Along the front wall, to the right as seen from the street",
                                                 yAxis: "Along the side wall, toward the back of the lot",
                                                 northAngleDeg: 30, floorIDs: [.first], tapeCheckIDs: []),
               evidence: Evidence(method: .measured, recordedBy: engineer, recordedAt: at))
    }

    // The engineer says "that corner isn't in the scan" after picking the kitchen's east wall. The building record now
    // says "Corner at the start of wall W-x ... along wall W-x". Then the dining room is scanned on the other side of
    // that wall: the shared wall moves to its centreline (and may change length), so W-x no longer starts at (0, 0).
    // The written origin no longer describes the numbers, but OriginCheck only compares the record's words with the
    // words saved at confirmation, which are still equal, so sealing is allowed.
    func testWordsWrittenForTheUsedCornerGoStaleAfterALaterScan() throws {
        var d = makeDraft()
        try VisitChange.upsertBuilding(building()).apply(to: &d)
        let kitchen = room("R-1", "Kitchen", prefix: "k", corners: [p(0, 0), p(15, 0), p(15, 12), p(0, 12)])
        try send(try CapturePlanner.roomScanned(kitchen, buildingID: "B-1", in: d, engineerID: engineer,
                                                recordedAt: at).plan.changes, to: &d)
        try send(try CapturePlanner.setOrigin(.wallEnd(wallIdentifier: "k-w2", end: .start), buildingID: "B-1", in: d,
                                              engineerID: engineer, recordedAt: at).changes, to: &d)
        try send(try CapturePlanner.confirmOrigin(.differentCorner(xTurnDeg: 90), buildingID: "B-1", in: d,
                                                  engineerID: engineer, recordedAt: at).changes, to: &d)
        XCTAssertEqual(OriginCheck.describeCurrentOrigin(buildingID: "B-1", in: d),
                       OriginWords(d.floorplan.buildings[0].values), "words match right after confirming")

        // Dining room east of the kitchen, sharing the kitchen's east wall (faces 6 in apart), 14 ft deep.
        let dining = room("R-2", "Dining room", prefix: "d", corners: [p(15.5, -2), p(30, -2), p(30, 12), p(15.5, 12)])
        try send(try CapturePlanner.roomScanned(dining, buildingID: "B-1", in: d, engineerID: engineer,
                                                recordedAt: at).plan.changes, to: &d)

        let written = OriginWords(d.floorplan.buildings[0].values)
        let actual = OriginCheck.describeCurrentOrigin(buildingID: "B-1", in: d)
        if written != actual {
            XCTAssertFalse(OriginCheck.problems(in: d).isEmpty,
                           "written origin '\(written.origin)' no longer matches the numbers ('\(actual.origin)'), "
                           + "so sealing must be blocked")
        }
    }

    // Building setup's ready-made words all say "OUTSIDE corner". A room scan only sees the inside faces, and a wall
    // seen from one side "stays on that face" (FloorPlanMerger header), so every scanned corner is an inside corner,
    // about a wall thickness from the outside one. "The origin on the plan is the building setup corner" then writes
    // an outside corner over numbers measured from the inside corner, and nothing flags it.
    func testInsideScanCornerConfirmedAsTheOutsideCornerIsNotFlagged() throws {
        var d = makeDraft()
        try VisitChange.upsertBuilding(building()).apply(to: &d)
        let kitchen = room("R-1", "Kitchen", prefix: "k", corners: [p(0, 0), p(15, 0), p(15, 12), p(0, 12)])
        try send(try CapturePlanner.roomScanned(kitchen, buildingID: "B-1", in: d, engineerID: engineer,
                                                recordedAt: at).plan.changes, to: &d)
        try send(try CapturePlanner.confirmOrigin(.matchesBuildingSetup, buildingID: "B-1", in: d, engineerID: engineer,
                                                  recordedAt: at).changes, to: &d)
        let words = d.floorplan.buildings[0].values.origin.lowercased()
        let atZero = d.floorplan.walls.contains { abs($0.values.start.xFt) < 0.05 && abs($0.values.start.yFt) < 0.05 }
        if words.contains("outside corner") && atZero {
            XCTAssertFalse(OriginCheck.problems(in: d).isEmpty && d.floorplan.buildings[0].evidence.note == nil,
                           "an outside corner is written but (0, 0) is the scanned inside face corner; at least a "
                           + "warning or note is expected")
        }
    }
}
