import CaptureModels
import Foundation

// Framing on the plan (round 3, Part D1): the geometry. Pure functions on plain numbers, tested on Linux; the
// SwiftUI screen only draws what these return and passes touches in.
//
// Plan coordinates are the package's: decimal feet, x to the right, y UP the page, angles counter-clockwise from x.
// Screen coordinates are in points, x to the right, y DOWN. `PlanViewport` is the one place that flips y.

/// Fits a rectangle of the plan into a view, and converts points both ways.
public struct PlanViewport: Equatable, Sendable {
    public var minX: Double, minY: Double, maxX: Double, maxY: Double
    /// The drawing's size in points (already multiplied by the zoom: a 2x zoom is a view twice as wide and high).
    public var width: Double, height: Double
    /// Empty margin on every side, in points.
    public var pad: Double

    public init(minX: Double, minY: Double, maxX: Double, maxY: Double, width: Double, height: Double, pad: Double = 24) {
        self.minX = minX; self.minY = minY; self.maxX = maxX; self.maxY = maxY
        self.width = width; self.height = height; self.pad = pad
    }

    /// The viewport that shows all of `points` (and the origin, so the plan does not jump when a room is added).
    public init(fitting points: [PlanPoint], width: Double, height: Double, pad: Double = 24) {
        let all = points + [PlanPoint(xFt: 0, yFt: 0)]
        self.init(minX: all.map(\.xFt).min() ?? 0, minY: all.map(\.yFt).min() ?? 0,
                  maxX: all.map(\.xFt).max() ?? 1, maxY: all.map(\.yFt).max() ?? 1,
                  width: width, height: height, pad: pad)
    }

    /// Points per foot. The same on both axes, so nothing is stretched.
    public var scale: Double {
        let s = min((width - 2 * pad) / max(maxX - minX, 1), (height - 2 * pad) / max(maxY - minY, 1))
        return s > 0 ? s : 1
    }

    /// Plan feet to view points. Plan y runs up the page; view y runs down.
    public func toView(_ p: PlanPoint) -> (x: Double, y: Double) {
        (pad + (p.xFt - minX) * scale, height - pad - (p.yFt - minY) * scale)
    }

    /// View points to plan feet: the exact inverse of `toView`. No snapping and no rounding here.
    public func toPlan(x: Double, y: Double) -> PlanPoint {
        PlanPoint(xFt: minX + (x - pad) / scale, yFt: minY + (height - pad - y) / scale)
    }
}

/// A direction worked out from two taps, with what was done to it said out loud.
public struct TappedDirection: Equatable, Sendable {
    /// The angle of the line through the two taps: degrees counter-clockwise from x, 0 up to (not including) 180.
    public var exactDegrees: Double
    /// What is saved unless the engineer asks for the exact angle: "x" or "y" when the taps are within
    /// `FramingGeometry.axisSnapDegrees` of that axis, otherwise the angle rounded to a whole degree.
    public var direction: Direction
    /// True when `direction` is "x" or "y" although the taps were not exactly along it.
    public var snapped: Bool

    /// The angle as saved when the engineer does not want the axis: rounded to a whole degree.
    public var exactDirection: Direction { Direction.fromDegrees(exactDegrees.rounded()) }

    /// One line for the screen, e.g. `Left to right on the plan (you drew 3° off; within 5° counts as left to right)`.
    public var text: String {
        let off: Double
        switch direction {
        case .x: off = min(exactDegrees, 180 - exactDegrees)
        case .y: off = abs(exactDegrees - 90)
        case .degrees: return PlanDirectionWords.words(direction)
        }
        let axis = direction == .x ? "left to right" : "up and down"
        guard snapped else { return PlanDirectionWords.words(direction) }
        return PlanDirectionWords.words(direction)
            + " (you drew \(Int(off.rounded()))° off; within \(Int(FramingGeometry.axisSnapDegrees))° counts as \(axis))"
    }
}

