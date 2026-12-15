import CaptureModels
import Foundation

// What the floor-plan merge needs from one RoomPlan room scan (`CapturedRoom`), as plain Swift values. The iOS app
// converts a CapturedRoom into a ScannedRoom (ios/App/Capture/RoomPlanAdapter.swift); tests build them by hand.
// All lengths in metres. Positions are plan points (see Geometry.swift) in the frame named by `ScannedRoom.frame`.

/// One wall as scanned. RoomPlan walls are flat surfaces with no thickness (R-03): thickness comes from wall types.
public struct ScannedWall: Codable, Equatable, Sendable {
    /// RoomPlan's surface identifier (a UUID string). Used to tie doors and windows to their wall and to keep package
    /// IDs stable when a room is scanned again.
    public var identifier: String
    public var start: Vec2
    public var end: Vec2
    public var heightM: Double

    public init(identifier: String, start: Vec2, end: Vec2, heightM: Double) {
        self.identifier = identifier; self.start = start; self.end = end; self.heightM = heightM
    }

    /// From RoomPlan's surface values: `transform` (4x4, column-major, the wall's centre and axes in world space),
    /// `widthM` (dimensions.x, along the wall) and `heightM` (dimensions.y). nil if the transform is malformed.
    public init?(identifier: String, transform: [Double], widthM: Double, heightM: Double) {
        guard let t = WorldTransform.translation(transform), let ax = WorldTransform.xAxis(transform) else { return nil }
        let centre = WorldTransform.planPoint(x: t.x, z: t.z)
        let along = WorldTransform.planPoint(x: ax.x, z: ax.z).normalized
        guard along.length > 0.5, widthM > 0, heightM >= 0 else { return nil }
        self.init(identifier: identifier, start: centre - along * (widthM / 2), end: centre + along * (widthM / 2),
                  heightM: heightM)
    }

    public var segment: Segment { Segment(start, end) }
}

/// A door, window or open doorway as scanned.
public struct ScannedOpening: Codable, Equatable, Sendable {
    public var identifier: String
    public var kind: OpeningKind
    /// The wall it sits in (RoomPlan iOS 17 `parentIdentifier`). nil: the merge finds the nearest wall.
    public var parentWallIdentifier: String?
    /// Centre of the opening in plan.
    public var centre: Vec2
    public var widthM: Double
    public var heightM: Double
    /// Bottom of the opening above the floor. Doors are always 0 in the package. nil when the floor level is unknown.
    public var bottomAboveFloorM: Double?

    public init(identifier: String, kind: OpeningKind, parentWallIdentifier: String?, centre: Vec2, widthM: Double,
                heightM: Double, bottomAboveFloorM: Double?) {
        self.identifier = identifier; self.kind = kind; self.parentWallIdentifier = parentWallIdentifier
        self.centre = centre; self.widthM = widthM; self.heightM = heightM; self.bottomAboveFloorM = bottomAboveFloorM
    }

    /// From RoomPlan's surface values. `floorLevelM` is the world height (Y) of the room's floor, if known.
    public init?(identifier: String, kind: OpeningKind, parentWallIdentifier: String?, transform: [Double],
                 widthM: Double, heightM: Double, floorLevelM: Double?) {
        guard let t = WorldTransform.translation(transform), widthM > 0, heightM > 0 else { return nil }
        let bottom = floorLevelM.map { max(0, t.y - heightM / 2 - $0) }
        self.init(identifier: identifier, kind: kind, parentWallIdentifier: parentWallIdentifier,
                  centre: WorldTransform.planPoint(x: t.x, z: t.z), widthM: widthM, heightM: heightM,
                  bottomAboveFloorM: bottom)
    }
}

/// One scanned room.
public struct ScannedRoom: Codable, Equatable, Sendable {
    /// Our room ID (`R-3`), chosen when the scan starts. A redo of a room keeps its ID.
    public var roomID: String
    /// From the pick list (Kitchen, Living room, ...).
    public var name: String
    public var floor: FloorID
    /// Which coordinate frame the positions are in, e.g. "session:<uuid>". Rooms scanned in one continuous RoomPlan
    /// session share a frame. Floors and separate sessions need an alignment (FloorAlignment) into the reference frame.
    public var frame: String
    public var walls: [ScannedWall]
    public var openings: [ScannedOpening]
    /// Floor to ceiling, if the scan gives it; otherwise the merge uses the tallest wall of the room.
    public var ceilingHeightM: Double?
    /// Path of the saved scan in the visit folder (`scans/R-3.usdz`), or nil if it was not saved.
    public var scanFile: String?

    public init(roomID: String, name: String, floor: FloorID, frame: String, walls: [ScannedWall],
                openings: [ScannedOpening], ceilingHeightM: Double? = nil, scanFile: String? = nil) {
        self.roomID = roomID; self.name = name; self.floor = floor; self.frame = frame; self.walls = walls
        self.openings = openings; self.ceilingHeightM = ceilingHeightM; self.scanFile = scanFile
    }

    /// The pick list for room names (docs/SPEC.md: "name it from a pick list").
    public static let namePickList = ["Kitchen", "Living room", "Dining room", "Bedroom", "Bathroom", "Hallway",
                                      "Garage", "Laundry", "Office", "Basement", "Attic", "Other"]
}
