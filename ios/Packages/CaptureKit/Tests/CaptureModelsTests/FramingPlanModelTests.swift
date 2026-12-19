import Foundation
import XCTest
@testable import CaptureModels

/// Framing on the plan: the file's shape, the rules (the same ones the Python validator checks), and the changes
/// that keep the plan free of dangling links.
final class FramingPlanModelTests: XCTestCase {
    let sketchPackage = repoRoot.appendingPathComponent("samples/packages/0000000001/V20261229-S5N4H8ZD")

    func load<T: Decodable>(_ t: T.Type, _ pkg: URL, _ name: String) throws -> T {
        try JSONDecoder().decode(t, from: Data(contentsOf: pkg.appendingPathComponent(name)))
    }

    /// The sample's floor plan, members and framing as a draft (enough for the rules).
    func draft(_ pkg: URL? = nil) throws -> VisitDraft {
        let pkg = pkg ?? samplePackage
        var d = VisitDraft(visitID: pkg.lastPathComponent,
                           project: ProjectRef(projectNumber: "0000000001", address: "100 Example Street (made up)", jobType: .remodel),
                           engineer: EngineerRef(engineerID: "ENG-0007", name: "Sample Engineer (fictional)"),
                           startedAt: "2026-12-18T17:02:00Z",
                           device: Manifest.Device(model: "iPad", osVersion: "18.0", appVersion: "0.1.0", appBuild: "1"),
                           standinsActive: [], checklist: [], standardListVersion: "0.1-draft",
                           fable: .init(status: .standin, schemaVersion: nil), questions: nil)
        d.floorplan = try load(FloorplanFile.self, pkg, "floorplan.json")
        d.structure = try load(StructureFile.self, pkg, "structure.json")
        let f = try load(FramingPlanFile.self, pkg, "framing_plan.json")
        d.framingRuns = f.runs
        d.sketchRooms = f.sketchRooms
        return d
    }

    func problems(_ pkg: URL? = nil, _ edit: (inout VisitDraft) -> Void) throws -> [String] {
        var d = try draft(pkg)
        edit(&d)
        return FramingRules.problems(d)
    }

    func run(_ d: inout VisitDraft, _ id: String, _ edit: (inout Record<FramingRunValues>) -> Void) {
        let i = d.framingRuns!.firstIndex { $0.id == id }!
        edit(&d.framingRuns![i])
    }

    func assertProblem(_ needle: String, _ pkg: URL? = nil, file: StaticString = #filePath, line: UInt = #line,
                       _ edit: (inout VisitDraft) -> Void) throws {
        let p = try problems(pkg, edit)
        XCTAssertTrue(p.contains { $0.contains(needle) }, "expected \(needle), got \(p)", file: file, line: line)
    }

    // MARK: the file

    func testSketchSampleRoundTripsToo() throws {
        try assertRoundTrip(FramingPlanFile.self, sketchPackage.appendingPathComponent("framing_plan.json"))
    }

    func testRunHoldsWhereNotWhat() throws {
        let f = try load(FramingPlanFile.self, samplePackage, "framing_plan.json")
        XCTAssertEqual(f.runs.map(\.values.kind), [.joists, .ceilingJoists, .header, .post, .bearingWall, .rafters])
        XCTAssertEqual(f.runs.map(\.values.shape), [.area, .area, .line, .point, .line, .area])
        // No size, spacing or direction in a run: one source of truth, the member.
        guard case .object(let o)? = try? PackageJSON.tree(f.runs[0]) else { return XCTFail() }
        XCTAssertEqual(Set(o.keys), ["id", "kind", "member_id", "wall_id", "building_id", "floor_id", "room_id", "shape", "points",
                                     "frame", "method", "method_by_field", "photos", "notes", "recorded_by", "recorded_at",
                                     "null_reasons", "note"])
    }

