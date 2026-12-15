import CaptureModels
import XCTest
@testable import FloorPlan

final class FloorPlanMergerTests: XCTestCase {
    /// 40 x 30 ft rectangle, one room, with a door and a window on the south wall.
    func rectangle(frame: String = "session:A", transform: Transform2D = .identity) -> ScannedRoom {
        let corners = [p(0, 0), p(40, 0), p(40, 30), p(0, 30)].map(transform.apply)
        return room("R-1", "Living room", frame: frame, prefix: "a", corners: corners, openings: [
            opening("door1", .door, wall: "a-w1", centre: transform.apply(p(7.5, 0)), widthFt: 3, heightFt: 6.67,
                    bottomFt: 0),
            opening("win1", .window, wall: "a-w1", centre: transform.apply(p(27.5, 0)), widthFt: 5, heightFt: 4,
                    bottomFt: 3),
        ])
    }

    func testRectangleHouse() throws {
        let r = try FloorPlanMerger().merge(input([rectangle()], origin: .wallEnd(wallIdentifier: "a-w1", end: .start)))
        XCTAssertEqual(r.walls.map(\.id), ["W-1", "W-2", "W-3", "W-4"])
        XCTAssertEqual(r.walls[0].pts, [0, 0, 40, 0])
        XCTAssertEqual(r.walls[1].pts, [40, 0, 40, 30])
        XCTAssertEqual(r.walls[2].pts, [40, 30, 0, 30])
        XCTAssertEqual(r.walls[3].pts, [0, 30, 0, 0])
        for w in r.walls {
            XCTAssertEqual(w.values.side, .exterior)
            XCTAssertEqual(w.values.status, .existing)
            XCTAssertEqual(w.values.heightFt, 8)
            XCTAssertNil(w.values.bearing)
            XCTAssertNil(w.values.thicknessIn)
            XCTAssertEqual(w.evidence.method, .scan)
            XCTAssertEqual(w.evidence.nullReasons["bearing"], "Not confirmed on site")
            XCTAssertNotNil(w.evidence.nullReasons["thickness_in"])
            XCTAssertEqual(w.evidenceProblems(), [])
        }
        XCTAssertEqual(r.openings.count, 2)
        let door = r.openings[0], win = r.openings[1]
        XCTAssertEqual(door.id, "O-1"); XCTAssertEqual(door.values.kind, .door)
        XCTAssertEqual(door.values.wallID, "W-1")
        XCTAssertEqual(door.values.offsetFt, 6); XCTAssertEqual(door.values.widthFt, 3)
        XCTAssertEqual(door.values.heightFt, 6.67); XCTAssertEqual(door.values.sillHeightFt, 0)
        XCTAssertEqual(win.values.offsetFt, 25); XCTAssertEqual(win.values.sillHeightFt, 3)
        XCTAssertEqual(r.openings.flatMap { $0.evidenceProblems() }, [])
        XCTAssertEqual(r.rooms.count, 1)
        XCTAssertEqual(r.rooms[0].values.wallIDs, ["W-1", "W-2", "W-3", "W-4"])
        XCTAssertEqual(r.rooms[0].values.ceilingHeightFt, 8)
        XCTAssertEqual(r.rooms[0].values.scanFile, "scans/R-1.usdz")
        XCTAssertEqual(r.rooms[0].values.name, "Living room")
        XCTAssertEqual(r.sharedWallCount, 0)
        XCTAssertEqual(r.warnings, [])
        XCTAssertEqual(r.sources.walls["W-1"], ["a-w1"])
        XCTAssertEqual(r.sources.openings["O-1"], ["door1"])

        var d = makeDraft()
        try apply(r, to: &d)
        XCTAssertEqual(d.floorplan.walls.count, 4)
        XCTAssertEqual(d.floorplan.openings.count, 2)
    }

    func testOriginAtOtherCornerAndEnd() throws {
        // North wall a-w3 runs (40,30) -> (0,30). Its end is the north-west corner; +x runs from there toward the
        // wall's other end (east), so the house lies south of the origin, at negative y.
        let r = try FloorPlanMerger().merge(input([rectangle()], origin: .wallEnd(wallIdentifier: "a-w3", end: .end)))
        XCTAssertEqual(r.walls[2].pts, [40, 0, 0, 0])
        XCTAssertEqual(r.walls[0].pts, [0, -30, 40, -30])
    }

