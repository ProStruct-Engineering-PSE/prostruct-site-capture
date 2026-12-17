import CaptureModels
import FloorPlan
import Foundation

// UX-S6: most houses have one outside wall type and one inside wall type. Set it for all outside (or inside) walls
// at once, then open the few walls that differ. Walls are listed by room, by plain name.

public enum WallBulk {
    public struct Plan: Equatable, Sendable {
        /// Walls of that side with no type yet (or only the scan's "not assigned yet").
        public var unassigned: [String]
        /// Walls of that side that already have another type, or a reason from the engineer.
        public var assignedOtherwise: [String]
    }

    /// Which walls a bulk "set type" would change.
    public static func plan(typeID: String, side: WallSide, in d: VisitDraft) -> Plan {
        let walls = d.floorplan.walls.filter { $0.values.side == side && $0.values.wallTypeID != typeID }
        return Plan(unassigned: walls.filter { !WallAssignment.isAssigned($0) }.map(\.id),
                    assignedOtherwise: walls.filter { WallAssignment.isAssigned($0) }.map(\.id))
    }

    /// "Set Wall type 1 on 8 outside walls" (nil when there is nothing to set).
    public static func title(typeID: String, side: WallSide, in d: VisitDraft, includeAssigned: Bool) -> String? {
        let p = plan(typeID: typeID, side: side, in: d)
        let n = p.unassigned.count + (includeAssigned ? p.assignedOtherwise.count : 0)
        guard n > 0 else { return nil }
        let sideText = side == .exterior ? "outside" : "inside"
        return "Set \(DisplayNames.wallType(typeID, in: d)) on \(n) \(sideText) wall\(n == 1 ? "" : "s")"
    }

    /// The wall changes: each wall gets the type and its thickness (WallTypes.assign), stamped as the engineer's.
    public static func changes(typeID: String, wallIDs: [String], in d: VisitDraft, stamp: Stamp) throws -> [VisitChange] {
        let types = d.floorplan.wallTypes
        return try d.floorplan.walls.filter { wallIDs.contains($0.id) }.map { wall in
            var w = try WallTypes.assign(typeID, to: wall, types: types)
            w.evidence.recordedBy = stamp.by
            w.evidence.recordedAt = stamp.at
            if w.evidence.method == nil { w.evidence.method = .seen }
            return .upsertWall(w)
        }
    }

    /// Set the type on every wall of a side. `includeAssigned` also replaces walls that already have another type.
    @discardableResult
    public static func apply(typeID: String, side: WallSide, includeAssigned: Bool, writer: VisitWriter,
                             stamp: Stamp) throws -> Int {
        let p = plan(typeID: typeID, side: side, in: writer.draft)
        let ids = p.unassigned + (includeAssigned ? p.assignedOtherwise : [])
        for c in try changes(typeID: typeID, wallIDs: ids, in: writer.draft, stamp: stamp) { try writer.apply(c) }
        try AutoProgress.apply(writer)
        return ids.count
    }

    // MARK: walls by room

    public struct Group: Equatable, Sendable, Identifiable {
        public var title: String
        public var wallIDs: [String]
        public var id: String { title }
    }

    /// Walls grouped under their room (a wall between two rooms is listed under the first), then the rest.
    public static func groups(_ d: VisitDraft) -> [Group] {
        var listed = Set<String>()
        var out: [Group] = []
        for r in d.floorplan.rooms {
            let ids = r.values.wallIDs.filter { id in d.floorplan.walls.contains { $0.id == id } && !listed.contains(id) }
            guard !ids.isEmpty else { continue }
            listed.formUnion(ids)
            out.append(Group(title: DisplayNames.room(r, in: d), wallIDs: ids))
        }
        let rest = d.floorplan.walls.map(\.id).filter { !listed.contains($0) }
        if !rest.isEmpty { out.append(Group(title: out.isEmpty ? "Walls" : "Other walls", wallIDs: rest)) }
        return out
    }

    /// The wall's type in words: "Wall type 1, 4 1/2" thick", "No type: <reason>", or "No type yet".
    public static func typeText(_ w: Record<WallValues>, in d: VisitDraft) -> String {
        if let t = w.values.wallTypeID { return DisplayNames.wallType(t, in: d) }
        if WallAssignment.isAssigned(w), let r = w.evidence.nullReasons["wall_type_id"] { return "No type: \(r)" }
        return "No type yet"
    }
}
