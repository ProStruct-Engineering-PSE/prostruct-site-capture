import CaptureModels
import Foundation

// Forms for site.json and measurements.json: ground slope, property lines, nearby structures, utilities, yard,
// tape measurements.

/// Site distances are taped from a scanned wall. A visit with no room scan has no wall to name: the record is then
/// saved with the wall empty and this reason (never a made-up wall).
public enum SiteWall {
    public static let noScanReason = "No room scan in this visit"
    public static let noScanHelp = "No room is scanned, so there is no wall to pick. It is saved without one; say in "
        + "the note where you measured from."

    /// The reason to store when the visit has no scanned wall at all, else nil (then a wall must be picked).
    public static func reasonIfNoWalls(_ d: VisitDraft) -> String? { d.floorplan.walls.isEmpty ? noScanReason : nil }

    /// The wall for the record: the picked one; or none with the reason noted; or a problem asking to pick one.
    static func take(_ wallID: String?, field: String, ask: String, noWallReason: String?,
                     into a: inout RecordAssembler) -> String? {
        if let w = wallID { return w }
        if let r = noWallReason, ReasonText.isValid(r) { a.nullReasons[field] = ReasonText.clean(r) } else { a.problem(field, ask) }
        return nil
    }
}

public struct GroundSlopeForm: RecordForm, Equatable {
    public typealias Values = GroundSlopeValues
    public var original: Record<GroundSlopeValues>?
    public var buildingID: String
    public var nearWallID: String?
    /// Set when the visit has no scanned wall (`forVisit`): the record is saved without a wall, with this reason.
    public var noWallReason: String?
    /// The downhill way.
    public var direction: FieldInput<Direction>
    /// How much the ground drops, in feet, over the taped distance.
    public var dropFt: FieldInput<Double>
    public var overDistanceFt: FieldInput<Double>
    public var evidence: EvidenceInput

    public static let help = "Slope: pick the downhill way, then tape a distance away from the wall and say how much "
        + "the ground drops over it (a level and tape, or a laser)."

    public init(buildingID: String, nearWallID: String? = nil) {
        self.buildingID = buildingID; self.nearWallID = nearWallID
        direction = FieldInput(); dropFt = FieldInput(); overDistanceFt = FieldInput()
        evidence = EvidenceInput(method: .measured)
    }

    public init(editing r: Record<GroundSlopeValues>) {
        original = r; buildingID = r.values.buildingID; nearWallID = r.values.nearWallID
        noWallReason = r.evidence.nullReasons["near_wall_id"]
        direction = .from(r.values.direction, field: "direction", evidence: r.evidence)
        dropFt = .from(r.values.dropFt, field: "drop_ft", evidence: r.evidence)
        overDistanceFt = .from(r.values.overDistanceFt, field: "over_distance_ft", evidence: r.evidence)
        evidence = EvidenceInput(r.evidence)
    }

    public func newID(in d: VisitDraft) -> String { Identifiers.next(prefix: .groundSlope, existing: Array(d.allElementIDs)) }

    public func build(id: String, stamp: Stamp) throws -> Record<GroundSlopeValues> {
        var a = RecordAssembler()
        let wall = SiteWall.take(nearWallID, field: "near_wall_id", ask: "Pick the wall the slope is next to.",
                                 noWallReason: noWallReason, into: &a)
        let v = GroundSlopeValues(buildingID: buildingID, nearWallID: wall,
                                  direction: a.take("direction", "Downhill direction", direction),
                                  dropFt: a.take("drop_ft", "Drop", dropFt, check: Checks.notNegative),
                                  overDistanceFt: a.take("over_distance_ft", "Taped distance", overDistanceFt,
                                                         check: Checks.positive))
        let e = a.evidence(evidence, recordedBy: stamp.by, recordedAt: stamp.at)
        return try a.finish(Record(id: id, values: v, evidence: e))
    }

    public static func change(_ r: Record<GroundSlopeValues>) -> VisitChange { .upsertGroundSlope(r) }

    /// The same form for this visit: with no scanned wall, it can be saved without one.
    public func forVisit(_ d: VisitDraft) -> GroundSlopeForm { var f = self; f.noWallReason = SiteWall.reasonIfNoWalls(d); return f }
}

extension LineIdentifiedBy {
    public var label: String {
        switch self {
        case .surveyMarker: return "Survey marker found"
        case .fence: return "Fence (may not be the true line)"
        case .owner: return "Owner pointed it out"
        case .plans: return "From the plans"
        case .other: return "Other (say how)"
        }
    }
}

