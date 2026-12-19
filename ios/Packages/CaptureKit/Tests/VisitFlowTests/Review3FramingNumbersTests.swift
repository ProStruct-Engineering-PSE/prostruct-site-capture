import CaptureModels
import XCTest
@testable import VisitFlow

// Round 3 review: a point that is not a number (a zero-size plan view divides by zero) or infinite must never be
// saved as a framing position. Made-up sample visit.
extension FramingPlacementTests {
    func testReview3_NotANumberIsNeverPlaced() throws {
        try start()
        let before = d.runs
        for bad in [Double.nan, .infinity, -.infinity] {
            XCTAssertNotNil(message { try FramingPlacement.place(memberID: "P-1", buildingID: "B-1", floor: .first,
                                                                 at: .point(pt(bad, 3)), saver: saver) })
            XCTAssertNotNil(message { try FramingPlacement.place(memberID: "H-1", buildingID: "B-1", floor: .first,
                                                                 at: .line(pt(1, 1), pt(4, bad)), saver: saver) })
            XCTAssertNotNil(message { try FramingPlacement.place(memberID: "J-1", buildingID: "B-1", floor: .first,
                                                                 at: .rectangle(pt(1, 1), pt(bad, 9)), saver: saver) })
        }
        XCTAssertEqual(d.runs, before)
    }

    func testReview3_NotANumberIsNeverSketched() throws {
        try startUnscanned()
        let rooms = d.sketches, runs = d.runs
        for bad in [Double.nan, .infinity] {
            XCTAssertNotNil(message { _ = try FramingPlacement.sketchBearingWall(buildingID: "B-1", floor: .first,
                                                                              from: pt(1, 1), to: pt(bad, 1), saver: saver) })
            XCTAssertNotNil(message { _ = try FramingPlacement.addSketchRoom(name: "Hall", buildingID: "B-1", floor: .first,
                                                                          from: pt(1, 1), to: pt(bad, 6), saver: saver) })
        }
        XCTAssertEqual(d.sketches, rooms)
        XCTAssertEqual(d.runs, runs)
    }
}
