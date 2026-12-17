import CaptureModels
import Foundation

// The scanned room as a shape to show while scanning (mini plan) and right after (3D). Display only: nothing here is
// stored, and a missing wall is shown as missing, never drawn in as a wall. All in metres, in the scan's own frame.

public struct RoomShape: Equatable, Sendable {
    /// A part of the outline no wall was scanned for.
    public struct Gap: Equatable, Sendable {
        public var from: Vec2
        /// nil: the outline just stops at `from`.
        public var to: Vec2?
        public var lengthM: Double? { to.map { from.distance(to: $0) } }
    }

    /// A solid piece of a wall, around its doors and windows: along the wall and up from the floor.
    public struct Piece: Equatable, Sendable {
        public var x0: Double, x1: Double, y0: Double, y1: Double
    }

    public struct Hole: Equatable, Sendable {
        public var kind: OpeningKind
        public var x0: Double, x1: Double, y0: Double, y1: Double
    }

    public struct Wall: Equatable, Sendable {
        public var start: Vec2, end: Vec2
        /// Into the room, at right angles to the wall (so a 3D view can hide walls seen from outside).
        public var inward: Vec2
        public var heightM: Double
        public var pieces: [Piece]
        public var holes: [Hole]
        public var lengthM: Double { start.distance(to: end) }
    }

    public var walls: [Wall]
    public var gaps: [Gap]
    /// The floor's corners in order, with a straight line across each gap. Empty when the walls don't make a loop yet.
    public var floor: [Vec2]
    public var heightM: Double

    /// Wall ends closer than this meet (the same as `RoomGaps.toleranceFt`).
    static let tolerance = WorldTransform.metres(fromFeet: RoomGaps.toleranceFt)

    /// Nothing is missing around the room.
    public var isClosed: Bool { walls.count >= 3 && gaps.isEmpty }
    /// Only when the outline is closed: an area across a gap would be a guess.
    public var areaSqM: Double? { isClosed && floor.count >= 3 ? abs(Self.area(floor)) : nil }

    public init(_ r: ScannedRoom) {
        // A short, low piece may be furniture (StubCheck): shown, but it doesn't open or close the outline.
        let stubs = Set(StubCheck.pieces(in: r).map(\.identifier))
        let real = r.walls.filter { !stubs.contains($0.identifier) }
        let segs = real.map(\.segment)
        let (pairs, single) = Outline.pairs(Outline.looseEnds(segs, tolerance: Self.tolerance))
        gaps = pairs.map { Gap(from: $0.0.point, to: $0.1.point) } + single.map { Gap(from: $0.point, to: nil) }
        heightM = StubCheck.roomHeightM(r)
        let closed = Outline.closed(segs, tolerance: Self.tolerance)
        floor = Self.loop(closed, tolerance: Self.tolerance)
        let all = r.walls.map(\.segment)
        walls = r.walls.enumerated().map { i, w in
            let s = w.segment
            let mine = r.openings.filter { o in
                o.parentWallIdentifier.map { $0 == w.identifier } ?? (s.distance(to: o.centre) < 0.3)
            }
            let holes = mine.compactMap { o -> Hole? in
                let c = s.along(o.centre)
                let x0 = max(0, c - o.widthM / 2), x1 = min(s.length, c + o.widthM / 2)
                let y0 = o.kind == .door ? 0 : max(0, o.bottomAboveFloorM ?? 0)
                let y1 = min(w.heightM, y0 + o.heightM)
                return x1 - x0 > 0.05 && y1 - y0 > 0.05 ? Hole(kind: o.kind, x0: x0, x1: x1, y0: y0, y1: y1) : nil
            }
            return Wall(start: w.start, end: w.end,
                        inward: Outline.inward(i, of: all, closedLoop: closed, probe: 0.15), heightM: w.heightM,
                        pieces: Self.pieces(length: s.length, height: w.heightM, holes: holes), holes: holes)
        }
    }