/// Direction words on the framing plan screen (round 3 review: "Along x →", "N° from x toward y" were not plain).
/// The plan is drawn with the building's x to the right and y up the page, so the screen says left to right and up
/// and down. The stored direction is unchanged: "x", "y" or degrees counter-clockwise from x.
public enum PlanDirectionWords {
    public static let leftRightButton = "Left to right on the plan  ↔\u{FE0E}"
    public static let upDownButton = "Up and down on the plan  ↕\u{FE0E}"  // FE0E: the plain arrow, not the emoji
    public static let footer = "Left to right on this plan is the building's first direction from Building setup "
        + "(usually along the front wall); up and down is the second. An angle is measured from left to right, turning up."

    public static func words(_ d: Direction) -> String {
        switch d {
        case .x: return "Left to right on the plan"
        case .y: return "Up and down on the plan"
        case .degrees(let v):
            let n = v == v.rounded() ? String(Int(v)) : String(format: "%.1f", v)
            return "At an angle: \(n)° up from left to right"
        }
    }
}

public enum FramingGeometry {
    /// Two taps this close to an axis count as that axis. Stated on screen whenever it is applied.
    public static let axisSnapDegrees = 5.0
    /// Two taps closer than this are one place: no direction and no line can be read from them.
    public static let minTapDistanceFt = 0.5
    /// Wall ends within this distance are treated as one corner when a room's outline is traced.
    public static let cornerToleranceFt = 0.5
    /// A corner of a stored outline that moved more than this counts as "the plan changed since it was placed".
    public static let outlineChangedFt = 0.05
    /// The sketch grid when nothing is drawn on it yet: 1 square = 1 ft, not to scale.
    public static let sketchWidthFt = 40.0, sketchHeightFt = 30.0

    /// Round a point for storage (0.01 ft, like every other length in the package). The only change made to a tap.
    public static func stored(_ p: PlanPoint) -> PlanPoint {
        func r(_ v: Double) -> Double { let s = Units.storeFeet(v); return s == 0 ? 0 : s }
        return PlanPoint(xFt: r(p.xFt), yFt: r(p.yFt))
    }

    /// The way a member runs, from two taps on the plan. A run direction is a line, not an arrow with a head:
    /// tapping left-to-right and right-to-left give the same answer. Nil when the taps are too close together.
    public static func direction(from a: PlanPoint, to b: PlanPoint) -> TappedDirection? {
        let dx = b.xFt - a.xFt, dy = b.yFt - a.yFt
        guard hypot(dx, dy) >= minTapDistanceFt else { return nil }
        var deg = atan2(dy, dx) * 180 / .pi
        if deg < 0 { deg += 180 }
        if deg >= 180 { deg -= 180 }
        if min(deg, 180 - deg) <= axisSnapDegrees { return TappedDirection(exactDegrees: deg, direction: .x, snapped: deg != 0) }
        if abs(deg - 90) <= axisSnapDegrees { return TappedDirection(exactDegrees: deg, direction: .y, snapped: deg != 90) }
        return TappedDirection(exactDegrees: deg, direction: Direction.fromDegrees(deg.rounded()), snapped: false)
    }

    /// A direction as an angle in degrees counter-clockwise from x (0 up to 180).
    public static func degrees(_ d: Direction) -> Double {
        switch d {
        case .x: return 0
        case .y: return 90
        case .degrees(let v): return v.truncatingRemainder(dividingBy: 180)
        }
    }

    /// The four corners of the rectangle between two opposite corners (sides along x and y), counter-clockwise.
    /// Nil when the two points do not span an area.
    public static func rectangle(_ a: PlanPoint, _ b: PlanPoint) -> [PlanPoint]? {
        let x0 = min(a.xFt, b.xFt), x1 = max(a.xFt, b.xFt), y0 = min(a.yFt, b.yFt), y1 = max(a.yFt, b.yFt)
        guard x1 - x0 >= minTapDistanceFt, y1 - y0 >= minTapDistanceFt else { return nil }
        return [PlanPoint(xFt: x0, yFt: y0), PlanPoint(xFt: x1, yFt: y0), PlanPoint(xFt: x1, yFt: y1),
                PlanPoint(xFt: x0, yFt: y1)].map(stored)
    }