public struct PropertyLineForm: RecordForm, Equatable {
    public typealias Values = PropertyLineValues
    public var original: Record<PropertyLineValues>?
    public var side: PropertyLineSide
    public var fromWallID: String?
    /// Set when the visit has no scanned wall (`forVisit`): the record is saved without a wall, with this reason.
    public var noWallReason: String?
    /// Taped distance from the wall to the line, in feet.
    public var distanceFt: FieldInput<Double>
    /// How the line was found. Required: a fence is not always the property line.
    public var identifiedBy: LineIdentifiedBy?
    public var identifiedNote: String
    public var evidence: EvidenceInput

    public static let help = "Tape from the wall to the property line. Say how you know where the line is: a fence "
        + "is not always the line."

    public init(side: PropertyLineSide, fromWallID: String? = nil) {
        self.side = side; self.fromWallID = fromWallID; distanceFt = FieldInput(); identifiedBy = nil
        identifiedNote = ""; evidence = EvidenceInput(method: .measured)
    }

    public init(editing r: Record<PropertyLineValues>) {
        original = r; side = r.values.side; fromWallID = r.values.fromWallID
        noWallReason = r.evidence.nullReasons["from_wall_id"]
        distanceFt = .from(r.values.distanceFt, field: "distance_ft", evidence: r.evidence)
        identifiedBy = r.values.identifiedBy; identifiedNote = r.values.identifiedNote ?? ""
        evidence = EvidenceInput(r.evidence)
    }

    public func newID(in d: VisitDraft) -> String { Identifiers.next(prefix: .propertyLine, existing: Array(d.allElementIDs)) }

    public func build(id: String, stamp: Stamp) throws -> Record<PropertyLineValues> {
        var a = RecordAssembler()
        let wall = SiteWall.take(fromWallID, field: "from_wall_id", ask: "Pick the wall you taped from.",
                                 noWallReason: noWallReason, into: &a)
        if identifiedBy == nil { a.problem("identified_by", "Say how the line was identified.") }
        if identifiedBy == .other && identifiedNote.nonEmpty == nil {
            a.problem("identified_note", "Say how the line was identified.")
        }
        let v = PropertyLineValues(side: side, fromWallID: wall,
                                   distanceFt: a.take("distance_ft", "Distance", distanceFt, check: Checks.notNegative),
                                   identifiedBy: identifiedBy ?? .other, identifiedNote: identifiedNote.nonEmpty)
        let e = a.evidence(evidence, recordedBy: stamp.by, recordedAt: stamp.at)
        return try a.finish(Record(id: id, values: v, evidence: e))
    }

    public static func change(_ r: Record<PropertyLineValues>) -> VisitChange { .upsertPropertyLine(r) }

    /// The same form for this visit: with no scanned wall, it can be saved without one.
    public func forVisit(_ d: VisitDraft) -> PropertyLineForm { var f = self; f.noWallReason = SiteWall.reasonIfNoWalls(d); return f }
}

public struct NearbyStructureForm: RecordForm, Equatable {
    public typealias Values = NearbyStructureValues
    public static let kinds = ["Detached garage", "Shed", "Neighbor's house", "Pool", "Retaining wall", "Tree",
                               "Other"]
    public var original: Record<NearbyStructureValues>?
    public var kind: String
    public var description: String
    public var fromWallID: String?
    /// Set when the visit has no scanned wall (`forVisit`): the record is saved without a wall, with this reason.
    public var noWallReason: String?
    public var distanceFt: FieldInput<Double>
    public var evidence: EvidenceInput

    public static let help = "Anything within about 10 ft of the building: tape the distance from the nearest wall."

    public init(kind: String = "", fromWallID: String? = nil) {
        self.kind = kind; description = ""; self.fromWallID = fromWallID; distanceFt = FieldInput()
        evidence = EvidenceInput(method: .measured)
    }

    public init(editing r: Record<NearbyStructureValues>) {
        original = r; kind = r.values.kind; description = r.values.description; fromWallID = r.values.fromWallID
        noWallReason = r.evidence.nullReasons["from_wall_id"]
        distanceFt = .from(r.values.distanceFt, field: "distance_ft", evidence: r.evidence)
        evidence = EvidenceInput(r.evidence)
    }

    public func newID(in d: VisitDraft) -> String {
        Identifiers.next(prefix: .nearbyStructure, existing: Array(d.allElementIDs))
    }

    public func build(id: String, stamp: Stamp) throws -> Record<NearbyStructureValues> {
        var a = RecordAssembler()
        let k = a.require("kind", "What it is", kind)
        let wall = SiteWall.take(fromWallID, field: "from_wall_id", ask: "Pick the wall you taped from.",
                                 noWallReason: noWallReason, into: &a)
        let v = NearbyStructureValues(kind: k, description: ReasonText.clean(description), fromWallID: wall,
                                      distanceFt: a.take("distance_ft", "Distance", distanceFt, check: Checks.notNegative))
        let e = a.evidence(evidence, recordedBy: stamp.by, recordedAt: stamp.at)
        return try a.finish(Record(id: id, values: v, evidence: e))
    }

