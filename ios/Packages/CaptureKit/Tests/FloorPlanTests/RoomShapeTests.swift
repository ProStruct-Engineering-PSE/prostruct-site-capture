import CaptureModels
import XCTest
@testable import FloorPlan

/// The shape shown while and after scanning. Made-up rooms, in feet through the shared helpers.
final class RoomShapeTests: XCTestCase {
    private func ft(_ m: Double) -> Double { WorldTransform.feet(fromMetres: m) }

    func testClosedRoomHasAreaAndNoGaps() throws {
        let s = RoomShape(room("R-1", prefix: "a", corners: [p(0, 0), p(12, 0), p(12, 10), p(0, 10)]))
        XCTAssertTrue(s.isClosed)
        XCTAssertEqual(s.floor.count, 4)
        XCTAssertEqual(try XCTUnwrap(s.areaSqM) * 10.7639, 120, accuracy: 0.5)
        for w in s.walls { XCTAssertGreaterThan(w.inward.dot(p(6, 5) - (w.start + w.end) / 2), 0, "inward points into the room") }
    }

    func testLShapedRoomKeepsItsShape() throws {
        let s = RoomShape(room("R-1", prefix: "l", corners: [p(0, 0), p(20, 0), p(20, 10), p(10, 10), p(10, 20), p(0, 20)]))
        XCTAssertTrue(s.isClosed)
        XCTAssertEqual(try XCTUnwrap(s.areaSqM) * 10.7639, 300, accuracy: 1)
    }

    /// A side captured for 5 of its 12 ft: the rest is a gap with its length, not a wall, and there is no area.
    func testMissingPartIsAGapNeverAWall() throws {
        let r = ScannedRoom(roomID: "R-1", name: "Bedroom", floor: .first, frame: "session:A", walls: [
            scanWall("s", p(0, 0), p(10, 0)), scanWall("e", p(10, 0), p(10, 5)),
            scanWall("n", p(10, 12), p(0, 12)), scanWall("w", p(0, 12), p(0, 0)),
        ], openings: [], scanFile: nil)
        let s = RoomShape(r)
        XCTAssertFalse(s.isClosed)
        XCTAssertNil(s.areaSqM)
        XCTAssertEqual(s.walls.count, 4)
        XCTAssertEqual(s.gaps.count, 1)
        XCTAssertEqual(ft(try XCTUnwrap(s.gaps[0].lengthM)), 7, accuracy: 0.01)
        XCTAssertFalse(s.floor.isEmpty, "the floor is still drawn, across the gap")
    }

    func testFewWallsAreNotARoom() {
        let r = ScannedRoom(roomID: "R-1", name: "Hall", floor: .first, frame: "session:A",
                            walls: [scanWall("s", p(0, 0), p(10, 0))], openings: [], scanFile: nil)
        let s = RoomShape(r)
        XCTAssertFalse(s.isClosed); XCTAssertTrue(s.floor.isEmpty)
        XCTAssertFalse(RoomShape(ScannedRoom(roomID: "R-1", name: "Hall", floor: .first, frame: "f", walls: [], openings: [], scanFile: nil)).isClosed)
    }

    /// A 10 x 8 wall with a window (2 wide, 3 high, sill 3) and a door (3 wide, 7 high): the pieces are the wall
    /// minus the holes, with no overlap.
    func testWallPiecesLeaveTheHolesOpen() {
        let holes = [RoomShape.Hole(kind: .window, x0: 1, x1: 3, y0: 3, y1: 6), RoomShape.Hole(kind: .door, x0: 6, x1: 9, y0: 0, y1: 7)]
        let pieces = RoomShape.pieces(length: 10, height: 8, holes: holes)
        let area = pieces.reduce(0) { $0 + ($1.x1 - $1.x0) * ($1.y1 - $1.y0) }
        XCTAssertEqual(area, 80 - 6 - 21, accuracy: 1e-9)
        for h in holes {
            let x = (h.x0 + h.x1) / 2, y = (h.y0 + h.y1) / 2
            XCTAssertFalse(pieces.contains { $0.x0 < x && x < $0.x1 && $0.y0 < y && y < $0.y1 })
        }
        XCTAssertEqual(RoomShape.pieces(length: 10, height: 8, holes: []).count, 1)
    }

    func testTipsPutProblemsFirstAndOneAtATime() {
        func tip(_ h: ScanGuide.Hint, _ w: Int, _ c: Bool = false, _ g: Int = 1, _ s: Double = 20) -> ScanGuide.Tip {
            ScanGuide.tip(hint: h, walls: w, closed: c, gaps: g, seconds: s)
        }
        XCTAssertEqual(tip(.lost, 4, true, 0).tone, .warning)
        XCTAssertEqual(tip(.slower, 4, true, 0).text, "Move slower")
        XCTAssertEqual(tip(.none, 4, true, 0).tone, .good)
        XCTAssertEqual(tip(.none, 0, false, 0, 1).text, "Point at a wall to start")
        XCTAssertTrue(tip(.none, 3).text.contains("red"))
        for h in [ScanGuide.Hint.none, .closer, .farther, .slower, .moreLight, .plainWall, .lost] {
            for w in [0, 1, 3, 6] { XCTAssertLessThanOrEqual(tip(h, w).text.count, 48, tip(h, w).text) }
        }
    }

    func testFeedback() {
        XCTAssertEqual(ScanGuide.feedback(wallsBefore: 1, wallsNow: 2, closedBefore: false, closedNow: false), .found)
        XCTAssertEqual(ScanGuide.feedback(wallsBefore: 3, wallsNow: 4, closedBefore: false, closedNow: true), .closed)
        XCTAssertEqual(ScanGuide.feedback(wallsBefore: 4, wallsNow: 3, closedBefore: true, closedNow: false), .none)
        XCTAssertEqual(ScanGuide.feedback(wallsBefore: 4, wallsNow: 4, closedBefore: true, closedNow: true), .none)
    }
}
