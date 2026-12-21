import CaptureModels
import XCTest
@testable import FloorPlan

/// D-PG-9: the merge records where each wall's line is. Seen from both sides = centreline; seen from one side = that
/// face, on the side of the room it was seen from. Checked by geometry, not by wall order. Made-up rooms.
final class WallLineTests: XCTestCase {
    /// Which side of the wall's line (start to end, seen from above, y up) a point is on.
    func side(of q: PlanPoint, _ w: Record<WallValues>) -> FaceSide {
        let a = w.values.start, b = w.values.end
        let cross = (b.xFt - a.xFt) * (q.yFt - a.yFt) - (b.yFt - a.yFt) * (q.xFt - a.xFt)
        return cross > 0 ? .left : .right
    }

    func testOneRoomEveryWallIsTheFaceOnTheRoomSide() throws {
        let corners = [p(0, 0), p(40, 0), p(40, 30), p(0, 30)]
        for origin in [OriginChoice.wallEnd(wallIdentifier: "a-w1", end: .start),
                       .wallEnd(wallIdentifier: "a-w3", end: .end)] {
            let r = try FloorPlanMerger().merge(input([room("R-1", prefix: "a", corners: corners)], origin: origin))
            let xs = r.walls.flatMap { [$0.values.start.xFt, $0.values.end.xFt] }
            let ys = r.walls.flatMap { [$0.values.start.yFt, $0.values.end.yFt] }
            let centre = PlanPoint(xFt: (xs.min()! + xs.max()!) / 2, yFt: (ys.min()! + ys.max()!) / 2)
            XCTAssertEqual(r.walls.count, 4)
            for w in r.walls {
                XCTAssertEqual(r.wallLines[w.id]?.wallLine, .face, w.id)
                XCTAssertEqual(r.wallLines[w.id]?.faceSide, side(of: centre, w), "\(w.id): the face seen is on the room side")
            }
            XCTAssertEqual(r.changes.filter { if case .setWallLine = $0 { return true } else { return false } }.count, 4)
        }
    }

    func testSharedWallIsTheCentrelineAndTheOthersFaces() throws {
        let a = room("R-1", "Kitchen", prefix: "k", corners: [p(0, 0), p(15, 0), p(15, 12), p(0, 12)])
        let b = room("R-2", "Dining room", prefix: "d", corners: [p(15.5, 0), p(30.5, 0), p(30.5, 12), p(15.5, 12)])
        let r = try FloorPlanMerger().merge(input([a, b], origin: .wallEnd(wallIdentifier: "k-w1", end: .start)))
        XCTAssertEqual(r.sharedWallCount, 1)
        let shared = r.walls.filter { $0.values.side == .interior }
        XCTAssertEqual(shared.count, 1)
        XCTAssertEqual(r.wallLines[shared[0].id], WallLineInfo(.centreline))
        XCTAssertEqual(shared[0].values.start.xFt, 15.25, accuracy: 0.01, "midway between the two faces")
        for w in r.walls where w.values.side == .exterior {
            XCTAssertEqual(r.wallLines[w.id]?.wallLine, .face, w.id)
            XCTAssertNotNil(r.wallLines[w.id]?.faceSide, w.id)
        }
        // A re-merge keeps it (existing records are updated, not left with an old value).
        var d = makeDraft()
        try apply(r, to: &d)
        let again = try FloorPlanMerger().merge(input([a, b], origin: .wallEnd(wallIdentifier: "k-w1", end: .start),
                                                      existing: d.floorplan))
        XCTAssertEqual(again.wallLines, r.wallLines)
        XCTAssertEqual(d.plangen?.walls, r.wallLines, "applied to the draft")
    }
}
