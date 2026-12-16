import CaptureModels
import XCTest
@testable import FloorPlan

// A2 (first iPhone test): an open living/dining space scanned twice under two names. Both scans saw the SAME side of
// the same walls, and the merge called those walls shared (interior). Only faces seen from opposite sides make a
// wall shared. Made-up rooms.
final class SameSideWallTests: XCTestCase {
    let origin = OriginChoice.points(origin: .zero, xToward: Vec2(1, 0))

    /// Living room: a 20 x 15 ft open space.
    func living() -> ScannedRoom {
        room("R-1", "Living room", prefix: "l", corners: [p(0, 0), p(20, 0), p(20, 15), p(0, 15)])
    }

    /// The dining end of the same space, scanned again: south, east and north walls seen from inside (the same side
    /// as the living room scan, a little off from scan noise). No west wall: the space is open there.
    func diningEnd() -> ScannedRoom {
        ScannedRoom(roomID: "R-2", name: "Dining room", floor: .first, frame: "session:A", walls: [
            scanWall("d-s", p(10, 0.05), p(20, 0.05)),
            scanWall("d-e", p(19.95, 0), p(19.95, 15)),
            scanWall("d-n", p(20, 14.97), p(10, 14.97)),
        ], openings: [], scanFile: PackageFormat.roomScan("R-2"))
    }

    func testSameSideFacesAreOneExteriorWallNotShared() throws {
        let r = try FloorPlanMerger().merge(input([living(), diningEnd()], origin: origin))
        XCTAssertEqual(r.walls.count, 4, "the dining scan's faces are the living room's faces: no extra walls")
        XCTAssertEqual(r.sharedWallCount, 0, "seen from the same side: not a shared wall")
        for w in r.walls {
            XCTAssertEqual(w.values.side, .exterior, "\(w.id): nothing is scanned on the other side")
        }
        let east = r.walls.first { abs($0.values.start.xFt - $0.values.end.xFt) < 0.01 && $0.values.start.xFt > 10 }!
        XCTAssertEqual(east.values.start.xFt, 19.97, accuracy: 0.03, "on the face, not moved half a wall away")
    }

    func testSameFaceIsNotPlacedMidwayWhenARealRoomIsBehind() throws {
        // A bedroom behind the east wall (faces 0.5 ft apart). The wall is placed midway between its TWO SIDES
        // (x = 20 and x = 20.5), not averaged over the three scans.
        let bedroom = room("R-3", "Bedroom", prefix: "b", corners: [p(20.5, 0), p(32, 0), p(32, 15), p(20.5, 15)])
        var dining = diningEnd()
        dining.walls[1] = scanWall("d-e", p(20, 0), p(20, 15))
        let r = try FloorPlanMerger().merge(input([living(), dining, bedroom], origin: origin))
        let shared = r.walls.filter { $0.values.side == .interior }
        XCTAssertEqual(shared.count, 1, "only the wall between living space and bedroom is interior")
        XCTAssertEqual(shared[0].values.start.xFt, 20.25, accuracy: 0.01)
        XCTAssertEqual(Set(r.sources.walls[shared[0].id] ?? []), ["l-w2", "d-e", "b-w4"])
        XCTAssertEqual(r.sharedWallCount, 1)
    }

    func testOppositeSidesStillShareOneInteriorWall() throws {
        let kitchen = room("R-1", "Kitchen", prefix: "k", corners: [p(0, 0), p(15, 0), p(15, 12), p(0, 12)])
        let dining = room("R-2", "Dining room", prefix: "d", corners: [p(15.5, 0), p(30.5, 0), p(30.5, 12), p(15.5, 12)])
        let r = try FloorPlanMerger().merge(input([kitchen, dining], origin: origin))
        XCTAssertEqual(r.walls.count, 7)
        XCTAssertEqual(r.sharedWallCount, 1)
        XCTAssertEqual(r.walls.filter { $0.values.side == .interior }.count, 1)
    }
}
