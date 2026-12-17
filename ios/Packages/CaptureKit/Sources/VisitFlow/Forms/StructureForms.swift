import CaptureModels
import Foundation

// Forms for structure.json records: members, foundation, sheathing, hardware, chimney, roofing.

extension MemberType {
    public var label: String {
        switch self {
        case .joist: return "Floor joist"
        case .ceilingJoist: return "Ceiling joist"
        case .rafter: return "Rafter"
        case .beam: return "Beam"
        case .header: return "Header"
        case .girder: return "Girder"
        case .post: return "Post"
        case .stud: return "Stud"
        }
    }

    /// Plain-English explanation shown under the picker.
    public var help: String {
        switch self {
        case .joist: return "Horizontal framing under a floor."
        case .ceilingJoist: return "Horizontal framing that holds the ceiling."
        case .rafter: return "Sloped roof framing."
        case .beam: return "A large member that carries joists or rafters."
        case .header: return "The member over a door or window opening."
        case .girder: return "A main beam under the floor, often on posts."
        case .post: return "A vertical member that holds up a beam."
        case .stud: return "Vertical framing inside a wall."
        }
    }

    /// Members that come one at a time, so spacing doesn't apply.
    public var isSingle: Bool { [.beam, .header, .girder, .post].contains(self) }
}

public struct MemberForm: RecordForm, RemembersValues, Equatable {
    public typealias Values = MemberValues
    public var original: Record<MemberValues>?
    public var type: MemberType
    public var floorID: FloorID
    /// Where, in words ("Over the kitchen").
    public var location: String
    public var roomID: String?
    /// Nominal size as called, e.g. "2x8".
    public var nominal: FieldInput<String>
    /// Actual measured width and depth in inches (1.5 x 7.25 for a 2x8).
    public var widthIn: FieldInput<Double>
    public var depthIn: FieldInput<Double>
    /// Built-up members: how many pieces.
    public var plies: FieldInput<Int>
    /// On-center spacing in inches.
    public var spacingIn: FieldInput<Double>
    public var spanFt: FieldInput<Double>
    public var direction: FieldInput<Direction>
    /// Only if stamped on the wood.
    public var speciesGrade: FieldInput<String>
    public var condition: FieldInput<Condition>
    public var conditionNote: String
    public var evidence: EvidenceInput

    public static let memoryKey = "member"
    public static let noStamp = "No grade stamp visible"
    public static let singleMember = "Single member, no spacing"
    public static let help = [
        "nominal": "Nominal size: what it's called, like 2x8. The actual size fills in; change it to what you measured.",
        "spacing_in": "Spacing: center of one to center of the next.",
        "span_ft": "Span: clear distance between supports.",
        "direction": "Direction: the way the member runs, along x or y of the building, or an angle.",
        "species_grade": "Species and grade: only if stamped on the wood. Never guess.",
    ]

    public init(type: MemberType, floorID: FloorID, lastUsed: LastUsed = LastUsed()) {
        self.type = type; self.floorID = floorID; location = ""; roomID = nil
        let key = "\(Self.memoryKey).\(type.rawValue)"
        nominal = FieldInput(lastUsed.value(key, "nominal"))
        widthIn = FieldInput(); depthIn = FieldInput()
        plies = FieldInput(Int(lastUsed.value(key, "plies") ?? "1") ?? 1)
        spacingIn = type.isSingle ? .cantCheck(Self.singleMember) : FieldInput(lastUsed.double(key, "spacing_in"))
        spanFt = FieldInput(); direction = FieldInput()
        speciesGrade = .cantCheck(Self.noStamp)
        condition = FieldInput(); conditionNote = ""
        evidence = EvidenceInput(method: lastUsed.method(key) ?? .measured)
        if let n = nominal.value { setNominal(n) }
    }

    public init(editing r: Record<MemberValues>) {
        original = r; let v = r.values, e = r.evidence
        type = v.type; floorID = v.floorID; location = v.location; roomID = v.roomID
        nominal = .from(v.nominal, field: "nominal", evidence: e)
        widthIn = .from(v.widthIn, field: "width_in", evidence: e)
        depthIn = .from(v.depthIn, field: "depth_in", evidence: e)
        plies = .from(v.plies, field: "plies", evidence: e)
        spacingIn = .from(v.spacingIn, field: "spacing_in", evidence: e)
        spanFt = .from(v.spanFt, field: "span_ft", evidence: e)
        direction = .from(v.direction, field: "direction", evidence: e)
        speciesGrade = .from(v.speciesGrade, field: "species_grade", evidence: e)
        condition = .from(v.condition, field: "condition", evidence: e)
        conditionNote = v.conditionNote ?? ""
        evidence = EvidenceInput(e)
    }

