import CaptureModels
import XCTest
@testable import FloorPlan

final class WallTypesTests: XCTestCase {
    /// A draft with the rectangle house merged in (walls W-1..W-4, door O-1 and window O-2 on W-1).
    func mergedDraft() throws -> VisitDraft {
        let rm = room("R-1", prefix: "a", corners: [p(0, 0), p(40, 0), p(40, 30), p(0, 30)], openings: [
            opening("door1", .door, wall: "a-w1", centre: p(7.5, 0), widthFt: 3, heightFt: 6.67, bottomFt: 0),
            opening("win1", .window, wall: "a-w1", centre: p(27.5, 0), widthFt: 5, heightFt: 4, bottomFt: 3)])
        var d = makeDraft()
        try apply(try FloorPlanMerger().merge(input([rm], origin: .wallEnd(wallIdentifier: "a-w1", end: .start))), to: &d)
        return d
    }

    func testMakeWallTypeAtOpening() throws {
        let d = try mergedDraft()
        let wt = try WallTypes.makeWallType(from: .init(thicknessText: "5 1/2\"", includesFinishes: true, wallID: "W-1",
                                                        openingID: "O-1", studWidthText: "1 1/2", studDepthText: nil,
                                                        nullReasons: ["stud_depth_in": "Studs not visible"]),
                                            in: d, engineerID: engineer, recordedAt: at, photos: ["IMG_010"])
        XCTAssertEqual(wt.id, "WT-1")
        XCTAssertEqual(wt.values.thicknessIn, 5.5)
        XCTAssertEqual(wt.values.studWidthIn, 1.5)
        XCTAssertNil(wt.values.studDepthIn)
        XCTAssertEqual(wt.values.measuredAtOpeningID, "O-1")
        XCTAssertEqual(wt.evidence.method, .measured)
        XCTAssertEqual(wt.evidence.photos, ["IMG_010"])
        XCTAssertEqual(wt.evidenceProblems(), [])
    }

    func testMakeWallTypeRefusesBadInput() throws {
        let d = try mergedDraft()
        func make(_ m: WallTypes.AtOpening) throws { _ = try WallTypes.makeWallType(from: m, in: d, engineerID: engineer,
                                                                                    recordedAt: at) }
        XCTAssertThrowsError(try make(.init(thicknessText: "5.5", includesFinishes: true, wallID: "W-2",
                                            openingID: "O-1", studWidthText: "1.5", studDepthText: "3.5"))) {
            XCTAssertEqual($0 as? WallTypeError, .openingNotInWall(openingID: "O-1", wallID: "W-2"))
        }
        XCTAssertThrowsError(try make(.init(thicknessText: nil, includesFinishes: true, wallID: "W-1", openingID: "O-1",
                                            studWidthText: "1.5", studDepthText: "3.5"))) {
            XCTAssertEqual($0 as? WallTypeError, .reasonRequired(field: "thickness_in"))
        }
        XCTAssertThrowsError(try make(.init(thicknessText: "55", includesFinishes: true, wallID: "W-1", openingID: "O-1",
                                            studWidthText: "1.5", studDepthText: "3.5"))) {
            XCTAssertEqual($0 as? WallTypeError, .entry(field: "thickness_in", problem: .tooLarge(maxIn: 48)))
        }
        XCTAssertThrowsError(try make(.init(thicknessText: "40", includesFinishes: true, wallID: "W-1", openingID: "O-1",
                                            studWidthText: "1.5", studDepthText: "3.5"))) {
            XCTAssertEqual($0 as? WallTypeError, .thicknessOutOfRange(40))
        }
        XCTAssertThrowsError(try make(.init(thicknessText: "5.5", includesFinishes: true, wallID: "W-9", openingID: nil,
                                            studWidthText: "1.5", studDepthText: "3.5"))) {
            XCTAssertEqual($0 as? WallTypeError, .unknownWall("W-9"))
        }
        // Not sure whether finishes are included, with a reason: fine.
        XCTAssertNoThrow(try make(.init(thicknessText: "4 1/2", includesFinishes: nil, wallID: "W-1", openingID: nil,
                                        studWidthText: "1.5", studDepthText: "3.5",
                                        nullReasons: ["includes_finishes": "Jamb trim hides the edge"])))
    }

