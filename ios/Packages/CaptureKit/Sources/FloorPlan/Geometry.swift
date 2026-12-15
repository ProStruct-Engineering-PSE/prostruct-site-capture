import CaptureModels
import Foundation

// Plain 2D geometry for the floor plan. No simd, so it builds and tests on Linux.
//
// Terms: a **frame** is a coordinate system (an origin and two axes). RoomPlan gives positions in its own frame (one
// per scanning session); the package wants every floor of a building in ONE frame whose origin is the corner the
// engineer chose. A **rigid transform** turns and moves points without stretching them (rotation + translation).
//
// Plan view convention: x to the right, y up the page, angles counter-clockwise from x. RoomPlan/ARKit world space is
// right-handed with y up, so a world point (X, Y, Z) is plan point (X, -Z): seen from above, -Z points up the page.

/// A 2D point or direction, in metres unless a name says otherwise.
public struct Vec2: Codable, Equatable, Hashable, Sendable {
    public var x: Double
    public var y: Double
    public init(_ x: Double, _ y: Double) { self.x = x; self.y = y }

    public static let zero = Vec2(0, 0)
    public static func + (a: Vec2, b: Vec2) -> Vec2 { Vec2(a.x + b.x, a.y + b.y) }
    public static func - (a: Vec2, b: Vec2) -> Vec2 { Vec2(a.x - b.x, a.y - b.y) }
    public static func * (a: Vec2, s: Double) -> Vec2 { Vec2(a.x * s, a.y * s) }
    public static func / (a: Vec2, s: Double) -> Vec2 { Vec2(a.x / s, a.y / s) }
    public static prefix func - (a: Vec2) -> Vec2 { Vec2(-a.x, -a.y) }

    public func dot(_ b: Vec2) -> Double { x * b.x + y * b.y }
    /// z of the 3D cross product: > 0 when `b` is counter-clockwise from self.
    public func cross(_ b: Vec2) -> Double { x * b.y - y * b.x }
    public var length: Double { (x * x + y * y).squareRoot() }
    public var normalized: Vec2 { let l = length; return l > 0 ? self / l : self }
    /// Turned 90 degrees counter-clockwise.
    public var perpendicular: Vec2 { Vec2(-y, x) }
    /// Angle from +x, counter-clockwise, in radians (-pi...pi).
    public var angle: Double { atan2(y, x) }
    public func distance(to b: Vec2) -> Double { (self - b).length }
}

/// A rigid 2D transform: rotate by `rotation` radians (counter-clockwise) about (0,0), then move by `translation`.
public struct Transform2D: Codable, Equatable, Sendable {
    public var rotation: Double
    public var translation: Vec2
    public init(rotation: Double = 0, translation: Vec2 = .zero) {
        self.rotation = rotation; self.translation = translation
    }
    public static let identity = Transform2D()

    public func apply(_ p: Vec2) -> Vec2 {
        let c = cos(rotation), s = sin(rotation)
        return Vec2(c * p.x - s * p.y, s * p.x + c * p.y) + translation
    }

    /// Turn a direction (no translation).
    public func applyToDirection(_ v: Vec2) -> Vec2 {
        let c = cos(rotation), s = sin(rotation)
        return Vec2(c * v.x - s * v.y, s * v.x + c * v.y)
    }

    /// `then.apply(self.apply(p))` as one transform.
    public func then(_ next: Transform2D) -> Transform2D {
        Transform2D(rotation: rotation + next.rotation,
                    translation: next.apply(translation))
    }

    public var inverse: Transform2D {
        let back = Transform2D(rotation: -rotation)
        return Transform2D(rotation: -rotation, translation: -back.apply(translation))
    }

    /// The transform that puts `origin` at (0,0) and makes the direction `origin -> xToward` the +x axis.
    public static func placing(origin: Vec2, xToward: Vec2) -> Transform2D {
        let theta = (xToward - origin).angle
        let rot = Transform2D(rotation: -theta)
        return Transform2D(rotation: -theta, translation: -rot.apply(origin))
    }
}

/// RoomPlan-style 4x4 transforms (as `simd_float4x4`, written as 16 numbers, column-major) turned into plan values.
public enum WorldTransform {
    public static let metresPerFoot = 0.3048

    /// Plan point of a world point (X, Y, Z): (X, -Z).
    public static func planPoint(x: Double, z: Double) -> Vec2 { Vec2(x, -z) }

    /// Translation (X, Y, Z) of a column-major 4x4 transform.
    public static func translation(_ m: [Double]) -> (x: Double, y: Double, z: Double)? {
        guard m.count == 16 else { return nil }
        return (m[12], m[13], m[14])
    }

    /// The surface's local +x axis (its width direction) in world space.
    public static func xAxis(_ m: [Double]) -> (x: Double, y: Double, z: Double)? {
        guard m.count == 16 else { return nil }
        return (m[0], m[1], m[2])
    }

    public static func feet(fromMetres m: Double) -> Double { m / metresPerFoot }
    public static func metres(fromFeet f: Double) -> Double { f * metresPerFoot }
}

/// A straight piece of wall in plan, in metres.
public struct Segment: Equatable, Sendable {
    public var start: Vec2
    public var end: Vec2
    public init(_ start: Vec2, _ end: Vec2) { self.start = start; self.end = end }
    public var vector: Vec2 { end - start }
    public var length: Double { vector.length }
    public var direction: Vec2 { vector.normalized }
    public var midpoint: Vec2 { (start + end) / 2 }

    /// Distance from `p` to the infinite line through this segment.
    public func lineDistance(_ p: Vec2) -> Double {
        let d = direction
        guard d.length > 0 else { return p.distance(to: start) }
        return abs(d.cross(p - start))
    }

    /// Position of `p` along the segment, measured from `start` (metres; can be < 0 or > length).
    public func along(_ p: Vec2) -> Double { direction.dot(p - start) }

    /// Distance from `p` to the closest point on the segment itself.
    public func distance(to p: Vec2) -> Double {
        let t = min(max(along(p), 0), length)
        return p.distance(to: start + direction * t)
    }
}

enum PlanMath {
    /// Smallest angle between two lines (ignores which way they point), in degrees 0...90.
    static func lineAngleDegrees(_ a: Vec2, _ b: Vec2) -> Double {
        let c = abs(a.normalized.dot(b.normalized))
        return acos(min(1, c)) * 180 / .pi
    }

    /// Even-odd ray test against an unordered set of wall segments (a room's walls form a loop, possibly with small
    /// gaps at the corners). True when `p` is inside the loop.
    static func isInside(_ p: Vec2, walls: [Segment]) -> Bool {
        var inside = false
        for w in walls {
            let a = w.start, b = w.end
            if (a.y > p.y) != (b.y > p.y) {
                let xCross = a.x + (p.y - a.y) / (b.y - a.y) * (b.x - a.x)
                if xCross > p.x { inside.toggle() }
            }
        }
        return inside
    }

    /// Feet for storage, rounded with `Units.storeFeet`, without a "-0".
    static func storeFeet(metres: Double) -> Double {
        let v = Units.storeFeet(WorldTransform.feet(fromMetres: metres))
        return v == 0 ? 0 : v
    }
}
