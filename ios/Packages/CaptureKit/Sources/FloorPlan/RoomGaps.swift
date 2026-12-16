import CaptureModels
import Foundation

// A3: a room whose outline is not closed (furniture hid part of a wall, so only part of it was captured), and short,
// low pieces that may be furniture rather than walls.
//
// The engineer deals with each gap: rescan, tape it, call it an open side, or give a reason. The missing wall is never
// made up. Each possible furniture piece is kept or removed by the engineer; it is never removed silently. Answers live
// in the capture state (journaled, not package data). Unanswered or answered, gaps go into the room record's note so
// plan gen sees them (no package format change).

/// What the engineer did about one gap in a room's outline.
public enum GapDecision: Codable, Equatable, Sendable {
    /// Will scan the room again. The gap stays open until a rescan closes it.
    case rescan
    /// Taped the missing length (feet).
    case taped(lengthFt: Double)
    /// There is no wall there (the room is open on that side).
    case openSide
    /// Why it can't be captured, e.g. "furniture in the way".
    case reason(String)

    /// True when this answer closes the gap (a rescan only closes it once it is done).
    public var resolves: Bool {
        switch self {
        case .rescan: return false
        case .taped(let ft): return ft > 0
        case .openSide: return true
        case .reason(let r): return r.trimmingCharacters(in: .whitespacesAndNewlines).count >= 3
        }
    }

    var noteText: String {
        switch self {
        case .rescan: return "engineer chose to rescan (not done yet)"
        case .taped(let ft): return "engineer taped it: \(Units.feetInches(ft))"
        case .openSide: return "engineer: open side, no wall"
        case .reason(let r):
            var t = r.trimmingCharacters(in: .whitespacesAndNewlines)
            while t.hasSuffix(".") { t.removeLast() }
            return "engineer: \(t)"
        }
    }
}

/// Keep or remove a short, low piece that may be furniture.
public enum StubDecision: String, Codable, Sendable {
    case keep, remove
}

/// One gap in a room's outline, in plan feet.
public struct RoomGap: Equatable, Sendable, Identifiable {
    /// Stable while the walls keep their IDs: the room and the two wall ends.
    public var key: String
    public var roomID: String
    public var fromWallID: String
    public var fromEnd: WallEnd
    public var fromPoint: PlanPoint
    /// nil when the outline just stops (no other loose end to pair with).
    public var toWallID: String?
    public var toEnd: WallEnd?
    public var toPoint: PlanPoint?
    /// About how long the gap is; nil when there is no other end.
    public var lengthFt: Double?
    public var id: String { key }

    /// "between W-3 and W-4, from (x 12' 0", y 5' 0") to (x 12' 0", y 12' 0")"
    public var whereText: String {
        if let to = toWallID, let tp = toPoint {
            return "between \(fromWallID) and \(to), from \(Self.text(fromPoint)) to \(Self.text(tp))"
        }
        return "at the \(fromEnd.rawValue) of \(fromWallID), \(Self.text(fromPoint)): it meets no other wall"
    }

    /// "between W-3 and W-4", or "at the end of W-9"
    public var betweenText: String {
        toWallID.map { "between \(fromWallID) and \($0)" } ?? "at the \(fromEnd.rawValue) of \(fromWallID)"
    }

    /// "gap of about 7' 0"" or "the outline stops"
    public var sizeText: String {
        lengthFt.map { "gap of about \(Units.feetInches($0))" } ?? "the outline stops"
    }

    static func text(_ p: PlanPoint) -> String { "(x \(Units.feetInches(p.xFt)), y \(Units.feetInches(p.yFt)))" }
}

/// A short, low scanned piece that may be furniture (e.g. a 1 ft x 5' 7" "wall" in a room with 8 ft ceilings).
public struct PossibleFurniture: Equatable, Sendable, Identifiable {
    /// RoomPlan's surface identifier: the answer is kept against it.
    public var surfaceIdentifier: String
    /// The room record it is in (an open space's main room for its other scans).
    public var roomID: String
    /// The wall it made on the plan, if it is on the plan (it is gone once removed).
    public var wallID: String?
    public var lengthFt: Double
    public var heightFt: Double
    public var roomHeightFt: Double
    public var id: String { surfaceIdentifier }

    public var question: String {
        "\(wallID ?? "A scanned piece") in \(roomID) is \(Units.feetInches(lengthFt)) long and "
            + "\(Units.feetInches(heightFt)) high (room \(Units.feetInches(roomHeightFt))): may be furniture. Keep or remove?"
    }
}