    func testNothingPlacedMeansNoFile() throws {
        var d = try draft()
        d.framingRuns = nil; d.sketchRooms = nil
        XCTAssertNil(d.framingPlanFile)
        XCTAssertEqual(FramingRules.problems(d), [])
        d.framingRuns = []; d.sketchRooms = []
        XCTAssertNil(d.framingPlanFile)
    }

    func testKindShapeAndMemberTypeTables() {
        XCTAssertEqual(FramingKind.allCases.map(\.shape), [.area, .area, .area, .line, .line, .line, .point, .line])
        for t in MemberType.allCases {
            if t == .stud { XCTAssertNil(FramingKind(memberType: t)) } else { XCTAssertEqual(FramingKind(memberType: t)?.memberType, t) }
        }
        XCTAssertNil(FramingKind.bearingWall.memberType)
    }

    // MARK: rules

    func testSamplesHaveNoProblems() throws {
        XCTAssertEqual(FramingRules.problems(try draft()), [])
        XCTAssertEqual(FramingRules.problems(try draft(sketchPackage)), [])
    }

    func testEveryBrokenRunIsCaught() throws {
        try assertProblem("ID is used twice") { d in self.run(&d, "FP-2") { $0.id = "FP-1" } }
        try assertProblem("member 'J-9' does not exist") { d in self.run(&d, "FP-1") { $0.values.memberID = "J-9" } }
        try assertProblem("does not match member 'CJ-1'") { d in self.run(&d, "FP-1") { $0.values.memberID = "CJ-1" } }
        try assertProblem("needs member_id") { d in self.run(&d, "FP-4") { $0.values.memberID = nil } }
        try assertProblem("drawn as line, not area") { d in self.run(&d, "FP-3") { $0.values.shape = .area } }
        try assertProblem("an area needs at least 3") { d in self.run(&d, "FP-1") { $0.values.points = Array($0.values.points!.prefix(2)) } }
        try assertProblem("a line needs exactly 2") { d in self.run(&d, "FP-3") { $0.values.points = [$0.values.points![0], $0.values.points![0]] } }
        try assertProblem("a point needs exactly 1") { d in self.run(&d, "FP-4") { $0.values.points! += $0.values.points! } }
        try assertProblem("'points' is null without a reason") { d in self.run(&d, "FP-6") { $0.evidence.nullReasons = [:] } }
        try assertProblem("too short") { d in self.run(&d, "FP-6") { $0.evidence.nullReasons = ["points": " ? "] } }
        try assertProblem("reason given for 'points', which has a value") { d in self.run(&d, "FP-4") { $0.evidence.nullReasons = ["points": "Not sure"] } }
        try assertProblem("has a position but no method") { d in self.run(&d, "FP-4") { $0.evidence.method = nil } }
        try assertProblem("no position, so no method") { d in self.run(&d, "FP-6") { $0.evidence.method = .seen } }
        try assertProblem("wall 'W-99' does not exist") { d in self.run(&d, "FP-5") { $0.values.wallID = "W-99" } }
        try assertProblem("wall 'W-1' is not marked bearing") { d in self.run(&d, "FP-5") { $0.values.wallID = "W-1" } }
        try assertProblem("needs wall_id") { d in self.run(&d, "FP-5") { $0.values.wallID = nil; $0.evidence.nullReasons = ["points": "Not sure"] } }
        try assertProblem("the wall holds the position") { d in
            self.run(&d, "FP-5") { $0.values.points = [PlanPoint(xFt: 12.5, yFt: 0), PlanPoint(xFt: 12.5, yFt: 30)]; $0.evidence.method = .seen }
        }
        try assertProblem("only a bearing wall run has wall_id") { d in self.run(&d, "FP-3") { $0.values.wallID = "W-1" } }
        try assertProblem("floor 'third' does not exist") { d in self.run(&d, "FP-1") { $0.values.floorID = .third } }
        try assertProblem("building 'B-9' does not exist") { d in self.run(&d, "FP-1") { $0.values.buildingID = "B-9" } }
        try assertProblem("room 'R-9' does not exist") { d in self.run(&d, "FP-1") { $0.values.roomID = "R-9" } }
        try assertProblem("room 'R-3' is on another floor") { d in self.run(&d, "FP-1") { $0.values.roomID = "R-3" } }
        try assertProblem("frame must be 'floorplan'") { d in self.run(&d, "FP-4") { $0.values.frame = .sketch; $0.evidence.method = .estimated } }
        try assertProblem("unknown field 'kind'") { d in self.run(&d, "FP-4") { $0.evidence.nullReasons = ["kind": "Not sure"] } }
        try assertProblem("already has a bearing wall run") { d in
            var copy = d.framingRuns!.first { $0.id == "FP-5" }!
            copy.id = "FP-7"
            d.framingRuns!.append(copy)
        }
    }

