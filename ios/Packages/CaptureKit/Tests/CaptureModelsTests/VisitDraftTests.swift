import Foundation
import XCTest
@testable import CaptureModels

func makeDraft() -> VisitDraft {
    VisitDraft(visitID: "V20261218-K7Q2M9XA",
               project: ProjectRef(projectNumber: "0000000001", address: "100 Example Street", jobType: .remodel),
               engineer: EngineerRef(engineerID: "ENG-0007", name: "Sample Engineer (fictional)"),
               startedAt: "2026-12-18T17:02:00Z",
               device: Manifest.Device(model: "iPad", osVersion: "18.0", appVersion: "0.1.0", appBuild: "1"),
               standinsActive: ["question_source"], checklist: [], standardListVersion: "0.1-draft",
               fable: .init(status: .standin, schemaVersion: nil), questions: nil)
}

final class VisitDraftTests: XCTestCase {
    func testChangesApplyAndJournalAsJSON() throws {
        var d = makeDraft()
        let ev = Evidence(method: .scan, recordedBy: "ENG-0007", recordedAt: "2026-12-18T17:12:00Z",
                          nullReasons: ["bearing": "Not confirmed on site"])
        let wall = Record(id: "W-1", values: WallValues(buildingID: "B-1", floorID: .first, start: .init(xFt: 0, yFt: 0),
                                                        end: .init(xFt: 40, yFt: 0), wallTypeID: "WT-1", thicknessIn: 5.5,
                                                        heightFt: 8, side: .exterior), evidence: ev)
        let changes: [VisitChange] = [.upsertWall(wall), .addRoomScan(roomID: "R-1"),
                                      .setItemProgress(itemID: "RM-1", progress: .init(status: .done, captures: ["R-1"]))]
        for c in changes {
            // Every change must survive the journal: encode, decode, apply.
            let back = try JSONDecoder().decode(VisitChange.self, from: JSONEncoder().encode(c))
            XCTAssertEqual(back, c)
            try back.apply(to: &d)
        }
        XCTAssertEqual(d.floorplan.walls.first?.values.lengthFt, 40)
        XCTAssertEqual(d.allElementIDs, ["W-1"])
        var moved = wall
        moved.values.end = .init(xFt: 39.96, yFt: 0)
        try VisitChange.upsertWall(moved).apply(to: &d)
        XCTAssertEqual(d.floorplan.walls.count, 1, "upsert replaces by ID")
    }

    func testRemovalNeedsSourceAndSealBlocksChanges() throws {
        var d = makeDraft()
        let ev = Evidence(method: .seen, recordedBy: "ENG-0007", recordedAt: "2026-12-18T17:12:00Z")
        let w = Record(id: "W-5", values: WallValues(buildingID: "B-1", floorID: .first, start: .init(xFt: 12.5, yFt: 0),
                                                     end: .init(xFt: 12.5, yFt: 30), wallTypeID: nil, thicknessIn: nil,
                                                     heightFt: 8, side: .interior, status: .toBeRemoved, bearing: true),
                       evidence: ev)
        XCTAssertThrowsError(try VisitChange.upsertWall(w).apply(to: &d)) {
            XCTAssertEqual($0 as? VisitChangeError, .removalNeedsSource)
        }
        try VisitChange.seal(endedAt: "2026-12-18T18:01:00Z").apply(to: &d)
        XCTAssertEqual(d.state, .sealed)
        XCTAssertThrowsError(try VisitChange.addRoomScan(roomID: "R-2").apply(to: &d)) {
            XCTAssertEqual($0 as? VisitChangeError, .visitSealed)
        }
    }

    func testSealedVisitCanStillBeLinkedAndFloorsArePerBuilding() throws {
        var d = makeDraft()
        d.project.projectNumber = nil
        let ev = Evidence(method: .measured, recordedBy: "ENG-0007", recordedAt: "2026-12-18T17:10:00Z")
        for b in ["B-1", "B-2"] {
            try VisitChange.upsertFloor(Record(id: "first", values: FloorValues(buildingID: b, levelFt: 0, ceilingHeightFt: 8,
                                                                              floorDepthIn: 8, roofSlopeInPerFt: 4), evidence: ev)).apply(to: &d)
        }
        XCTAssertEqual(d.floorplan.floors.map(\.values.buildingID), ["B-1", "B-2"], "two buildings, two first floors")
        try VisitChange.seal(endedAt: "2026-12-18T18:00:00Z").apply(to: &d)
        try VisitChange.linkProject(projectNumber: "0000000003").apply(to: &d)
        XCTAssertEqual(d.project.projectNumber, "0000000003")
        XCTAssertThrowsError(try VisitChange.addRoomScan(roomID: "R-9").apply(to: &d))
    }

    func testLinkProjectLater() throws {
        var d = makeDraft()
        d.project.projectNumber = nil
        XCTAssertThrowsError(try VisitChange.linkProject(projectNumber: "12").apply(to: &d))
        try VisitChange.linkProject(projectNumber: "0000000002").apply(to: &d)
        XCTAssertEqual(d.structure.projectNumber, "0000000002")
    }
}
