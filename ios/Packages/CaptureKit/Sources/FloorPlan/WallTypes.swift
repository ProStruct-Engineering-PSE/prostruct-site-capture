import CaptureModels
import Foundation

// Wall thickness (B-03, risk R-03). RoomPlan does not give wall thickness. The engineer measures each wall TYPE once,
// at an opening (a door jamb shows the full wall), and the thickness is applied to every wall of that type. A wall
// the engineer can't place in a type gets thickness null with a reason. Never a guess.

public enum WallTypeError: Error, Equatable, Sendable {
    /// A value is null and no reason was given (field = JSON name).
    case reasonRequired(field: String)
    /// The opening named as the place of measurement is not in that wall.
    case openingNotInWall(openingID: String, wallID: String)
    case unknownWall(String)
    case unknownWallType(String)
    /// Outside 2...36 inches: almost certainly a typing mistake.
    case thicknessOutOfRange(Double)
    case entry(field: String, problem: EntryProblem)

    public var message: String {
        switch self {
        case .reasonRequired(let f): return "Give a reason why \(f) is blank."
        case .openingNotInWall(let o, let w): return "Opening \(o) is not in wall \(w)."
        case .unknownWall(let w): return "Wall \(w) isn't in this visit."
        case .unknownWallType(let t): return "Wall type \(t) isn't in this visit."
        case .thicknessOutOfRange(let v): return "\(Units.inchesText(v)) is not a likely wall thickness. Check it."
        case .entry(let f, let p): return "\(f): \(p.message)"
        }
    }
}

public enum WallTypes {
    public static let minThicknessIn = 2.0
    public static let maxThicknessIn = 36.0
    public static let defaultNoTypeReason = "Wall type not assigned yet"

    /// What the engineer typed at the opening. Text is parsed with `MeasurementEntry.inches`. An empty text (or nil)
    /// means "not known" and needs a reason in `nullReasons` (keyed by JSON name, e.g. "stud_depth_in").
    public struct AtOpening: Sendable {
        public var thicknessText: String?
        public var includesFinishes: Bool?
        public var wallID: String
        public var openingID: String?
        public var studWidthText: String?
        public var studDepthText: String?
        public var nullReasons: [String: String]
        public init(thicknessText: String?, includesFinishes: Bool?, wallID: String, openingID: String?,
                    studWidthText: String? = nil, studDepthText: String? = nil, nullReasons: [String: String] = [:]) {
            self.thicknessText = thicknessText; self.includesFinishes = includesFinishes; self.wallID = wallID
            self.openingID = openingID; self.studWidthText = studWidthText; self.studDepthText = studDepthText
            self.nullReasons = nullReasons
        }
    }

    /// Build a wall type record from the measurement at an opening. `id` nil: the next `WT-n` in the visit.
    public static func makeWallType(id: String? = nil, from m: AtOpening, in draft: VisitDraft, engineerID: String,
                                    recordedAt: String, photos: [String] = [], notes: [String] = [],
                                    note: String? = nil) throws -> Record<WallTypeValues> {
        guard draft.floorplan.walls.contains(where: { $0.id == m.wallID }) else {
            throw WallTypeError.unknownWall(m.wallID)
        }
        if let o = m.openingID,
           !draft.floorplan.openings.contains(where: { $0.id == o && $0.values.wallID == m.wallID }) {
            throw WallTypeError.openingNotInWall(openingID: o, wallID: m.wallID)
        }
        func inches(_ text: String?, _ field: String) throws -> Double? {
            guard let t = text, !t.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
            switch MeasurementEntry.inches(t, maxInches: 48) {
            case .success(let v): return v
            case .failure(let p): throw WallTypeError.entry(field: field, problem: p)
            }
        }
        let thickness = try inches(m.thicknessText, "thickness_in")
        if let t = thickness, t < minThicknessIn || t > maxThicknessIn { throw WallTypeError.thicknessOutOfRange(t) }
        let values = WallTypeValues(thicknessIn: thickness, includesFinishes: m.includesFinishes,
                                    measuredAtWallID: m.wallID, measuredAtOpeningID: m.openingID,
                                    studWidthIn: try inches(m.studWidthText, "stud_width_in"),
                                    studDepthIn: try inches(m.studDepthText, "stud_depth_in"))
        let newID = id ?? Identifiers.next(prefix: .wallType, existing: draft.floorplan.wallTypes.map(\.id))
        var r = Record(id: newID, values: values,
                       evidence: Evidence(method: .measured, photos: photos, notes: notes, recordedBy: engineerID,
                                          recordedAt: recordedAt, note: note))
        for f in r.nullValueFields() {
            guard let reason = m.nullReasons[f], !reason.trimmingCharacters(in: .whitespaces).isEmpty else {
                throw WallTypeError.reasonRequired(field: f)
            }
            r.evidence.nullReasons[f] = reason
        }
        EvidenceRules.reconcile(&r)
        return r
    }

