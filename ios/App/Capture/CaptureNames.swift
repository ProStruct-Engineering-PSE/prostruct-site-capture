#if os(iOS)
import CaptureModels
import FloorPlan
import Foundation

// UX-C7: the words the capture screens use for things, so the engineer never reads an internal ID (W-3, R-2,
// IMG_004, NOTE_002) or a raw value ("attic"). Plain Swift: no UIKit.

enum CaptureNames {
    /// "First floor", "Attic". (VisitFlow has `FloorID.label`, but the capture views don't import VisitFlow.)
    static func floor(_ f: FloorID) -> String {
        switch f {
        case .basement: return "Basement"
        case .first: return "First floor"
        case .second: return "Second floor"
        case .third: return "Third floor"
        case .attic: return "Attic"
        }
    }

    /// "Photo 4" for IMG_004.
    static func photo(_ id: String) -> String {
        Identifiers.number(in: id).map { "Photo \($0)" } ?? "Photo"
    }

    /// "Voice note 2" for NOTE_002.
    static func note(_ id: String) -> String {
        Identifiers.number(in: id).map { "Voice note \($0)" } ?? "Voice note"
    }

    /// The room's name: from the plan, else from the scan bookkeeping, else "this room".
    static func room(_ id: String, in draft: VisitDraft, state: CaptureState? = nil) -> String {
        if let r = draft.floorplan.rooms.first(where: { $0.id == id }) { return r.values.name }
        if let s = state, let r = s.rooms[id] ?? s.pendingRooms[id] { return r.name }
        return "this room"
    }

    /// "top", "bottom", "left", "right": where the wall is in its room, as drawn on the plan (plan y runs up).
    static func side(of wall: WallValues, roomCentre c: PlanPoint) -> String {
        let mx = (wall.start.xFt + wall.end.xFt) / 2 - c.xFt
        let my = (wall.start.yFt + wall.end.yFt) / 2 - c.yFt
        if abs(my) >= abs(mx) { return my >= 0 ? "top" : "bottom" }
        return mx >= 0 ? "right" : "left"
    }

    /// The two ends of a wall in words, as drawn on the plan: ("left end", "right end") or ("bottom end", "top end").
    static func ends(of w: WallValues) -> (start: String, end: String) {
        let dx = w.end.xFt - w.start.xFt, dy = w.end.yFt - w.start.yFt
        if abs(dx) >= abs(dy) { return dx >= 0 ? ("left end", "right end") : ("right end", "left end") }
        return dy >= 0 ? ("bottom end", "top end") : ("top end", "bottom end")
    }

    /// Which way the plan's x would run from `a` toward `b`: "to the right", "to the left", "up", "down".
    static func direction(from a: PlanPoint, to b: PlanPoint) -> String {
        let dx = b.xFt - a.xFt, dy = b.yFt - a.yFt
        if abs(dx) >= abs(dy) { return dx >= 0 ? "to the right" : "to the left" }
        return dy >= 0 ? "up" : "down"
    }

    // MARK: room names (UX-C5)

    /// Names a house often has more than one of: offered again as "Bedroom 2", "Bedroom 3".
    static let repeatableRoomNames: Set<String> = ["Bedroom", "Bathroom", "Hallway", "Office", "Laundry", "Other"]

    /// True when `name` is already a room on this floor (case and spaces ignored).
    static func isUsed(_ name: String, in used: [String]) -> Bool {
        let n = name.trimmingCharacters(in: .whitespaces).lowercased()
        return used.contains { $0.trimmingCharacters(in: .whitespaces).lowercased() == n }
    }

    /// "Bedroom 2" when "Bedroom" is taken (then 3, 4 ...).
    static func numbered(_ name: String, used: [String]) -> String {
        let base = name.trimmingCharacters(in: .whitespaces)
        var i = 2
        while isUsed("\(base) \(i)", in: used) { i += 1 }
        return "\(base) \(i)"
    }

    /// Names to offer for the next room: the usual list without the ones already used on this floor (a used
    /// Bedroom comes back as "Bedroom 2"). Basement and Attic only on those floors; "Other" is the typed name.
    static func roomSuggestions(used: [String], floor: FloorID) -> [String] {
        var out: [String] = []
        for name in ScannedRoom.namePickList where name != "Other" {
            if name == "Basement" && floor != .basement { continue }
            if name == "Attic" && floor != .attic { continue }
            if !isUsed(name, in: used) { out.append(name) } else if repeatableRoomNames.contains(name) {
                out.append(numbered(name, used: used))
            }
        }
        return out
    }

    /// Plain names for walls: "Kitchen – top wall, 12' 4"", "Wall between Kitchen and Hallway, 9' 0"",
    /// "Outside wall, 30' 0"". Two walls that would read the same get "(1)", "(2)". Keyed by wall ID.
    static func walls(_ walls: [Record<WallValues>], rooms: [Record<RoomValues>]) -> [String: String] {
        let byID = Dictionary(walls.map { ($0.id, $0.values) }, uniquingKeysWith: { a, _ in a })
        var centres: [String: PlanPoint] = [:]
        for r in rooms {
            let ws = r.values.wallIDs.compactMap { byID[$0] }
            guard !ws.isEmpty else { continue }
            let xs = ws.flatMap { [$0.start.xFt, $0.end.xFt] }, ys = ws.flatMap { [$0.start.yFt, $0.end.yFt] }
            centres[r.id] = PlanPoint(xFt: xs.reduce(0, +) / Double(xs.count), yFt: ys.reduce(0, +) / Double(ys.count))
        }
        var base: [(id: String, text: String, length: Double)] = []
        for w in walls {
            let inRooms = rooms.filter { $0.values.wallIDs.contains(w.id) }
            let text: String
            switch inRooms.count {
            case 0:
                text = w.values.side == .exterior ? "Outside wall" : "Inside wall"
            case 1:
                let r = inRooms[0]
                let where_ = centres[r.id].map { side(of: w.values, roomCentre: $0) + " wall" } ?? "wall"
                text = "\(r.values.name) – \(where_)"
            default:
                let names = inRooms.map(\.values.name)
                text = "Wall between \(names.dropLast().joined(separator: ", ")) and \(names.last!)"
            }
            base.append((w.id, text, w.values.lengthFt))
        }
        var counts: [String: Int] = [:]
        for b in base { counts[b.text, default: 0] += 1 }
        var seen: [String: Int] = [:]
        var out: [String: String] = [:]
        for b in base {
            var text = b.text
            if counts[b.text, default: 0] > 1 {
                seen[b.text, default: 0] += 1
                text += " (\(seen[b.text]!))"
            }
            out[b.id] = "\(text), \(Units.feetInches(b.length))"
        }
        return out
    }
}
#endif
