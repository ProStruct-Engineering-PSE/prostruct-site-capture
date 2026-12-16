import CaptureModels
import Foundation

// Notes the merge writes by itself, kept apart from what the engineer writes.
//
// Walls (A5): the only automatic wall note is `exteriorFromScan`. A wall note that is not one of the known automatic
// notes is the engineer's and is never changed or removed.
//
// Rooms and buildings (A3, A4): the automatic part comes last, after the marker "Automatic note:", and is rewritten on
// every merge. Whatever comes before the marker is the engineer's and is kept as it is.

public enum AutoNotes {
    /// The merge's note on a wall with no scanned room behind it.
    public static let exteriorFromScan = "Side from the scan: no scanned room on the other side. Check."
    /// Every automatic wall note the app has ever written (keep old ones here if the wording changes).
    static let wallNotes: Set<String> = [exteriorFromScan]

    /// True when the merge may replace this wall note: no note, or one the merge wrote.
    public static func isAutomaticWallNote(_ note: String?) -> Bool {
        guard let n = note?.trimmingCharacters(in: .whitespacesAndNewlines), !n.isEmpty else { return true }
        return wallNotes.contains(n)
    }

    /// Starts the automatic part of a room or building note.
    public static let marker = "Automatic note:"

    /// The engineer's part of a note (everything before the marker), trimmed. nil when there is none.
    public static func engineerPart(_ note: String?) -> String? {
        guard var n = note else { return nil }
        if let r = n.range(of: marker) { n = String(n[..<r.lowerBound]) }
        n = n.trimmingCharacters(in: .whitespacesAndNewlines)
        return n.isEmpty ? nil : n
    }

    /// The engineer's text (kept), then the marker and the automatic sentences. nil when both are empty.
    public static func compose(engineer: String?, automatic: [String]) -> String? {
        let auto = automatic.isEmpty ? nil : "\(marker) " + automatic.joined(separator: " ")
        let parts = [engineerPart(engineer), auto].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }
}

extension CapturePlanner {
    /// The engineer sets a wall's side (interior/exterior). Remembered in the capture state so no later merge changes
    /// it, and the automatic side note is removed (an engineer's own note is kept).
    public static func setWallSide(_ side: WallSide, wallID: String, in draft: VisitDraft, engineerID: String,
                                   recordedAt: String, sink: CaptureEventSink? = nil) throws -> [VisitChange] {
        guard var w = draft.floorplan.walls.first(where: { $0.id == wallID }) else { throw MergeError.wallNotFound(wallID) }
        var state = try CaptureState.load(from: draft)
        state.engineerSides[wallID] = side
        w.values.side = side
        if AutoNotes.isAutomaticWallNote(w.evidence.note) { w.evidence.note = nil }
        w.evidence.recordedBy = engineerID; w.evidence.recordedAt = recordedAt
        CaptureEvents.record(.captureWallSideSet, ["wall_id": wallID, "side": side.rawValue], to: sink)
        return [try state.change(), .upsertWall(w)]
    }
}