    /// Set the nominal size and fill in the usual actual size. The engineer can then change the actual size to
    /// what was measured; the package stores what was measured.
    public mutating func setNominal(_ n: String) {
        let clean = n.lowercased().replacingOccurrences(of: " ", with: "")
        nominal = FieldInput(clean, method: nominal.method)
        if let s = Units.actualLumberSize(nominal: clean) {
            widthIn = FieldInput(s.width, method: widthIn.method)
            depthIn = FieldInput(s.depth, method: depthIn.method)
        }
    }

    public func newID(in d: VisitDraft) -> String {
        Identifiers.next(prefix: ElementPrefix.forMember(type), existing: Array(d.allElementIDs))
    }

    public func build(id: String, stamp: Stamp) throws -> Record<MemberValues> {
        var a = RecordAssembler()
        let loc = a.require("location", "Location", location)
        let v = MemberValues(type: type, floorID: floorID, location: loc, roomID: roomID,
                             nominal: a.take("nominal", "Nominal size", nominal, check: Checks.text),
                             widthIn: a.take("width_in", "Actual width", widthIn, check: Checks.positive),
                             depthIn: a.take("depth_in", "Actual depth", depthIn, check: Checks.positive),
                             plies: a.take("plies", "Plies", plies, check: Checks.atLeastOne),
                             spacingIn: a.take("spacing_in", "Spacing", spacingIn, check: Checks.positive),
                             spanFt: a.take("span_ft", "Span", spanFt, check: Checks.positive),
                             direction: a.take("direction", "Direction", direction),
                             speciesGrade: a.take("species_grade", "Species and grade", speciesGrade, check: Checks.text),
                             condition: a.take("condition", "Condition", condition),
                             conditionNote: conditionNote.nonEmpty)
        let e = a.evidence(evidence, recordedBy: stamp.by, recordedAt: stamp.at)
        return try a.finish(Record(id: id, values: v, evidence: e))
    }

    public static func change(_ r: Record<MemberValues>) -> VisitChange { .upsertMember(r) }

    public func remember(into l: inout LastUsed) {
        let key = "\(Self.memoryKey).\(type.rawValue)"
        l.set(key, "nominal", nominal.value)
        l.set(key, "spacing_in", fmt(spacingIn.value))
        l.set(key, "plies", plies.value.map(String.init))
        l.set(key, "method", evidence.method?.rawValue)
    }
}

extension FoundationType {
    public var label: String {
        switch self {
        case .slabOnGrade: return "Slab on grade"
        case .crawlspace: return "Crawl space"
        case .basement: return "Basement"
        case .pierAndBeam: return "Pier and beam"
        case .other: return "Other"
        }
    }
}

public struct FoundationForm: RecordForm, Equatable {
    public typealias Values = FoundationValues
    public var original: Record<FoundationValues>?
    public var type: FieldInput<FoundationType>
    public var location: String
    public var wallIDs: [String]
    public var footingWidthIn = FieldInput<Double>()
    public var footingDepthIn = FieldInput<Double>()
    /// Stem wall: the short concrete wall on top of the footing.
    public var stemWallHeightIn = FieldInput<Double>()
    public var stemWallThicknessIn = FieldInput<Double>()
    public var crawlSpaceHeightIn = FieldInput<Double>()
    public var slabThicknessIn = FieldInput<Double>()
    /// Sill plate: the wood board bolted to the foundation.
    public var sillPlateWidthIn = FieldInput<Double>()
    public var sillPlateDepthIn = FieldInput<Double>()
    public var anchorBoltDiameterIn = FieldInput<Double>()
    public var anchorBoltSpacingIn = FieldInput<Double>()
    /// Bolt to the footing edge.
    public var anchorBoltEdgeDistanceIn = FieldInput<Double>()
    public var evidence: EvidenceInput

    public static let belowGrade = "Footing is below grade, not dug out"
    public static let help = [
        "stem_wall_height_in": "Stem wall: the short concrete wall on top of the footing.",
        "sill_plate_width_in": "Sill plate: the wood board bolted to the foundation.",
        "anchor_bolt_edge_distance_in": "Edge distance: from the bolt to the edge of the concrete.",
    ]