    // MARK: polygons

    /// Even-odd test: is `p` inside the polygon? A point exactly on an edge may fall either way.
    public static func contains(_ polygon: [PlanPoint], _ p: PlanPoint) -> Bool {
        guard polygon.count >= 3 else { return false }
        var inside = false
        var j = polygon.count - 1
        for i in polygon.indices {
            let a = polygon[i], b = polygon[j]
            if (a.yFt > p.yFt) != (b.yFt > p.yFt) {
                let x = a.xFt + (p.yFt - a.yFt) / (b.yFt - a.yFt) * (b.xFt - a.xFt)
                if x > p.xFt { inside.toggle() }
            }
            j = i
        }
        return inside
    }

    /// Area in square feet (always positive).
    public static func area(_ polygon: [PlanPoint]) -> Double {
        guard polygon.count >= 3 else { return 0 }
        var s = 0.0
        for i in polygon.indices {
            let a = polygon[i], b = polygon[(i + 1) % polygon.count]
            s += a.xFt * b.yFt - b.xFt * a.yFt
        }
        return abs(s) / 2
    }

    /// The middle of a polygon (its centre of area); the plain average of the corners for a shape with no area.
    public static func centre(_ polygon: [PlanPoint]) -> PlanPoint {
        guard !polygon.isEmpty else { return PlanPoint(xFt: 0, yFt: 0) }
        var s = 0.0, cx = 0.0, cy = 0.0
        for i in polygon.indices {
            let a = polygon[i], b = polygon[(i + 1) % polygon.count]
            let k = a.xFt * b.yFt - b.xFt * a.yFt
            s += k; cx += (a.xFt + b.xFt) * k; cy += (a.yFt + b.yFt) * k
        }
        guard abs(s) > 1e-9 else {
            let n = Double(polygon.count)
            return PlanPoint(xFt: polygon.map(\.xFt).reduce(0, +) / n, yFt: polygon.map(\.yFt).reduce(0, +) / n)
        }
        return PlanPoint(xFt: cx / (3 * s), yFt: cy / (3 * s))
    }

    /// Distance from `p` to the segment a-b, in feet.
    public static func distance(_ p: PlanPoint, toSegment a: PlanPoint, _ b: PlanPoint) -> Double {
        Segment(Vec2(a.xFt, a.yFt), Vec2(b.xFt, b.yFt)).distance(to: Vec2(p.xFt, p.yFt))
    }

    /// The same outline? Corners are compared as a set (the start corner and the winding do not matter), each within
    /// `outlineChangedFt`.
    public static func sameOutline(_ a: [PlanPoint], _ b: [PlanPoint]) -> Bool {
        guard a.count == b.count else { return false }
        var left = b
        for p in a {
            guard let i = left.firstIndex(where: { hypot($0.xFt - p.xFt, $0.yFt - p.yFt) <= outlineChangedFt }) else { return false }
            left.remove(at: i)
        }
        return true
    }

    // MARK: a room's outline from its walls

