import CaptureModels
import Foundation

// A room's outline: the loop its walls make, seen from above. Used to find gaps (A3: a wall only partly captured, so
// the loop is not closed), to tell which side of a wall is inside the room (A2), and to measure how much two rooms'
// floors overlap (A2). Works in any length unit, as long as the tolerance uses the same one.
//
// Terms: a **loose end** is a wall end that meets no other wall of the same room. A wall that runs on past a corner
// (a merged wall shared with a longer room next door) is not loose: another wall meets it part way along, so the room's
// loop still passes through it.

/// One wall end that meets no other wall of its room.
struct LooseEnd: Equatable {
    var wall: Int
    var end: WallEnd
    var point: Vec2
}

enum Outline {
    /// The wall ends of a room that meet no other wall of the room within `tolerance`.
    static func looseEnds(_ segs: [Segment], tolerance tol: Double) -> [LooseEnd] {
        var out: [LooseEnd] = []
        for (i, s) in segs.enumerated() {
            let len = s.length
            var connections: [Double] = []
            var connected = [false, false]
            for (k, e) in [s.start, s.end].enumerated() {
                connected[k] = segs.indices.contains { j in j != i && segs[j].distance(to: e) <= tol }
                if connected[k] { connections.append(k == 0 ? 0 : len) }
            }
            for (j, o) in segs.enumerated() where j != i {
                for q in [o.start, o.end] where s.distance(to: q) <= tol {
                    connections.append(min(max(s.along(q), 0), len))
                }
            }
            // Distinct places along the wall where the loop meets it.
            var places: [Double] = []
            for c in connections.sorted() where places.last.map({ c - $0 > tol }) ?? true { places.append(c) }
            if places.count >= 2 { continue }
            if places.count == 1 {
                // The free end farther from the one connection is where the loop breaks off.
                let at = places[0]
                let candidates = [(WallEnd.start, 0.0, s.start), (WallEnd.end, len, s.end)].enumerated()
                    .filter { !connected[$0.offset] }.map(\.element)
                if let far = candidates.max(by: { abs($0.1 - at) < abs($1.1 - at) }) {
                    out.append(LooseEnd(wall: i, end: far.0, point: far.2))
                }
                continue
            }
            out.append(LooseEnd(wall: i, end: .start, point: s.start))
            out.append(LooseEnd(wall: i, end: .end, point: s.end))
        }
        return out
    }

    /// Loose ends paired across each gap, closest first (never the two ends of one wall). Ends left over have no
    /// partner: the outline just stops there.
    static func pairs(_ ends: [LooseEnd]) -> (pairs: [(LooseEnd, LooseEnd)], single: [LooseEnd]) {
        var candidates: [(Int, Int, Double)] = []
        for a in ends.indices {
            for b in ends.indices where b > a && ends[a].wall != ends[b].wall {
                candidates.append((a, b, ends[a].point.distance(to: ends[b].point)))
            }
        }
        candidates.sort { ($0.2, $0.0, $0.1) < ($1.2, $1.0, $1.1) }
        var used = Set<Int>()
        var pairs: [(LooseEnd, LooseEnd)] = []
        for (a, b, _) in candidates where !used.contains(a) && !used.contains(b) {
            used.insert(a); used.insert(b)
            pairs.append((ends[a], ends[b]))
        }
        return (pairs, ends.indices.filter { !used.contains($0) }.map { ends[$0] })
    }

    /// The walls plus a straight line across each gap. Only for area and inside tests: never stored as a wall.
    static func closed(_ segs: [Segment], tolerance: Double) -> [Segment] {
        segs + pairs(looseEnds(segs, tolerance: tolerance)).pairs.map { Segment($0.0.point, $0.1.point) }
    }

    /// Which way is into the room from wall `i`: a unit vector at right angles to the wall. Probes just either side of
    /// the wall's middle; if that can't tell (a piece standing inside the room), it points toward the room's middle.
    static func inward(_ i: Int, of segs: [Segment], closedLoop: [Segment], probe: Double) -> Vec2 {
        let s = segs[i]
        let n = s.direction.perpendicular
        let m = s.midpoint
        let a = PlanMath.isInside(m + n * probe, walls: closedLoop)
        let b = PlanMath.isInside(m - n * probe, walls: closedLoop)
        if a != b { return a ? n : -n }
        let total = segs.map(\.length).reduce(0, +)
        guard total > 0 else { return n }
        let centre = segs.map { $0.midpoint * $0.length }.reduce(.zero, +) / total
        return n.dot(centre - m) >= 0 ? n : -n
    }

    /// Floor area inside a closed loop, by counting grid points `step` apart (good to a few percent at room size).
    static func area(_ loop: [Segment], step: Double) -> Double {
        guard let box = bounds(loop) else { return 0 }
        return Double(count(in: box, step: step) { PlanMath.isInside($0, walls: loop) }) * step * step
    }

    /// The part of the smaller floor that is also inside the other one (0...1). 0 when either has no area.
    static func overlapFraction(_ a: [Segment], _ b: [Segment], step: Double) -> Double {
        guard let ba = bounds(a), let bb = bounds(b) else { return 0 }
        let box = (min: Vec2(max(ba.min.x, bb.min.x), max(ba.min.y, bb.min.y)),
                   max: Vec2(min(ba.max.x, bb.max.x), min(ba.max.y, bb.max.y)))
        // Rooms apart from each other (the usual case) cost nothing more.
        guard box.min.x < box.max.x, box.min.y < box.max.y else { return 0 }
        let smaller = min(area(a, step: step), area(b, step: step))
        guard smaller > 0 else { return 0 }
        let both = Double(count(in: box, step: step) {
            PlanMath.isInside($0, walls: a) && PlanMath.isInside($0, walls: b)
        }) * step * step
        return min(1, both / smaller)
    }

    static func bounds(_ segs: [Segment]) -> (min: Vec2, max: Vec2)? {
        let pts = segs.flatMap { [$0.start, $0.end] }
        guard let f = pts.first else { return nil }
        var lo = f, hi = f
        for q in pts { lo = Vec2(min(lo.x, q.x), min(lo.y, q.y)); hi = Vec2(max(hi.x, q.x), max(hi.y, q.y)) }
        return (lo, hi)
    }

    /// Grid points are at whole multiples of `step` (plus half a step), so two rooms are sampled on the same grid.
    private static func count(in box: (min: Vec2, max: Vec2), step: Double, _ test: (Vec2) -> Bool) -> Int {
        var n = 0
        var x = (box.min.x / step).rounded(.down) * step + step / 2
        while x < box.max.x {
            var y = (box.min.y / step).rounded(.down) * step + step / 2
            while y < box.max.y {
                if x > box.min.x, y > box.min.y, test(Vec2(x, y)) { n += 1 }
                y += step
            }
            x += step
        }
        return n
    }
}
