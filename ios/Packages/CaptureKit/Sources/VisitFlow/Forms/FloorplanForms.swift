import CaptureModels
import Foundation

// Forms for floorplan.json records: building setup, floors, wall types, walls, openings, rooms.

/// Ready-made words for the building origin and axes (the engineer can type their own).
public enum OriginPresets {
    public static let corners = [
        "Front-left outside corner of the house, as seen from the street",
        "Front-right outside corner of the house, as seen from the street",
        "Back-left outside corner of the house, as seen from the street",
        "Back-right outside corner of the house, as seen from the street",
    ]
    public static let xAxes = [
        "Along the front wall, to the right as seen from the street",
        "Along the front wall, to the left as seen from the street",
    ]
    public static let yAxes = [
        "Along the side wall, toward the back of the lot",
        "Along the side wall, toward the street",
    ]
    public static let northReasons = ["Compass not reliable here (steel or electrical nearby)",
                                      "No compass on this device"]
}

public struct BuildingForm: RecordForm, Equatable {
    public typealias Values = BuildingValues
    public var original: Record<BuildingValues>?
    public var name: String
    /// Where the origin (0, 0) is, in words.
    public var origin: String
    /// Which way x runs, in words.
    public var xAxis: String
    /// Which way y runs, in words.
    public var yAxis: String
    /// Angle from the plan's x axis to true north, counter-clockwise, in degrees.
    public var northAngleDeg: FieldInput<Double>
    /// What covers most of the outside walls.
    public var exteriorWallFinish: FieldInput<ExteriorWallFinish>
    public var floorIDs: [FloorID]
    public var evidence: EvidenceInput

    public static let help = "Pick one outside corner as the origin. Every floor of this building uses it. "
        + "x and y say which way distances are measured from it."
    public static let finishHelp = "What covers most of the outside walls. Stucco, brick and stone are brittle: "
        + "they crack when a wall moves. Siding and panels are flexible."
    public static let finishReasons = ["Mixed finishes, no main one", "Walls covered, can't see the finish"]

    public init(name: String = "Main house") {
        // UX-S5: start empty. The engineer picks a corner and directions; nothing is filled in for them.
        self.name = name; origin = ""; xAxis = ""; yAxis = ""; northAngleDeg = FieldInput(); floorIDs = [.first]
        exteriorWallFinish = FieldInput(method: .seen)
        evidence = EvidenceInput(method: .measured)
    }

    public init(editing r: Record<BuildingValues>) {
        original = r; name = r.values.name; origin = r.values.origin; xAxis = r.values.xAxis; yAxis = r.values.yAxis
        northAngleDeg = .from(r.values.northAngleDeg, field: "north_angle_deg", evidence: r.evidence)
        exteriorWallFinish = .from(r.values.exteriorWallFinish, field: "exterior_wall_finish", evidence: r.evidence)
        if r.values.exteriorWallFinish == nil && !exteriorWallFinish.cantCheck { exteriorWallFinish.method = .seen }
        floorIDs = r.values.floorIDs; evidence = EvidenceInput(r.evidence)
    }

    public func newID(in d: VisitDraft) -> String { Identifiers.next(prefix: .building, existing: Array(d.allElementIDs)) }

    public func build(id: String, stamp: Stamp) throws -> Record<BuildingValues> {
        var a = RecordAssembler()
        let n = a.require("name", "Building name", name)
        let o = a.require("origin", "Origin", origin, minLength: 5)
        let x = a.require("x_axis", "x direction", xAxis, minLength: 3)
        let y = a.require("y_axis", "y direction", yAxis, minLength: 3)
        let north = a.take("north_angle_deg", "North angle", northAngleDeg, check: Checks.angle)
        let finish = a.take("exterior_wall_finish", "Outside wall finish", exteriorWallFinish)
        if floorIDs.isEmpty { a.problem("floor_ids", "Pick at least one floor.") }
        let v = BuildingValues(name: n, origin: o, xAxis: x, yAxis: y, northAngleDeg: north, floorIDs: floorIDs,
                               tapeCheckIDs: original?.values.tapeCheckIDs ?? [], exteriorWallFinish: finish)
        let e = a.evidence(evidence, recordedBy: stamp.by, recordedAt: stamp.at)
        return try a.finish(Record(id: id, values: v, evidence: e))
    }