    /// The outline of a room as one closed polygon, traced from the walls the room names.
    ///
    /// A wall can be longer than the room (one long outside wall shared by two rooms), so the outline is not the wall
    /// ends: the walls are cut where they meet each other, the pieces that lead nowhere are dropped, and what is left
    /// must be exactly one loop. Anything else (a gap in the scan, a wall standing inside the room) gives nil: the
    /// app then asks the engineer to drag the area instead. Never a guess.
    public static func outline(ofWalls walls: [WallValues]) -> [PlanPoint]? {
        let tol = cornerToleranceFt
        let segs = walls.map { Segment(Vec2($0.start.xFt, $0.start.yFt), Vec2($0.end.xFt, $0.end.yFt)) }.filter { $0.length > tol }
        guard segs.count >= 3 else { return nil }
        // Corners: where two walls' lines cross, close to both walls.
        var corners: [Vec2] = []
        func corner(_ q: Vec2) -> Int {
            if let i = corners.firstIndex(where: { $0.distance(to: q) <= tol }) { return i }
            corners.append(q)
            return corners.count - 1
        }
        var onWall = Array(repeating: [Int](), count: segs.count)
        for i in segs.indices {
            for j in segs.indices where j > i {
                let a = segs[i], b = segs[j]
                let cross = a.direction.cross(b.direction)
                guard abs(cross) > 0.05 else { continue }   // parallel (within about 3 degrees): they never corner
                let t = (b.start - a.start).cross(b.direction) / cross
                let q = a.start + a.direction * t
                guard a.distance(to: q) <= tol, b.distance(to: q) <= tol else { continue }
                let c = corner(q)
                if !onWall[i].contains(c) { onWall[i].append(c) }
                if !onWall[j].contains(c) { onWall[j].append(c) }
            }
        }
        // Each wall becomes the pieces between its corners.
        var edges: [(Int, Int)] = []
        for i in segs.indices {
            let order = onWall[i].sorted { segs[i].along(corners[$0]) < segs[i].along(corners[$1]) }
            for k in order.indices.dropLast() where order[k] != order[k + 1] { edges.append((order[k], order[k + 1])) }
        }
        // Drop pieces that lead nowhere, again and again.
        while true {
            var degree: [Int: Int] = [:]
            for e in edges { degree[e.0, default: 0] += 1; degree[e.1, default: 0] += 1 }
            let kept = edges.filter { degree[$0.0] ?? 0 > 1 && degree[$0.1] ?? 0 > 1 }
            if kept.count == edges.count { break }
            edges = kept
        }
        guard edges.count >= 3 else { return nil }
        var next: [Int: [Int]] = [:]
        for e in edges { next[e.0, default: []].append(e.1); next[e.1, default: []].append(e.0) }
        guard next.values.allSatisfy({ $0.count == 2 }) else { return nil }
        // Walk the one loop.
        let start = edges[0].0
        var loop = [start], previous = start, current = next[start]![0]
        while current != start {
            loop.append(current)
            guard loop.count <= edges.count, let n = next[current]?.first(where: { $0 != previous }) else { return nil }
            previous = current
            current = n
        }
        guard loop.count == edges.count else { return nil }   // more than one loop
        return loop.map { stored(PlanPoint(xFt: corners[$0].x, yFt: corners[$0].y)) }
    }

    /// The outline of a scanned room as it is on the plan now, or nil when its walls do not make one loop.
    public static func outline(ofRoom roomID: String, in fp: FloorplanFile) -> [PlanPoint]? {
        guard let room = fp.rooms.first(where: { $0.id == roomID }) else { return nil }
        let walls = room.values.wallIDs.compactMap { id in fp.walls.first { $0.id == id }?.values }
        return outline(ofWalls: walls)
    }

    /// The scanned room on this floor that contains the point: the smallest one when rooms overlap. Nil outside every
    /// room, and for a room whose walls do not close.
    public static func room(at p: PlanPoint, floor: FloorID, in fp: FloorplanFile) -> String? {
        fp.rooms.filter { $0.values.floorID == floor }
            .compactMap { r in outline(ofRoom: r.id, in: fp).map { (r.id, $0) } }
            .filter { contains($0.1, p) }
            .min { area($0.1) < area($1.1) }?.0
    }

    /// The scanned wall on this floor nearest to the point, when it is within `within` feet.
    public static func wall(near p: PlanPoint, buildingID: String, floor: FloorID, in fp: FloorplanFile,
                            within: Double) -> String? {
        fp.walls.filter { $0.values.buildingID == buildingID && $0.values.floorID == floor }
            .map { ($0.id, distance(p, toSegment: $0.values.start, $0.values.end)) }
            .filter { $0.1 <= within }
            .min { $0.1 < $1.1 }?.0
    }
}

// MARK: what the screen draws

