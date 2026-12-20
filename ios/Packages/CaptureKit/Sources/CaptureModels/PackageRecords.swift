import Foundation

// Value types for every record in package format 0.1. JSON names match contracts/package-schema/v0.1 exactly.
// A test decodes the sample package with these types and checks they write the same JSON back.

public enum FloorID: String, Codable, CaseIterable, Sendable { case basement, first, second, third, attic }
public enum WallSide: String, Codable, Sendable { case exterior, interior }
/// Only what exists today. Never "new": plan gen takes new walls from the architect's plans.
public enum WallStatus: String, Codable, Sendable { case existing, toBeRemoved = "to_be_removed" }
public enum OpeningKind: String, Codable, Sendable { case door, window, opening }
public enum MemberType: String, Codable, CaseIterable, Sendable {
    case joist, ceilingJoist = "ceiling_joist", rafter, beam, header, girder, post, stud
}
public enum Condition: String, Codable, CaseIterable, Sendable { case good, fair, poor, damaged }
public enum FoundationType: String, Codable, CaseIterable, Sendable {
    case slabOnGrade = "slab_on_grade", crawlspace, basement, pierAndBeam = "pier_and_beam", other
}
public enum SheathingMaterial: String, Codable, CaseIterable, Sendable {
    case none, diagonalBoards = "diagonal_boards", horizontalBoards = "horizontal_boards", plywood, osb
    case letInBrace = "let_in_brace", other
}
public enum HardwareKind: String, Codable, CaseIterable, Sendable { case holddown, strap, tie, other }
public enum ChimneyMaterial: String, Codable, CaseIterable, Sendable {
    case brick, block, stone, concrete, metalFlue = "metal_flue", other
}

// Round 3 (D-CL-1). "Unknown", "can't see", "can't tell" and "no stamp visible" are never enum words: they are null
// with a reason.

/// What covers the outside walls. Brittle finishes crack when a wall moves; flexible ones bend.
public enum ExteriorWallFinish: String, Codable, CaseIterable, Sendable {
    case stucco, brittleOther = "brittle_other", flexible
}
/// Steel bars in an existing footing. "#4" is a bar half an inch across.
public enum FootingBars: String, Codable, CaseIterable, Sendable {
    case none, oneNo4TopAndBottom = "one_no4_top_and_bottom", twoNo4TopAndBottom = "two_no4_top_and_bottom"
}
/// Wood species of the sill plate, read from its grade stamp. DF-L = Douglas Fir-Larch.
public enum SillSpecies: String, Codable, CaseIterable, Sendable { case dfL = "df_l", hemFir = "hem_fir", other }
public enum ChimneyPosition: String, Codable, CaseIterable, Sendable { case exteriorWall = "exterior_wall", interior }
/// What is under a spot today.
public enum PostSupportKind: String, Codable, CaseIterable, Sendable { case slab, footing, girder }
public enum RoofingMaterial: String, Codable, CaseIterable, Sendable {
    case asphaltShingle = "asphalt_shingle", tileClay = "tile_clay", tileConcrete = "tile_concrete", metal
    case woodShake = "wood_shake", builtUp = "built_up", other
}
public enum RoofSheathing: String, Codable, CaseIterable, Sendable {
    case skipBoards = "skip_boards", plywood, osb, boards, unknown
}
public enum PropertyLineSide: String, Codable, CaseIterable, Sendable { case front, rear, left, right }
public enum LineIdentifiedBy: String, Codable, CaseIterable, Sendable {
    case surveyMarker = "survey_marker", fence, owner, plans, other
}
public enum UtilityKind: String, Codable, CaseIterable, Sendable {
    case electricalPanel = "electrical_panel", waterHeater = "water_heater", gasMeter = "gas_meter"
}
public enum MeasurementKind: String, Codable, CaseIterable, Sendable {
    case tapeCheck = "tape_check", span, height, opening, other
}
/// The kind of project. `allCases` is the order of the job-type picker: Hub's types first, in Hub's order, then
/// Garage Conversion, which Hub never sends but the engineer can pick (D-JT-1). New cases are additive (D-JT-2): a
/// package with one of the first four job types reads as before.
public enum JobType: String, Codable, CaseIterable, Sendable {
    case adu, addition, remodel
    case additionRemodel = "addition_remodel", lbwr
    case deckPatioPorch = "deck_patio_porch", retainingWall = "retaining_wall", legalization
    case garageConversion = "garage_conversion"
}