    public static func change(_ r: Record<BuildingValues>) -> VisitChange { .upsertBuilding(r) }
}

public struct FloorForm: RecordForm, Equatable {
    public typealias Values = FloorValues
    public var original: Record<FloorValues>?
    public var floor: FloorID
    public var buildingID: String
    /// Top of this floor above the first floor, in feet (0 for the first floor).
    public var levelFt: FieldInput<Double>
    public var ceilingHeightFt: FieldInput<Double>
    /// Depth of the floor structure, in inches.
    public var floorDepthIn: FieldInput<Double>
    /// Inches of rise per foot of run ("4 in 12" = 4).
    public var roofSlopeInPerFt: FieldInput<Double>
    /// Top of the wall's top plate above this floor. Not the room ceiling height.
    public var plateHeightFt: FieldInput<Double>
    /// Clear height above the ceiling joists over this floor, up to the roof framing.
    public var atticClearHeightFt: FieldInput<Double>
    /// The job asks for the attic clear height (garage conversions, item GC-7). When false and the field is left
    /// untouched, nothing is recorded for it.
    public var asksAtticClearHeight = false
    /// Set when the visit mode made the floor's level details optional (item FL-1, e.g. a structure-only visit):
    /// level, ceiling height and floor depth left empty are then saved as "not needed" with this reason instead of
    /// being asked for. Plate height and roof slope are still asked.
    public var levelsNotNeededReason: String?
    public var evidence: EvidenceInput

    public static let noRoofAbove = "No roof directly above this floor"
    public static let plateReasons = ["Top plate covered, can't reach it", "No attic access"]
    public static let atticReasons = ["No attic above this floor", "No attic access"]
    /// The checklist item that asks for the attic clear height.
    public static let atticItem = "GC-7"
    public static let help = [
        "plate_height_ft": "Plate height: from this floor up to the top of the board that sits on top of the wall "
            + "studs (the top plate). Not the room ceiling height.",
        "attic_clear_height_ft": "Attic clear height: from the top of the ceiling joists straight up to the underside "
            + "of the roof framing, at the highest point.",
        "level_ft": "Level: height of this floor's top above the first floor (0 for the first floor).",
        "floor_depth_in": "Floor depth: joists plus subfloor, measured at a stair or opening.",
        "roof_slope_in_per_ft": "Roof slope: inches of rise per foot of run. A \"4 in 12\" roof is 4.",
    ]

    public init(floor: FloorID, buildingID: String) {
        self.floor = floor; self.buildingID = buildingID
        levelFt = floor == .first ? FieldInput(0) : FieldInput()
        ceilingHeightFt = FieldInput(); floorDepthIn = FieldInput(); roofSlopeInPerFt = FieldInput()
        plateHeightFt = FieldInput(); atticClearHeightFt = FieldInput()
        evidence = EvidenceInput(method: .measured)
    }

    public init(editing r: Record<FloorValues>) {
        original = r
        floor = FloorID(rawValue: r.id) ?? .first; buildingID = r.values.buildingID
        levelFt = .from(r.values.levelFt, field: "level_ft", evidence: r.evidence)
        ceilingHeightFt = .from(r.values.ceilingHeightFt, field: "ceiling_height_ft", evidence: r.evidence)
        floorDepthIn = .from(r.values.floorDepthIn, field: "floor_depth_in", evidence: r.evidence)
        roofSlopeInPerFt = .from(r.values.roofSlopeInPerFt, field: "roof_slope_in_per_ft", evidence: r.evidence)
        plateHeightFt = .from(r.values.plateHeightFt, field: "plate_height_ft", evidence: r.evidence)
        atticClearHeightFt = .from(r.values.atticClearHeightFt, field: "attic_clear_height_ft", evidence: r.evidence)
        evidence = EvidenceInput(r.evidence)
    }

