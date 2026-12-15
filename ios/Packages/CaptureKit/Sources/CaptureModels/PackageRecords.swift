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
    case brick, block, stone, metalFlue = "metal_flue", other
}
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
public enum JobType: String, Codable, CaseIterable, Sendable {
    case adu, garageConversion = "garage_conversion", addition, remodel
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
    public static let valueFields = ["north_angle_deg"]
    public var name: String
    /// Where the origin is, in words.
    public var origin: String
    public var xAxis: String
    public var yAxis: String
    /// Angle from the plan's x axis to true north, counter-clockwise.
    @Nullable public var northAngleDeg: Double?
    public var floorIDs: [FloorID]
    public var tapeCheckIDs: [String]
    public init(name: String, origin: String, xAxis: String, yAxis: String, northAngleDeg: Double?,
                floorIDs: [FloorID], tapeCheckIDs: [String]) {
        self.name = name; self.origin = origin; self.xAxis = xAxis; self.yAxis = yAxis
        self.northAngleDeg = northAngleDeg; self.floorIDs = floorIDs; self.tapeCheckIDs = tapeCheckIDs
    }
    enum CodingKeys: String, CodingKey {
        case name, origin, xAxis = "x_axis", yAxis = "y_axis", northAngleDeg = "north_angle_deg"
        case floorIDs = "floor_ids", tapeCheckIDs = "tape_check_ids"
    }
}

/// Floors are keyed by their floor name, so their `id` is a FloorID; same evidence fields as other records.
public struct FloorValues: RecordValues {
    public static let valueFields = ["level_ft", "ceiling_height_ft", "floor_depth_in", "roof_slope_in_per_ft"]
    public var buildingID: String
    @Nullable public var levelFt: Double?
    @Nullable public var ceilingHeightFt: Double?
    @Nullable public var floorDepthIn: Double?
    @Nullable public var roofSlopeInPerFt: Double?
    public init(buildingID: String, levelFt: Double?, ceilingHeightFt: Double?, floorDepthIn: Double?,
                roofSlopeInPerFt: Double?) {
        self.buildingID = buildingID; self.levelFt = levelFt; self.ceilingHeightFt = ceilingHeightFt
        self.floorDepthIn = floorDepthIn; self.roofSlopeInPerFt = roofSlopeInPerFt
    }
    enum CodingKeys: String, CodingKey {
        case buildingID = "building_id", levelFt = "level_ft", ceilingHeightFt = "ceiling_height_ft"
        case floorDepthIn = "floor_depth_in", roofSlopeInPerFt = "roof_slope_in_per_ft"
    }
}

/// A wall type: thickness measured once, at an opening, then applied to every wall of the type.
public struct WallTypeValues: RecordValues {
    public static let valueFields = ["thickness_in", "includes_finishes", "stud_width_in", "stud_depth_in"]
    @Nullable public var thicknessIn: Double?
    @Nullable public var includesFinishes: Bool?
    public var measuredAtWallID: String
    @Nullable public var measuredAtOpeningID: String?
    @Nullable public var studWidthIn: Double?
    @Nullable public var studDepthIn: Double?
    public init(thicknessIn: Double?, includesFinishes: Bool?, measuredAtWallID: String, measuredAtOpeningID: String?,
                studWidthIn: Double?, studDepthIn: Double?) {
        self.thicknessIn = thicknessIn; self.includesFinishes = includesFinishes
        self.measuredAtWallID = measuredAtWallID; self.measuredAtOpeningID = measuredAtOpeningID
        self.studWidthIn = studWidthIn; self.studDepthIn = studDepthIn
    }
    enum CodingKeys: String, CodingKey {
        case thicknessIn = "thickness_in", includesFinishes = "includes_finishes"
        case measuredAtWallID = "measured_at_wall_id", measuredAtOpeningID = "measured_at_opening_id"
        case studWidthIn = "stud_width_in", studDepthIn = "stud_depth_in"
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
    @Nullable public var material: ChimneyMaterial?
    @Nullable public var planWidthFt: Double?
    @Nullable public var planDepthFt: Double?
    @Nullable public var heightAboveRoofFt: Double?
    @Nullable public var condition: Condition?
    @Nullable public var wallID: String?
    public init(material: ChimneyMaterial?, planWidthFt: Double?, planDepthFt: Double?, heightAboveRoofFt: Double?,
                condition: Condition?, wallID: String?) {
        self.material = material; self.planWidthFt = planWidthFt; self.planDepthFt = planDepthFt
        self.heightAboveRoofFt = heightAboveRoofFt; self.condition = condition; self.wallID = wallID
    }
    enum CodingKeys: String, CodingKey {
        case material, planWidthFt = "plan_width_ft", planDepthFt = "plan_depth_ft"
        case heightAboveRoofFt = "height_above_roof_ft", condition, wallID = "wall_id"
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
    public init(projectNumber: String, visitID: String, members: [Record<MemberValues>] = [],
                foundations: [Record<FoundationValues>] = [], sheathing: [Record<SheathingValues>] = [],
                hardware: [Record<HardwareValues>] = [], chimneys: [Record<ChimneyValues>] = [],
                roofing: [Record<RoofingValues>] = []) {
        self.projectNumber = projectNumber; self.visitID = visitID; self.members = members
        self.foundations = foundations; self.sheathing = sheathing; self.hardware = hardware
        self.chimneys = chimneys; self.roofing = roofing
    }
    enum CodingKeys: String, CodingKey {
        case formatVersion = "format_version", projectNumber = "project_number", visitID = "visit_id"
        case members, foundations, sheathing, hardware, chimneys, roofing
    }
}

// MARK: site.json

public struct GroundSlopeValues: RecordValues {
    public static let valueFields = ["direction", "drop_ft", "over_distance_ft"]
    public var buildingID: String
    public var nearWallID: String
    /// The downhill way.
    @Nullable public var direction: Direction?
    @Nullable public var dropFt: Double?
    @Nullable public var overDistanceFt: Double?
    public init(buildingID: String, nearWallID: String, direction: Direction?, dropFt: Double?, overDistanceFt: Double?) {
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
    public var side: PropertyLineSide
    public var fromWallID: String
    @Nullable public var distanceFt: Double?
    /// A fence is not always the property line, so how the line was found is required.
    public var identifiedBy: LineIdentifiedBy
    @Nullable public var identifiedNote: String?
    public init(side: PropertyLineSide, fromWallID: String, distanceFt: Double?, identifiedBy: LineIdentifiedBy,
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
    public var kind: String
    public var description: String
    public var fromWallID: String
    @Nullable public var distanceFt: Double?
    public init(kind: String, description: String, fromWallID: String, distanceFt: Double?) {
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