public struct RemovalSource: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable { case scopeText = "scope_text", planSheet = "plan_sheet" }
    public var kind: Kind
    /// The scope sentence or the plan sheet and keynote, e.g. "A2.1 demolition plan, keynote 3".
    public var ref: String
    public init(kind: Kind, ref: String) { self.kind = kind; self.ref = ref }
}

// MARK: floorplan.json

public struct BuildingValues: RecordValues {
    public static let valueFields = ["north_angle_deg", "exterior_wall_finish"]
    public static let optionalValueFields = ["exterior_wall_finish"]
    public var name: String
    /// Where the origin is, in words.
    public var origin: String
    public var xAxis: String
    public var yAxis: String
    /// Angle from the plan's x axis to true north, counter-clockwise.
    @Nullable public var northAngleDeg: Double?
    public var floorIDs: [FloorID]
    public var tapeCheckIDs: [String]
    /// What covers most of the outside walls.
    @OptionalValue public var exteriorWallFinish: ExteriorWallFinish?
    public init(name: String, origin: String, xAxis: String, yAxis: String, northAngleDeg: Double?,
                floorIDs: [FloorID], tapeCheckIDs: [String], exteriorWallFinish: ExteriorWallFinish? = nil) {
        self.name = name; self.origin = origin; self.xAxis = xAxis; self.yAxis = yAxis
        self.northAngleDeg = northAngleDeg; self.floorIDs = floorIDs; self.tapeCheckIDs = tapeCheckIDs
        self.exteriorWallFinish = exteriorWallFinish
    }
    enum CodingKeys: String, CodingKey {
        case name, origin, xAxis = "x_axis", yAxis = "y_axis", northAngleDeg = "north_angle_deg"
        case floorIDs = "floor_ids", tapeCheckIDs = "tape_check_ids", exteriorWallFinish = "exterior_wall_finish"
    }
}

/// Floors are keyed by their floor name, so their `id` is a FloorID; same evidence fields as other records.
public struct FloorValues: RecordValues {
    public static let valueFields = ["level_ft", "ceiling_height_ft", "floor_depth_in", "roof_slope_in_per_ft",
                                     "plate_height_ft", "attic_clear_height_ft"]
    public static let optionalValueFields = ["plate_height_ft", "attic_clear_height_ft"]
    public var buildingID: String
    @Nullable public var levelFt: Double?
    @Nullable public var ceilingHeightFt: Double?
    @Nullable public var floorDepthIn: Double?
    @Nullable public var roofSlopeInPerFt: Double?
    /// Top of the wall's top plate above this floor. Not the same as a room's ceiling height.
    @OptionalValue public var plateHeightFt: Double?
    /// Clear height from the top of the ceiling joists above this floor to the underside of the roof framing.
    @OptionalValue public var atticClearHeightFt: Double?
    public init(buildingID: String, levelFt: Double?, ceilingHeightFt: Double?, floorDepthIn: Double?,
                roofSlopeInPerFt: Double?, plateHeightFt: Double? = nil, atticClearHeightFt: Double? = nil) {
        self.buildingID = buildingID; self.levelFt = levelFt; self.ceilingHeightFt = ceilingHeightFt
        self.floorDepthIn = floorDepthIn; self.roofSlopeInPerFt = roofSlopeInPerFt
        self.plateHeightFt = plateHeightFt; self.atticClearHeightFt = atticClearHeightFt
    }
    enum CodingKeys: String, CodingKey {
        case buildingID = "building_id", levelFt = "level_ft", ceilingHeightFt = "ceiling_height_ft"
        case floorDepthIn = "floor_depth_in", roofSlopeInPerFt = "roof_slope_in_per_ft"
        case plateHeightFt = "plate_height_ft", atticClearHeightFt = "attic_clear_height_ft"
    }
}

