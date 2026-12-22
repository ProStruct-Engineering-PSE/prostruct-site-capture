import Foundation

// Plan generator hand-off (D-PG-9): facts the plan generator export needs that the v0.1 records have no field for.
// They live in the draft next to the records (`VisitDraft.plangen`, keyed by record ID) and go into ONE new optional
// package file, `plangen_fields.json`, so every v0.1 file stays exactly v0.1 and a reader that knows nothing of this
// file still accepts the package (the same rule as the v2 additions, D-30). Nothing here is required: a record with
// no entry simply has the fact "not recorded".

/// Where a wall's stored start/end line is: its centreline (seen from both sides) or one face (seen from one side).
public enum WallLine: String, Codable, CaseIterable, Sendable { case centreline, face }
/// With `WallLine.face`: which face of the wall the stored line is, looking from start to end on the plan.
public enum FaceSide: String, Codable, CaseIterable, Sendable { case left, right }
/// What a framing member holds up.
public enum MemberUse: String, Codable, CaseIterable, Sendable { case roof, ceiling, floor, deck }
/// What a chimney serves. The app writes the raw word into the chimney's existing `serves` field; older packages
/// have free words there instead.
public enum ChimneyServes: String, Codable, CaseIterable, Sendable {
    case fireplaceInUse = "fireplace_in_use", abandoned, appliance, unknown
}

/// A corner on the plan a tape check starts or ends at: "<building>.SW/SE/NW/NE" (outside corners) or
/// "<wall id>.start" / "<wall id>.end".
public enum TapeCorner {
    public static let pattern = #"^[A-Za-z0-9_-]+\.(SW|SE|NW|NE|start|end)$"#
    public static let compass = ["SW", "SE", "NW", "NE"]
    public static func isValid(_ s: String) -> Bool { s.range(of: pattern, options: .regularExpression) != nil }
    public static func wallEnd(_ wallID: String, start: Bool) -> String { "\(wallID).\(start ? "start" : "end")" }
}

public struct WallLineInfo: Codable, Equatable, Sendable {
    public var wallLine: WallLine
    @OptionalValue public var faceSide: FaceSide?
    public init(_ line: WallLine, faceSide: FaceSide? = nil) { wallLine = line; self.faceSide = faceSide }
    enum CodingKeys: String, CodingKey { case wallLine = "wall_line", faceSide = "face_side" }
}

public struct TapeCorners: Codable, Equatable, Sendable {
    @OptionalValue public var fromCorner: String?
    @OptionalValue public var toCorner: String?
    public init(from: String?, to: String?) { fromCorner = from; toCorner = to }
    public var isEmpty: Bool { fromCorner == nil && toCorner == nil }
    enum CodingKeys: String, CodingKey { case fromCorner = "from_corner", toCorner = "to_corner" }
}

/// What each end of a beam, girder or header bears on: a wall ID, a post ID, or nil when not seen.
public struct MemberEnds: Codable, Equatable, Sendable {
    @Nullable public var start: String?
    @Nullable public var end: String?
    public init(start: String?, end: String?) { self.start = start; self.end = end }
    enum CodingKeys: String, CodingKey { case start, end }
}

public struct MemberPlanInfo: Codable, Equatable, Sendable {
    @OptionalValue public var use: MemberUse?
    @OptionalValue public var ends: MemberEnds?
    public init(use: MemberUse? = nil, ends: MemberEnds? = nil) { self.use = use; self.ends = ends }
    public var isEmpty: Bool { use == nil && ends == nil }
    enum CodingKeys: String, CodingKey { case use, ends }
}

/// A chimney's place on the plan of one building (package frame, decimal feet).
public struct ChimneyPlanPoint: Codable, Equatable, Sendable {
    public var buildingID: String
    public var planPoint: PlanPoint
    public init(buildingID: String, planPoint: PlanPoint) { self.buildingID = buildingID; self.planPoint = planPoint }
    enum CodingKeys: String, CodingKey { case buildingID = "building_id", planPoint = "plan_point" }
}

/// The draft's part: each fact by record ID.
public struct PlangenFields: Codable, Equatable, Sendable {
    public var walls: [String: WallLineInfo] = [:]
    public var tapeChecks: [String: TapeCorners] = [:]
    public var members: [String: MemberPlanInfo] = [:]
    public var chimneys: [String: ChimneyPlanPoint] = [:]
    public init() {}
    public var isEmpty: Bool { walls.isEmpty && tapeChecks.isEmpty && members.isEmpty && chimneys.isEmpty }
    /// A record was deleted: its facts go too.
    public mutating func forget(_ id: String) {
        walls[id] = nil; tapeChecks[id] = nil; members[id] = nil; chimneys[id] = nil
    }
    enum CodingKeys: String, CodingKey { case walls, tapeChecks = "tape_checks", members, chimneys }
}