    /// Ask for the attic clear height when this visit's checklist has the item for it.
    public mutating func askForJob(_ d: VisitDraft) {
        asksAtticClearHeight = d.checklist.contains { $0.id == Self.atticItem }
        levelsNotNeededReason = d.checklist.contains { $0.id == "FL-1" && $0.modeScope != nil } ? d.mode.notNeededReason : nil
    }

    /// The same form, asking what this visit's job asks.
    public func askingForJob(_ d: VisitDraft) -> FloorForm { var f = self; f.askForJob(d); return f }

    /// Show the attic clear height row: the job asks for it, or the record already says something about it.
    public var showsAtticClearHeight: Bool {
        asksAtticClearHeight || atticClearHeightFt.value != nil || atticClearHeightFt.cantCheck
    }

    /// Floors are keyed by their name ("first", "second"...).
    public func newID(in d: VisitDraft) -> String { floor.rawValue }

    public func build(id: String, stamp: Stamp) throws -> Record<FloorValues> {
        var a = RecordAssembler()
        /// A level detail: asked for, unless the visit mode does not need it and it was left empty.
        func level(_ field: String, _ label: String, _ f: FieldInput<Double>, check: ((Double) -> String?)? = nil) -> Double? {
            if let r = levelsNotNeededReason, f.value == nil, !f.cantCheck { a.nullReasons[field] = r; return nil }
            return a.take(field, label, f, check: check)
        }
        let v = FloorValues(buildingID: buildingID,
                            levelFt: level("level_ft", "Level", levelFt),
                            ceilingHeightFt: level("ceiling_height_ft", "Ceiling height", ceilingHeightFt,
                                                   check: Checks.positive),
                            floorDepthIn: level("floor_depth_in", "Floor depth", floorDepthIn, check: Checks.positive),
                            roofSlopeInPerFt: a.take("roof_slope_in_per_ft", "Roof slope", roofSlopeInPerFt,
                                                     check: Checks.notNegative),
                            plateHeightFt: a.take("plate_height_ft", "Plate height", plateHeightFt,
                                                  check: Checks.positive),
                            atticClearHeightFt: a.takeIfAsked(asksAtticClearHeight, "attic_clear_height_ft",
                                                              "Attic clear height", atticClearHeightFt,
                                                              check: Checks.notNegative))
        if buildingID.isEmpty { a.problem("building_id", "Set up the building first.") }
        let e = a.evidence(evidence, recordedBy: stamp.by, recordedAt: stamp.at)
        return try a.finish(Record(id: id, values: v, evidence: e))
    }

    public static func change(_ r: Record<FloorValues>) -> VisitChange { .upsertFloor(r) }
}

public struct WallTypeForm: RecordForm, RemembersValues, Equatable {
    public typealias Values = WallTypeValues
    public var original: Record<WallTypeValues>?
    /// Total wall thickness in inches, measured at an opening (door or window jamb).
    public var thicknessIn: FieldInput<Double>
    /// Does the thickness include drywall, plaster or siding?
    public var includesFinishes: FieldInput<Bool>
    /// The wall where it was measured (pick a scanned wall).
    public var measuredAtWallID: String?
    public var measuredAtOpeningID: String?
    public var studWidthIn: FieldInput<Double>
    public var studDepthIn: FieldInput<Double>
    /// Center of one stud to the center of the next, in inches (usually 16 or 24).
    public var studSpacingIn: FieldInput<Double>
    public var evidence: EvidenceInput

    public static let spacingHelp = "Stud spacing: from the center of one stud to the center of the next. "
        + "Usually 16 or 24 inches."
    public static let usualSpacings: [Double] = [16, 24]

    /// Set the stud spacing from one of the usual values (the engineer can also type another).
    public mutating func setSpacing(_ inches: Double) {
        studSpacingIn = FieldInput(inches, method: studSpacingIn.method)
    }
    public static let memoryKey = "wall_type"
    public static let help = "Measure each kind of wall once, at a door or window opening where you can see the "
        + "whole thickness. Studs: the framing inside the wall, if you can see it."
    public static let studNotVisible = "Studs not visible (wall finished on both sides)"