/// A wall type: thickness measured once, at an opening, then applied to every wall of the type.
public struct WallTypeValues: RecordValues {
    public static let valueFields = ["thickness_in", "includes_finishes", "stud_width_in", "stud_depth_in",
                                     "stud_spacing_in"]
    public static let optionalValueFields = ["stud_spacing_in"]
    @Nullable public var thicknessIn: Double?
    @Nullable public var includesFinishes: Bool?
    public var measuredAtWallID: String
    @Nullable public var measuredAtOpeningID: String?
    @Nullable public var studWidthIn: Double?
    @Nullable public var studDepthIn: Double?
    /// Center of one stud to the center of the next (usually 16 or 24).
    @OptionalValue public var studSpacingIn: Double?
    public init(thicknessIn: Double?, includesFinishes: Bool?, measuredAtWallID: String, measuredAtOpeningID: String?,
                studWidthIn: Double?, studDepthIn: Double?, studSpacingIn: Double? = nil) {
        self.thicknessIn = thicknessIn; self.includesFinishes = includesFinishes
        self.measuredAtWallID = measuredAtWallID; self.measuredAtOpeningID = measuredAtOpeningID
        self.studWidthIn = studWidthIn; self.studDepthIn = studDepthIn; self.studSpacingIn = studSpacingIn
    }
    enum CodingKeys: String, CodingKey {
        case thicknessIn = "thickness_in", includesFinishes = "includes_finishes"
        case measuredAtWallID = "measured_at_wall_id", measuredAtOpeningID = "measured_at_opening_id"
        case studWidthIn = "stud_width_in", studDepthIn = "stud_depth_in", studSpacingIn = "stud_spacing_in"
    }
}

public struct WallValues: RecordValues {
    public static let valueFields = ["wall_type_id", "thickness_in", "height_ft", "bearing"]
    public var buildingID: String
    public var floorID: FloorID
    public var start: PlanPoint
    public var end: PlanPoint
    @Nullable public var wallTypeID: String?
    @Nullable public var thicknessIn: Double?
    @Nullable public var heightFt: Double?
    public var side: WallSide
    public var status: WallStatus
    @Nullable public var removalSource: RemovalSource?
    /// true/false only if confirmed on site; otherwise null with a reason.
    @Nullable public var bearing: Bool?
    public init(buildingID: String, floorID: FloorID, start: PlanPoint, end: PlanPoint, wallTypeID: String?,
                thicknessIn: Double?, heightFt: Double?, side: WallSide, status: WallStatus = .existing,
                removalSource: RemovalSource? = nil, bearing: Bool? = nil) {
        self.buildingID = buildingID; self.floorID = floorID; self.start = start; self.end = end
        self.wallTypeID = wallTypeID; self.thicknessIn = thicknessIn; self.heightFt = heightFt; self.side = side
        self.status = status; self.removalSource = removalSource; self.bearing = bearing
    }
    enum CodingKeys: String, CodingKey {
        case buildingID = "building_id", floorID = "floor_id", start, end, wallTypeID = "wall_type_id"
        case thicknessIn = "thickness_in", heightFt = "height_ft", side, status, removalSource = "removal_source"
        case bearing
    }
    public var lengthFt: Double { hypot(end.xFt - start.xFt, end.yFt - start.yFt) }
}

public struct OpeningValues: RecordValues {
    public static let valueFields = ["offset_ft", "width_ft", "height_ft", "sill_height_ft"]
    public var kind: OpeningKind
    public var wallID: String
    /// From the wall's start point to the opening's near edge.
    @Nullable public var offsetFt: Double?
    @Nullable public var widthFt: Double?
    @Nullable public var heightFt: Double?
    @Nullable public var sillHeightFt: Double?
    public init(kind: OpeningKind, wallID: String, offsetFt: Double?, widthFt: Double?, heightFt: Double?,
                sillHeightFt: Double?) {
        self.kind = kind; self.wallID = wallID; self.offsetFt = offsetFt; self.widthFt = widthFt
        self.heightFt = heightFt; self.sillHeightFt = sillHeightFt
    }
    enum CodingKeys: String, CodingKey {
        case kind, wallID = "wall_id", offsetFt = "offset_ft", widthFt = "width_ft", heightFt = "height_ft"
        case sillHeightFt = "sill_height_ft"
    }
}

public struct RoomValues: RecordValues {
    public static let valueFields = ["ceiling_height_ft"]
    public var name: String
    public var floorID: FloorID
    @Nullable public var scanFile: String?
    public var wallIDs: [String]
    @Nullable public var ceilingHeightFt: Double?
    public init(name: String, floorID: FloorID, scanFile: String?, wallIDs: [String], ceilingHeightFt: Double?) {
        self.name = name; self.floorID = floorID; self.scanFile = scanFile; self.wallIDs = wallIDs
        self.ceilingHeightFt = ceilingHeightFt
    }
    enum CodingKeys: String, CodingKey {
        case name, floorID = "floor_id", scanFile = "scan_file", wallIDs = "wall_ids"
        case ceilingHeightFt = "ceiling_height_ft"
    }
}

