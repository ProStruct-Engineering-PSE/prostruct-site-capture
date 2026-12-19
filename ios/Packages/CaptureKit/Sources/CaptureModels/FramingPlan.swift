import Foundation

// Framing on the plan (round 3, Part D1): WHERE each framing member is, in the plan's own coordinates.
// Written to the optional package file `framing_plan.json`. Sizes, spacing and direction stay on the member record in
// `structure.json` (one place); a **run** here only adds the position and links to the member by `member_id`.
//
// Terms: a **run** is one placement on a floor plan: an area of joists or rafters, a beam drawn as a line, a post as
// a point, or a wall confirmed as bearing (a wall that carries load from above). A **frame** is a coordinate system:
// `floorplan` is the scanned plan's (same numbers as floorplan.json); `sketch` is a not-to-scale grid used on a
// floor that has no scan, and its numbers are NOT measurements.

/// What a run draws.
public enum FramingShape: String, Codable, CaseIterable, Sendable {
    /// A closed outline (3 or more corners): joists, ceiling joists, rafters.
    case area
    /// Two end points: beam, girder, header, a bearing wall drawn on the sketch.
    case line
    /// One point: a post.
    case point
}

/// Which coordinates a run's points are in.
public enum FramingFrame: String, Codable, CaseIterable, Sendable {
    /// The scanned floor plan: the same frame as `floorplan.json`.
    case floorplan
    /// The not-to-scale sketch grid (no scan on that floor). Positions are estimates, never measurements.
    case sketch
}

public enum FramingKind: String, Codable, CaseIterable, Sendable {
    case joists, ceilingJoists = "ceiling_joists", rafters, beam, girder, header, post
    case bearingWall = "bearing_wall"

    /// The one shape each kind is drawn as.
    public var shape: FramingShape {
        switch self {
        case .joists, .ceilingJoists, .rafters: return .area
        case .beam, .girder, .header, .bearingWall: return .line
        case .post: return .point
        }
    }

    /// The member type a run of this kind links to. Nil for a bearing wall (it links to a wall, not a member).
    public var memberType: MemberType? {
        switch self {
        case .joists: return .joist
        case .ceilingJoists: return .ceilingJoist
        case .rafters: return .rafter
        case .beam: return .beam
        case .girder: return .girder
        case .header: return .header
        case .post: return .post
        case .bearingWall: return nil
        }
    }

    /// The kind a member is placed as. Nil for studs: they are part of a wall and are not placed.
    public init?(memberType: MemberType) {
        switch memberType {
        case .joist: self = .joists
        case .ceilingJoist: self = .ceilingJoists
        case .rafter: self = .rafters
        case .beam: self = .beam
        case .girder: self = .girder
        case .header: self = .header
        case .post: self = .post
        case .stud: return nil
        }
    }
}

/// One placement. The record's own rules are `FramingRules` (not the generic value rules: `points` may be null
/// without a reason for a bearing wall that names its scanned wall, because the wall already holds the position).
public struct FramingRunValues: RecordValues {
    public static let valueFields: [String] = []
    public var kind: FramingKind
    /// The member in `structure.members` this run places. Null only for a bearing wall.
    @Nullable public var memberID: String?
    /// The scanned wall confirmed as bearing. Null for every other kind, and for a bearing wall drawn on the sketch
    /// (then `null_reasons.wall_id` says why).
    @Nullable public var wallID: String?
    public var buildingID: String
    /// The floor plan the run is drawn on. It can differ from the member's own `floor_id`: second-floor joists are
    /// drawn over the first-floor rooms they span.
    public var floorID: FloorID
    /// The scanned room the run was placed in ("tap a room"), or null.
    @Nullable public var roomID: String?
    /// The sketch room the run was placed in. Left out of the file when there is none.
    @OptionalValue public var sketchRoomID: String?
    public var shape: FramingShape
    /// Where: corners of an area, the two ends of a line, or the one point. Null = position unknown (with a reason
    /// in `null_reasons.points`), or a bearing wall that names its wall.
    @Nullable public var points: [PlanPoint]?
    public var frame: FramingFrame