/// One placed run, ready to draw: plain data in plan coordinates. The screen converts with `PlanViewport` and draws.
public struct FramingMark: Equatable, Sendable, Identifiable {
    public enum Shape: Equatable, Sendable {
        case polygon([PlanPoint])
        case line(PlanPoint, PlanPoint)
        case point(PlanPoint)
    }
    /// The run's ID.
    public var id: String
    public var kind: FramingKind
    public var shape: Shape
    /// The two ends of the direction arrow (heads at both ends: a run direction has no "forward"). Nil when the
    /// direction is not recorded, and for posts and bearing walls.
    public var arrow: [PlanPoint]?
    /// `2x8 @ 16"`. Never a guessed size: an unknown size reads `size ?`.
    public var label: String
    public var labelAt: PlanPoint
    /// The plan changed after this was placed: drawn in the warning colour.
    public var check: Bool
}

public enum FramingDrawing {
    /// How far a tap may be from a line or a post and still pick it, in feet at 1x zoom.
    public static let pickDistanceFt = 1.5

    /// `2x8`, `(2) 2x10`, or the measured size when no nominal size was recorded. `size ?` when neither is known.
    public static func sizeText(_ m: MemberValues) -> String {
        var size = "size ?"
        if let n = m.nominal, !n.trimmingCharacters(in: .whitespaces).isEmpty {
            size = n
        } else if let w = m.widthIn, let d = m.depthIn {
            size = "\(Units.inchesText(w)) x \(Units.inchesText(d))"
        }
        if let p = m.plies, p > 1 { size = "(\(p)) \(size)" }
        return size
    }

    /// The label of a placed member: `2x8 @ 16"` for joists and rafters, `4x10 header`, `4x4 post`.
    /// Spacing not recorded on a spaced member reads `@ ?`.
    public static func label(_ m: MemberValues) -> String {
        let size = sizeText(m)
        switch m.type {
        case .joist, .ceilingJoist, .rafter, .stud:
            let spacing = m.spacingIn.map { "\(Units.inchesText($0))" } ?? "?"
            return "\(size) @ \(spacing)"
        case .beam: return "\(size) beam"
        case .header: return "\(size) header"
        case .girder: return "\(size) girder"
        case .post: return "\(size) post"
        }
    }

    /// Everything to draw on one floor's plan: every run on that floor that has a position.
    /// A bearing wall that names a scanned wall is drawn along that wall as it is on the plan now.
    public static func marks(buildingID: String, floor: FloorID, in d: VisitDraft) -> [FramingMark] {
        let toCheck = Set(FramingPlanChecks.toCheck(d).map(\.runID))
        return d.runs.filter { $0.values.buildingID == buildingID && $0.values.floorID == floor }.compactMap { r in
            let v = r.values
            let member = v.memberID.flatMap { id in d.structure.members.first { $0.id == id }?.values }
            var pts = v.points
            if v.kind == .bearingWall, let w = v.wallID, let wall = d.floorplan.walls.first(where: { $0.id == w }) {
                pts = [wall.values.start, wall.values.end]
            }
            guard let pts, !pts.isEmpty else { return nil }
            let text = v.kind == .bearingWall ? "Bearing wall" : member.map(label) ?? "size ?"
            let check = toCheck.contains(r.id)
            switch v.shape {
            case .point:
                return FramingMark(id: r.id, kind: v.kind, shape: .point(pts[0]), arrow: nil, label: text,
                                   labelAt: pts[0], check: check)
            case .line:
                guard pts.count == 2 else { return nil }
                let mid = PlanPoint(xFt: (pts[0].xFt + pts[1].xFt) / 2, yFt: (pts[0].yFt + pts[1].yFt) / 2)
                return FramingMark(id: r.id, kind: v.kind, shape: .line(pts[0], pts[1]), arrow: nil, label: text,
                                   labelAt: mid, check: check)
            case .area:
                let c = FramingGeometry.centre(pts)
                let dir = member?.direction
                return FramingMark(id: r.id, kind: v.kind, shape: .polygon(pts), arrow: dir.map { arrow(pts, $0) },
                                   label: dir == nil ? text + ", direction ?" : text, labelAt: c, check: check)
            }
        }
    }