public enum StubCheck {
    /// Shorter than this (about 2 ft) ...
    public static let maxLengthM = 0.61
    /// ... and lower than this part of the room's height.
    public static let maxHeightFraction = 0.75

    /// Floor to ceiling of a scanned room: the scan's value, else its tallest wall.
    static func roomHeightM(_ r: ScannedRoom) -> Double {
        r.ceilingHeightM ?? r.walls.map(\.heightM).max() ?? 0
    }

    /// The pieces of one scan that may be furniture.
    public static func pieces(in r: ScannedRoom) -> [ScannedWall] {
        let h = roomHeightM(r)
        guard h > 0 else { return [] }
        return r.walls.filter { $0.segment.length < maxLengthM && $0.heightM < maxHeightFraction * h }
    }
}

public enum RoomGaps {
    /// Wall ends closer than this (feet) meet. Covers half a wall's thickness (shared walls sit on their centreline).
    public static let toleranceFt = 1.0

    /// The gaps of one room's outline, from the plan's walls. `excluding`: walls left out of the outline (possible
    /// furniture not answered yet, so a closed room with a stub in it shows only the furniture question).
    public static func gaps(of room: Record<RoomValues>, walls: [String: Record<WallValues>],
                            excluding: Set<String> = []) -> [RoomGap] {
        let ids = room.values.wallIDs.filter { !excluding.contains($0) && walls[$0] != nil }
        let segs = ids.map { id -> Segment in
            let v = walls[id]!.values
            return Segment(Vec2(v.start.xFt, v.start.yFt), Vec2(v.end.xFt, v.end.yFt))
        }
        let (pairs, single) = Outline.pairs(Outline.looseEnds(segs, tolerance: toleranceFt))
        func point(_ e: LooseEnd) -> PlanPoint {
            let v = walls[ids[e.wall]]!.values
            return e.end == .start ? v.start : v.end
        }
        func name(_ e: LooseEnd) -> String { "\(ids[e.wall]).\(e.end.rawValue)" }
        var out: [RoomGap] = []
        for (a0, b0) in pairs {
            let (a, b) = name(a0) <= name(b0) ? (a0, b0) : (b0, a0)
            let pa = point(a), pb = point(b)
            out.append(RoomGap(key: "\(room.id):\(name(a))|\(name(b))", roomID: room.id, fromWallID: ids[a.wall],
                               fromEnd: a.end, fromPoint: pa, toWallID: ids[b.wall], toEnd: b.end, toPoint: pb,
                               lengthFt: Units.storeFeet(hypot(pb.xFt - pa.xFt, pb.yFt - pa.yFt))))
        }
        for e in single {
            out.append(RoomGap(key: "\(room.id):\(name(e))|-", roomID: room.id, fromWallID: ids[e.wall], fromEnd: e.end,
                               fromPoint: point(e), toWallID: nil, toEnd: nil, toPoint: nil, lengthFt: nil))
        }
        return out.sorted { $0.key < $1.key }
    }

    /// Room records that came from scans (an open space's other scans are folded into its main room).
    static func scannedRoomIDs(_ state: CaptureState) -> Set<String> {
        Set(state.rooms.keys).subtracting(state.openSpaceParts.keys)
    }

    /// Surface identifier -> wall ID on the plan.
    static func wallOfSurface(_ state: CaptureState) -> [String: String] {
        var out: [String: String] = [:]
        for (wid, idents) in state.sources.walls { for i in idents { out[i] = wid } }
        return out
    }

    /// Every possible furniture piece of the scanned rooms, answered or not.
    public static func possibleFurniture(in state: CaptureState) -> [PossibleFurniture] {
        let surfaceWall = wallOfSurface(state)
        var out: [PossibleFurniture] = []
        for r in state.rooms.values.sorted(by: { idOrder($0.roomID, $1.roomID) }) {
            let h = StubCheck.roomHeightM(r)
            for w in StubCheck.pieces(in: r) {
                out.append(PossibleFurniture(surfaceIdentifier: w.identifier,
                                             roomID: state.openSpaceParts[r.roomID] ?? r.roomID,
                                             wallID: surfaceWall[w.identifier],
                                             lengthFt: PlanMath.storeFeet(metres: w.segment.length),
                                             heightFt: PlanMath.storeFeet(metres: w.heightM),
                                             roomHeightFt: PlanMath.storeFeet(metres: h)))
            }
        }
        return out
    }

