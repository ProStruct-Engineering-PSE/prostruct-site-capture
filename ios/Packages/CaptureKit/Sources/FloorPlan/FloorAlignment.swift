import CaptureModels
import Foundation

// B-02: put a floor (or a room scanned in a separate RoomPlan session) into the reference frame using two or more
// reference points found on both, e.g. two exterior corners of the building located on each floor. Risk R-02:
// RoomPlan does not keep one origin across floors or sessions, so this measured fallback is needed.
// NEEDS DEVICE TEST: how well real corners line up between floors is unknown until tried on site.
//
// The fit is rigid (rotation + translation, no scale): scale errors are a scan problem, caught by tape checks.

/// One point located on both: where it is in the reference frame, and where it is in the frame being aligned.
public struct ReferencePair: Codable, Equatable, Sendable {
    /// What the point is, in words ("South-west outside corner"). Shown to the engineer; never logged.
    public var label: String
    public var reference: Vec2
    public var other: Vec2
    public init(label: String, reference: Vec2, other: Vec2) {
        self.label = label; self.reference = reference; self.other = other
    }
}

public struct AlignmentResult: Equatable, Sendable {
    /// Turns `other`-frame points into the reference frame.
    public var transform: Transform2D
    /// Largest distance between a reference point and its aligned point, metres.
    public var maxResidualM: Double
    /// Root-mean-square of those distances, metres.
    public var rmsResidualM: Double
    public var maxResidualIn: Double { Units.storeInches(maxResidualM / WorldTransform.metresPerFoot * 12) }
    /// Rotation in degrees (counter-clockwise), for display.
    public var rotationDeg: Double { transform.rotation * 180 / .pi }
}

public enum AlignmentError: Error, Equatable, Sendable {
    case needTwoPoints
    /// The points are too close together for a reliable direction (distance in metres).
    case pointsTooClose(distanceM: Double, minimumM: Double)
    /// The points don't fit: distances between them differ between the two frames.
    case residualTooLarge(maxResidualM: Double, toleranceM: Double)

    public var message: String {
        switch self {
        case .needTwoPoints:
            return "Locate at least two reference points (for example two outside corners) on both floors."
        case .pointsTooClose(let d, let m):
            return "The reference points are only \(Units.feetInches(d / WorldTransform.metresPerFoot)) apart. "
                + "Pick points at least \(Units.feetInches(m / WorldTransform.metresPerFoot)) apart, for example opposite corners."
        case .residualTooLarge(let r, let t):
            return "The reference points don't match between the floors: they are off by up to "
                + "\(Units.inchesText(Units.storeInches(r / WorldTransform.metresPerFoot * 12))) "
                + "(limit \(Units.inchesText(Units.storeInches(t / WorldTransform.metresPerFoot * 12)))). "
                + "Check that each point is the same corner on both floors, or re-tape it."
        }
    }
}

public enum FloorAlignment {
    /// Default limit on the residual: 2 inches.
    public static let defaultToleranceM = 2 * 0.0254
    /// The two farthest-apart points must be at least this far apart (about 10 ft).
    public static let defaultMinSpanM = 3.0

    /// Best rigid fit (least squares) of `other` points onto `reference` points. Refuses, with the reason, when the
    /// points are too few or too close, or when the fit is worse than `toleranceM`.
    public static func solve(_ pairs: [ReferencePair], toleranceM: Double = defaultToleranceM,
                             minSpanM: Double = defaultMinSpanM) throws -> AlignmentResult {
        guard pairs.count >= 2 else { throw AlignmentError.needTwoPoints }
        var span = 0.0
        for i in pairs.indices { for j in pairs.indices where j > i {
            span = max(span, pairs[i].reference.distance(to: pairs[j].reference),
                       pairs[i].other.distance(to: pairs[j].other))
        } }
        guard span >= minSpanM else { throw AlignmentError.pointsTooClose(distanceM: span, minimumM: minSpanM) }

        let n = Double(pairs.count)
        let cr = pairs.map(\.reference).reduce(Vec2.zero, +) / n
        let co = pairs.map(\.other).reduce(Vec2.zero, +) / n
        var sDot = 0.0, sCross = 0.0
        for p in pairs {
            let a = p.other - co, b = p.reference - cr
            sDot += a.dot(b); sCross += a.cross(b)
        }
        let theta = atan2(sCross, sDot)
        let rot = Transform2D(rotation: theta)
        let t = Transform2D(rotation: theta, translation: cr - rot.apply(co))
        let residuals = pairs.map { t.apply($0.other).distance(to: $0.reference) }
        let maxR = residuals.max() ?? 0
        let rms = (residuals.map { $0 * $0 }.reduce(0, +) / n).squareRoot()
        guard maxR <= toleranceM else { throw AlignmentError.residualTooLarge(maxResidualM: maxR, toleranceM: toleranceM) }
        return AlignmentResult(transform: t, maxResidualM: maxR, rmsResidualM: rms)
    }

    /// A reference point at a wall corner, moved by taped offsets: `alongM` along the wall from that end (toward the
    /// other end) and `outM` square to it (to the left, looking from the end toward the other end). Use it to locate a
    /// point the scan can't see directly, e.g. an outside corner one wall thickness beyond the scanned inside face.
    public static func point(atWallEnd wall: ScannedWall, end: WallEnd, alongM: Double = 0, outM: Double = 0) -> Vec2 {
        let (from, to) = end == .start ? (wall.start, wall.end) : (wall.end, wall.start)
        let d = (to - from).normalized
        return from + d * alongM + d.perpendicular * outM
    }
}