public struct FloorplanFile: Codable, Equatable, Sendable {
    public var formatVersion: String = PackageFormat.version
    public var projectNumber: String
    public var visitID: String
    public var buildings: [Record<BuildingValues>]
    public var floors: [Record<FloorValues>]
    public var wallTypes: [Record<WallTypeValues>]
    public var walls: [Record<WallValues>]
    public var openings: [Record<OpeningValues>]
    public var rooms: [Record<RoomValues>]
    public init(projectNumber: String, visitID: String, buildings: [Record<BuildingValues>] = [],
                floors: [Record<FloorValues>] = [], wallTypes: [Record<WallTypeValues>] = [],
                walls: [Record<WallValues>] = [], openings: [Record<OpeningValues>] = [],
                rooms: [Record<RoomValues>] = []) {
        self.projectNumber = projectNumber; self.visitID = visitID; self.buildings = buildings; self.floors = floors
        self.wallTypes = wallTypes; self.walls = walls; self.openings = openings; self.rooms = rooms
    }
    enum CodingKeys: String, CodingKey {
        case formatVersion = "format_version", projectNumber = "project_number", visitID = "visit_id"
        case buildings, floors, wallTypes = "wall_types", walls, openings, rooms
    }
}

// MARK: structure.json

public struct MemberValues: RecordValues {
    public static let valueFields = ["nominal", "width_in", "depth_in", "plies", "spacing_in", "span_ft", "direction",
                                     "species_grade", "condition"]
    public var type: MemberType
    public var floorID: FloorID
    public var location: String
    @Nullable public var roomID: String?
    @Nullable public var nominal: String?
    /// Actual measured sizes (1.5 x 7.25), not only the nominal "2x8".
    @Nullable public var widthIn: Double?
    @Nullable public var depthIn: Double?
    @Nullable public var plies: Int?
    @Nullable public var spacingIn: Double?
    @Nullable public var spanFt: Double?
    @Nullable public var direction: Direction?
    /// Only if stamped.
    @Nullable public var speciesGrade: String?
    @Nullable public var condition: Condition?
    @Nullable public var conditionNote: String?
    public init(type: MemberType, floorID: FloorID, location: String, roomID: String? = nil, nominal: String? = nil,
                widthIn: Double? = nil, depthIn: Double? = nil, plies: Int? = nil, spacingIn: Double? = nil,
                spanFt: Double? = nil, direction: Direction? = nil, speciesGrade: String? = nil,
                condition: Condition? = nil, conditionNote: String? = nil) {
        self.type = type; self.floorID = floorID; self.location = location; self.roomID = roomID
        self.nominal = nominal; self.widthIn = widthIn; self.depthIn = depthIn; self.plies = plies
        self.spacingIn = spacingIn; self.spanFt = spanFt; self.direction = direction
        self.speciesGrade = speciesGrade; self.condition = condition; self.conditionNote = conditionNote
    }
    enum CodingKeys: String, CodingKey {
        case type, floorID = "floor_id", location, roomID = "room_id", nominal, widthIn = "width_in"
        case depthIn = "depth_in", plies, spacingIn = "spacing_in", spanFt = "span_ft", direction
        case speciesGrade = "species_grade", condition, conditionNote = "condition_note"
    }
}