    func testRotatedScanGivesSamePlan() throws {
        let t = Transform2D(rotation: 30 * .pi / 180, translation: Vec2(5.3, -2.1))
        let rotated = try FloorPlanMerger().merge(input([rectangle(transform: t)],
                                                        origin: .wallEnd(wallIdentifier: "a-w1", end: .start)))
        let plain = try FloorPlanMerger().merge(input([rectangle()], origin: .wallEnd(wallIdentifier: "a-w1", end: .start)))
        for (a, b) in zip(rotated.walls, plain.walls) {
            for (x, y) in zip(a.pts, b.pts) { XCTAssertEqual(x, y, accuracy: 0.011) }
        }
        XCTAssertEqual(rotated.openings.map(\.values.offsetFt), plain.openings.map(\.values.offsetFt))
    }

    func testOriginFromPoints() throws {
        let r = try FloorPlanMerger().merge(input([rectangle()], origin: .points(origin: p(40, 30), xToward: p(0, 30))))
        // Origin at the NE corner, +x pointing west: the house is at y <= 0 in the new frame.
        XCTAssertEqual(r.walls[2].pts, [0, 0, 40, 0])
        XCTAssertThrowsError(try FloorPlanMerger().merge(input([rectangle()], origin: .points(origin: p(1, 1), xToward: p(1, 1)))))
        XCTAssertThrowsError(try FloorPlanMerger().merge(input([rectangle()], origin: .wallEnd(wallIdentifier: "nope", end: .start)))) {
            XCTAssertEqual($0 as? MergeError, .originWallNotFound("nope"))
        }
    }

    func testLShape() throws {
        // L: 30 x 20 with a 12 x 10 notch out of the north-east corner.
        let corners = [p(0, 0), p(30, 0), p(30, 10), p(18, 10), p(18, 20), p(0, 20)]
        let r = try FloorPlanMerger().merge(input([room("R-1", prefix: "l", corners: corners)],
                                                  origin: .wallEnd(wallIdentifier: "l-w1", end: .start)))
        XCTAssertEqual(r.walls.count, 6)
        XCTAssertEqual(r.walls.map(\.values.lengthFt), [30, 10, 12, 10, 18, 20])
        XCTAssertTrue(r.walls.allSatisfy { $0.values.side == .exterior }, "the inside corner walls face outside too")
        XCTAssertEqual(r.rooms[0].values.wallIDs.count, 6)
    }

    func twoRooms(gapFt: Double = 0.5) -> [ScannedRoom] {
        // Two 15 x 12 rooms side by side; the shared wall's faces are gapFt apart (wall thickness).
        let a = room("R-1", "Kitchen", prefix: "k", corners: [p(0, 0), p(15, 0), p(15, 12), p(0, 12)], openings: [
            opening("dk", .door, wall: "k-w2", centre: p(15, 6), widthFt: 2.67, heightFt: 6.67, bottomFt: 0),
        ])
        let x0 = 15 + gapFt
        let b = room("R-2", "Dining room", prefix: "d",
                     corners: [p(x0, 0), p(x0 + 15, 0), p(x0 + 15, 12), p(x0, 12)], openings: [
            opening("dd", .door, wall: "d-w4", centre: p(x0, 6.05), widthFt: 2.75, heightFt: 6.67, bottomFt: 0),
        ])
        return [a, b]
    }

    func testTwoRoomsShareOneWall() throws {
        let r = try FloorPlanMerger().merge(input(twoRooms(), origin: .wallEnd(wallIdentifier: "k-w1", end: .start)))
        XCTAssertEqual(r.walls.count, 7, "4 + 4 faces, the shared wall's two faces become one wall")
        XCTAssertEqual(r.sharedWallCount, 1)
        let shared = r.walls.filter { $0.values.side == .interior }
        XCTAssertEqual(shared.count, 1)
        let s = shared[0]
        // Midway between the faces at 15 and 15.5 ft.
        XCTAssertEqual(s.values.start.xFt, 15.25, accuracy: 0.01)
        XCTAssertEqual(s.values.end.xFt, 15.25, accuracy: 0.01)
        XCTAssertEqual(s.values.lengthFt, 12, accuracy: 0.01)
        XCTAssertEqual(Set(r.sources.walls[s.id] ?? []), ["k-w2", "d-w4"])
        XCTAssertTrue(r.rooms[0].values.wallIDs.contains(s.id))
        XCTAssertTrue(r.rooms[1].values.wallIDs.contains(s.id))
        XCTAssertEqual(r.walls.filter { $0.values.side == .exterior }.count, 6)
        // The door seen from both rooms is one opening.
        XCTAssertEqual(r.openings.count, 1)
        XCTAssertEqual(r.openings[0].values.wallID, s.id)
        XCTAssertEqual(Set(r.sources.openings["O-1"] ?? []), ["dk", "dd"])
        XCTAssertEqual(r.openings[0].values.widthFt!, 2.71, accuracy: 0.01)
        var d = makeDraft()
        try apply(r, to: &d)
        XCTAssertEqual(Set(d.floorplan.walls.map(\.id)).count, 7)
    }