    func testApplyTypeThicknessToEveryWallOfTheType() throws {
        var d = try mergedDraft()
        let wt = try WallTypes.makeWallType(from: .init(thicknessText: "5.5", includesFinishes: true, wallID: "W-1",
                                                        openingID: "O-1", studWidthText: "1.5", studDepthText: "3.5"),
                                            in: d, engineerID: engineer, recordedAt: at)
        try VisitChange.upsertWallType(wt).apply(to: &d)
        for id in ["W-1", "W-2", "W-3"] {
            let w = try WallTypes.assign("WT-1", to: d.floorplan.walls.first { $0.id == id }!, types: d.floorplan.wallTypes)
            try VisitChange.upsertWall(w).apply(to: &d)
        }
        let w4 = try WallTypes.assign(nil, unsureReason: "Can't tell if it matches WT-1: no opening",
                                      to: d.floorplan.walls[3], types: d.floorplan.wallTypes)
        try VisitChange.upsertWall(w4).apply(to: &d)

        for w in d.floorplan.walls.prefix(3) {
            XCTAssertEqual(w.values.thicknessIn, 5.5)
            XCTAssertEqual(w.evidence.methodByField["thickness_in"], .measured)
            XCTAssertNil(w.evidence.nullReasons["thickness_in"])
            XCTAssertEqual(w.evidenceProblems(), [])
        }
        let last = d.floorplan.walls[3]
        XCTAssertNil(last.values.thicknessIn)
        XCTAssertEqual(last.evidence.nullReasons["wall_type_id"], "Can't tell if it matches WT-1: no opening")
        XCTAssertEqual(last.evidence.nullReasons["thickness_in"],
                       "No wall type, so no thickness: Can't tell if it matches WT-1: no opening")
        XCTAssertEqual(last.evidenceProblems(), [])

        // Re-measured type: every wall of the type follows.
        var wt2 = wt
        wt2.values.thicknessIn = 6
        let changes = WallTypes.changesAfterTypeUpdate(wt2, in: d)
        XCTAssertEqual(changes.count, 3)
        try VisitChange.upsertWallType(wt2).apply(to: &d)
        for c in changes { try c.apply(to: &d) }
        XCTAssertEqual(d.floorplan.walls.compactMap(\.values.thicknessIn), [6, 6, 6])
    }

    func testTypeWithoutThicknessAndMissingType() throws {
        let d = try mergedDraft()
        var t = Record(id: "WT-1", values: WallTypeValues(thicknessIn: nil, includesFinishes: nil, measuredAtWallID: "W-1",
                                                          measuredAtOpeningID: nil, studWidthIn: nil, studDepthIn: nil),
                       evidence: Evidence(method: nil, recordedBy: engineer, recordedAt: at,
                                          nullReasons: ["thickness_in": "No opening reachable"]))
        t.evidence.nullReasons["includes_finishes"] = "Not seen"
        var w = d.floorplan.walls[0]
        w.values.wallTypeID = "WT-1"
        let out = WallTypes.apply([t], to: [w])[0]
        XCTAssertNil(out.values.thicknessIn)
        XCTAssertEqual(out.evidence.nullReasons["thickness_in"], "Wall type WT-1 has no thickness: No opening reachable")
        XCTAssertEqual(out.evidenceProblems(), [])

        w.values.wallTypeID = "WT-7"
        let missing = WallTypes.apply([t], to: [w])[0]
        XCTAssertEqual(missing.evidence.nullReasons["thickness_in"], "Wall type WT-7 not found in this visit")
        XCTAssertThrowsError(try WallTypes.assign("WT-7", to: w, types: [t]))
        XCTAssertThrowsError(try WallTypes.assign(nil, unsureReason: "  ", to: w, types: [t])) {
            XCTAssertEqual($0 as? WallTypeError, .reasonRequired(field: "wall_type_id"))
        }
    }
}