    /// The wall without its holes, as rectangles: full-height strips between holes, then above and below each hole.
    static func pieces(length: Double, height: Double, holes: [Hole]) -> [Piece] {
        let cuts = Array(Set([0, length] + holes.flatMap { [$0.x0, $0.x1] })).sorted()
        var out: [Piece] = []
        for (a, b) in zip(cuts, cuts.dropFirst()) where b - a > 0.001 {
            let mid = (a + b) / 2
            // What is solid over this strip, from the floor up.
            var y = 0.0
            for h in holes.filter({ $0.x0 <= mid && mid <= $0.x1 }).sorted(by: { $0.y0 < $1.y0 }) {
                if h.y0 - y > 0.001 { out.append(Piece(x0: a, x1: b, y0: y, y1: h.y0)) }
                y = max(y, h.y1)
            }
            if height - y > 0.001 { out.append(Piece(x0: a, x1: b, y0: y, y1: height)) }
        }
        return out
    }

    /// Walk the walls corner to corner. [] when they don't come back to the start.
    static func loop(_ segs: [Segment], tolerance: Double) -> [Vec2] {
        guard segs.count >= 3 else { return [] }
        var left = Array(segs.dropFirst())
        var points = [segs[0].start], at = segs[0].end
        while !left.isEmpty {
            let next = left.indices.map { i in (i, min(left[i].start.distance(to: at), left[i].end.distance(to: at))) }
                .min { $0.1 < $1.1 }!
            guard next.1 <= tolerance * 1.5 else { break }
            let s = left.remove(at: next.0)
            let flipped = s.end.distance(to: at) < s.start.distance(to: at)
            points.append(flipped ? s.end : s.start)
            at = flipped ? s.start : s.end
            if at.distance(to: points[0]) <= tolerance * 1.5 { return points.count >= 3 ? points : [] }
        }
        return []
    }

    static func area(_ p: [Vec2]) -> Double {
        guard p.count >= 3 else { return 0 }
        return p.indices.reduce(0) { $0 + p[$1].cross(p[($1 + 1) % p.count]) } / 2
    }
}

/// What to tell the engineer while scanning: one short line at a time, the most urgent first.
public struct ScanGuide: Equatable, Sendable {
    /// RoomPlan's own hints, and ARKit losing its place.
    public enum Hint: Equatable, Sendable {
        case none, closer, farther, slower, moreLight, plainWall, lost
    }
    public enum Tone: Equatable, Sendable { case normal, warning, good }
    public struct Tip: Equatable, Sendable {
        public var text: String
        public var tone: Tone
    }

    public static func tip(hint: Hint, walls: Int, closed: Bool, gaps: Int, seconds: Double) -> Tip {
        switch hint {
        case .lost: return Tip(text: "Lost its place. Stop, then look around slowly.", tone: .warning)
        case .slower: return Tip(text: "Move slower", tone: .warning)
        case .moreLight: return Tip(text: "Too dark. Turn on a light.", tone: .warning)
        case .closer: return Tip(text: "Move closer to the wall", tone: .warning)
        case .farther: return Tip(text: "Step back from the wall", tone: .warning)
        case .plainWall: return Tip(text: "Plain wall: include its corners or a door", tone: .warning)
        case .none: break
        }
        if walls == 0 { return Tip(text: seconds < 6 ? "Point at a wall to start" : "Point at where the wall meets the floor", tone: .normal) }
        if closed { return Tip(text: "All walls found. Check the doors and windows.", tone: .good) }
        if walls < 3 { return Tip(text: "Walk along the walls, 3 to 6 ft away", tone: .normal) }
        return Tip(text: gaps == 1 ? "One part is still open: see the red line" : "Keep going: the red parts are still open", tone: .normal)
    }

    /// A light tap when a wall is found, a stronger one when the outline closes. Never when a wall is lost again.
    public enum Feedback: Equatable, Sendable { case none, found, closed }
    public static func feedback(wallsBefore: Int, wallsNow: Int, closedBefore: Bool, closedNow: Bool) -> Feedback {
        if closedNow, !closedBefore { return .closed }
        return wallsNow > wallsBefore ? .found : .none
    }
}