    public init(location: String = "", wallIDs: [String] = []) {
        type = FieldInput(); self.location = location; self.wallIDs = wallIDs
        evidence = EvidenceInput(method: .measured)
    }

    public init(editing r: Record<FoundationValues>) {
        original = r; let v = r.values, e = r.evidence
        type = .from(v.type, field: "type", evidence: e); location = v.location; wallIDs = v.wallIDs
        footingWidthIn = .from(v.footingWidthIn, field: "footing_width_in", evidence: e)
        footingDepthIn = .from(v.footingDepthIn, field: "footing_depth_in", evidence: e)
        stemWallHeightIn = .from(v.stemWallHeightIn, field: "stem_wall_height_in", evidence: e)
        stemWallThicknessIn = .from(v.stemWallThicknessIn, field: "stem_wall_thickness_in", evidence: e)
        crawlSpaceHeightIn = .from(v.crawlSpaceHeightIn, field: "crawl_space_height_in", evidence: e)
        slabThicknessIn = .from(v.slabThicknessIn, field: "slab_thickness_in", evidence: e)
        sillPlateWidthIn = .from(v.sillPlateWidthIn, field: "sill_plate_width_in", evidence: e)
        sillPlateDepthIn = .from(v.sillPlateDepthIn, field: "sill_plate_depth_in", evidence: e)
        anchorBoltDiameterIn = .from(v.anchorBoltDiameterIn, field: "anchor_bolt_diameter_in", evidence: e)
        anchorBoltSpacingIn = .from(v.anchorBoltSpacingIn, field: "anchor_bolt_spacing_in", evidence: e)
        anchorBoltEdgeDistanceIn = .from(v.anchorBoltEdgeDistanceIn, field: "anchor_bolt_edge_distance_in", evidence: e)
        evidence = EvidenceInput(e)
    }

    /// Pick the type and pre-close the fields that don't exist for it (the engineer can change them).
    public mutating func setType(_ t: FoundationType) {
        type = FieldInput(t, method: type.method)
        switch t {
        case .slabOnGrade:
            if crawlSpaceHeightIn.value == nil { crawlSpaceHeightIn = .cantCheck("Slab on grade: no crawl space") }
        case .crawlspace, .pierAndBeam:
            if slabThicknessIn.value == nil { slabThicknessIn = .cantCheck("No slab: \(t.label.lowercased())") }
        case .basement:
            if crawlSpaceHeightIn.value == nil { crawlSpaceHeightIn = .cantCheck("Basement: no crawl space") }
        case .other: break
        }
    }

    public func newID(in d: VisitDraft) -> String { Identifiers.next(prefix: .foundation, existing: Array(d.allElementIDs)) }

    public func build(id: String, stamp: Stamp) throws -> Record<FoundationValues> {
        var a = RecordAssembler()
        let loc = a.require("location", "Location", location)
        var v = FoundationValues(type: a.take("type", "Foundation type", type), location: loc, wallIDs: wallIDs)
        v.footingWidthIn = a.take("footing_width_in", "Footing width", footingWidthIn, check: Checks.positive)
        v.footingDepthIn = a.take("footing_depth_in", "Footing depth", footingDepthIn, check: Checks.positive)
        v.stemWallHeightIn = a.take("stem_wall_height_in", "Stem wall height", stemWallHeightIn, check: Checks.notNegative)
        v.stemWallThicknessIn = a.take("stem_wall_thickness_in", "Stem wall thickness", stemWallThicknessIn,
                                       check: Checks.positive)
        v.crawlSpaceHeightIn = a.take("crawl_space_height_in", "Crawl space height", crawlSpaceHeightIn,
                                      check: Checks.positive)
        v.slabThicknessIn = a.take("slab_thickness_in", "Slab thickness", slabThicknessIn, check: Checks.positive)
        v.sillPlateWidthIn = a.take("sill_plate_width_in", "Sill plate width", sillPlateWidthIn, check: Checks.positive)
        v.sillPlateDepthIn = a.take("sill_plate_depth_in", "Sill plate depth", sillPlateDepthIn, check: Checks.positive)
        v.anchorBoltDiameterIn = a.take("anchor_bolt_diameter_in", "Anchor bolt diameter", anchorBoltDiameterIn,
                                        check: Checks.positive)
        v.anchorBoltSpacingIn = a.take("anchor_bolt_spacing_in", "Anchor bolt spacing", anchorBoltSpacingIn,
                                       check: Checks.positive)
        v.anchorBoltEdgeDistanceIn = a.take("anchor_bolt_edge_distance_in", "Anchor bolt edge distance",
                                            anchorBoltEdgeDistanceIn, check: Checks.notNegative)
        let e = a.evidence(evidence, recordedBy: stamp.by, recordedAt: stamp.at)
        return try a.finish(Record(id: id, values: v, evidence: e))
    }