    public static func change(_ r: Record<NearbyStructureValues>) -> VisitChange { .upsertNearbyStructure(r) }

    /// The same form for this visit: with no scanned wall, it can be saved without one.
    public func forVisit(_ d: VisitDraft) -> NearbyStructureForm { var f = self; f.noWallReason = SiteWall.reasonIfNoWalls(d); return f }
}

extension UtilityKind {
    public var label: String {
        switch self {
        case .electricalPanel: return "Electrical panel"
        case .waterHeater: return "Water heater"
        case .gasMeter: return "Gas meter"
        }
    }

    /// The standard checklist item for this utility (docs/CHECKLIST.md).
    public var checklistItemID: String {
        switch self {
        case .electricalPanel: return "UT-1"
        case .waterHeater: return "UT-2"
        case .gasMeter: return "UT-3"
        }
    }

    public var help: String {
        switch self {
        case .electricalPanel: return "Photo of the panel with its label readable, and the wall it's on."
        case .waterHeater: return "Photo of the water heater, and the wall it's on."
        case .gasMeter: return "Photo of the gas meter, and the wall it's on."
        }
    }
}

/// Electrical panel, water heater, gas meter: photo, note, and the wall it is on.
public struct UtilityForm: RecordForm, Equatable {
    public typealias Values = UtilityValues
    public var original: Record<UtilityValues>?
    public var kind: UtilityKind
    /// Picked with the wall picker, or can't check + reason.
    public var wallID: FieldInput<String>
    public var evidence: EvidenceInput

    public init(kind: UtilityKind) {
        self.kind = kind; wallID = FieldInput(); evidence = EvidenceInput(method: .seen)
    }

    public init(editing r: Record<UtilityValues>) {
        original = r; kind = r.values.kind
        wallID = .from(r.values.wallID, field: "wall_id", evidence: r.evidence)
        evidence = EvidenceInput(r.evidence)
    }

    public func newID(in d: VisitDraft) -> String { Identifiers.next(prefix: .utility, existing: Array(d.allElementIDs)) }

    public func build(id: String, stamp: Stamp) throws -> Record<UtilityValues> {
        var a = RecordAssembler()
        if evidence.photos.isEmpty { a.problem("photos", "Take a photo of the \(kind.label.lowercased()).") }
        let v = UtilityValues(kind: kind, wallID: a.take("wall_id", "Wall it's on", wallID))
        let e = a.evidence(evidence, recordedBy: stamp.by, recordedAt: stamp.at)
        return try a.finish(Record(id: id, values: v, evidence: e))
    }

    public static func change(_ r: Record<UtilityValues>) -> VisitChange { .upsertUtility(r) }
}

/// Yard photos and a note.
public struct YardForm: Equatable, Sendable {
    public var photos: [String]
    public var note: String
    public init(_ y: Yard = Yard()) { photos = y.photos; note = y.note ?? "" }
    public func build() throws -> Yard {
        guard !photos.isEmpty else { throw FormErrors([FormProblem(field: "photos", message: "Take at least one yard photo.")]) }
        return Yard(photos: photos, note: note.nonEmpty)
    }
}

extension MeasurementKind {
    public var label: String {
        switch self {
        case .tapeCheck: return "Tape check (overall dimension, checks the scan)"
        case .span: return "Span"
        case .height: return "Height"
        case .opening: return "Opening"
        case .other: return "Other"
        }
    }
}

/// A typed tape measurement. Tape checks compare the taped length with the same distance on the scanned plan.
public struct MeasurementForm: RecordForm, RemembersValues, Equatable {
    public typealias Values = MeasurementValues
    public var original: Record<MeasurementValues>?
    public var kind: MeasurementKind
    public var lengthFt: FieldInput<Double>
    /// From where, in words ("Outside face of the front-left corner").
    public var from: String
    public var to: String
    public var wallID: String?
    public var buildingID: String?
    public var usedFor: [String]
    /// The same distance on the merged plan (for tape checks).
    public var planLengthFt: FieldInput<Double>
    public var evidence: EvidenceInput
    /// D-PG-9, tape checks: the corners picked on the plan (`TapeCornerOptions`), kept in plangen_fields.json.
    public var fromCorner: String? = nil
    public var toCorner: String? = nil

    public static let memoryKey = "measurement"
    public static let noPlan = "No scanned plan for this distance"
    public static let help = "Tape at least 2 overall dimensions of each building (e.g. the full front wall). "
        + "They check the scan's scale."