public struct FoundationValues: RecordValues {
    public static let valueFields = ["type", "footing_width_in", "footing_depth_in", "stem_wall_height_in",
                                     "stem_wall_thickness_in", "crawl_space_height_in", "slab_thickness_in",
                                     "sill_plate_width_in", "sill_plate_depth_in", "anchor_bolt_diameter_in",
                                     "anchor_bolt_spacing_in", "anchor_bolt_edge_distance_in"]
        + optionalValueFields
    public static let optionalValueFields = ["footing_bars", "concrete_strength_psi", "sill_species",
                                             "cripple_wall_height_in", "exterior_grade_above_crawl_in",
                                             "slab_moisture_barrier_visible"]
    @Nullable public var type: FoundationType?
    public var location: String
    public var wallIDs: [String]
    @Nullable public var footingWidthIn: Double?
    @Nullable public var footingDepthIn: Double?
    @Nullable public var stemWallHeightIn: Double?
    @Nullable public var stemWallThicknessIn: Double?
    @Nullable public var crawlSpaceHeightIn: Double?
    @Nullable public var slabThicknessIn: Double?
    @Nullable public var sillPlateWidthIn: Double?
    @Nullable public var sillPlateDepthIn: Double?
    @Nullable public var anchorBoltDiameterIn: Double?
    @Nullable public var anchorBoltSpacingIn: Double?
    /// Bolt to the footing edge.
    @Nullable public var anchorBoltEdgeDistanceIn: Double?
    /// Steel bars in the existing footing: only what was seen or what a record shows.
    @OptionalValue public var footingBars: FootingBars?
    /// Only from a record (old drawings, a test report), never a guess. `concreteStrengthSource` names the record.
    @OptionalValue public var concreteStrengthPsi: Double?
    /// The record the concrete strength came from, in words. Not a value field: written only with a strength.
    @OptionalValue public var concreteStrengthSource: String?
    /// From the grade stamp on the sill plate.
    @OptionalValue public var sillSpecies: SillSpecies?
    /// Height of the short stud wall between the foundation and the first floor. 0 = none.
    @OptionalValue public var crippleWallHeightIn: Double?
    /// Outside ground above the crawl-space ground (0 = level). If the outside ground is lower: nil with that reason.
    @OptionalValue public var exteriorGradeAboveCrawlIn: Double?
    @OptionalValue public var slabMoistureBarrierVisible: Bool?
    public init(type: FoundationType?, location: String, wallIDs: [String]) {
        self.type = type; self.location = location; self.wallIDs = wallIDs
    }
    enum CodingKeys: String, CodingKey {
        case type, location, wallIDs = "wall_ids", footingWidthIn = "footing_width_in"
        case footingDepthIn = "footing_depth_in", stemWallHeightIn = "stem_wall_height_in"
        case stemWallThicknessIn = "stem_wall_thickness_in", crawlSpaceHeightIn = "crawl_space_height_in"
        case slabThicknessIn = "slab_thickness_in", sillPlateWidthIn = "sill_plate_width_in"
        case sillPlateDepthIn = "sill_plate_depth_in", anchorBoltDiameterIn = "anchor_bolt_diameter_in"
        case anchorBoltSpacingIn = "anchor_bolt_spacing_in", anchorBoltEdgeDistanceIn = "anchor_bolt_edge_distance_in"
        case footingBars = "footing_bars", concreteStrengthPsi = "concrete_strength_psi"
        case concreteStrengthSource = "concrete_strength_source", sillSpecies = "sill_species"
        case crippleWallHeightIn = "cripple_wall_height_in"
        case exteriorGradeAboveCrawlIn = "exterior_grade_above_crawl_in"
        case slabMoistureBarrierVisible = "slab_moisture_barrier_visible"
    }
}

public struct SheathingValues: RecordValues {
    public static let valueFields = ["material", "thickness_in"]
    public var wallIDs: [String]
    @Nullable public var material: SheathingMaterial?
    @Nullable public var thicknessIn: Double?
    public var seenAt: String
    public init(wallIDs: [String], material: SheathingMaterial?, thicknessIn: Double?, seenAt: String) {
        self.wallIDs = wallIDs; self.material = material; self.thicknessIn = thicknessIn; self.seenAt = seenAt
    }
    enum CodingKeys: String, CodingKey {
        case wallIDs = "wall_ids", material, thicknessIn = "thickness_in", seenAt = "seen_at"
    }
}

public struct HardwareValues: RecordValues {
    public static let valueFields = ["label"]
    public var kind: HardwareKind
    @Nullable public var label: String?
    @Nullable public var wallID: String?
    public var location: String
    public init(kind: HardwareKind, label: String?, wallID: String?, location: String) {
        self.kind = kind; self.label = label; self.wallID = wallID; self.location = location
    }
    enum CodingKeys: String, CodingKey { case kind, label, wallID = "wall_id", location }
}