    public static func change(_ r: Record<FoundationValues>) -> VisitChange { .upsertFoundation(r) }
}

public struct SheathingForm: RecordForm, Equatable {
    public typealias Values = SheathingValues
    public var original: Record<SheathingValues>?
    public var wallIDs: [String]
    public var material: FieldInput<SheathingMaterial>
    public var thicknessIn: FieldInput<Double>
    /// Where it was seen ("Garage wall, unfinished").
    public var seenAt: String
    public var evidence: EvidenceInput

    public static let help = "Sheathing: boards or panels nailed to the studs. Record it only where you can see it."

    public init(wallIDs: [String] = []) {
        self.wallIDs = wallIDs; material = FieldInput(); thicknessIn = FieldInput(); seenAt = ""
        evidence = EvidenceInput(method: .seen)
    }

    public init(editing r: Record<SheathingValues>) {
        original = r; wallIDs = r.values.wallIDs; seenAt = r.values.seenAt
        material = .from(r.values.material, field: "material", evidence: r.evidence)
        thicknessIn = .from(r.values.thicknessIn, field: "thickness_in", evidence: r.evidence)
        evidence = EvidenceInput(r.evidence)
    }

    public func newID(in d: VisitDraft) -> String { Identifiers.next(prefix: .sheathing, existing: Array(d.allElementIDs)) }

    public func build(id: String, stamp: Stamp) throws -> Record<SheathingValues> {
        var a = RecordAssembler()
        if wallIDs.isEmpty { a.problem("wall_ids", "Pick the walls this sheathing is on.") }
        let seen = a.require("seen_at", "Where seen", seenAt)
        let v = SheathingValues(wallIDs: wallIDs, material: a.take("material", "Material", material),
                                thicknessIn: a.take("thickness_in", "Thickness", thicknessIn, check: Checks.positive),
                                seenAt: seen)
        let e = a.evidence(evidence, recordedBy: stamp.by, recordedAt: stamp.at)
        return try a.finish(Record(id: id, values: v, evidence: e))
    }

    public static func change(_ r: Record<SheathingValues>) -> VisitChange { .upsertSheathing(r) }
}

public struct HardwareForm: RecordForm, Equatable {
    public typealias Values = HardwareValues
    public var original: Record<HardwareValues>?
    public var kind: HardwareKind
    /// The stamp on it, e.g. "HDU5".
    public var label: FieldInput<String>
    public var wallID: String?
    public var location: String
    public var evidence: EvidenceInput

    public static let help = "Hold-down: steel bracket tying a wall end to the foundation. Strap: flat steel strap."
    public static let noStamp = "No stamp readable"

    public init(kind: HardwareKind, wallID: String? = nil) {
        self.kind = kind; self.wallID = wallID; label = FieldInput(); location = ""
        evidence = EvidenceInput(method: .seen)
    }

    public init(editing r: Record<HardwareValues>) {
        original = r; kind = r.values.kind; wallID = r.values.wallID; location = r.values.location
        label = .from(r.values.label, field: "label", evidence: r.evidence)
        evidence = EvidenceInput(r.evidence)
    }

    public func newID(in d: VisitDraft) -> String { Identifiers.next(prefix: .hardware, existing: Array(d.allElementIDs)) }

    public func build(id: String, stamp: Stamp) throws -> Record<HardwareValues> {
        var a = RecordAssembler()
        let loc = a.require("location", "Location", location)
        let v = HardwareValues(kind: kind, label: a.take("label", "Stamp", label, check: Checks.text), wallID: wallID,
                               location: loc)
        let e = a.evidence(evidence, recordedBy: stamp.by, recordedAt: stamp.at)
        return try a.finish(Record(id: id, values: v, evidence: e))
    }

    public static func change(_ r: Record<HardwareValues>) -> VisitChange { .upsertHardware(r) }
}

