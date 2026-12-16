import CaptureModels
import XCTest
@testable import FloorPlan

// A3 (first iPhone test): furniture hid one side of a room; only ~5 ft of a ~12 ft side was captured, the outline was
// not closed, and nothing said so. Also a 1 ft x 5' 7" stub in a room with 8 ft ceilings was saved as a wall.
// Made-up rooms.
final class RoomGapsTests: XCTestCase {
    func send(_ changes: [VisitChange], to d: inout VisitDraft) throws {
        for c in changes { try JSONDecoder().decode(VisitChange.self, from: JSONEncoder().encode(c)).apply(to: &d) }
    }

    /// A 10 x 12 ft bedroom whose east side was captured for only 5 ft (furniture in the way).
    func partlyCaptured() -> ScannedRoom {
        ScannedRoom(roomID: "R-1", name: "Bedroom", floor: .first, frame: "session:A", walls: [
            scanWall("b-s", p(0, 0), p(10, 0)),
            scanWall("b-e", p(10, 0), p(10, 5)),
            scanWall("b-n", p(10, 12), p(0, 12)),
            scanWall("b-w", p(0, 12), p(0, 0)),
        ], openings: [], scanFile: PackageFormat.roomScan("R-1"))
    }

    func scanned(_ r: ScannedRoom) throws -> VisitDraft {
        var d = makeDraft()
        try send(try CapturePlanner.roomScanned(r, buildingID: "B-1", in: d, engineerID: engineer, recordedAt: at)
            .plan.changes, to: &d)
        // Origin at the south-west corner, +x east, so the numbers read like the corners above.
        try send(try CapturePlanner.setOrigin(.points(origin: p(0, 0), xToward: p(10, 0)), buildingID: "B-1", in: d,
                                              engineerID: engineer, recordedAt: at).changes, to: &d)
        return d
    }

    func gapKey(_ d: VisitDraft) -> String { RoomGaps.all(in: d)[0].gap.key }

    func testClosedRoomHasNoGaps() throws {
        let d = try scanned(room("R-1", prefix: "a", corners: [p(0, 0), p(12, 0), p(12, 10), p(0, 10)]))
        XCTAssertEqual(RoomGaps.all(in: d).count, 0)
        XCTAssertEqual(RoomGaps.unresolved(in: d), [])
        XCTAssertNil(d.floorplan.rooms[0].evidence.note)
    }

    func testPartlyCapturedSideIsOneGapWithWhereAndHowLong() throws {
        let d = try scanned(partlyCaptured())
        let all = RoomGaps.all(in: d)
        XCTAssertEqual(all.count, 1)
        let g = all[0].gap
        XCTAssertNil(all[0].decision)
        XCTAssertEqual(g.lengthFt, 7)
        XCTAssertEqual(g.fromWallID, "W-2"); XCTAssertEqual(g.fromEnd, .end)
        XCTAssertEqual(g.toWallID, "W-3"); XCTAssertEqual(g.toEnd, .start)
        XCTAssertEqual(g.whereText, "between W-2 and W-3, from (x 10' 0\", y 5' 0\") to (x 10' 0\", y 12' 0\")")
        XCTAssertEqual(g.sizeText, "gap of about 7' 0\"")
        let open = RoomGaps.unresolved(in: d)
        XCTAssertEqual(open.map(\.message), ["R-1 Bedroom: outline not closed, gap of about 7' 0\" between W-2 and W-3, "
                                             + "from (x 10' 0\", y 5' 0\") to (x 10' 0\", y 12' 0\"). Rescan, tape it, "
                                             + "mark it as an open side, or give a reason."])
        XCTAssertEqual(d.floorplan.rooms[0].evidence.note,
                       "Automatic note: Outline not closed: gap of about 7' 0\" between W-2 and W-3; not dealt with yet.")
        XCTAssertEqual(d.floorplan.walls.count, 4, "the missing wall is never made up")
    }