    public init(kind: FramingKind, memberID: String?, wallID: String? = nil, buildingID: String, floorID: FloorID,
                roomID: String? = nil, sketchRoomID: String? = nil, points: [PlanPoint]?, frame: FramingFrame) {
        self.kind = kind; self.memberID = memberID; self.wallID = wallID; self.buildingID = buildingID
        self.floorID = floorID; self.roomID = roomID; self.sketchRoomID = sketchRoomID; self.shape = kind.shape
        self.points = points; self.frame = frame
    }

    enum CodingKeys: String, CodingKey {
        case kind, memberID = "member_id", wallID = "wall_id", buildingID = "building_id", floorID = "floor_id"
        case roomID = "room_id", sketchRoomID = "sketch_room_id", shape, points, frame
    }
}

/// A room drawn by hand on the sketch grid, so runs on a floor without a scan have something to sit in.
/// Not a measured room: it never appears in `floorplan.json`.
public struct SketchRoomValues: RecordValues {
    public static let valueFields: [String] = []
    public var name: String
    public var buildingID: String
    public var floorID: FloorID
    /// The corners, in sketch-grid squares.
    public var points: [PlanPoint]
    public init(name: String, buildingID: String, floorID: FloorID, points: [PlanPoint]) {
        self.name = name; self.buildingID = buildingID; self.floorID = floorID; self.points = points
    }
    enum CodingKeys: String, CodingKey { case name, buildingID = "building_id", floorID = "floor_id", points }
}

/// `framing_plan.json`. Written only when the visit has at least one run or sketch room.
public struct FramingPlanFile: Codable, Equatable, Sendable {
    public var formatVersion: String = PackageFormat.version
    public var projectNumber: String
    public var visitID: String
    public var sketchRooms: [Record<SketchRoomValues>]
    public var runs: [Record<FramingRunValues>]
    public init(projectNumber: String, visitID: String, sketchRooms: [Record<SketchRoomValues>] = [],
                runs: [Record<FramingRunValues>] = []) {
        self.projectNumber = projectNumber; self.visitID = visitID; self.sketchRooms = sketchRooms; self.runs = runs
    }
    enum CodingKeys: String, CodingKey {
        case formatVersion = "format_version", projectNumber = "project_number", visitID = "visit_id"
        case sketchRooms = "sketch_rooms", runs
    }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        formatVersion = try c.decode(String.self, forKey: .formatVersion)
        projectNumber = try c.decode(String.self, forKey: .projectNumber)
        visitID = try c.decode(String.self, forKey: .visitID)
        sketchRooms = try c.decodeIfPresent([Record<SketchRoomValues>].self, forKey: .sketchRooms) ?? []
        runs = try c.decode([Record<FramingRunValues>].self, forKey: .runs)
    }
}

extension PackageFormat {
    public static let framingPlan = "framing_plan.json"
}

extension VisitDraft {
    /// The runs placed so far (empty in visits saved before framing could be placed).
    public var runs: [Record<FramingRunValues>] { framingRuns ?? [] }
    public var sketches: [Record<SketchRoomValues>] { sketchRooms ?? [] }

    /// `framing_plan.json` for this visit, or nil when nothing was placed (then the file is not written, exactly as
    /// in packages from before this file existed).
    public var framingPlanFile: FramingPlanFile? {
        guard !runs.isEmpty || !sketches.isEmpty else { return nil }
        return FramingPlanFile(projectNumber: project.projectNumber ?? "", visitID: visitID, sketchRooms: sketches,
                               runs: runs)
    }
}

/// The rules of `framing_plan.json`, the same ones `tools/validator/validate_package.py` checks. Run on the draft
/// before sealing so nothing is sealed that the validator would refuse.
public enum FramingRules {
    public static let runPrefix = "FP-"
    public static let sketchRoomPrefix = "SK-"
    /// The reason written for `wall_id` when a bearing wall is drawn on the sketch.
    public static let noScannedWallReason = "No room scan on this floor"
    /// The reason written when the engineer chooses to say "not placed" for the members left over.
    public static let notPlacedReason = "Not placed on the plan"

    /// The next free `FP-n` / `SK-n`.
    public static func nextRunID(_ d: VisitDraft) -> String { next(runPrefix, d.runs.map(\.id)) }
    public static func nextSketchRoomID(_ d: VisitDraft) -> String { next(sketchRoomPrefix, d.sketches.map(\.id)) }
    static func next(_ prefix: String, _ ids: [String]) -> String {
        "\(prefix)\((ids.filter { $0.hasPrefix(prefix) }.compactMap(Identifiers.number(in:)).max() ?? 0) + 1)"
    }