public struct ChimneyValues: RecordValues {
    public static let valueFields = ["material", "plan_width_ft", "plan_depth_ft", "height_above_roof_ft", "condition"]
        + optionalValueFields
    public static let optionalValueFields = ["reinforced", "anchored", "position", "stories", "footing_width_in",
                                             "footing_length_in", "footing_depth_in", "serves", "affected_by_work"]
    @Nullable public var material: ChimneyMaterial?
    @Nullable public var planWidthFt: Double?
    @Nullable public var planDepthFt: Double?
    @Nullable public var heightAboveRoofFt: Double?
    @Nullable public var condition: Condition?
    @Nullable public var wallID: String?
    /// Steel bars inside the masonry.
    @OptionalValue public var reinforced: Bool?
    /// Tied to the roof or floor framing with steel straps.
    @OptionalValue public var anchored: Bool?
    @OptionalValue public var position: ChimneyPosition?
    /// How many storeys it passes.
    @OptionalValue public var stories: Int?
    @OptionalValue public var footingWidthIn: Double?
    @OptionalValue public var footingLengthIn: Double?
    @OptionalValue public var footingDepthIn: Double?
    /// What it serves, in words ("Fireplace", "Furnace flue", "Not in use").
    @OptionalValue public var serves: String?
    /// Does the planned work touch it?
    @OptionalValue public var affectedByWork: Bool?
    public init(material: ChimneyMaterial?, planWidthFt: Double?, planDepthFt: Double?, heightAboveRoofFt: Double?,
                condition: Condition?, wallID: String?) {
        self.material = material; self.planWidthFt = planWidthFt; self.planDepthFt = planDepthFt
        self.heightAboveRoofFt = heightAboveRoofFt; self.condition = condition; self.wallID = wallID
    }
    enum CodingKeys: String, CodingKey {
        case material, planWidthFt = "plan_width_ft", planDepthFt = "plan_depth_ft"
        case heightAboveRoofFt = "height_above_roof_ft", condition, wallID = "wall_id"
        case reinforced, anchored, position, stories, footingWidthIn = "footing_width_in"
        case footingLengthIn = "footing_length_in", footingDepthIn = "footing_depth_in", serves
        case affectedByWork = "affected_by_work"
    }
}

public struct RoofingValues: RecordValues {
    public static let valueFields = ["material", "layers", "roof_sheathing"]
    public var buildingID: String
    @Nullable public var material: RoofingMaterial?
    @Nullable public var layers: Int?
    @Nullable public var roofSheathing: RoofSheathing?
    public init(buildingID: String, material: RoofingMaterial?, layers: Int?, roofSheathing: RoofSheathing?) {
        self.buildingID = buildingID; self.material = material; self.layers = layers; self.roofSheathing = roofSheathing
    }
    enum CodingKeys: String, CodingKey {
        case buildingID = "building_id", material, layers, roofSheathing = "roof_sheathing"
    }
}

/// What exists TODAY at a place where the scope puts a new post (under a removed bearing wall). Never the new post
/// itself: the package only describes existing conditions.
public struct PostSupportValues: RecordValues {
    public static let valueFields = ["support_kind", "footing_width_in", "footing_length_in", "footing_depth_in"]
    /// Where the spot is, in words.
    public var location: String
    /// The wall being removed that this spot belongs to, if picked.
    @Nullable public var wallID: String?
    @Nullable public var supportKind: PostSupportKind?
    /// Footing size, only when a footing is there and can be seen.
    @Nullable public var footingWidthIn: Double?
    @Nullable public var footingLengthIn: Double?
    @Nullable public var footingDepthIn: Double?
    public init(location: String, wallID: String?, supportKind: PostSupportKind?, footingWidthIn: Double? = nil,
                footingLengthIn: Double? = nil, footingDepthIn: Double? = nil) {
        self.location = location; self.wallID = wallID; self.supportKind = supportKind
        self.footingWidthIn = footingWidthIn; self.footingLengthIn = footingLengthIn
        self.footingDepthIn = footingDepthIn
    }
    enum CodingKeys: String, CodingKey {
        case location, wallID = "wall_id", supportKind = "support_kind", footingWidthIn = "footing_width_in"
        case footingLengthIn = "footing_length_in", footingDepthIn = "footing_depth_in"
    }
}