/// `plangen_fields.json`: one list per kind of record, each entry the record's `id` plus its facts, in the order of
/// the records in the package.
public struct PlangenFieldsFile: Codable, Equatable, Sendable {
    public static let formatName = "site-capture-plangen-fields"
    public static let formatVersion = "0.1"

    public struct WallEntry: Codable, Equatable, Sendable {
        public var id: String
        public var wallLine: WallLine
        @OptionalValue public var faceSide: FaceSide?
        enum CodingKeys: String, CodingKey { case id, wallLine = "wall_line", faceSide = "face_side" }
    }
    public struct TapeCheckEntry: Codable, Equatable, Sendable {
        public var id: String
        @OptionalValue public var fromCorner: String?
        @OptionalValue public var toCorner: String?
        enum CodingKeys: String, CodingKey { case id, fromCorner = "from_corner", toCorner = "to_corner" }
    }
    public struct MemberEntry: Codable, Equatable, Sendable {
        public var id: String
        @OptionalValue public var use: MemberUse?
        @OptionalValue public var ends: MemberEnds?
        enum CodingKeys: String, CodingKey { case id, use, ends }
    }
    public struct ChimneyEntry: Codable, Equatable, Sendable {
        public var id: String
        public var buildingID: String
        public var planPoint: PlanPoint
        enum CodingKeys: String, CodingKey { case id, buildingID = "building_id", planPoint = "plan_point" }
    }

    public var format = PlangenFieldsFile.formatName
    public var formatVersion = PlangenFieldsFile.formatVersion
    public var projectNumber: String
    public var visitID: String
    public var walls: [WallEntry] = []
    public var tapeChecks: [TapeCheckEntry] = []
    public var members: [MemberEntry] = []
    public var chimneys: [ChimneyEntry] = []

    public init(projectNumber: String, visitID: String) { self.projectNumber = projectNumber; self.visitID = visitID }

    enum CodingKeys: String, CodingKey {
        case format, formatVersion = "format_version", projectNumber = "project_number", visitID = "visit_id"
        case walls, tapeChecks = "tape_checks", members, chimneys
    }

    public var isEmpty: Bool { walls.isEmpty && tapeChecks.isEmpty && members.isEmpty && chimneys.isEmpty }
}

extension PackageFormat {
    public static let plangenFields = "plangen_fields.json"
}

extension VisitDraft {
    /// The facts as the package file, or nil when there are none. Entries for records that are gone, ends on a
    /// member that cannot have them and corners on a measurement that is not a tape check are left out.
    public var plangenFieldsFile: PlangenFieldsFile? {
        guard let f = plangen, !f.isEmpty else { return nil }
        var out = PlangenFieldsFile(projectNumber: project.projectNumber ?? "", visitID: visitID)
        for w in floorplan.walls {
            guard let i = f.walls[w.id] else { continue }
            out.walls.append(.init(id: w.id, wallLine: i.wallLine, faceSide: i.wallLine == .face ? i.faceSide : nil))
        }
        for m in measurements.measurements where m.values.kind == .tapeCheck {
            guard let c = f.tapeChecks[m.id], !c.isEmpty else { continue }
            out.tapeChecks.append(.init(id: m.id, fromCorner: c.fromCorner, toCorner: c.toCorner))
        }
        for m in structure.members {
            guard let i = f.members[m.id] else { continue }
            let ends = MemberPlanInfo.typesWithEnds.contains(m.values.type) ? i.ends : nil
            guard i.use != nil || ends != nil else { continue }
            out.members.append(.init(id: m.id, use: i.use, ends: ends))
        }
        for c in structure.chimneys {
            guard let p = f.chimneys[c.id] else { continue }
            out.chimneys.append(.init(id: c.id, buildingID: p.buildingID, planPoint: p.planPoint))
        }
        return out.isEmpty ? nil : out
    }

    /// The draft's facts read back from a package file (a package opened again, e.g. for a correction).
    public static func plangenFields(from file: PlangenFieldsFile) -> PlangenFields {
        var f = PlangenFields()
        for w in file.walls { f.walls[w.id] = WallLineInfo(w.wallLine, faceSide: w.faceSide) }
        for t in file.tapeChecks { f.tapeChecks[t.id] = TapeCorners(from: t.fromCorner, to: t.toCorner) }
        for m in file.members { f.members[m.id] = MemberPlanInfo(use: m.use, ends: m.ends) }
        for c in file.chimneys { f.chimneys[c.id] = ChimneyPlanPoint(buildingID: c.buildingID, planPoint: c.planPoint) }
        return f
    }
}

extension MemberPlanInfo {
    /// Members whose ends are recorded.
    public static let typesWithEnds: Set<MemberType> = [.beam, .girder, .header]
}