    func testEveryBrokenSketchIsCaught() throws {
        let s = sketchPackage
        try assertProblem("frame must be 'sketch'", s) { d in self.run(&d, "FP-4") { $0.values.frame = .floorplan; $0.evidence.method = .seen } }
        try assertProblem("always method 'estimated'", s) { d in self.run(&d, "FP-4") { $0.evidence.method = .measured } }
        try assertProblem("'wall_id' is null without a reason", s) { d in self.run(&d, "FP-5") { $0.evidence.nullReasons = [:] } }
        try assertProblem("sketch room 'SK-9' does not exist", s) { d in self.run(&d, "FP-1") { $0.values.sketchRoomID = "SK-9" } }
        try assertProblem("can't name a scanned room", s) { d in self.run(&d, "FP-1") { $0.values.roomID = "R-1" } }
        try assertProblem("a sketch is always method 'estimated'", s) { d in d.sketchRooms![0].evidence.method = .scan }
        // A floor scanned later: the sketch can't stay beside the scan.
        try assertProblem("this floor has scanned walls, so it can't have a sketch", s) { d in
            d.floorplan.walls.append(Record(id: "W-1", values: WallValues(buildingID: "B-1", floorID: .first, start: PlanPoint(xFt: 0, yFt: 0),
                                                                          end: PlanPoint(xFt: 40, yFt: 0), wallTypeID: nil, thicknessIn: nil,
                                                                          heightFt: nil, side: .exterior),
                                            evidence: Evidence(method: .scan, recordedBy: "ENG-0007", recordedAt: "2026-12-29T17:12:00Z")))
        }
    }

    func testFrameFollowsTheFloorsWalls() throws {
        let d = try draft()
        XCTAssertEqual(FramingRules.frame(buildingID: "B-1", floor: .first, in: d), .floorplan)
        XCTAssertEqual(FramingRules.frame(buildingID: "B-1", floor: .third, in: d), .sketch)
        XCTAssertEqual(FramingRules.frame(buildingID: "B-1", floor: .first, in: try draft(sketchPackage)), .sketch)
        XCTAssertEqual(FramingRules.nextRunID(d), "FP-7")
        XCTAssertEqual(FramingRules.nextSketchRoomID(d), "SK-1")
    }

    // MARK: changes

    func testChangesAreJournaledAndApplied() throws {
        var d = try draft()
        let run = d.framingRuns![0]
        d.framingRuns = nil
        let change = VisitChange.upsertFramingRun(run)
        let back = try JSONDecoder().decode(VisitChange.self, from: JSONEncoder().encode(change))
        XCTAssertEqual(back, change)
        try back.apply(to: &d)
        XCTAssertEqual(d.runs, [run])
        var moved = run
        moved.values.points = nil; moved.evidence.method = nil; moved.evidence.nullReasons = ["points": "Hidden by finishes"]
        try VisitChange.upsertFramingRun(moved).apply(to: &d)
        XCTAssertEqual(d.runs, [moved], "same ID replaces")
        try VisitChange.removeFramingRun(id: run.id).apply(to: &d)
        XCTAssertEqual(d.runs, [])
    }