    func testFacesTooFarApartStayTwoWallsButInterior() throws {
        // 1 ft apart (a chase or closet): over the 10-inch default, so not joined; each still has a room behind it.
        let r = try FloorPlanMerger().merge(input(twoRooms(gapFt: 1.0), origin: .wallEnd(wallIdentifier: "k-w1", end: .start)))
        XCTAssertEqual(r.walls.count, 8)
        XCTAssertEqual(r.walls.filter { $0.values.side == .interior }.count, 2)
        XCTAssertEqual(r.openings.count, 2)
    }

    func testOpeningWithoutParentGoesToNearestWall() throws {
        var rm = rectangle()
        rm.openings = [opening("w9", .window, wall: nil, centre: p(40.2, 10), widthFt: 4, heightFt: 3, bottomFt: nil),
                       opening("lost", .window, wall: nil, centre: p(20, 15), widthFt: 4, heightFt: 3, bottomFt: 3)]
        let r = try FloorPlanMerger().merge(input([rm], origin: .wallEnd(wallIdentifier: "a-w1", end: .start)))
        XCTAssertEqual(r.openings.count, 1)
        XCTAssertEqual(r.openings[0].values.wallID, "W-2")
        XCTAssertEqual(r.openings[0].values.offsetFt, 8)
        XCTAssertNil(r.openings[0].values.sillHeightFt)
        XCTAssertEqual(r.openings[0].evidence.nullReasons["sill_height_ft"], "Floor level not found in the scan")
        XCTAssertEqual(r.openings[0].evidenceProblems(), [])
        XCTAssertEqual(r.warnings, [.openingWithoutWall(roomID: "R-1", openingIdentifier: "lost")])
    }

    func testRemergeKeepsIDsAndEngineerEntries() throws {
        let origin = OriginChoice.wallEnd(wallIdentifier: "k-w1", end: .start)
        let rooms = twoRooms()
        // First only the kitchen is scanned.
        let first = try FloorPlanMerger().merge(input([rooms[0]], origin: origin))
        var d = makeDraft()
        try apply(first, to: &d)
        XCTAssertEqual(d.floorplan.walls.count, 4)
        let eastID = first.sources.walls.first { $0.value == ["k-w2"] }!.key
        XCTAssertEqual(d.floorplan.walls.first { $0.id == eastID }?.values.side, .exterior)

        // Engineer adds a wall type and confirms W-1 is bearing.
        try VisitChange.upsertWallType(Record(id: "WT-1", values: WallTypeValues(
            thicknessIn: 5.5, includesFinishes: true, measuredAtWallID: "W-1", measuredAtOpeningID: nil,
            studWidthIn: 1.5, studDepthIn: 3.5), evidence: Evidence(method: .measured, recordedBy: engineer,
                                                                    recordedAt: at))).apply(to: &d)
        var w1 = try WallTypes.assign("WT-1", to: d.floorplan.walls[0], types: d.floorplan.wallTypes)
        w1.values.bearing = true; w1.evidence.nullReasons["bearing"] = nil; w1.evidence.photos = ["IMG_003"]
        try VisitChange.upsertWall(w1).apply(to: &d)

        // Then the dining room: merge both again.
        let second = try FloorPlanMerger().merge(input(rooms, origin: origin, existing: d.floorplan, sources: first.sources))
        try apply(second, to: &d)
        XCTAssertEqual(d.floorplan.walls.count, 7)
        let w1After = d.floorplan.walls.first { $0.id == "W-1" }!
        XCTAssertEqual(w1After.values.wallTypeID, "WT-1")
        XCTAssertEqual(w1After.values.thicknessIn, 5.5)
        XCTAssertEqual(w1After.evidence.methodByField["thickness_in"], .measured)
        XCTAssertEqual(w1After.values.bearing, true)
        XCTAssertEqual(w1After.evidence.photos, ["IMG_003"])
        XCTAssertEqual(w1After.evidenceProblems(), [])
        // The kitchen's east wall kept its ID, became interior, and moved to the middle of the wall.
        let east = d.floorplan.walls.first { $0.id == eastID }!
        XCTAssertEqual(east.values.side, .interior)
        XCTAssertEqual(east.values.start.xFt, 15.25, accuracy: 0.01)
        XCTAssertEqual(Set(d.allElementIDs.filter { $0.hasPrefix("W-") }).count, 7)

        // Redo the dining room smaller (8 ft wide): its old walls are replaced, no orphans.
        var redo = rooms[1]
        redo.walls = room("R-2", prefix: "d2", corners: [p(15.5, 0), p(23.5, 0), p(23.5, 12), p(15.5, 12)]).walls
        redo.openings = []
        let third = try FloorPlanMerger().merge(input([rooms[0], redo], origin: origin, existing: d.floorplan,
                                                      sources: second.sources))
        try apply(third, to: &d)
        XCTAssertEqual(d.floorplan.walls.count, 7)
        XCTAssertFalse(third.removedIDs.isEmpty)
        for room in d.floorplan.rooms {
            for id in room.values.wallIDs { XCTAssertTrue(d.floorplan.walls.contains { $0.id == id }, id) }
        }
        XCTAssertEqual(d.floorplan.openings.count, 1, "kitchen still sees its door")
    }