    /// Put a wall in a type (or in no type, with the reason the engineer isn't sure) and set its thickness from the
    /// type. Returns the updated wall; send it as `.upsertWall`.
    public static func assign(_ typeID: String?, unsureReason: String? = nil, to wall: Record<WallValues>,
                              types: [Record<WallTypeValues>]) throws -> Record<WallValues> {
        var w = wall
        if let t = typeID {
            guard types.contains(where: { $0.id == t }) else { throw WallTypeError.unknownWallType(t) }
            w.values.wallTypeID = t
            w.evidence.nullReasons["wall_type_id"] = nil
        } else {
            guard let r = unsureReason, !r.trimmingCharacters(in: .whitespaces).isEmpty else {
                throw WallTypeError.reasonRequired(field: "wall_type_id")
            }
            w.values.wallTypeID = nil
            w.evidence.nullReasons["wall_type_id"] = r
            w.evidence.nullReasons["thickness_in"] = nil  // recomputed below from the new reason
        }
        return apply(types, to: [w])[0]
    }

    /// Set every wall's thickness from its type. A wall without a type, or whose type has no thickness, gets
    /// thickness null with a reason. The thickness keeps the type's method (usually "measured") in method_by_field.
    public static func apply(_ types: [Record<WallTypeValues>], to walls: [Record<WallValues>]) -> [Record<WallValues>] {
        let byID = Dictionary(types.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        return walls.map { wall in
            var w = wall
            var thicknessMethod: Method?
            if let tid = w.values.wallTypeID {
                if let t = byID[tid] {
                    if let th = t.values.thicknessIn {
                        w.values.thicknessIn = th
                        thicknessMethod = t.evidence.method
                        w.evidence.nullReasons["thickness_in"] = nil
                    } else {
                        w.values.thicknessIn = nil
                        let why = t.evidence.nullReasons["thickness_in"] ?? "not measured"
                        w.evidence.nullReasons["thickness_in"] = "Wall type \(tid) has no thickness: \(why)"
                    }
                } else {
                    w.values.thicknessIn = nil
                    w.evidence.nullReasons["thickness_in"] = "Wall type \(tid) not found in this visit"
                }
            } else {
                w.values.thicknessIn = nil
                let why = w.evidence.nullReasons["wall_type_id"] ?? defaultNoTypeReason
                if w.evidence.nullReasons["wall_type_id"] == nil { w.evidence.nullReasons["wall_type_id"] = why }
                w.evidence.nullReasons["thickness_in"] = "No wall type, so no thickness: \(why)"
            }
            if let m = thicknessMethod, m != w.evidence.method {
                w.evidence.methodByField["thickness_in"] = m
            } else {
                w.evidence.methodByField["thickness_in"] = nil
            }
            EvidenceRules.reconcile(&w)
            return w
        }
    }

    /// Walls of a type changed by a new or edited type: the changes to send after `.upsertWallType`.
    public static func changesAfterTypeUpdate(_ type: Record<WallTypeValues>, in draft: VisitDraft) -> [VisitChange] {
        var types = draft.floorplan.wallTypes.filter { $0.id != type.id }
        types.append(type)
        let affected = draft.floorplan.walls.filter { $0.values.wallTypeID == type.id }
        return apply(types, to: affected).enumerated().compactMap { i, w in
            w == affected[i] ? nil : .upsertWall(w)
        }
    }
}