    public init(lastUsed: LastUsed = LastUsed()) {
        thicknessIn = FieldInput(); includesFinishes = FieldInput(true)
        studWidthIn = FieldInput(); studDepthIn = FieldInput(); studSpacingIn = FieldInput()
        evidence = EvidenceInput(method: lastUsed.method(Self.memoryKey) ?? .measured)
    }

    public init(editing r: Record<WallTypeValues>) {
        original = r
        thicknessIn = .from(r.values.thicknessIn, field: "thickness_in", evidence: r.evidence)
        includesFinishes = .from(r.values.includesFinishes, field: "includes_finishes", evidence: r.evidence)
        measuredAtWallID = r.values.measuredAtWallID; measuredAtOpeningID = r.values.measuredAtOpeningID
        studWidthIn = .from(r.values.studWidthIn, field: "stud_width_in", evidence: r.evidence)
        studDepthIn = .from(r.values.studDepthIn, field: "stud_depth_in", evidence: r.evidence)
        studSpacingIn = .from(r.values.studSpacingIn, field: "stud_spacing_in", evidence: r.evidence)
        evidence = EvidenceInput(r.evidence)
    }

    /// Fill the stud size from a nominal size ("2x4" → 1.5 x 3.5). Editable after.
    public mutating func fillStuds(nominal: String) {
        guard let s = Units.actualLumberSize(nominal: nominal) else { return }
        studWidthIn = FieldInput(s.width, method: studWidthIn.method)
        studDepthIn = FieldInput(s.depth, method: studDepthIn.method)
    }

    public func newID(in d: VisitDraft) -> String { Identifiers.next(prefix: .wallType, existing: Array(d.allElementIDs)) }

    public func build(id: String, stamp: Stamp) throws -> Record<WallTypeValues> {
        var a = RecordAssembler()
        let t = a.take("thickness_in", "Thickness", thicknessIn, check: Checks.positive)
        let f = a.take("includes_finishes", "Includes finishes", includesFinishes)
        let sw = a.take("stud_width_in", "Stud width", studWidthIn, check: Checks.positive)
        let sd = a.take("stud_depth_in", "Stud depth", studDepthIn, check: Checks.positive)
        let sp = a.take("stud_spacing_in", "Stud spacing", studSpacingIn, check: Checks.positive)
        if measuredAtWallID == nil {
            a.problem("measured_at_wall_id", "Pick the wall where you measured (scan that room first).")
        }
        let v = WallTypeValues(thicknessIn: t, includesFinishes: f, measuredAtWallID: measuredAtWallID ?? "",
                               measuredAtOpeningID: measuredAtOpeningID, studWidthIn: sw, studDepthIn: sd,
                               studSpacingIn: sp)
        let e = a.evidence(evidence, recordedBy: stamp.by, recordedAt: stamp.at)
        return try a.finish(Record(id: id, values: v, evidence: e))
    }

    public static func change(_ r: Record<WallTypeValues>) -> VisitChange { .upsertWallType(r) }

    public func remember(into l: inout LastUsed) {
        l.set(Self.memoryKey, "method", evidence.method?.rawValue)
    }
}

/// Editing a wall found by the scan: its type, height, whether it is to be removed, and bearing.
public struct WallForm: RecordForm, Equatable {
    public typealias Values = WallValues
    public enum Bearing: Equatable, Sendable {
        case confirmedBearing, confirmedNotBearing
        /// Not confirmed on site: null with a reason. Never a guess.
        case notConfirmed(reason: String)
    }

    public var original: Record<WallValues>?
    let base: WallValues
    /// The wall type, or can't check + reason when the engineer isn't sure.
    public var wallTypeID: FieldInput<String>
    public var heightFt: FieldInput<Double>
    public var toBeRemoved: Bool
    public var removalKind: RemovalSource.Kind
    /// The scope sentence, or the plan sheet and keynote, that says this wall is removed.
    public var removalRef: String
    public var bearing: Bearing
    public var evidence: EvidenceInput
    /// Thickness comes from the wall type (measured once per type).
    let typeThickness: [String: Double]

    public static let notConfirmedReason = "Not confirmed on site"
    public static let help = "Mark a wall \"to be removed\" only when the scope of work or a plan sheet says so, "
        + "and name where. Bearing (carries load from above): only if you confirmed it on site."

