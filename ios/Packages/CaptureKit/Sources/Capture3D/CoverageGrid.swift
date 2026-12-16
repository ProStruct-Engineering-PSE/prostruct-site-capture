import CaptureModels
import Foundation

// V-01 coverage and range guidance (docs/V2_ARCHITECTURE.md §5.1). Cell size, vertex threshold and distances are
// initial picks, NEEDS DEVICE TEST.

/// One plan-view cell of the session's X/Z plane.
public struct GridCell: Hashable, Codable, Sendable {
    public var ix: Int
    public var iz: Int
    public init(ix: Int, iz: Int) { self.ix = ix; self.iz = iz }
}

/// A plan-view grid over the session's X/Z: a cell is covered when at least `minVerticesPerCell` mesh vertices fall
/// in it; a hole is an uncovered cell with at least 3 of its 4 neighbours covered.
public struct CoverageGrid: Codable, Equatable, Sendable {
    public static let defaultCellSizeM = 0.5
    public static let defaultMinVerticesPerCell = 30
    public let cellSizeM: Double
    public let minVerticesPerCell: Int
    private var counts: [GridCell: Int] = [:]

    public init(cellSizeM: Double = defaultCellSizeM, minVerticesPerCell: Int = defaultMinVerticesPerCell) {
        self.cellSizeM = cellSizeM > 0 ? cellSizeM : Self.defaultCellSizeM
        self.minVerticesPerCell = max(1, minVerticesPerCell)
    }

    /// Count vertices (x, y, z triples; only x and z are used). Feed each vertex once: for updated ARKit anchors,
    /// build a new grid from the current chunks.
    public mutating func add(vertices: [Float]) {
        var k = 0
        while k + 2 < vertices.count {
            let x = Double(vertices[k]), z = Double(vertices[k + 2])
            k += 3
            guard x.isFinite, z.isFinite else { continue }
            let cell = GridCell(ix: Int((x / cellSizeM).rounded(.down)), iz: Int((z / cellSizeM).rounded(.down)))
            counts[cell, default: 0] += 1
        }
    }

    public mutating func reset() { counts = [:] }

    public var covered: Set<GridCell> { Set(counts.filter { $0.value >= minVerticesPerCell }.keys) }

    public var holes: Set<GridCell> {
        let c = covered
        var out = Set<GridCell>()
        for cell in c {
            for n in Self.neighbours(cell) where !c.contains(n) && !out.contains(n) {
                if Self.neighbours(n).filter({ c.contains($0) }).count >= 3 { out.insert(n) }
            }
        }
        return out
    }

    public var summary: MeshCoverage {
        MeshCoverage(cellSizeM: cellSizeM, cellsCovered: covered.count, holes: holes.count)
    }

    static func neighbours(_ c: GridCell) -> [GridCell] {
        [GridCell(ix: c.ix + 1, iz: c.iz), GridCell(ix: c.ix - 1, iz: c.iz),
         GridCell(ix: c.ix, iz: c.iz + 1), GridCell(ix: c.ix, iz: c.iz - 1)]
    }
}

/// The range line on the mesh scan screen (docs/V2_IMPLEMENTATION_BRIEF.md §5.2).
public enum RangeHint: Equatable, Sendable {
    case good
    case tooFar(distanceM: Double)
    case noSurface

    public var text: String {
        switch self {
        case .good: return "Good distance"
        case .tooFar: return "Move closer: LiDAR reaches about 5 m (16 ft)"
        case .noSurface: return "Point at a wall, floor or roof"
        }
    }
}

public enum RangeGuidance {
    /// LiDAR's reach (stored as `range_limit_m` in each mesh record).
    public static let limitM = 5.0
    /// Beyond this the screen asks the engineer to move closer.
    public static let warnAtM = 4.5

    /// `distanceM`: raycast distance from the screen centre to the nearest surface; nil = no hit.
    public static func hint(distanceM: Double?) -> RangeHint {
        guard let d = distanceM, d.isFinite, d >= 0 else { return .noSurface }
        return d > warnAtM ? .tooFar(distanceM: d) : .good
    }
}

public enum MeshSizeGuidance {
    /// At this many vertices the screen asks the engineer to stop and start a new scan (initial pick).
    public static let askToStopAtVertices = 1_500_000
    public static let largeScanText =
        "This scan is large. Tap Stop and save, then start a new scan for the next area."
}