public struct StructureFile: Codable, Equatable, Sendable {
    public var formatVersion: String = PackageFormat.version
    public var projectNumber: String
    public var visitID: String
    public var members: [Record<MemberValues>]
    public var foundations: [Record<FoundationValues>]
    public var sheathing: [Record<SheathingValues>]
    public var hardware: [Record<HardwareValues>]
    public var chimneys: [Record<ChimneyValues>]
    public var roofing: [Record<RoofingValues>]
    /// Round 3, optional list: left out of the file while empty, so older packages read and write back unchanged.
    public var postSupports: [Record<PostSupportValues>]
    public init(projectNumber: String, visitID: String, members: [Record<MemberValues>] = [],
                foundations: [Record<FoundationValues>] = [], sheathing: [Record<SheathingValues>] = [],
                hardware: [Record<HardwareValues>] = [], chimneys: [Record<ChimneyValues>] = [],
                roofing: [Record<RoofingValues>] = [], postSupports: [Record<PostSupportValues>] = []) {
        self.projectNumber = projectNumber; self.visitID = visitID; self.members = members
        self.foundations = foundations; self.sheathing = sheathing; self.hardware = hardware
        self.chimneys = chimneys; self.roofing = roofing; self.postSupports = postSupports
    }
    enum CodingKeys: String, CodingKey {
        case formatVersion = "format_version", projectNumber = "project_number", visitID = "visit_id"
        case members, foundations, sheathing, hardware, chimneys, roofing, postSupports = "post_supports"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        formatVersion = try c.decode(String.self, forKey: .formatVersion)
        projectNumber = try c.decode(String.self, forKey: .projectNumber)
        visitID = try c.decode(String.self, forKey: .visitID)
        members = try c.decode([Record<MemberValues>].self, forKey: .members)
        foundations = try c.decode([Record<FoundationValues>].self, forKey: .foundations)
        sheathing = try c.decode([Record<SheathingValues>].self, forKey: .sheathing)
        hardware = try c.decode([Record<HardwareValues>].self, forKey: .hardware)
        chimneys = try c.decode([Record<ChimneyValues>].self, forKey: .chimneys)
        roofing = try c.decode([Record<RoofingValues>].self, forKey: .roofing)
        postSupports = try c.decodeIfPresent([Record<PostSupportValues>].self, forKey: .postSupports) ?? []
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(formatVersion, forKey: .formatVersion)
        try c.encode(projectNumber, forKey: .projectNumber)
        try c.encode(visitID, forKey: .visitID)
        try c.encode(members, forKey: .members)
        try c.encode(foundations, forKey: .foundations)
        try c.encode(sheathing, forKey: .sheathing)
        try c.encode(hardware, forKey: .hardware)
        try c.encode(chimneys, forKey: .chimneys)
        try c.encode(roofing, forKey: .roofing)
        if !postSupports.isEmpty { try c.encode(postSupports, forKey: .postSupports) }
    }
}

// MARK: site.json

public struct GroundSlopeValues: RecordValues {
    public static let valueFields = ["direction", "drop_ft", "over_distance_ft"]
    public static let reasonedLinkFields = ["near_wall_id"]
    public var buildingID: String
    /// The scanned wall the slope is next to. Null with a reason when the visit has no room scan.
    @Nullable public var nearWallID: String?
    /// The downhill way.
    @Nullable public var direction: Direction?
    @Nullable public var dropFt: Double?
    @Nullable public var overDistanceFt: Double?
    public init(buildingID: String, nearWallID: String?, direction: Direction?, dropFt: Double?, overDistanceFt: Double?) {
        self.buildingID = buildingID; self.nearWallID = nearWallID; self.direction = direction
        self.dropFt = dropFt; self.overDistanceFt = overDistanceFt
    }
    enum CodingKeys: String, CodingKey {
        case buildingID = "building_id", nearWallID = "near_wall_id", direction, dropFt = "drop_ft"
        case overDistanceFt = "over_distance_ft"
    }
}

public struct PropertyLineValues: RecordValues {
    public static let valueFields = ["distance_ft"]
    public static let reasonedLinkFields = ["from_wall_id"]
    public var side: PropertyLineSide
    /// The scanned wall the distance was taped from. Null with a reason when the visit has no room scan.
    @Nullable public var fromWallID: String?
    @Nullable public var distanceFt: Double?
    /// A fence is not always the property line, so how the line was found is required.
    public var identifiedBy: LineIdentifiedBy
    @Nullable public var identifiedNote: String?
    public init(side: PropertyLineSide, fromWallID: String?, distanceFt: Double?, identifiedBy: LineIdentifiedBy,
                identifiedNote: String?) {
        self.side = side; self.fromWallID = fromWallID; self.distanceFt = distanceFt
        self.identifiedBy = identifiedBy; self.identifiedNote = identifiedNote
    }
    enum CodingKeys: String, CodingKey {
        case side, fromWallID = "from_wall_id", distanceFt = "distance_ft", identifiedBy = "identified_by"
        case identifiedNote = "identified_note"
    }
}