    public init(editing r: Record<WallValues>, wallTypes: [Record<WallTypeValues>]) {
        original = r; base = r.values
        wallTypeID = .from(r.values.wallTypeID, field: "wall_type_id", evidence: r.evidence)
        heightFt = .from(r.values.heightFt, field: "height_ft", evidence: r.evidence)
        toBeRemoved = r.values.status == .toBeRemoved
        removalKind = r.values.removalSource?.kind ?? .scopeText
        removalRef = r.values.removalSource?.ref ?? ""
        switch r.values.bearing {
        case true?: bearing = .confirmedBearing
        case false?: bearing = .confirmedNotBearing
        case nil: bearing = .notConfirmed(reason: r.evidence.nullReasons["bearing"] ?? Self.notConfirmedReason)
        }
        evidence = EvidenceInput(r.evidence)
        if evidence.method == nil { evidence.method = .scan }
        var t: [String: Double] = [:]
        for wt in wallTypes { if let v = wt.values.thicknessIn { t[wt.id] = v } }
        typeThickness = t
    }

    public func newID(in d: VisitDraft) -> String { Identifiers.next(prefix: .wall, existing: Array(d.allElementIDs)) }

    public func build(id: String, stamp: Stamp) throws -> Record<WallValues> {
        var a = RecordAssembler()
        let type = a.take("wall_type_id", "Wall type", wallTypeID)
        var thickness: FieldInput<Double>
        if let type, let t = typeThickness[type] {
            thickness = FieldInput(t, method: .measured)
        } else if type != nil {
            thickness = .cantCheck("Wall type thickness not measured")
        } else {
            thickness = .cantCheck("Wall type not known")
        }
        let th = a.take("thickness_in", "Thickness", thickness)
        let h = a.take("height_ft", "Height", heightFt, check: Checks.positive)
        var source: RemovalSource?
        if toBeRemoved {
            let ref = ReasonText.clean(removalRef)
            if ref.count < 2 {
                a.problem("removal_source", "Name the scope text or plan sheet that says this wall is removed.")
            } else {
                source = RemovalSource(kind: removalKind, ref: ref)
            }
        }
        var bearingInput: FieldInput<Bool>
        switch bearing {
        case .confirmedBearing: bearingInput = FieldInput(true)
        case .confirmedNotBearing: bearingInput = FieldInput(false)
        case .notConfirmed(let r): bearingInput = .cantCheck(r)
        }
        let b = a.take("bearing", "Bearing", bearingInput)
        var v = base
        v.wallTypeID = type; v.thicknessIn = th; v.heightFt = h
        v.status = toBeRemoved ? .toBeRemoved : .existing
        v.removalSource = source; v.bearing = b
        var e = a.evidence(evidence, recordedBy: stamp.by, recordedAt: stamp.at)
        // Thickness is the wall type's measured value; drop the override if it repeats the main method.
        if e.methodByField["thickness_in"] == e.method { e.methodByField["thickness_in"] = nil }
        return try a.finish(Record(id: id, values: v, evidence: e))
    }

    public static func change(_ r: Record<WallValues>) -> VisitChange { .upsertWall(r) }
}

public struct OpeningForm: RecordForm, Equatable {
    public typealias Values = OpeningValues
    public var original: Record<OpeningValues>?
    public var kind: OpeningKind
    public var wallID: String?
    /// From the wall's start point to the opening's near edge.
    public var offsetFt: FieldInput<Double>
    public var widthFt: FieldInput<Double>
    public var heightFt: FieldInput<Double>
    /// Floor to the bottom of the window (0 for doors).
    public var sillHeightFt: FieldInput<Double>
    public var evidence: EvidenceInput

    public static let help = [
        "offset_ft": "Offset: from the wall's start corner to the near edge of the opening.",
        "sill_height_ft": "Sill height: floor to the bottom of the window (0 for a door).",
    ]

    public init(kind: OpeningKind, wallID: String?) {
        self.kind = kind; self.wallID = wallID
        offsetFt = FieldInput(); widthFt = FieldInput(); heightFt = FieldInput()
        sillHeightFt = kind == .window ? FieldInput() : FieldInput(0)
        evidence = EvidenceInput(method: .measured)
    }

