import CaptureModels
import Foundation

// A2: a new room scan covering much of the floor of a room already on the plan. Either it is the same open space
// (e.g. a living room and dining room with no wall between them, scanned twice), or it is a redo of that room. The
// screen asks the engineer; the answer is kept in the capture state.
//
// - Same open space: one room record whose name joins the uses ("Living room / Dining room"); the second scan's walls
//   are folded into the first room. No duplicate room record and no area counted twice. The second scan's files stay
//   in the package as evidence and the room's note names both scans.
// - Redo: the new scan replaces that room (all its scans). The room keeps its ID.
// - Separate rooms: the engineer says they really are two rooms; not asked again.

public enum RoomOverlap {
    /// Shown on the scan screen, so an open space is scanned once rather than once per use.
    public static let scanHint = "Open space? Scan it once, as one room."
    /// Ask when this part of the smaller room's floor is inside the other room. Back-to-back rooms overlap by a
    /// few percent at most (a wall's faces crossing by scan noise), so this never fires for them.
    public static let askFraction = 0.1
    /// Grid spacing for the overlap measure, metres.
    static let sampleStepM = 0.1
    /// Corner tolerance when closing a scan's outline, metres.
    static let outlineToleranceM = 0.3

    public enum Decision: String, Codable, Sendable {
        case openSpace, redo, separate
    }

    /// Two rooms whose floors overlap a lot. `roomID` is the newer scan, `otherRoomID` the room already on the plan.
    public struct Question: Equatable, Sendable, Identifiable {
        public var roomID: String
        public var roomName: String
        public var otherRoomID: String
        public var otherName: String
        /// 0...1 of the smaller floor.
        public var fraction: Double
        public var id: String { "\(otherRoomID)|\(roomID)" }
        public var percent: Int { Int((fraction * 100).rounded()) }

        public var question: String {
            "\(roomID) (\(roomName)) covers the same floor as \(otherRoomID) (\(otherName)): about \(percent)% of the "
                + "smaller room. Same open space, or a redo of \(otherRoomID)?"
        }
    }

    /// A pair's key in `CaptureState.separateRooms` (order does not matter).
    static func pairKey(_ a: String, _ b: String) -> String { idOrder(a, b) ? "\(a)|\(b)" : "\(b)|\(a)" }

    /// A scan's closed outline in its building's reference frame, or nil if its frame is not aligned yet.
    static func outline(_ r: ScannedRoom, state: CaptureState) -> [Segment]? {
        guard let b = state.roomBuildings[r.roomID].flatMap({ state.buildings[$0] }),
              let t = r.frame == b.referenceFrame ? .identity : state.frameTransforms[r.frame] else { return nil }
        let removed = Set(state.stubDecisions.filter { $0.value == .remove }.keys)
        let segs = r.walls.filter { !removed.contains($0.identifier) }.map { Segment(t.apply($0.start), t.apply($0.end)) }
        return Outline.closed(segs, tolerance: outlineToleranceM)
    }

    /// How much two scanned rooms' floors overlap (0...1 of the smaller one); nil if either isn't aligned.
    public static func fraction(_ a: ScannedRoom, _ b: ScannedRoom, state: CaptureState) -> Double? {
        guard let la = outline(a, state: state), let lb = outline(b, state: state) else { return nil }
        return Outline.overlapFraction(la, lb, step: sampleStepM)
    }

    /// Room record -> its scans (an open space has more than one).
    static func groups(_ state: CaptureState) -> [String: [ScannedRoom]] {
        var g: [String: [ScannedRoom]] = [:]
        for r in state.rooms.values { g[state.openSpaceParts[r.roomID] ?? r.roomID, default: []].append(r) }
        return g
    }

