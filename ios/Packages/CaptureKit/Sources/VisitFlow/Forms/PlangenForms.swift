import CaptureModels
import Foundation

// Plan generator hand-off (D-PG-9): the form side of the facts kept in plangen_fields.json. Pure logic, tested on
// Linux; the SwiftUI forms only show these choices and pass the picks back.

// MARK: forms that record a plan generator fact

/// A form whose record has plan generator facts as well (stored apart from the record, `VisitDraft.plangen`).
public protocol HasPlangenFacts {
    /// The changes that store this form's facts for the record `id`. Applied by `FormSaver.save` after the record.
    func plangenChanges(id: String) -> [VisitChange]
}

// MARK: tape-check corners

/// One corner the engineer can pick for a tape check.
public struct CornerOption: Equatable, Identifiable, Sendable {
    /// The package name (`B-1.SW`, `W-3.start`).
    public var id: String
    /// What the engineer sees ("South-west outside corner", "W-3, start").
    public var label: String
}

public enum TapeCornerOptions {
    /// The outside corners of a building, named by compass (only when north is known and every corner clearly falls
    /// in its own quarter), then both ends of each of the building's walls. Plan frame: x right, y up (D-PG-10).
    public static func options(buildingID: String?, in d: VisitDraft) -> [CornerOption] {
        guard let bid = buildingID else { return [] }
        var out: [CornerOption] = []
        let walls = d.floorplan.walls.filter { $0.values.buildingID == bid }
        if let north = d.floorplan.buildings.first(where: { $0.id == bid })?.values.northAngleDeg,
           let names = compassCorners(walls.filter { $0.values.side == .exterior }, northDeg: north) {
            out += names.map { CornerOption(id: "\(bid).\($0)", label: "\(longName($0)) outside corner") }
        }
        for w in walls {
            out.append(CornerOption(id: TapeCorner.wallEnd(w.id, start: true), label: "\(w.id), start"))
            out.append(CornerOption(id: TapeCorner.wallEnd(w.id, start: false), label: "\(w.id), end"))
        }
        return out
    }

    public static func longName(_ c: String) -> String {
        ["SW": "South-west", "SE": "South-east", "NW": "North-west", "NE": "North-east"][c] ?? c
    }

    /// The compass names of the four corners of the box round these walls, or nil when north does not split them
    /// clearly (a house turned about 45 degrees from north) or there are no walls.
    public static func compassCorners(_ walls: [Record<WallValues>], northDeg: Double) -> [String]? {
        let pts = walls.flatMap { [$0.values.start, $0.values.end] }
        guard let minX = pts.map(\.xFt).min(), let maxX = pts.map(\.xFt).max(),
              let minY = pts.map(\.yFt).min(), let maxY = pts.map(\.yFt).max(), maxX > minX, maxY > minY else { return nil }
        let a = northDeg * .pi / 180
        let north = (x: cos(a), y: sin(a)), east = (x: sin(a), y: -cos(a))
        let cx = (minX + maxX) / 2, cy = (minY + maxY) / 2
        var names: [String] = []
        for (x, y) in [(minX, minY), (maxX, minY), (minX, maxY), (maxX, maxY)] {
            let vx = x - cx, vy = y - cy, len = hypot(vx, vy)
            let n = (vx * north.x + vy * north.y) / len, e = (vx * east.x + vy * east.y) / len
            // Within about 10 degrees of due north/south/east/west: not clearly one corner.
            guard abs(n) > 0.17, abs(e) > 0.17 else { return nil }
            names.append((n > 0 ? "N" : "S") + (e > 0 ? "E" : "W"))
        }
        return Set(names).count == 4 ? names.sorted() : nil
    }
}

extension MeasurementForm: HasPlangenFacts {
    /// Load the corners already picked for this tape check.
    public func withPlangen(_ d: VisitDraft) -> MeasurementForm {
        var f = self
        if let id = original?.id, let c = d.plangen?.tapeChecks[id] { f.fromCorner = c.fromCorner; f.toCorner = c.toCorner }
        return f
    }

    /// Pick a corner; the words are filled in from it when the engineer has not typed any.
    public mutating func pickCorner(_ c: CornerOption?, from isFrom: Bool) {
        if isFrom {
            fromCorner = c?.id
            if let c, from.trimmingCharacters(in: .whitespaces).isEmpty { from = c.label }
        } else {
            toCorner = c?.id
            if let c, to.trimmingCharacters(in: .whitespaces).isEmpty { to = c.label }
        }
    }

    public func plangenChanges(id: String) -> [VisitChange] {
        guard kind == .tapeCheck else { return [] }
        return [.setTapeCorners(measurementID: id, TapeCorners(from: fromCorner, to: toCorner))]
    }
}

// MARK: member use and ends

/// What one end of a beam, girder or header bears on, as picked.
public enum EndChoice: Hashable, Sendable {
    /// Not answered (nothing is written).
    case notSet
    /// Looked, but could not see it (written as null).
    case notSeen
    /// A wall or a post ID.
    case element(String)

    public var packageValue: String? { if case .element(let id) = self { return id } else { return nil } }
    public init(_ v: String?) { self = v.map(EndChoice.element) ?? .notSeen }
}

extension MemberUse {
    public var label: String {
        switch self {
        case .roof: return "Roof"
        case .ceiling: return "Ceiling"
        case .floor: return "Floor"
        case .deck: return "Deck"
        }
    }

    /// The obvious use of a member type, or nil when the type does not say.
    public static func usual(for type: MemberType) -> MemberUse? {
        switch type {
        case .rafter: return .roof
        case .ceilingJoist: return .ceiling
        case .joist: return .floor
        default: return nil
        }
    }
}