    public init(editing r: Record<OpeningValues>) {
        original = r; kind = r.values.kind; wallID = r.values.wallID
        offsetFt = .from(r.values.offsetFt, field: "offset_ft", evidence: r.evidence)
        widthFt = .from(r.values.widthFt, field: "width_ft", evidence: r.evidence)
        heightFt = .from(r.values.heightFt, field: "height_ft", evidence: r.evidence)
        sillHeightFt = .from(r.values.sillHeightFt, field: "sill_height_ft", evidence: r.evidence)
        evidence = EvidenceInput(r.evidence)
    }

    public func newID(in d: VisitDraft) -> String { Identifiers.next(prefix: .opening, existing: Array(d.allElementIDs)) }

    public func build(id: String, stamp: Stamp) throws -> Record<OpeningValues> {
        var a = RecordAssembler()
        if wallID == nil { a.problem("wall_id", "Pick the wall this opening is in.") }
        let v = OpeningValues(kind: kind, wallID: wallID ?? "",
                              offsetFt: a.take("offset_ft", "Offset", offsetFt, check: Checks.notNegative),
                              widthFt: a.take("width_ft", "Width", widthFt, check: Checks.positive),
                              heightFt: a.take("height_ft", "Height", heightFt, check: Checks.positive),
                              sillHeightFt: a.take("sill_height_ft", "Sill height", sillHeightFt, check: Checks.notNegative))
        let e = a.evidence(evidence, recordedBy: stamp.by, recordedAt: stamp.at)
        return try a.finish(Record(id: id, values: v, evidence: e))
    }

    public static func change(_ r: Record<OpeningValues>) -> VisitChange { .upsertOpening(r) }
}

/// Room names from the pick list (the engineer can also type one).
public enum RoomNames {
    public static let pickList = ["Kitchen", "Living room", "Dining room", "Family room", "Bedroom",
                                  "Primary bedroom", "Bathroom", "Half bath", "Laundry", "Hallway", "Entry",
                                  "Closet", "Office", "Garage", "Basement", "Attic", "Crawl space", "Utility room",
                                  "Porch", "Other"]
}

public struct RoomForm: RecordForm, Equatable {
    public typealias Values = RoomValues
    public var original: Record<RoomValues>?
    public var name: String
    public var floorID: FloorID
    public var ceilingHeightFt: FieldInput<Double>
    public var evidence: EvidenceInput
    let scanFile: String?
    let wallIDs: [String]

    public init(name: String = "", floorID: FloorID = .first) {
        self.name = name; self.floorID = floorID; ceilingHeightFt = FieldInput(method: nil)
        evidence = EvidenceInput(method: .scan); scanFile = nil; wallIDs = []
    }

    public init(editing r: Record<RoomValues>) {
        original = r; name = r.values.name; floorID = r.values.floorID
        ceilingHeightFt = .from(r.values.ceilingHeightFt, field: "ceiling_height_ft", evidence: r.evidence)
        evidence = EvidenceInput(r.evidence)
        if evidence.method == nil { evidence.method = .scan }
        scanFile = r.values.scanFile; wallIDs = r.values.wallIDs
    }

    public func newID(in d: VisitDraft) -> String { Identifiers.next(prefix: .room, existing: Array(d.allElementIDs)) }

    public func build(id: String, stamp: Stamp) throws -> Record<RoomValues> {
        var a = RecordAssembler()
        let n = a.require("name", "Room name", name, minLength: 2)
        let v = RoomValues(name: n, floorID: floorID, scanFile: scanFile, wallIDs: wallIDs,
                           ceilingHeightFt: a.take("ceiling_height_ft", "Ceiling height", ceilingHeightFt,
                                                   check: Checks.positive))
        let e = a.evidence(evidence, recordedBy: stamp.by, recordedAt: stamp.at)
        return try a.finish(Record(id: id, values: v, evidence: e))
    }

    public static func change(_ r: Record<RoomValues>) -> VisitChange { .upsertRoom(r) }
}