    public init(kind: MeasurementKind, buildingID: String? = nil, wallID: String? = nil) {
        self.kind = kind; self.buildingID = buildingID; self.wallID = wallID
        lengthFt = FieldInput(); from = ""; to = ""; usedFor = []
        planLengthFt = kind == .tapeCheck ? FieldInput(method: .scan) : .cantCheck("Not a tape check")
        evidence = EvidenceInput(method: .measured)
    }

    public init(editing r: Record<MeasurementValues>) {
        original = r; let v = r.values
        kind = v.kind; from = v.from; to = v.to; wallID = v.wallID; buildingID = v.buildingID; usedFor = v.usedFor
        lengthFt = .from(v.lengthFt, field: "length_ft", evidence: r.evidence)
        planLengthFt = .from(v.planLengthFt, field: "plan_length_ft", evidence: r.evidence)
        evidence = EvidenceInput(r.evidence)
    }

    /// Use the wall's length on the plan as the plan length (taping the full wall).
    public mutating func usePlanLength(of wall: Record<WallValues>) {
        wallID = wall.id
        planLengthFt = FieldInput(Units.storeFeet(wall.values.lengthFt), method: .scan)
    }

    /// Taped minus plan, in inches (nil when either is missing).
    public var differenceIn: Double? {
        guard let l = lengthFt.value, let p = planLengthFt.value else { return nil }
        return Units.storeInches((l - p) * 12)
    }

    /// A warning when tape and plan differ by more than 1 inch, or 2% on long walls.
    public var scaleWarning: String? {
        guard kind == .tapeCheck, let d = differenceIn, let p = planLengthFt.value else { return nil }
        let allowed = max(1.0, p * 12 * 0.02)
        guard abs(d) > allowed else { return nil }
        return "Tape and scan differ by \(Units.inchesText(abs(d))). Re-tape, or re-scan the room."
    }

    public func newID(in d: VisitDraft) -> String { Identifiers.next(prefix: .measurement, existing: Array(d.allElementIDs)) }

    public func build(id: String, stamp: Stamp) throws -> Record<MeasurementValues> {
        var a = RecordAssembler()
        let f = a.require("from", "From", from)
        let t = a.require("to", "To", to)
        if kind == .tapeCheck && buildingID == nil { a.problem("building_id", "Pick the building this checks.") }
        let len = a.take("length_ft", "Length", lengthFt, check: Checks.positive)
        let plan = a.take("plan_length_ft", "Plan length", planLengthFt, check: Checks.positive)
        let v = MeasurementValues(kind: kind, lengthFt: len, from: f, to: t, wallID: wallID, buildingID: buildingID,
                                  usedFor: usedFor, planLengthFt: plan,
                                  differenceIn: (len != nil && plan != nil) ? differenceIn : nil)
        let e = a.evidence(evidence, recordedBy: stamp.by, recordedAt: stamp.at)
        return try a.finish(Record(id: id, values: v, evidence: e))
    }

    public static func change(_ r: Record<MeasurementValues>) -> VisitChange { .upsertMeasurement(r) }

    public func remember(into l: inout LastUsed) { l.set(Self.memoryKey, "method", evidence.method?.rawValue) }

    /// After saving a tape check: the building lists it in `tape_check_ids` (a link, not a value, so the building's
    /// evidence is unchanged).
    public static func linkTapeCheck(_ measurementID: String, in d: VisitDraft) -> VisitChange? {
        guard let m = d.measurements.measurements.first(where: { $0.id == measurementID }), m.values.kind == .tapeCheck,
              let bid = m.values.buildingID, var b = d.floorplan.buildings.first(where: { $0.id == bid }),
              !b.values.tapeCheckIDs.contains(measurementID) else { return nil }
        b.values.tapeCheckIDs.append(measurementID)
        return .upsertBuilding(b)
    }
}

extension FormSaver {
    /// Save a measurement; a tape check is also linked to its building.
    @discardableResult
    public func saveMeasurement(_ form: MeasurementForm, itemIDs: [String] = []) throws -> SaveOutcome {
        let out = try save(form, itemIDs: itemIDs)
        if let link = MeasurementForm.linkTapeCheck(out.id, in: writer.draft) { try writer.apply(link) }
        log.log(.captureMeasurementSaved, ["visit_id": writer.draft.visitID, "element_id": out.id])
        if form.scaleWarning != nil {
            log.log(.captureScaleWarning, ["visit_id": writer.draft.visitID, "element_id": out.id,
                                          "difference_in": fmt(form.differenceIn) ?? ""])
        }
        return out
    }

    /// Save the yard photos and note (ST-4).
    public func saveYard(_ form: YardForm) throws {
        try writer.apply(.setYard(try form.build()))
        try markDone(["ST-4"], capture: form.photos.first ?? "yard")
    }
}