    func testRoomInUnalignedFrameIsLeftOutThenAligned() throws {
        let rooms = twoRooms()
        var other = rooms[1]
        // Scanned in a second session whose frame is turned 90 degrees and moved.
        let sessionB = Transform2D(rotation: .pi / 2, translation: Vec2(3, 4))
        other.frame = "session:B"
        other.walls = other.walls.map { w in
            var w = w; w.start = sessionB.inverse.apply(w.start); w.end = sessionB.inverse.apply(w.end); return w
        }
        other.openings = other.openings.map { o in var o = o; o.centre = sessionB.inverse.apply(o.centre); return o }
        let origin = OriginChoice.wallEnd(wallIdentifier: "k-w1", end: .start)
        let r = try FloorPlanMerger().merge(input([rooms[0], other], origin: origin))
        XCTAssertEqual(r.warnings, [.roomNotAligned(roomID: "R-2", frame: "session:B")])
        XCTAssertEqual(r.rooms.count, 1)

        // Two corners located in both sessions.
        let pairs = [ReferencePair(label: "SE corner", reference: p(30.5, 0), other: sessionB.inverse.apply(p(30.5, 0))),
                     ReferencePair(label: "NE corner", reference: p(30.5, 12), other: sessionB.inverse.apply(p(30.5, 12)))]
        let fit = try FloorAlignment.solve(pairs)
        let aligned = try FloorPlanMerger().merge(input([rooms[0], other], origin: origin,
                                                        frames: ["session:B": fit.transform]))
        XCTAssertEqual(aligned.warnings, [])
        XCTAssertEqual(aligned.walls.count, 7)
        XCTAssertEqual(aligned.sharedWallCount, 1)
    }

    func testRoomOnAnotherFloorIsRefusedAndLogsMerge() throws {
        var r2 = rectangle(); r2.floor = .second
        XCTAssertThrowsError(try FloorPlanMerger().merge(input([r2], origin: .wallEnd(wallIdentifier: "a-w1", end: .start))))
        XCTAssertThrowsError(try FloorPlanMerger().merge(input([], origin: .points(origin: .zero, xToward: Vec2(1, 0)))))

        let sink = MemoryEventSink()
        CaptureEvents.sink = sink
        defer { CaptureEvents.sink = nil }
        _ = try FloorPlanMerger().merge(input([rectangle()], origin: .wallEnd(wallIdentifier: "a-w1", end: .start)))
        XCTAssertEqual(sink.events.map(\.event), [.captureFloorplanMerged])
        XCTAssertEqual(sink.events[0].fields["walls"], "4")
        XCTAssertTrue(Set(sink.events[0].fields.keys).isDisjoint(with: LogPolicy.neverLogFields))
    }

    func testWallFromRoomPlanTransform() throws {
        // A wall 4 m wide, centre at world (1, 1.2, -2), its local x axis along world -Z (plan +y).
        let m: [Double] = [0, 0, -1, 0,  0, 1, 0, 0,  1, 0, 0, 0,  1, 1.2, -2, 1]
        let w = try XCTUnwrap(ScannedWall(identifier: "x", transform: m, widthM: 4, heightM: 2.4))
        XCTAssertEqual(w.start.x, 1, accuracy: 1e-9); XCTAssertEqual(w.start.y, 0, accuracy: 1e-9)
        XCTAssertEqual(w.end.x, 1, accuracy: 1e-9); XCTAssertEqual(w.end.y, 4, accuracy: 1e-9)
        XCTAssertNil(ScannedWall(identifier: "bad", transform: [1, 2], widthM: 1, heightM: 1))
        let o = try XCTUnwrap(ScannedOpening(identifier: "o", kind: .window, parentWallIdentifier: "x", transform: m,
                                             widthM: 1, heightM: 1.2, floorLevelM: -0.3))
        XCTAssertEqual(o.centre, Vec2(1, 2))
        XCTAssertEqual(o.bottomAboveFloorM!, 1.2 - 0.6 + 0.3, accuracy: 1e-9)
    }
}
