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
    /// D-PG-9: what it holds up, and (beams, girders, headers) what each end bears on. Kept in plangen_fields.json.
    public var use: MemberUse? = nil
    public var startEnd: EndChoice = .notSet
    public var endEnd: EndChoice = .notSet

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
    /// Steel bars in the existing footing: only what was seen or what a record shows.
    public var footingBars = FieldInput<FootingBars>()
    /// Concrete strength in psi, only from a record. Starts as "no record": the usual case.
    public var concreteStrengthPsi = FieldInput<Double>.cantCheck(FoundationForm.noConcreteRecord)
    /// The record the strength came from, in words. Required with a strength.
    public var concreteStrengthSource = ""
    /// From the grade stamp on the sill plate.
    public var sillSpecies = FieldInput<SillSpecies>()
    /// Cripple wall: the short stud wall between the foundation and the first floor. 0 = none.
    public var crippleWallHeightIn = FieldInput<Double>()
    /// Outside ground above the crawl-space ground (0 = level).
    public var exteriorGradeAboveCrawlIn = FieldInput<Double>()
    public var slabMoistureBarrierVisible = FieldInput<Bool>()
    /// The job asks about the slab moisture barrier (garage conversions, item GC-6). When false and the field is
    /// left untouched, nothing is recorded for it.
    public var asksMoistureBarrier = false
    public var evidence: EvidenceInput

    public static let belowGrade = "Footing is below grade, not dug out"
    public static let noConcreteRecord = "No record of the concrete strength on site"
    public static let noSillStamp = "No grade stamp visible"
    public static let barsNotVisible = "Bars not visible, no record"
    public static let cantTellBarrier = "Can't tell: slab edge not exposed"
    public static let outsideLower = "Outside ground is lower than the crawl-space ground"
    public static let noCrawlSpace = "No crawl space"
    /// How the reasons that `setType` fills in start and end (so a later pick of the type can take them back).
    static let noSlabPrefix = "No slab: "
    static let noCrawlSpaceSuffix = ": no crawl space"
    /// The checklist item that asks about the slab moisture barrier.
    public static let moistureBarrierItem = "GC-6"
    public static let help = [
        "footing_bars": "Footing bars: the steel bars inside the footing. \"#4\" is a bar half an inch across. "
            + "Pick only what you saw or what a record shows.",
        "concrete_strength_psi": "Concrete strength: only from a record (old drawings, a test report). Never a guess.",
        "sill_species": "Read the grade stamp on the sill plate and take a photo of it. DF-L is Douglas Fir-Larch.",
        "cripple_wall_height_in": "Cripple wall: the short wood stud wall between the foundation and the first "
            + "floor. Enter 0 if there is none.",
        "exterior_grade_above_crawl_in": "How much higher the ground outside is than the ground inside the crawl "
            + "space. Enter 0 if they are level.",
        "slab_moisture_barrier_visible": "Moisture barrier: a plastic sheet under the slab that keeps ground damp "
            + "out. Look at an exposed slab edge or a crack.",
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
        footingBars = .from(v.footingBars, field: "footing_bars", evidence: e)
        concreteStrengthPsi = .from(v.concreteStrengthPsi, field: "concrete_strength_psi", evidence: e)
        if v.concreteStrengthPsi == nil && !concreteStrengthPsi.cantCheck {
            // A record from before this field existed: start it the way a new form does.
            concreteStrengthPsi = .cantCheck(Self.noConcreteRecord)
        }
        concreteStrengthSource = v.concreteStrengthSource ?? ""
        sillSpecies = .from(v.sillSpecies, field: "sill_species", evidence: e)
        crippleWallHeightIn = .from(v.crippleWallHeightIn, field: "cripple_wall_height_in", evidence: e)
        exteriorGradeAboveCrawlIn = .from(v.exteriorGradeAboveCrawlIn, field: "exterior_grade_above_crawl_in", evidence: e)
        slabMoistureBarrierVisible = .from(v.slabMoistureBarrierVisible, field: "slab_moisture_barrier_visible", evidence: e)
        evidence = EvidenceInput(e)
    }

    /// Ask about the slab moisture barrier when this visit's checklist has the item for it.
    public mutating func askForJob(_ d: VisitDraft) {
        asksMoistureBarrier = d.checklist.contains { $0.id == Self.moistureBarrierItem }
    }

    /// The same form, asking what this visit's job asks.
    public func askingForJob(_ d: VisitDraft) -> FoundationForm { var f = self; f.askForJob(d); return f }

    /// Show the moisture barrier row: the job asks for it, or the record already says something about it.
    public var showsMoistureBarrier: Bool {
        asksMoistureBarrier || slabMoistureBarrierVisible.value != nil || slabMoistureBarrierVisible.cantCheck
    }

    /// The checklist items a foundation record answers in this visit.
    public static func itemIDs(in d: VisitDraft) -> [String] {
        ["FN-1", "FN-2", "FN-3"] + (d.checklist.contains { $0.id == moistureBarrierItem } ? [moistureBarrierItem] : [])
    }

    /// Pick the type and pre-close the fields that don't exist for it (the engineer can change them).
    public mutating func setType(_ t: FoundationType) {
        type = FieldInput(t, method: type.method)
        // Reasons an earlier pick of the type filled in are taken back first, so a slab on grade is not left with
        // "No slab: crawl space". A reason the engineer gave is kept.
        func reopen<T>(_ f: inout FieldInput<T>) {
            if f.cantCheck, f.reason.hasPrefix(Self.noSlabPrefix) || f.reason.hasSuffix(Self.noCrawlSpaceSuffix) {
                f = FieldInput(method: f.method)
            }
        }
        reopen(&crawlSpaceHeightIn); reopen(&crippleWallHeightIn); reopen(&exteriorGradeAboveCrawlIn)
        reopen(&slabThicknessIn); reopen(&slabMoistureBarrierVisible)
        switch t {
        case .slabOnGrade:
            noCrawlSpace("Slab on grade" + Self.noCrawlSpaceSuffix)
        case .crawlspace, .pierAndBeam:
            if slabThicknessIn.value == nil { slabThicknessIn = .cantCheck(Self.noSlabPrefix + t.label.lowercased()) }
            if asksMoistureBarrier, slabMoistureBarrierVisible.value == nil {
                slabMoistureBarrierVisible = .cantCheck(Self.noSlabPrefix + t.label.lowercased())
            }
        case .basement:
            noCrawlSpace("Basement" + Self.noCrawlSpaceSuffix)
        case .other: break
        }
    }

    /// Close the crawl-space fields that have no value yet with this reason.
    private mutating func noCrawlSpace(_ reason: String) {
        if crawlSpaceHeightIn.value == nil { crawlSpaceHeightIn = .cantCheck(reason) }
        if crippleWallHeightIn.value == nil { crippleWallHeightIn = .cantCheck(reason) }
        if exteriorGradeAboveCrawlIn.value == nil { exteriorGradeAboveCrawlIn = .cantCheck(reason) }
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
        v.footingBars = a.take("footing_bars", "Footing bars", footingBars)
        v.concreteStrengthPsi = a.take("concrete_strength_psi", "Concrete strength", concreteStrengthPsi,
                                       check: Checks.positive)
        if v.concreteStrengthPsi != nil {
            // Only ever copied from a record, and the record is named.
            v.concreteStrengthSource = a.require("concrete_strength_source", "Record the strength came from",
                                                 concreteStrengthSource, minLength: 3)
        }
        v.sillSpecies = a.take("sill_species", "Sill plate species", sillSpecies)
        v.crippleWallHeightIn = a.take("cripple_wall_height_in", "Cripple wall height", crippleWallHeightIn,
                                       check: Checks.notNegative)
        v.exteriorGradeAboveCrawlIn = a.take("exterior_grade_above_crawl_in", "Outside ground above the crawl space",
                                             exteriorGradeAboveCrawlIn, check: Checks.notNegative)
        v.slabMoistureBarrierVisible = a.takeIfAsked(asksMoistureBarrier, "slab_moisture_barrier_visible",
                                                     "Slab moisture barrier", slabMoistureBarrierVisible)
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
    /// Steel bars inside the masonry.
    public var reinforced = FieldInput<Bool>()
    /// Tied to the roof or floor framing with steel straps.
    public var anchored = FieldInput<Bool>()
    public var position = FieldInput<ChimneyPosition>()
    /// How many storeys it passes.
    public var stories = FieldInput<Int>()
    public var footingWidthIn = FieldInput<Double>()
    public var footingLengthIn = FieldInput<Double>()
    public var footingDepthIn = FieldInput<Double>()
    /// What it serves: a `ChimneyServes` word from the pick list (older visits: free words). PlangenForms.swift.
    public var serves = FieldInput<String>()
    /// Does the planned work touch it?
    public var affectedByWork = FieldInput<Bool>()
    public var evidence: EvidenceInput
    /// D-PG-9: where it is on the plan of `planBuildingID` (tapped by the engineer). Kept in plangen_fields.json.
    public var planPoint: PlanPoint? = nil
    public var planBuildingID: String? = nil

    public static let footingHidden = "Footing is below grade, not visible"
    public static let reinforcingHidden = "Can't see inside the masonry, no record"
    public static let noAtticAccess = "No attic access"
    public static let help = [
        "reinforced": "Reinforced: steel bars inside the masonry. Usually only known from records or a broken spot.",
        "anchored": "Anchored: steel straps tying the chimney to the roof or floor framing. Look in the attic.",
        "position": "On an outside wall, or inside the house.",
        "stories": "How many floors the chimney passes on its way up.",
        "footing_width_in": "Footing: the concrete pad under the chimney. Only if you can see it.",
        "serves": "What it serves: pick one. Anything more goes in the note.",
        "affected_by_work": "Yes if the planned work removes, cuts, covers or builds against it.",
    ]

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
        reinforced = .from(v.reinforced, field: "reinforced", evidence: e)
        anchored = .from(v.anchored, field: "anchored", evidence: e)
        position = .from(v.position, field: "position", evidence: e)
        stories = .from(v.stories, field: "stories", evidence: e)
        footingWidthIn = .from(v.footingWidthIn, field: "footing_width_in", evidence: e)
        footingLengthIn = .from(v.footingLengthIn, field: "footing_length_in", evidence: e)
        footingDepthIn = .from(v.footingDepthIn, field: "footing_depth_in", evidence: e)
        serves = .from(v.serves, field: "serves", evidence: e)
        affectedByWork = .from(v.affectedByWork, field: "affected_by_work", evidence: e)
        wallID = v.wallID; evidence = EvidenceInput(e)
    }

    public func newID(in d: VisitDraft) -> String { Identifiers.next(prefix: .chimney, existing: Array(d.allElementIDs)) }

    public func build(id: String, stamp: Stamp) throws -> Record<ChimneyValues> {
        var a = RecordAssembler()
        var v = ChimneyValues(material: a.take("material", "Material", material),
                              planWidthFt: a.take("plan_width_ft", "Width in plan", planWidthFt, check: Checks.positive),
                              planDepthFt: a.take("plan_depth_ft", "Depth in plan", planDepthFt, check: Checks.positive),
                              heightAboveRoofFt: a.take("height_above_roof_ft", "Height above roof", heightAboveRoofFt,
                                                        check: Checks.notNegative),
                              condition: a.take("condition", "Condition", condition), wallID: wallID)
        v.reinforced = a.take("reinforced", "Reinforced", reinforced)
        v.anchored = a.take("anchored", "Anchored", anchored)
        v.position = a.take("position", "Position", position)
        v.stories = a.take("stories", "Storeys", stories, check: Checks.atLeastOne)
        v.footingWidthIn = a.take("footing_width_in", "Footing width", footingWidthIn, check: Checks.positive)
        v.footingLengthIn = a.take("footing_length_in", "Footing length", footingLengthIn, check: Checks.positive)
        v.footingDepthIn = a.take("footing_depth_in", "Footing depth", footingDepthIn, check: Checks.positive)
        v.serves = a.take("serves", "What it serves", serves, check: Checks.text)
        v.affectedByWork = a.take("affected_by_work", "Touched by the work", affectedByWork)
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
    public static let sheathingHelp = "Roof sheathing: the panels or boards the roofing is nailed to, seen from the "
        + "attic. OSB is a panel of pressed wood chips. Skip boards have gaps between them."
    public static let sheathingReasons = ["No attic access", "Can't see the roof sheathing"]

    /// The roof sheathing choices to offer. "Can't tell" is offered only when an older record already holds it;
    /// otherwise the engineer taps "Can't check" and gives a reason.
    public var sheathingChoices: [RoofSheathing] {
        RoofSheathing.formChoices + (roofSheathing.value == .unknown ? [.unknown] : [])
    }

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

extension PostSupportKind {
    public var label: String {
        switch self {
        case .slab: return "Floor slab"
        case .footing: return "Footing"
        case .girder: return "Girder"
        }
    }

    public var help: String {
        switch self {
        case .slab: return "The concrete floor slab, with no thicker pad under this spot."
        case .footing: return "A concrete pad or strip made to carry load."
        case .girder: return "A main beam under the floor."
        }
    }
}

/// What exists today at a place where the scope puts a new post (under a removed bearing wall). It records the
/// existing condition only, never the new post.
public struct PostSupportForm: RecordForm, Equatable {
    public typealias Values = PostSupportValues
    public var original: Record<PostSupportValues>?
    /// Where the spot is, in words ("North end of the kitchen wall").
    public var location: String
    /// The wall being removed that this spot belongs to, if picked.
    public var wallID: String?
    public var supportKind: FieldInput<PostSupportKind>
    public var footingWidthIn: FieldInput<Double>
    public var footingLengthIn: FieldInput<Double>
    public var footingDepthIn: FieldInput<Double>
    public var evidence: EvidenceInput

    public static let itemID = "REM-4"
    public static let help = "For each place the plans put a new post: what is under that spot today? "
        + "Record what exists now, not the new post."
    public static let cantSee = "Covered by the floor finish, can't see"
    public static let footingHidden = "Footing is below grade, not visible"
    static let notAFootingPrefix = "Not a footing: "

    public init(wallID: String? = nil) {
        location = ""; self.wallID = wallID; supportKind = FieldInput()
        footingWidthIn = FieldInput(); footingLengthIn = FieldInput(); footingDepthIn = FieldInput()
        evidence = EvidenceInput(method: .seen)
    }

    public init(editing r: Record<PostSupportValues>) {
        original = r; let v = r.values, e = r.evidence
        location = v.location; wallID = v.wallID
        supportKind = .from(v.supportKind, field: "support_kind", evidence: e)
        footingWidthIn = .from(v.footingWidthIn, field: "footing_width_in", evidence: e)
        footingLengthIn = .from(v.footingLengthIn, field: "footing_length_in", evidence: e)
        footingDepthIn = .from(v.footingDepthIn, field: "footing_depth_in", evidence: e)
        evidence = EvidenceInput(e)
    }

    /// Pick what is there. A slab or a girder has no footing size, so those three fields are closed with that
    /// reason; picking "footing" opens them again.
    public mutating func setKind(_ k: PostSupportKind) {
        supportKind = FieldInput(k, method: supportKind.method)
        let reason = Self.notAFootingPrefix + k.label.lowercased()
        func adjust(_ f: inout FieldInput<Double>) {
            if k == .footing {
                if f.cantCheck && f.reason.hasPrefix(Self.notAFootingPrefix) { f = FieldInput() }
            } else if f.value == nil, !f.cantCheck || f.reason.hasPrefix(Self.notAFootingPrefix) {
                // A reason the engineer gave (e.g. "below grade") is kept.
                f = .cantCheck(reason)
            }
        }
        adjust(&footingWidthIn); adjust(&footingLengthIn); adjust(&footingDepthIn)
    }

    /// Show the three footing size rows: only while the answer is "Footing". `build` saves a size only then.
    public var showsFootingSize: Bool { supportKind.value == .footing && !supportKind.cantCheck }

    public func newID(in d: VisitDraft) -> String { Identifiers.next(prefix: .postSupport, existing: Array(d.allElementIDs)) }

    public func build(id: String, stamp: Stamp) throws -> Record<PostSupportValues> {
        var a = RecordAssembler()
        let loc = a.require("location", "Where", location, minLength: 2)
        // What is there can't be seen: then no footing size can be seen either. The sizes left empty take the same
        // reason (their rows are only on screen for a footing).
        // A size typed while "Footing" was picked is not on screen any more once the answer is a slab, a girder or
        // "can't check": it is not saved either (the form keeps it, so picking "Footing" again shows it).
        func size(_ f: FieldInput<Double>) -> FieldInput<Double> {
            if supportKind.cantCheck { return f.cantCheck ? f : .cantCheck(supportKind.reason) }
            if let k = supportKind.value, k != .footing, f.value != nil {
                return .cantCheck(Self.notAFootingPrefix + k.label.lowercased())
            }
            return f
        }
        let v = PostSupportValues(location: loc, wallID: wallID,
                                  supportKind: a.take("support_kind", "What is under it", supportKind),
                                  footingWidthIn: a.take("footing_width_in", "Footing width", size(footingWidthIn),
                                                         check: Checks.positive),
                                  footingLengthIn: a.take("footing_length_in", "Footing length", size(footingLengthIn),
                                                          check: Checks.positive),
                                  footingDepthIn: a.take("footing_depth_in", "Footing depth", size(footingDepthIn),
                                                         check: Checks.positive))
        let e = a.evidence(evidence, recordedBy: stamp.by, recordedAt: stamp.at)
        return try a.finish(Record(id: id, values: v, evidence: e))
    }

    public static func change(_ r: Record<PostSupportValues>) -> VisitChange { .upsertPostSupport(r) }
}