public struct NearbyStructureValues: RecordValues {
    public static let valueFields = ["distance_ft"]
    public static let reasonedLinkFields = ["from_wall_id"]
    public var kind: String
    public var description: String
    /// The scanned wall the distance was taped from. Null with a reason when the visit has no room scan.
    @Nullable public var fromWallID: String?
    @Nullable public var distanceFt: Double?
    public init(kind: String, description: String, fromWallID: String?, distanceFt: Double?) {
        self.kind = kind; self.description = description; self.fromWallID = fromWallID; self.distanceFt = distanceFt
    }
    enum CodingKeys: String, CodingKey {
        case kind, description, fromWallID = "from_wall_id", distanceFt = "distance_ft"
    }
}

public struct UtilityValues: RecordValues {
    public static let valueFields = ["wall_id"]
    public var kind: UtilityKind
    /// The wall the item is on.
    @Nullable public var wallID: String?
    public init(kind: UtilityKind, wallID: String?) { self.kind = kind; self.wallID = wallID }
    enum CodingKeys: String, CodingKey { case kind, wallID = "wall_id" }
}

public struct Yard: Codable, Equatable, Sendable {
    public var photos: [String]
    @Nullable public var note: String?
    public init(photos: [String] = [], note: String? = nil) { self.photos = photos; self.note = note }
}

public struct SiteFile: Codable, Equatable, Sendable {
    public var formatVersion: String = PackageFormat.version
    public var projectNumber: String
    public var visitID: String
    public var groundSlopes: [Record<GroundSlopeValues>]
    public var propertyLines: [Record<PropertyLineValues>]
    public var nearbyStructures: [Record<NearbyStructureValues>]
    public var utilities: [Record<UtilityValues>]
    public var yard: Yard
    public init(projectNumber: String, visitID: String, groundSlopes: [Record<GroundSlopeValues>] = [],
                propertyLines: [Record<PropertyLineValues>] = [],
                nearbyStructures: [Record<NearbyStructureValues>] = [], utilities: [Record<UtilityValues>] = [],
                yard: Yard = Yard()) {
        self.projectNumber = projectNumber; self.visitID = visitID; self.groundSlopes = groundSlopes
        self.propertyLines = propertyLines; self.nearbyStructures = nearbyStructures; self.utilities = utilities
        self.yard = yard
    }
    enum CodingKeys: String, CodingKey {
        case formatVersion = "format_version", projectNumber = "project_number", visitID = "visit_id"
        case groundSlopes = "ground_slopes", propertyLines = "property_lines"
        case nearbyStructures = "nearby_structures", utilities, yard
    }
}

// MARK: measurements.json

public struct MeasurementValues: RecordValues {
    public static let valueFields = ["length_ft", "plan_length_ft"]
    public var kind: MeasurementKind
    @Nullable public var lengthFt: Double?
    public var from: String
    public var to: String
    @Nullable public var wallID: String?
    @Nullable public var buildingID: String?
    public var usedFor: [String]
    /// For a tape check: the same distance on the merged plan.
    @Nullable public var planLengthFt: Double?
    @Nullable public var differenceIn: Double?
    public init(kind: MeasurementKind, lengthFt: Double?, from: String, to: String, wallID: String?,
                buildingID: String?, usedFor: [String], planLengthFt: Double?, differenceIn: Double?) {
        self.kind = kind; self.lengthFt = lengthFt; self.from = from; self.to = to; self.wallID = wallID
        self.buildingID = buildingID; self.usedFor = usedFor; self.planLengthFt = planLengthFt
        self.differenceIn = differenceIn
    }
    enum CodingKeys: String, CodingKey {
        case kind, lengthFt = "length_ft", from, to, wallID = "wall_id", buildingID = "building_id"
        case usedFor = "used_for", planLengthFt = "plan_length_ft", differenceIn = "difference_in"
    }
}

public struct MeasurementsFile: Codable, Equatable, Sendable {
    public var formatVersion: String = PackageFormat.version
    public var projectNumber: String
    public var visitID: String
    public var measurements: [Record<MeasurementValues>]
    public init(projectNumber: String, visitID: String, measurements: [Record<MeasurementValues>] = []) {
        self.projectNumber = projectNumber; self.visitID = visitID; self.measurements = measurements
    }
    enum CodingKeys: String, CodingKey {
        case formatVersion = "format_version", projectNumber = "project_number", visitID = "visit_id", measurements
    }
}
