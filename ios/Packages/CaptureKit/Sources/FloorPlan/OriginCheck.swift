import CaptureModels
import Foundation

// A4: the origin written in building setup (words, e.g. "back-right outside corner, x along the front wall") and the
// origin the plan's numbers use must be the same corner.
//
// After the first scan the merge picks an origin by itself (the start of the longest scanned wall). That origin is
// provisional: the engineer then picks the corner that matches the building setup on the Rooms screen. If that corner
// isn't in the scan (an outside corner, or a room not scanned), the plan uses a scanned corner, the building record's
// origin words are rewritten to say which one, and its note says plainly that it differs from the planned one. The
// planned words stay in the capture state so the screen can show both.
//
// `OriginCheck.problems` is what the review gate uses to stop sealing while the origin is provisional or the words and
// the numbers disagree.

/// The origin and axis words of a building record.
public struct OriginWords: Codable, Equatable, Sendable {
    public var origin: String
    public var xAxis: String
    public var yAxis: String
    public init(origin: String, xAxis: String, yAxis: String) {
        self.origin = origin; self.xAxis = xAxis; self.yAxis = yAxis
    }
    public init(_ v: BuildingValues) { self.init(origin: v.origin, xAxis: v.xAxis, yAxis: v.yAxis) }

    /// y is always 90 degrees counter-clockwise from x (seen from above), so it needs no choice.
    public static let yFromX = "90 degrees counter-clockwise from x, seen from above"
}

public enum OriginConfirmation: Equatable, Sendable {
    /// The corner and x direction now on the plan are the ones written in building setup.
    case matchesBuildingSetup
    /// The planned corner isn't in the scan: the plan uses the corner now on it. `xTurnDeg` is how far the x used is
    /// turned counter-clockwise from the planned x (0, 90, 180 or 270), so a north angle already recorded can be
    /// turned to match.
    case differentCorner(xTurnDeg: Int)
}