extension MemberForm: HasPlangenFacts {
    public var hasEnds: Bool { MemberPlanInfo.typesWithEnds.contains(type) }

    /// Load the use and ends already recorded; a new member starts with the usual use of its type.
    public func withPlangen(_ d: VisitDraft) -> MemberForm {
        var f = self
        if let id = original?.id {
            let info = d.plangen?.members[id]
            f.use = info?.use
            f.startEnd = info?.ends.map { EndChoice($0.start) } ?? .notSet
            f.endEnd = info?.ends.map { EndChoice($0.end) } ?? .notSet
        } else if f.use == nil {
            f.use = MemberUse.usual(for: type)
        }
        return f
    }

    /// One thing an end can bear on.
    public struct EndOption: Identifiable, Equatable, Sendable {
        public var id: String
        public var isWall: Bool
    }

    /// What an end can bear on: the walls of the member's floor, then every post.
    public static func endOptions(floor: FloorID, in d: VisitDraft) -> [EndOption] {
        d.floorplan.walls.filter { $0.values.floorID == floor }.map { EndOption(id: $0.id, isWall: true) }
            + d.structure.members.filter { $0.values.type == .post }.map { EndOption(id: $0.id, isWall: false) }
    }

    public func plangenChanges(id: String) -> [VisitChange] {
        let ends = hasEnds && (startEnd != .notSet || endEnd != .notSet)
            ? MemberEnds(start: startEnd.packageValue, end: endEnd.packageValue) : nil
        return [.setMemberPlanInfo(memberID: id, MemberPlanInfo(use: use, ends: ends))]
    }
}

// MARK: chimney point and what it serves

extension ChimneyServes {
    public var label: String {
        switch self {
        case .fireplaceInUse: return "A fireplace in use"
        case .abandoned: return "Nothing: abandoned"
        case .appliance: return "An appliance (furnace, water heater, stove)"
        case .unknown: return "Can't tell"
        }
    }

    /// Free words from an older visit, read the same way the export reads them: one meaning or `unknown`
    /// (tools/plangen_export/export.py `map_serves`).
    public static func from(words: String) -> ChimneyServes {
        if let v = ChimneyServes(rawValue: words) { return v }
        let t = " " + words.lowercased() + " "
        func has(_ pattern: String) -> Bool { t.range(of: pattern, options: .regularExpression) != nil }
        var hits = Set<ChimneyServes>()
        if has(#"\b(not in use|abandoned|unused|disused|sealed|capped|no longer used)\b"#) { hits.insert(.abandoned) }
        if has(#"\b(furnace|water heater|boiler|stove|insert|appliance|heater)\b"#) { hits.insert(.appliance) }
        if has(#"\bfireplaces?\b"#) && !hits.contains(.abandoned) { hits.insert(.fireplaceInUse) }
        return hits.count == 1 ? hits.first! : .unknown
    }
}

extension ChimneyForm: HasPlangenFacts {
    /// Load the point already placed; a new chimney is placed on the visit's building.
    public func withPlangen(_ d: VisitDraft, buildingID: String?) -> ChimneyForm {
        var f = self
        if let id = original?.id, let p = d.plangen?.chimneys[id] {
            f.planPoint = p.planPoint; f.planBuildingID = p.buildingID
        } else if f.planBuildingID == nil {
            f.planBuildingID = buildingID ?? d.floorplan.buildings.first?.id
        }
        return f
    }

    /// The pick-list answer now in `serves` (nil when nothing is picked, or older free words).
    public var servesKind: ChimneyServes? { serves.value.flatMap(ChimneyServes.init(rawValue:)) }

    /// Free words from an older visit (shown so they are not lost; saved into the note).
    public var servesOldWords: String? {
        guard let v = serves.value?.nonEmpty, ChimneyServes(rawValue: v) == nil else { return nil }
        return v
    }

    public mutating func setServes(_ kind: ChimneyServes) {
        if let old = servesOldWords { evidence.note = ChimneyForm.noteAdding(old, to: evidence.note) }
        serves = FieldInput(kind.rawValue, method: serves.method)
    }

    static func noteAdding(_ words: String, to note: String) -> String {
        let line = "Serves, as first written: \(words)"
        return note.contains(line) ? note : (note.nonEmpty.map { "\($0) \(line)" } ?? line)
    }

    /// The floor to tap the chimney on: the lowest floor of its building that has walls.
    public static func planFloor(buildingID: String?, in d: VisitDraft) -> FloorID? {
        guard let b = buildingID else { return nil }
        let floors = Set(d.floorplan.walls.filter { $0.values.buildingID == b }.map(\.values.floorID))
        return FloorID.allCases.first { floors.contains($0) }
    }

    public func plangenChanges(id: String) -> [VisitChange] {
        let p = planPoint.flatMap { pt in planBuildingID.map { ChimneyPlanPoint(buildingID: $0, planPoint: pt) } }
        return [.setChimneyPoint(chimneyID: id, p)]
    }
}

// MARK: origin hint

extension BuildingForm {
    /// One line under the origin when a drawing of the house exists (D-PG-9): the plan generator draws the plan with
    /// x left to right, as on the architect's drawing.
    public static let drawingHint = "There's a drawing of this house: set x to run left to right along it, as drawn."

    /// True for a check-existing-drawings visit, or when a drawing has been opened for pins.
    public static func showsDrawingHint(_ d: VisitDraft) -> Bool {
        d.mode == .verifyDrawings || !(d.drawingPins?.drawings.isEmpty ?? true)
    }
}
