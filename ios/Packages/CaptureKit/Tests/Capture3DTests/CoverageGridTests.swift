import CaptureModels
import Foundation
import XCTest
@testable import Capture3D

final class CoverageGridTests: XCTestCase {
    /// `n` vertices inside cell (ix, iz) of a 0.5 m grid (y varies; only x and z count).
    func verts(_ ix: Int, _ iz: Int, _ n: Int) -> [Float] {
        (0..<n).flatMap { k -> [Float] in
            [Float(ix) * 0.5 + 0.25, Float(k) * 0.01, Float(iz) * 0.5 + 0.25]
        }
    }

    func testCoveredThreshold() {
        var g = CoverageGrid()
        g.add(vertices: verts(0, 0, 30))
        g.add(vertices: verts(1, 0, 29))
        g.add(vertices: verts(-1, -2, 31))
        XCTAssertEqual(g.covered, [GridCell(ix: 0, iz: 0), GridCell(ix: -1, iz: -2)])
        g.add(vertices: verts(1, 0, 1))
        XCTAssertTrue(g.covered.contains(GridCell(ix: 1, iz: 0)))
        // Negative coordinates fall in the cell below (floor, not truncation).
        var h = CoverageGrid(cellSizeM: 0.5, minVerticesPerCell: 1)
        h.add(vertices: [-0.1, 0, -0.1])
        XCTAssertEqual(h.covered, [GridCell(ix: -1, iz: -1)])
    }

    func testHolesNeedThreeOfFourNeighbours() {
        var g = CoverageGrid(minVerticesPerCell: 1)
        // A ring around (5, 5): all four neighbours covered → hole.
        for (x, z) in [(4, 5), (6, 5), (5, 4), (5, 6)] { g.add(vertices: verts(x, z, 1)) }
        XCTAssertEqual(g.holes, [GridCell(ix: 5, iz: 5)])
        // Three neighbours around (10, 10) → hole too; two around (20, 20) → not.
        for (x, z) in [(9, 10), (11, 10), (10, 9)] { g.add(vertices: verts(x, z, 1)) }
        for (x, z) in [(19, 20), (21, 20)] { g.add(vertices: verts(x, z, 1)) }
        XCTAssertEqual(g.holes, [GridCell(ix: 5, iz: 5), GridCell(ix: 10, iz: 10)])
        XCTAssertEqual(g.summary, MeshCoverage(cellSizeM: 0.5, cellsCovered: 9, holes: 2))
        g.reset()
        XCTAssertEqual(g.summary, MeshCoverage(cellSizeM: 0.5, cellsCovered: 0, holes: 0))
    }

    func testIgnoresBadNumbersAndPartialTriples() {
        var g = CoverageGrid(minVerticesPerCell: 1)
        g.add(vertices: [.nan, 0, 0, 0.1, 0, .infinity, 0.2, 0])
        XCTAssertEqual(g.covered, [])
    }

    func testRangeHints() {
        XCTAssertEqual(RangeGuidance.hint(distanceM: nil), .noSurface)
        XCTAssertEqual(RangeGuidance.hint(distanceM: .nan), .noSurface)
        XCTAssertEqual(RangeGuidance.hint(distanceM: 1.0), .good)
        XCTAssertEqual(RangeGuidance.hint(distanceM: 4.5), .good)
        XCTAssertEqual(RangeGuidance.hint(distanceM: 4.6), .tooFar(distanceM: 4.6))
        XCTAssertEqual(RangeHint.good.text, "Good distance")
        XCTAssertEqual(RangeHint.tooFar(distanceM: 6).text, "Move closer: LiDAR reaches about 5 m (16 ft)")
        XCTAssertEqual(RangeHint.noSurface.text, "Point at a wall, floor or roof")
        XCTAssertEqual(RangeGuidance.limitM, 5.0)
        XCTAssertEqual(MeshSizeGuidance.askToStopAtVertices, 1_500_000)
        XCTAssertEqual(MeshSizeGuidance.largeScanText,
                       "This scan is large. Tap Stop and save, then start a new scan for the next area.")
    }
}