    /// The frame every run on a floor must use: the scanned plan when that floor has walls, the sketch when not.
    public static func frame(buildingID: String, floor: FloorID, in d: VisitDraft) -> FramingFrame {
        d.floorplan.walls.contains { $0.values.buildingID == buildingID && $0.values.floorID == floor }
            ? .floorplan : .sketch
    }

    static func isID(_ id: String, _ prefix: String) -> Bool {
        id.hasPrefix(prefix) && !id.dropFirst(prefix.count).isEmpty && id.dropFirst(prefix.count).allSatisfy(\.isNumber)
    }

    static func distinct(_ pts: [PlanPoint]) -> Int {
        var seen: [PlanPoint] = []
        for p in pts where !seen.contains(p) { seen.append(p) }
        return seen.count
    }

    /// Rule problems, in plain words. Empty = fine.
    public static func problems(_ d: VisitDraft) -> [String] {
        var p: [String] = []
        let fp = d.floorplan
        let buildings = Set(fp.buildings.map(\.id))
        let buildingFloors = Set(fp.floors.map { "\($0.values.buildingID)/\($0.id)" })
        let members = Dictionary(d.structure.members.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let walls = Dictionary(fp.walls.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let rooms = Dictionary(fp.rooms.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let sketches = Dictionary(d.sketches.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })

        var seen = Set<String>()
        for s in d.sketches {
            let wh = "sketch room \(s.id)"
            if !isID(s.id, sketchRoomPrefix) { p.append("\(wh): ID must look like SK-1") }
            if !seen.insert(s.id).inserted { p.append("\(wh): ID is used twice") }
            if !buildings.contains(s.values.buildingID) { p.append("\(wh): building '\(s.values.buildingID)' does not exist in this package") }
            if !buildingFloors.contains("\(s.values.buildingID)/\(s.values.floorID.rawValue)") {
                p.append("\(wh): floor '\(s.values.floorID.rawValue)' does not exist in this package")
            }
            if frame(buildingID: s.values.buildingID, floor: s.values.floorID, in: d) != .sketch {
                p.append("\(wh): this floor has scanned walls, so it can't have a sketch")
            }
            if distinct(s.values.points) < 3 { p.append("\(wh): needs at least 3 different corners") }
            if s.evidence.method != .estimated { p.append("\(wh): a sketch is always method 'estimated'") }
            if !s.evidence.nullReasons.isEmpty || !s.evidence.methodByField.isEmpty {
                p.append("\(wh): null_reasons and method_by_field must be empty")
            }
        }

        var bearingWalls = Set<String>()
        for r in d.runs {
            let v = r.values, wh = "framing run \(r.id)"
            if !isID(r.id, runPrefix) { p.append("\(wh): ID must look like FP-1") }
            if !seen.insert(r.id).inserted { p.append("\(wh): ID is used twice") }
            if v.shape != v.kind.shape {
                p.append("\(wh): a \(v.kind.rawValue) run is drawn as \(v.kind.shape.rawValue), not \(v.shape.rawValue)")
            }
            if !buildings.contains(v.buildingID) { p.append("\(wh): building '\(v.buildingID)' does not exist in this package") }
            if !buildingFloors.contains("\(v.buildingID)/\(v.floorID.rawValue)") {
                p.append("\(wh): floor '\(v.floorID.rawValue)' does not exist in this package")
            }
            let floorFrame = frame(buildingID: v.buildingID, floor: v.floorID, in: d)
            if v.frame != floorFrame {
                p.append(floorFrame == .sketch
                    ? "\(wh): frame must be 'sketch': this floor has no scanned walls"
                    : "\(wh): frame must be 'floorplan': this floor has scanned walls")
            }

            // What the run links to.
            var wallHoldsPosition = false
            if v.kind == .bearingWall {
                if v.memberID != nil { p.append("\(wh): a bearing wall run has no member_id") }
                if let w = v.wallID {
                    if let wall = walls[w] {
                        wallHoldsPosition = true
                        if wall.values.bearing != true { p.append("\(wh): wall '\(w)' is not marked bearing: true") }
                        if wall.values.buildingID != v.buildingID || wall.values.floorID != v.floorID {
                            p.append("\(wh): wall '\(w)' is on another floor or building")
                        }
                        if !bearingWalls.insert(w).inserted { p.append("\(wh): wall '\(w)' already has a bearing wall run") }
                    } else {
                        p.append("\(wh): wall '\(w)' does not exist in this package")
                    }
                    if v.frame == .sketch { p.append("\(wh): a run on the sketch can't name a scanned wall") }
                } else if v.frame == .floorplan {
                    p.append("\(wh): a bearing wall on the scanned plan needs wall_id")
                } else if !NullReason.isValid(r.evidence.nullReasons["wall_id"]) {
                    p.append("\(wh): 'wall_id' is null without a reason")
                }
            } else {
                if v.wallID != nil { p.append("\(wh): only a bearing wall run has wall_id") }
                if let m = v.memberID {
                    if let member = members[m] {
                        if member.values.type != v.kind.memberType {
                            p.append("\(wh): kind \(v.kind.rawValue) does not match member '\(m)' (\(member.values.type.rawValue))")
                        }
                    } else {
                        p.append("\(wh): member '\(m)' does not exist in this package")
                    }
                } else {
                    p.append("\(wh): needs member_id")
                }
            }
            if v.wallID != nil && r.evidence.nullReasons["wall_id"] != nil {
                p.append("\(wh): reason given for 'wall_id', which has a value")
            }
            if v.kind != .bearingWall && r.evidence.nullReasons["wall_id"] != nil {
                p.append("\(wh): reason given for 'wall_id', which only a bearing wall on the sketch needs")
            }

            // Rooms.
            if let rid = v.roomID {
                if v.frame == .sketch { p.append("\(wh): a run on the sketch can't name a scanned room") }
                if let room = rooms[rid] {
                    if room.values.floorID != v.floorID { p.append("\(wh): room '\(rid)' is on another floor") }
                } else {
                    p.append("\(wh): room '\(rid)' does not exist in this package")
                }
            }
            if let sid = v.sketchRoomID {
                if v.frame != .sketch { p.append("\(wh): sketch_room_id only on the sketch") }
                if let s = sketches[sid] {
                    if s.values.floorID != v.floorID || s.values.buildingID != v.buildingID {
                        p.append("\(wh): sketch room '\(sid)' is on another floor or building")
                    }
                } else {
                    p.append("\(wh): sketch room '\(sid)' does not exist in this package")
                }
            }

            // Position.
            let reason = r.evidence.nullReasons["points"]
            if let pts = v.points {
                if wallHoldsPosition { p.append("\(wh): a bearing wall that names its wall has points: null (the wall holds the position)") }
                if reason != nil { p.append("\(wh): reason given for 'points', which has a value") }
                switch v.shape {
                case .area: if distinct(pts) < 3 || pts.count < 3 { p.append("\(wh): an area needs at least 3 different points") }
                case .line: if pts.count != 2 || distinct(pts) != 2 { p.append("\(wh): a line needs exactly 2 different points") }
                case .point: if pts.count != 1 { p.append("\(wh): a point needs exactly 1 point") }
                }
                if r.evidence.method == nil { p.append("\(wh): has a position but no method") }
                if v.frame == .sketch && r.evidence.method != .estimated {
                    p.append("\(wh): a position on the sketch is always method 'estimated'")
                }
            } else {
                if wallHoldsPosition {
                    if reason != nil { p.append("\(wh): reason given for 'points', but the wall holds the position") }
                } else if !NullReason.isValid(reason) {
                    p.append(reason == nil ? "\(wh): 'points' is null without a reason"
                                           : "\(wh): the reason for 'points' is too short (at least 3 characters)")
                }
                if r.evidence.method != nil { p.append("\(wh): no position, so no method") }
            }
            for k in r.evidence.nullReasons.keys.sorted() where k != "points" && k != "wall_id" {
                p.append("\(wh): null_reasons names unknown field '\(k)'")
            }
            if !r.evidence.methodByField.isEmpty { p.append("\(wh): method_by_field must be empty") }
        }
        return p
    }
}