    func testSealedVisitRefusesFramingChanges() throws {
        var d = try draft()
        d.state = .sealed
        XCTAssertThrowsError(try VisitChange.removeFramingRun(id: "FP-1").apply(to: &d))
        XCTAssertEqual(d.runs.count, 6)
    }

    func testDraftSavedBeforeFramingExistedStillOpens() throws {
        var d = try draft()
        d.framingRuns = nil; d.sketchRooms = nil
        guard case .object(var o) = try PackageJSON.tree(d) else { return XCTFail() }
        XCTAssertNil(o["framingRuns"], "nothing placed: the key is not even written")
        o["framingToCheck"] = nil
        let old = try JSONDecoder().decode(VisitDraft.self, from: JSONEncoder().encode(JSONValue.object(o)))
        XCTAssertEqual(old.runs, [])
        XCTAssertEqual(old, d)
    }

    func testRemovingAMemberRemovesItsRuns() throws {
        var d = try draft()
        try VisitChange.removeElement(id: "J-1").apply(to: &d)
        XCTAssertFalse(d.runs.contains { $0.values.memberID == "J-1" })
        XCTAssertEqual(d.runs.count, 5)
        XCTAssertEqual(FramingRules.problems(d), [])
    }

    func testRemovingABearingWallRemovesItsRun() throws {
        var d = try draft()
        try VisitChange.removeElement(id: "W-5").apply(to: &d)
        XCTAssertFalse(d.runs.contains { $0.values.kind == .bearingWall })
    }

    func testWallNoLongerBearingLosesItsRunWhoeverChangedIt() throws {
        var d = try draft()
        var w = d.floorplan.walls.first { $0.id == "W-5" }!
        try VisitChange.upsertWall(w).apply(to: &d)
        XCTAssertTrue(d.runs.contains { $0.values.wallID == "W-5" }, "still bearing: the run stays")
        w.values.bearing = nil; w.evidence.nullReasons["bearing"] = "Not confirmed on site"
        try VisitChange.upsertWall(w).apply(to: &d)      // e.g. a rescan that lost the mark
        XCTAssertFalse(d.runs.contains { $0.values.wallID == "W-5" })
        XCTAssertEqual(FramingRules.problems(d), [])
    }

    func testRemovingARoomKeepsThePointsAndAsksForACheck() throws {
        var d = try draft()
        let before = d.runs.first { $0.id == "FP-1" }!
        try VisitChange.removeElement(id: "R-1").apply(to: &d)
        let after = d.runs.first { $0.id == "FP-1" }!
        XCTAssertEqual(after.values.points, before.values.points, "points are never moved")
        XCTAssertNil(after.values.roomID)
        XCTAssertEqual(d.framingToCheck, ["FP-1"])
        // Placing it again (or deleting it) clears the flag.
        try VisitChange.upsertFramingRun(after).apply(to: &d)
        XCTAssertEqual(d.framingToCheck, [])
    }

    func testRemovingASketchRoomKeepsItsRuns() throws {
        var d = try draft(sketchPackage)
        try VisitChange.removeSketchRoom(id: "SK-1").apply(to: &d)
        XCTAssertEqual(d.sketches.map(\.id), ["SK-2"])
        XCTAssertNil(d.runs.first { $0.id == "FP-1" }!.values.sketchRoomID)
        XCTAssertEqual(d.runs.count, 6)
        XCTAssertEqual(FramingRules.problems(d), [])
    }

    func testDeletedPhotoLeavesARun() throws {
        var d = try draft()
        run(&d, "FP-4") { $0.evidence.photos = ["IMG_018"] }
        try VisitChange.removePhoto(id: "IMG_018").apply(to: &d)
        XCTAssertEqual(d.runs.first { $0.id == "FP-4" }!.evidence.photos, [])
    }
}
