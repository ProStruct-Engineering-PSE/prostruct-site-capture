import CaptureModels
import FloorPlan
import Foundation

// V-03 shared scan frame maths (docs/V2_ARCHITECTURE.md §4). Pure functions on plain numbers, tested on Linux.
// Matrices are 4x4, column-major (the way ARKit's simd_float4x4 stores its columns), 16 Doubles, metres.
// The same rules run in the Python validator (`rigid_problem`, `expected_position`), which re-checks every package.

/// A point or direction in 3D, metres.
public struct Vec3: Codable, Equatable, Sendable {
    public var x, y, z: Double
    public init(_ x: Double, _ y: Double, _ z: Double) { self.x = x; self.y = y; self.z = z }
}

public enum FrameMath {
    public static let metresPerFoot = 0.3048
    /// Below this horizontal length of the viewing direction (unit vector) there is no heading: the camera looks
    /// nearly straight up or down (about 78° or more from level). Same number as the validator.
    public static let headingMinHorizontal = 0.2
    public static let noHeightTieReason = "Height not tied for this scan frame"
    public static let lookingDownReason = "The iPad was pointing straight down"
    public static let lookingUpReason = "The iPad was pointing straight up"

    /// Level tie matrix (§4.3) from a plan turn + shift (metres, v1 `Transform2D` on the session's plan view (X, -Z))
    /// and a vertical shift (building z = session Y + shift).
    public static func tieMatrix(plan: Transform2D, verticalShiftM: Double) -> [Double] {
        let c = cos(plan.rotation), s = sin(plan.rotation)
        return [c, s, 0, 0,
                0, 0, 1, 0,
                s, -c, 0, 0,
                plan.translation.x, plan.translation.y, verticalShiftM, 1]
    }

    /// Inverse of `tieMatrix`: the plan turn + shift and the vertical shift. nil if `m` is not level and rigid.
    public static func planTransform(ofTie m: [Double]) -> (plan: Transform2D, verticalShiftM: Double)? {
        guard isRigid(m, level: true) else { return nil }
        let theta = atan2(m[1], m[0])
        return (Transform2D(rotation: theta, translation: Vec2(m[12], m[13])), m[14])
    }

    /// True for a rotation + shift with no scale, skew or mirror (bottom row 0, 0, 0, 1). `level` also requires the
    /// session's vertical (y) to map onto the building's z, so only a turn about the vertical is allowed.
    public static func isRigid(_ m: [Double], level: Bool = false, tolerance: Double = 1e-3) -> Bool {
        guard m.count == 16, m.allSatisfy(\.isFinite) else { return false }
        let bottom = abs(m[3]) <= 1e-6 && abs(m[7]) <= 1e-6 && abs(m[11]) <= 1e-6 && abs(m[15] - 1) <= 1e-6
        guard bottom else { return false }
        let cols = (0..<3).map { column(m, $0) }
        for i in 0..<3 {
            for j in 0..<3 {
                let want: Double = i == j ? 1 : 0
                if abs(dot(cols[i], cols[j]) - want) > tolerance { return false }
            }
        }
        if abs(determinant(cols[0], cols[1], cols[2]) - 1) > tolerance { return false }
        if level {
            let levelTolerance = tolerance / 10
            let b = cols[1], a = cols[0]
            if abs(b.x) > levelTolerance || abs(b.y) > levelTolerance || abs(b.z - 1) > levelTolerance { return false }
            if abs(a.z) > levelTolerance { return false }
        }
        return true
    }

    /// a · b (apply b first, then a).
    public static func multiply(_ a: [Double], _ b: [Double]) -> [Double] {
        precondition(a.count == 16 && b.count == 16, "4x4 matrices need 16 numbers")
        var out = [Double](repeating: 0, count: 16)
        for col in 0..<4 {
            for row in 0..<4 {
                var sum = 0.0
                for k in 0..<4 { sum += a[k * 4 + row] * b[col * 4 + k] }
                out[col * 4 + row] = sum
            }
        }
        return out
    }

    /// The point `p` moved by `m` (turn and shift).
    public static func apply(_ m: [Double], to p: Vec3) -> Vec3 {
        let x = m[0] * p.x + m[4] * p.y + m[8] * p.z + m[12]
        let y = m[1] * p.x + m[5] * p.y + m[9] * p.z + m[13]
        let z = m[2] * p.x + m[6] * p.y + m[10] * p.z + m[14]
        return Vec3(x, y, z)
    }

    /// The direction `v` turned by `m` (no shift).
    public static func rotate(_ m: [Double], _ v: Vec3) -> Vec3 {
        let x = m[0] * v.x + m[4] * v.y + m[8] * v.z
        let y = m[1] * v.x + m[5] * v.y + m[9] * v.z
        let z = m[2] * v.x + m[6] * v.y + m[10] * v.z
        return Vec3(x, y, z)
    }

    /// Position and heading (feet, degrees) of a camera pose through a tie (§4.5), with the null reasons
    /// ("position.z_ft" when the tie is not vertical, "position.heading_deg" when looking nearly straight up/down).
    /// Feet rounded to 0.01 and degrees to 0.1, like every stored value; the validator allows 0.1 ft and 1°.
    public static func position(tie: FrameTie, pose: [Double]) -> (position: PlanPosition, nullReasons: [String: String]) {
        let at = apply(tie.transformM, to: Vec3(pose[12], pose[13], pose[14]))
        // The camera looks along its own -z axis.
        let forward = rotate(tie.transformM, Vec3(-pose[8], -pose[9], -pose[10]))
        var reasons: [String: String] = [:]
        var heading: Double?
        if (forward.x * forward.x + forward.y * forward.y).squareRoot() >= headingMinHorizontal {
            var deg = atan2(forward.y, forward.x) * 180 / .pi
            if deg < 0 { deg += 360 }
            deg = (deg * 10).rounded() / 10
            heading = deg >= 360 ? 0 : deg
        } else {
            reasons["position.heading_deg"] = forward.z > 0 ? lookingUpReason : lookingDownReason
        }
        var zFt: Double?
        if tie.verticalTied {
            zFt = Units.storeFeet(at.z / metresPerFoot)
        } else {
            reasons["position.z_ft"] = noHeightTieReason
        }
        let p = PlanPosition(buildingID: tie.buildingID, xFt: Units.storeFeet(at.x / metresPerFoot),
                             yFt: Units.storeFeet(at.y / metresPerFoot), zFt: zFt, headingDeg: heading)
        return (p, reasons)
    }

    // MARK: helpers

    static func column(_ m: [Double], _ j: Int) -> Vec3 { Vec3(m[4 * j], m[4 * j + 1], m[4 * j + 2]) }
    static func dot(_ a: Vec3, _ b: Vec3) -> Double { a.x * b.x + a.y * b.y + a.z * b.z }
    static func determinant(_ a: Vec3, _ b: Vec3, _ d: Vec3) -> Double {
        let t1 = a.x * (b.y * d.z - b.z * d.y)
        let t2 = b.x * (a.y * d.z - a.z * d.y)
        let t3 = d.x * (a.y * b.z - a.z * b.y)
        return t1 - t2 + t3
    }
    /// The 4x4 identity.
    public static let identity: [Double] = [1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1]
}