public struct ChimneyForm: RecordForm, Equatable {
    public typealias Values = ChimneyValues
    public var original: Record<ChimneyValues>?
    public var material: FieldInput<ChimneyMaterial>
    public var planWidthFt: FieldInput<Double>
    public var planDepthFt: FieldInput<Double>
    public var heightAboveRoofFt: FieldInput<Double>
    public var condition: FieldInput<Condition>
    public var wallID: String?
    public var evidence: EvidenceInput

    public init(wallID: String? = nil) {
        material = FieldInput(); planWidthFt = FieldInput(); planDepthFt = FieldInput()
        heightAboveRoofFt = FieldInput(method: .estimated); condition = FieldInput(); self.wallID = wallID
        evidence = EvidenceInput(method: .measured)
    }

    public init(editing r: Record<ChimneyValues>) {
        original = r; let v = r.values, e = r.evidence
        material = .from(v.material, field: "material", evidence: e)
        planWidthFt = .from(v.planWidthFt, field: "plan_width_ft", evidence: e)
        planDepthFt = .from(v.planDepthFt, field: "plan_depth_ft", evidence: e)
        heightAboveRoofFt = .from(v.heightAboveRoofFt, field: "height_above_roof_ft", evidence: e)
        condition = .from(v.condition, field: "condition", evidence: e)
        wallID = v.wallID; evidence = EvidenceInput(e)
    }

    public func newID(in d: VisitDraft) -> String { Identifiers.next(prefix: .chimney, existing: Array(d.allElementIDs)) }

    public func build(id: String, stamp: Stamp) throws -> Record<ChimneyValues> {
        var a = RecordAssembler()
        let v = ChimneyValues(material: a.take("material", "Material", material),
                              planWidthFt: a.take("plan_width_ft", "Width in plan", planWidthFt, check: Checks.positive),
                              planDepthFt: a.take("plan_depth_ft", "Depth in plan", planDepthFt, check: Checks.positive),
                              heightAboveRoofFt: a.take("height_above_roof_ft", "Height above roof", heightAboveRoofFt,
                                                        check: Checks.notNegative),
                              condition: a.take("condition", "Condition", condition), wallID: wallID)
        let e = a.evidence(evidence, recordedBy: stamp.by, recordedAt: stamp.at)
        return try a.finish(Record(id: id, values: v, evidence: e))
    }

    public static func change(_ r: Record<ChimneyValues>) -> VisitChange { .upsertChimney(r) }
}

public struct RoofingForm: RecordForm, Equatable {
    public typealias Values = RoofingValues
    public var original: Record<RoofingValues>?
    public var buildingID: String
    public var material: FieldInput<RoofingMaterial>
    public var layers: FieldInput<Int>
    public var roofSheathing: FieldInput<RoofSheathing>
    public var evidence: EvidenceInput

    public static let help = "Tile roofs matter most: say clay or concrete. Layers: how many roof coverings are "
        + "stacked (check at the edge)."

    public init(buildingID: String) {
        self.buildingID = buildingID; material = FieldInput(); layers = FieldInput(1); roofSheathing = FieldInput()
        evidence = EvidenceInput(method: .seen)
    }

    public init(editing r: Record<RoofingValues>) {
        original = r; buildingID = r.values.buildingID
        material = .from(r.values.material, field: "material", evidence: r.evidence)
        layers = .from(r.values.layers, field: "layers", evidence: r.evidence)
        roofSheathing = .from(r.values.roofSheathing, field: "roof_sheathing", evidence: r.evidence)
        evidence = EvidenceInput(r.evidence)
    }

    public func newID(in d: VisitDraft) -> String { Identifiers.next(prefix: .roofing, existing: Array(d.allElementIDs)) }

    public func build(id: String, stamp: Stamp) throws -> Record<RoofingValues> {
        var a = RecordAssembler()
        if buildingID.isEmpty { a.problem("building_id", "Set up the building first.") }
        let v = RoofingValues(buildingID: buildingID, material: a.take("material", "Roof covering", material),
                              layers: a.take("layers", "Layers", layers, check: Checks.atLeastOne),
                              roofSheathing: a.take("roof_sheathing", "Roof sheathing", roofSheathing))
        let e = a.evidence(evidence, recordedBy: stamp.by, recordedAt: stamp.at)
        return try a.finish(Record(id: id, values: v, evidence: e))
    }

    public static func change(_ r: Record<RoofingValues>) -> VisitChange { .upsertRoofing(r) }
}