public enum OriginCheck {
    /// Problems that block sealing: provisional origin, words that disagree with the numbers, y not 90 degrees
    /// counter-clockwise from x. All buildings, or one.
    public static func problems(in d: VisitDraft, buildingID: String? = nil) -> [String] {
        var out: [String] = []
        let records = Dictionary(d.floorplan.buildings.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        if let state = try? CaptureState.load(from: d) {
            for (bid, b) in state.buildings.sorted(by: { $0.key < $1.key })
            where (buildingID == nil || bid == buildingID) && b.origin != nil {
                guard state.rooms.values.contains(where: { state.roomBuildings[$0.roomID] == bid }) else { continue }
                let rec = records[bid]
                let name = rec?.values.name ?? bid
                if b.originProvisional {
                    out.append("\(name): the plan's origin was picked automatically (the start of the longest scanned "
                               + "wall). On the Rooms screen, pick the corner written in building setup, or say that "
                               + "corner isn't in the scan.")
                } else if let rec, let w = b.confirmedWords, w != OriginWords(rec.values) {
                    out.append("\(name): the origin words in building setup changed after the plan's numbers were set. "
                               + "Pick the matching corner again on the Rooms screen.")
                } else if let rec, isGenerated(OriginWords(rec.values)),
                          describeCurrentOrigin(buildingID: bid, in: d) != OriginWords(rec.values) {
                    // Words written for a scanned corner ("Corner at the start of wall W-2") went stale: a later scan
                    // moved that wall (e.g. to its centreline once the room behind it was scanned).
                    out.append("\(name): a later scan moved the wall the written origin names, so the words no longer "
                               + "match the plan. Confirm the origin again on the Rooms screen.")
                }
            }
        }
        for rec in d.floorplan.buildings where buildingID == nil || rec.id == buildingID {
            if let p = axisProblem(OriginWords(rec.values)) { out.append("\(rec.values.name): \(p)") }
        }
        return out
    }

    /// y must be 90 degrees counter-clockwise from x. Checked for the ready-made words only (free text can't be read):
    /// seen from the street, x to the right goes with y toward the back, x to the left with y toward the street.
    static func axisProblem(_ w: OriginWords) -> String? {
        let x = w.xAxis.lowercased(), y = w.yAxis.lowercased()
        let right = x.contains("to the right"), left = x.contains("to the left")
        let back = y.contains("toward the back"), street = y.contains("toward the street")
        guard right != left, back != street else { return nil }
        if (right && back) || (left && street) { return nil }
        return "y must run 90 degrees counter-clockwise from x, seen from above. With x to the right (seen from the "
            + "street) y runs toward the back; with x to the left, y runs toward the street. Fix the x or y direction."
    }

    /// True for words this file wrote (`describeCurrentOrigin`), which can be re-checked against the plan.
    static func isGenerated(_ w: OriginWords) -> Bool {
        w.origin.hasPrefix("Corner at the ") || w.origin.hasPrefix("A point picked on the room scan")
    }

    /// Added to the building note when an OUTSIDE corner is confirmed: a room scan sees inside wall faces only.
    public static let insideFaceNote = "The plan's origin is the scanned corner, which is on the inside faces of the "
        + "walls. The outside corner written above is about one wall thickness away in x and y (see the wall types)."

    /// Words for the origin the plan uses now: the plan wall that starts or ends at (0, 0) and runs along +x.
    public static func describeCurrentOrigin(buildingID: String, in d: VisitDraft) -> OriginWords {
        let near = 0.05
        func isZero(_ p: PlanPoint) -> Bool { abs(p.xFt) < near && abs(p.yFt) < near }
        func onX(_ p: PlanPoint) -> Bool { abs(p.yFt) < near && p.xFt > near }
        let walls = d.floorplan.walls.filter { $0.values.buildingID == buildingID }.sorted { idOrder($0.id, $1.id) }
        for w in walls {
            let end: WallEnd? = isZero(w.values.start) && onX(w.values.end) ? .start
                : isZero(w.values.end) && onX(w.values.start) ? .end : nil
            guard let end else { continue }
            let rooms = d.floorplan.rooms.filter { $0.values.wallIDs.contains(w.id) }
                .map { "\($0.values.name), \($0.id)" }.joined(separator: "; ")
            let inRooms = rooms.isEmpty ? "" : " (\(rooms))"
            return OriginWords(origin: "Corner at the \(end.rawValue) of wall \(w.id)\(inRooms), as placed on the plan",
                               xAxis: "Along wall \(w.id), away from that corner", yAxis: OriginWords.yFromX)
        }
        return OriginWords(origin: "A point picked on the room scan (plan point 0, 0)",
                           xAxis: "Along the scanned wall picked with it", yAxis: OriginWords.yFromX)
    }

    static func turned(_ north: Double, by turnDeg: Int) -> Double {
        let v = (north - Double(turnDeg)).truncatingRemainder(dividingBy: 360)
        return Units.storeFeet(v < 0 ? v + 360 : v)
    }
}

extension CapturePlanner {
    /// The engineer confirms the origin now on the plan (after picking a corner with `setOrigin`, or keeping the
    /// automatic one). Needs the building record (building setup) for its origin words.
    public static func confirmOrigin(_ c: OriginConfirmation, buildingID: String, in draft: VisitDraft,
                                     engineerID: String, recordedAt: String,
                                     sink: CaptureEventSink? = nil) throws -> Plan {
        var state = try CaptureState.load(from: draft)
        guard var b = state.buildings[buildingID], b.origin != nil else { throw MergeError.noRooms }
        guard var rec = draft.floorplan.buildings.first(where: { $0.id == buildingID }) else {
            throw MergeError.noBuildingSetup(buildingID)
        }
        let current = OriginWords(rec.values)
        var automatic: [String] = []
        switch c {
        case .matchesBuildingSetup:
            b.confirmedWords = current
            b.plannedWords = nil
            if current.origin.lowercased().contains("outside corner") { automatic.append(OriginCheck.insideFaceNote) }
        case .differentCorner(let turn):
            guard [0, 90, 180, 270].contains(turn) else { throw MergeError.badXTurn(turn) }
            let planned = b.plannedWords ?? current
            let used = OriginCheck.describeCurrentOrigin(buildingID: buildingID, in: draft)
            b.plannedWords = planned
            b.confirmedWords = used
            rec.values.origin = used.origin; rec.values.xAxis = used.xAxis; rec.values.yAxis = used.yAxis
            automatic.append("The origin used differs from the one planned in building setup (that corner is not in "
                             + "the scan). Planned: \(planned.origin); x \(planned.xAxis); y \(planned.yAxis). "
                             + "Used: \(used.origin); x \(used.xAxis); y \(used.yAxis).")
            if let n = rec.values.northAngleDeg, turn != 0 {
                rec.values.northAngleDeg = OriginCheck.turned(n, by: turn)
                automatic.append("North angle turned from \(n) to \(rec.values.northAngleDeg!) degrees to match the x "
                                 + "used (x turned \(turn) degrees counter-clockwise from the planned x).")
            }
        }
        b.originProvisional = false
        state.buildings[buildingID] = b
        let note = AutoNotes.compose(engineer: rec.evidence.note, automatic: automatic)
        var changes = [try state.change()]
        if note != rec.evidence.note || OriginWords(rec.values) != current {
            rec.evidence.note = note
            rec.evidence.recordedBy = engineerID; rec.evidence.recordedAt = recordedAt
            changes.append(.upsertBuilding(rec))
        }
        CaptureEvents.record(.captureOriginConfirmed, [
            "building_id": buildingID, "matches_setup": c == .matchesBuildingSetup ? "true" : "false",
        ], to: sink)
        return Plan(changes: changes, state: state, warnings: [], scaleWarnings: [])
    }
}