    func testEachAnswerAndTheNote() throws {
        var d = try scanned(partlyCaptured())
        let key = gapKey(d)
        let sink = MemoryEventSink()
        func decide(_ x: GapDecision) throws {
            try send(try CapturePlanner.decideGap(x, gapKey: key, buildingID: "B-1", in: d, engineerID: engineer,
                                                  recordedAt: at, sink: sink).changes, to: &d)
        }
        try decide(.rescan)
        XCTAssertEqual(RoomGaps.unresolved(in: d).count, 1, "a rescan closes it only once it is done")
        XCTAssertTrue(RoomGaps.unresolved(in: d)[0].message.contains("(rescan chosen, not rescanned yet)"))
        XCTAssertTrue(d.floorplan.rooms[0].evidence.note!.hasSuffix("; engineer chose to rescan (not done yet)."))

        try decide(.taped(lengthFt: 7.25))
        XCTAssertEqual(RoomGaps.unresolved(in: d), [])
        XCTAssertTrue(d.floorplan.rooms[0].evidence.note!.hasSuffix("; engineer taped it: 7' 3\"."))

        try decide(.openSide)
        XCTAssertTrue(d.floorplan.rooms[0].evidence.note!.hasSuffix("; engineer: open side, no wall."))
        XCTAssertEqual(d.floorplan.walls.count, 4)

        try decide(.reason("Furniture in the way."))
        XCTAssertEqual(d.floorplan.rooms[0].evidence.note,
                       "Automatic note: Outline not closed: gap of about 7' 0\" between W-2 and W-3; "
                       + "engineer: Furniture in the way.")
        XCTAssertEqual(RoomGaps.unresolved(in: d), [])
        XCTAssertThrowsError(try CapturePlanner.decideGap(.reason("  "), gapKey: key, buildingID: "B-1", in: d,
                                                          engineerID: engineer, recordedAt: at))
        XCTAssertThrowsError(try CapturePlanner.decideGap(.taped(lengthFt: 0), gapKey: key, buildingID: "B-1", in: d,
                                                          engineerID: engineer, recordedAt: at))
        XCTAssertEqual(sink.events.filter { $0.event == .captureOutlineGapResolved }.map { $0.fields["decision"] },
                       ["rescan", "taped", "open_side", "reason"])
        XCTAssertTrue(sink.events.contains { $0.event == .captureOutlineGapFound && $0.fields["room_id"] == "R-1" })
        XCTAssertTrue(sink.events.allSatisfy { Set($0.fields.keys).isDisjoint(with: LogPolicy.neverLogFields) })
    }

    func testEngineerNoteIsKeptAndAutomaticPartRecomputed() throws {
        var d = try scanned(partlyCaptured())
        var r = d.floorplan.rooms[0]
        r.evidence.note = "Owner says the ceiling was lowered. " + (r.evidence.note ?? "")
        try VisitChange.upsertRoom(r).apply(to: &d)
        try send(try CapturePlanner.decideGap(.reason("furniture in the way"), gapKey: gapKey(d), buildingID: "B-1",
                                              in: d, engineerID: engineer, recordedAt: at).changes, to: &d)
        XCTAssertEqual(d.floorplan.rooms[0].evidence.note,
                       "Owner says the ceiling was lowered. Automatic note: Outline not closed: gap of about 7' 0\" "
                       + "between W-2 and W-3; engineer: furniture in the way.")

        // A rescan that closes the outline: the automatic part goes, the engineer's note stays.
        var full = room("R-1", "Bedroom", prefix: "c", corners: [p(0, 0), p(10, 0), p(10, 12), p(0, 12)])
        full.scanFile = PackageFormat.roomScan("R-1")
        try send(try CapturePlanner.roomScanned(full, buildingID: "B-1", in: d, engineerID: engineer, recordedAt: at)
            .plan.changes, to: &d)
        XCTAssertEqual(RoomGaps.all(in: d).count, 0)
        XCTAssertEqual(d.floorplan.rooms[0].evidence.note, "Owner says the ceiling was lowered.")
    }

    func testGapAtACornerAndAWholeMissingSide() throws {
        // West side not captured at all: the gap runs the whole 12 ft between the north and south walls.
        let r = ScannedRoom(roomID: "R-1", name: "Office", floor: .first, frame: "session:A", walls: [
            scanWall("o-s", p(0, 0), p(10, 0)), scanWall("o-e", p(10, 0), p(10, 12)), scanWall("o-n", p(10, 12), p(0, 12)),
        ], openings: [], scanFile: nil)
        let d = try scanned(r)
        let all = RoomGaps.all(in: d)
        XCTAssertEqual(all.map(\.gap.lengthFt), [12])
        XCTAssertEqual(all[0].gap.betweenText, "between W-1 and W-3")
    }