    /// Every pair of rooms on the plan (same building and floor) that overlap a lot and are not decided yet.
    public static func questions(in state: CaptureState, buildingID: String? = nil) -> [Question] {
        let g = groups(state)
        let ids = g.keys.sorted(by: idOrder)
        var out: [Question] = []
        for (i, older) in ids.enumerated() {
            for newer in ids[(i + 1)...] {
                guard let a = g[older], let b = g[newer], let fa = a.first, let fb = b.first,
                      fa.floor == fb.floor, state.roomBuildings[older] == state.roomBuildings[newer],
                      buildingID == nil || state.roomBuildings[older] == buildingID,
                      !state.separateRooms.contains(pairKey(older, newer)) else { continue }
                var best = 0.0
                for x in a { for y in b { best = max(best, fraction(x, y, state: state) ?? 0) } }
                guard best >= askFraction else { continue }
                out.append(Question(roomID: newer, roomName: state.rooms[newer]?.name ?? fb.name, otherRoomID: older,
                                    otherName: state.rooms[older]?.name ?? fa.name, fraction: best))
            }
        }
        return out
    }
}

extension CapturePlanner {
    /// The engineer's answer to an overlap question. Returns the changes to send (capture state first). Room records
    /// that are no longer needed (folded in, or replaced by a redo) are removed at the end.
    public static func resolveOverlap(roomID: String, otherRoomID: String, decision: RoomOverlap.Decision,
                                      in draft: VisitDraft, engineerID: String, recordedAt: String,
                                      sink: CaptureEventSink? = nil) throws -> Plan {
        var state = try CaptureState.load(from: draft)
        guard let scan = state.rooms[roomID], state.rooms[otherRoomID] != nil,
              let buildingID = state.roomBuildings[roomID] else { throw MergeError.roomNotFound(roomID) }
        var dropped: [String] = []
        switch decision {
        case .separate:
            state.separateRooms.append(RoomOverlap.pairKey(roomID, otherRoomID))
            state.separateRooms = Array(Set(state.separateRooms)).sorted()
        case .openSpace:
            // The new scan and anything already folded into it become parts of the other room.
            for (part, host) in state.openSpaceParts where host == roomID { state.openSpaceParts[part] = otherRoomID }
            state.openSpaceParts[roomID] = otherRoomID
            dropped = [roomID]
        case .redo:
            // The new scan takes the other room's ID and replaces all of its scans (and the new one's parts).
            let gone = state.openSpaceParts.filter { $0.value == otherRoomID || $0.value == roomID }.map(\.key)
            for p in gone { state.rooms[p] = nil; state.roomBuildings[p] = nil; state.openSpaceParts[p] = nil }
            var replaced = scan
            replaced.roomID = otherRoomID
            replaced.name = state.rooms[otherRoomID]?.name ?? scan.name
            state.rooms[otherRoomID] = replaced
            state.rooms[roomID] = nil; state.roomBuildings[roomID] = nil; state.openSpaceParts[roomID] = nil
            dropped = [roomID] + gone
        }
        CaptureEvents.record(.captureRoomOverlapResolved, [
            "room_id": roomID, "other_room_id": otherRoomID, "decision": decision.rawValue,
        ], to: sink)
        if decision == .separate {
            return Plan(changes: [try state.change()], state: state, warnings: [], scaleWarnings: [])
        }
        var plan = try remerge(buildingID: buildingID, floors: [scan.floor], state: state, draft: draft,
                               engineerID: engineerID, recordedAt: recordedAt, sink: sink)
        let rooms = Set(draft.floorplan.rooms.map(\.id))
        let alreadyRemoved = Set(plan.changes.compactMap { c -> String? in
            if case .removeElement(let id) = c { return id }; return nil
        })
        plan.changes += dropped.filter { rooms.contains($0) && !alreadyRemoved.contains($0) }.sorted(by: idOrder)
            .map { VisitChange.removeElement(id: $0) }
        // Photos and notes taken during a dropped scan now belong to the room that is kept.
        let gone = Set(dropped)
        for var p in draft.photos where p.roomID.map(gone.contains) == true {
            p.roomID = otherRoomID; plan.changes.append(.addPhoto(p))
        }
        for var n in draft.notes where n.roomID.map(gone.contains) == true {
            n.roomID = otherRoomID; plan.changes.append(.addNote(n))
        }
        return plan
    }
}