    /// The arrow across an area: through its middle, along the direction, 70% as long as the area is that way.
    static func arrow(_ polygon: [PlanPoint], _ direction: Direction) -> [PlanPoint] {
        let c = FramingGeometry.centre(polygon)
        let a = FramingGeometry.degrees(direction) * .pi / 180
        // Exact along the axes, so an "x" arrow is perfectly level.
        let ux = direction == .x ? 1 : direction == .y ? 0 : cos(a)
        let uy = direction == .x ? 0 : direction == .y ? 1 : sin(a)
        let along = polygon.map { ($0.xFt - c.xFt) * ux + ($0.yFt - c.yFt) * uy }
        let half = 0.35 * ((along.max() ?? 0) - (along.min() ?? 0))
        return [PlanPoint(xFt: c.xFt - ux * half, yFt: c.yFt - uy * half),
                PlanPoint(xFt: c.xFt + ux * half, yFt: c.yFt + uy * half)]
    }

    /// The runs under a tap: posts and lines within `within` feet first, then areas that contain the point.
    public static func runs(at p: PlanPoint, marks: [FramingMark], within: Double = pickDistanceFt) -> [String] {
        var near: [String] = [], inside: [String] = []
        for m in marks {
            switch m.shape {
            case .point(let q): if hypot(q.xFt - p.xFt, q.yFt - p.yFt) <= within { near.append(m.id) }
            case .line(let a, let b): if FramingGeometry.distance(p, toSegment: a, b) <= within { near.append(m.id) }
            case .polygon(let poly): if FramingGeometry.contains(poly, p) { inside.append(m.id) }
            }
        }
        return near + inside
    }
}

// MARK: what the review says

public enum FramingPlanChecks {
    public struct ToCheck: Equatable, Sendable {
        public var runID: String
        /// Why, in plain words.
        public var why: String
    }

    public static let roomChanged = "The room's outline changed since this was placed. Check it."
    public static let roomGone = "The room this was placed in is no longer on the plan. Check it."
    public static let planChanged = "This floor was scanned again or re-aligned after this was placed. Check it."

    /// D-R3-3: the engineer looked at a flagged run and keeps it where it is. The change to send.
    public static func keep(runID: String, in d: VisitDraft) throws -> VisitChange {
        var state = try CaptureState.load(from: d)
        state.framingRecheck[runID] = nil
        return try state.change()
    }

    /// Runs flagged after a rescan or re-alignment that are still where they were when flagged.
    static func rechecks(_ d: VisitDraft) -> Set<String> {
        guard let state = try? CaptureState.load(from: d), !state.framingRecheck.isEmpty else { return [] }
        return Set(d.runs.filter { r in state.framingRecheck[r.id].map { $0 == r.values.points } ?? false }.map(\.id))
    }

    /// Runs to look at again because the plan changed after they were placed. Their points are never moved for the
    /// engineer: an area placed "by room" keeps the outline it was given, and is listed here when the room's outline
    /// on the plan is now different, or the room is gone.
    public static func toCheck(_ d: VisitDraft) -> [ToCheck] {
        let gone = Set(d.framingToCheck ?? [])
        let rescanned = rechecks(d)
        return d.runs.compactMap { r in
            if gone.contains(r.id) { return ToCheck(runID: r.id, why: roomGone) }
            if rescanned.contains(r.id) { return ToCheck(runID: r.id, why: planChanged) }
            guard r.values.shape == .area, r.values.frame == .floorplan, let room = r.values.roomID,
                  let pts = r.values.points else { return nil }
            guard let now = FramingGeometry.outline(ofRoom: room, in: d.floorplan) else {
                return ToCheck(runID: r.id, why: roomChanged)
            }
            return FramingGeometry.sameOutline(pts, now) ? nil : ToCheck(runID: r.id, why: roomChanged)
        }
    }

    /// Members that can be placed (everything but studs) and have no run at all.
    public static func notPlaced(_ d: VisitDraft) -> [Record<MemberValues>] {
        let placed = Set(d.runs.compactMap(\.values.memberID))
        return d.structure.members.filter { FramingKind(memberType: $0.values.type) != nil && !placed.contains($0.id) }
    }
}