    func testSharedWallRunningPastACornerIsNotAGap() throws {
        // A long hallway shares its wall with a short room: the merged wall runs past the room's corner.
        var d = makeDraft()
        let small = room("R-1", "Closet", prefix: "c", corners: [p(0, 0), p(6, 0), p(6, 5), p(0, 5)])
        let hall = room("R-2", "Hallway", prefix: "h", corners: [p(0, 5.4), p(20, 5.4), p(20, 9), p(0, 9)])
        for r in [small, hall] {
            try send(try CapturePlanner.roomScanned(r, buildingID: "B-1", in: d, engineerID: engineer, recordedAt: at)
                .plan.changes, to: &d)
        }
        XCTAssertEqual(d.floorplan.walls.filter { $0.values.side == .interior }.count, 1)
        XCTAssertEqual(RoomGaps.all(in: d).count, 0)
    }

    // MARK: possible furniture

    /// A closed 10 x 10 ft room (8 ft ceiling) with a 1 ft x 5' 7" piece standing in it, and a full-height 1 ft
    /// return (not furniture).
    func roomWithStub() -> ScannedRoom {
        var r = room("R-1", "Bedroom", prefix: "s", corners: [p(0, 0), p(10, 0), p(10, 10), p(0, 10)])
        r.walls.append(scanWall("stub", p(4, 6), p(5, 6), heightFt: 5.6))
        r.walls.append(scanWall("return", p(10, 3), p(9, 3), heightFt: 8))
        return r
    }

    func testShortLowPieceIsAskedAboutNotRemoved() throws {
        let d = try scanned(roomWithStub())
        let state = try CaptureState.load(from: d)
        let f = RoomGaps.possibleFurniture(in: state)
        XCTAssertEqual(f.map(\.surfaceIdentifier), ["stub"])
        let wallID = try XCTUnwrap(f[0].wallID)
        XCTAssertEqual(f[0].question, "\(wallID) in R-1 is 1' 0\" long and 5' 7 3/16\" high (room 8' 0\"): may be "
                       + "furniture. Keep or remove?")
        XCTAssertTrue(d.floorplan.walls.contains { $0.id == wallID }, "never removed silently")
        let open = RoomGaps.unresolved(in: d)
        XCTAssertEqual(open.count, 1, "only the furniture question: the stub is not counted as a gap")
        XCTAssertEqual(open[0].message, f[0].question)
        XCTAssertTrue(d.floorplan.rooms[0].evidence.note!.contains("\(wallID) (1' 0\" long, 5' 7 3/16\" high) may be furniture"))
    }

    func testRemoveDropsTheSurfaceAndKeepKeepsIt() throws {
        var d = try scanned(roomWithStub())
        let wallID = try XCTUnwrap(RoomGaps.possibleFurniture(in: try CaptureState.load(from: d))[0].wallID)
        let sink = MemoryEventSink()
        try send(try CapturePlanner.decideFurniture(.keep, surfaceIdentifier: "stub", buildingID: "B-1", in: d,
                                                    engineerID: engineer, recordedAt: at, sink: sink).changes, to: &d)
        XCTAssertTrue(d.floorplan.walls.contains { $0.id == wallID })
        XCTAssertTrue(d.floorplan.rooms[0].evidence.note!.contains("engineer kept it as a wall"))
        // Kept: a wall on the plan, but a piece standing free in the room is not part of the outline (no gaps).
        XCTAssertEqual(RoomGaps.unresolved(in: d), [])

        try send(try CapturePlanner.decideFurniture(.remove, surfaceIdentifier: "stub", buildingID: "B-1", in: d,
                                                    engineerID: engineer, recordedAt: at, sink: sink).changes, to: &d)
        XCTAssertFalse(d.floorplan.walls.contains { $0.id == wallID })
        XCTAssertFalse(d.floorplan.rooms[0].values.wallIDs.contains(wallID))
        XCTAssertEqual(RoomGaps.unresolved(in: d), [])
        XCTAssertNil(d.floorplan.rooms[0].evidence.note)
        XCTAssertEqual(sink.events.filter { $0.event == .capturePossibleFurnitureResolved }.map { $0.fields["decision"] },
                       ["keep", "remove"])
    }
}