    /// Walls made only of possible furniture not answered yet (left out of the outline until answered).
    static func unansweredFurnitureWalls(_ state: CaptureState, stubDecisions: [String: StubDecision]) -> Set<String> {
        let open = Set(possibleFurniture(in: state).map(\.surfaceIdentifier)).filter { stubDecisions[$0] == nil }
        var out = Set<String>()
        for (wid, idents) in state.sources.walls where !idents.isEmpty && idents.allSatisfy({ open.contains($0) }) {
            out.insert(wid)
        }
        return out
    }

    /// Every gap of every scanned room on the plan, with the engineer's answer if there is one.
    public static func all(in draft: VisitDraft) -> [(gap: RoomGap, decision: GapDecision?)] {
        guard let state = try? CaptureState.load(from: draft) else { return [] }
        let walls = Dictionary(draft.floorplan.walls.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let skip = unansweredFurnitureWalls(state, stubDecisions: state.stubDecisions)
        let scanned = scannedRoomIDs(state)
        return draft.floorplan.rooms.filter { scanned.contains($0.id) }.flatMap { r in
            gaps(of: r, walls: walls, excluding: skip).map { ($0, state.gapDecisions[$0.key]) }
        }
    }

    /// Something about the scanned rooms the engineer still has to deal with before RM-1 is done.
    public struct Unresolved: Equatable, Sendable, Identifiable {
        public enum Kind: Equatable, Sendable {
            case gap(RoomGap)
            case possibleFurniture(PossibleFurniture)
            case overlap(RoomOverlap.Question)
        }
        public var kind: Kind
        /// One plain sentence for the Rooms step's "missing" list.
        public var message: String
        public var id: String {
            switch kind {
            case .gap(let g): return "gap:" + g.key
            case .possibleFurniture(let f): return "stub:" + f.surfaceIdentifier
            case .overlap(let q): return "overlap:" + q.id
            }
        }
    }

    /// Gaps not dealt with, furniture questions not answered and overlapping rooms not decided. Empty means RM-1 can
    /// be done (as far as the room outlines go).
    public static func unresolved(in draft: VisitDraft) -> [Unresolved] {
        guard let state = try? CaptureState.load(from: draft) else { return [] }
        let names = Dictionary(draft.floorplan.rooms.map { ($0.id, $0.values.name) }, uniquingKeysWith: { a, _ in a })
        var out: [Unresolved] = []
        for q in RoomOverlap.questions(in: state) {
            out.append(Unresolved(kind: .overlap(q), message: q.question))
        }
        for f in possibleFurniture(in: state) where state.stubDecisions[f.surfaceIdentifier] == nil
            && names[f.roomID] != nil {
            out.append(Unresolved(kind: .possibleFurniture(f), message: f.question))
        }
        for (g, d) in all(in: draft) where !(d?.resolves ?? false) {
            let room = "\(g.roomID) \(names[g.roomID] ?? "")".trimmingCharacters(in: .whitespaces)
            let waiting = d == .rescan ? " (rescan chosen, not rescanned yet)" : ""
            out.append(Unresolved(kind: .gap(g), message: "\(room): outline not closed, \(g.sizeText) \(g.whereText)"
                                  + "\(waiting). Rescan, tape it, mark it as an open side, or give a reason."))
        }
        return out
    }

    /// The automatic sentences for a room's note: open space parts, gaps, possible furniture. Plain and the same
    /// every time for the same plan.
    static func noteSentences(roomID: String, gaps: [RoomGap], decisions: [String: GapDecision],
                              furniture: [PossibleFurniture], stubDecisions: [String: StubDecision],
                              parts: [(id: String, name: String)]) -> [String] {
        var out: [String] = []
        if parts.count > 1 {
            let names = Self.combinedName(parts.map(\.name))
            out.append("Open space scanned in \(parts.count) parts (\(parts.map(\.id).joined(separator: ", "))): \(names).")
        }
        for g in gaps {
            out.append("Outline not closed: \(g.sizeText) \(g.betweenText); \(decisions[g.key]?.noteText ?? "not dealt with yet").")
        }
        for f in furniture where f.roomID == roomID {
            let piece = "\(f.wallID ?? "A scanned piece") (\(Units.feetInches(f.lengthFt)) long, "
                + "\(Units.feetInches(f.heightFt)) high)"
            switch stubDecisions[f.surfaceIdentifier] {
            case .keep?: out.append("\(piece) is short and low; engineer kept it as a wall.")
            case .remove?: continue
            case nil: out.append("\(piece) may be furniture; not confirmed yet.")
            }
        }
        return out
    }

    /// "Living room / Dining room": each name once, in scan order.
    public static func combinedName(_ names: [String]) -> String {
        var seen: [String] = []
        for n in names where !seen.contains(n) { seen.append(n) }
        return seen.joined(separator: " / ")
    }
}
