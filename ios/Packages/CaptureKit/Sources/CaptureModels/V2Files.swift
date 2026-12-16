import Foundation

// v2 package additions (docs/PACKAGE_SCHEMA.md §7, decisions D-23 and D-30): JSON shapes of capture_v2.json (feature
// list + the scan_pose/position of each photo and note), scan_frames.json, meshes/MESH-n.json, video/VID-n.json and one
// pose-log row. D-30: v2 data lives only in these new files; photos/IMG_n.json, notes/NOTE_n.json and manifest.json
// stay exactly v0.1 (no new keys), so a v0.1 reader still accepts a v2 package.
// Lead-approved exception to rule 4 (docs/V2_IMPLEMENTATION_BRIEF.md §2.1): Agent A owns exactly these types.
// Every field the schema requires with a null value is written as an explicit `null` (`@Nullable`).

/// What a package contains beyond v0.1 (`capture_v2.json` `capture_features`).
public enum CaptureFeature: String, Codable, CaseIterable, Sendable { case mesh, video, scanFrame = "scan_frame" }

/// iOS's own reading of how hot the device is. Ordered from cool to hot.
public enum ThermalLevel: String, Codable, CaseIterable, Comparable, Sendable {
    case nominal, fair, serious, critical
    private var rank: Int { Self.allCases.firstIndex(of: self) ?? 0 }
    public static func < (a: ThermalLevel, b: ThermalLevel) -> Bool { a.rank < b.rank }
}

/// Why a mesh scan or video segment ended.
public enum CaptureEndReason: String, Codable, CaseIterable, Sendable {
    case stopped, interrupted, appBackgrounded = "app_backgrounded", thermal, storageLow = "storage_low",
         batteryLow = "battery_low", segmentLimit = "segment_limit", appKilledRecovered = "app_killed_recovered"
}

public enum TieMethod: String, Codable, Sendable {
    case referenceFrame = "reference_frame", worldMap = "world_map", twoPoint = "two_point"
}

public enum ScanFrameKind: String, Codable, Sendable { case roomplanSession = "roomplan_session", arSession = "ar_session" }

public enum TrackingState: String, Codable, Sendable { case normal, limited, notAvailable = "not_available" }

public enum TrackingReason: String, Codable, Sendable {
    case initializing, relocalizing, excessiveMotion = "excessive_motion", insufficientFeatures = "insufficient_features",
         unknown
}

public enum MeshKind: String, Codable, CaseIterable, Sendable { case exterior, attic, crawlspace, other }

// MARK: photos and notes

/// Camera-to-frame transform in one scan frame. `transformM`: 4x4 column-major, metres; encodes as 16 numbers.
public struct ScanPose: Codable, Equatable, Sendable {
    public var frameID: String
    public var transformM: [Double]
    public init(frameID: String, transformM: [Double]) { self.frameID = frameID; self.transformM = transformM }
    enum CodingKeys: String, CodingKey { case frameID = "frame_id", transformM = "transform_m" }
}

/// Where the camera was in a building's plan coordinates (decimal feet), and which way it looked.
public struct PlanPosition: Codable, Equatable, Sendable {
    public var buildingID: String
    public var xFt: Double
    public var yFt: Double
    /// Above the first floor's level; nil (with reason `position.z_ft`) when the frame has no height tie.
    @Nullable public var zFt: Double?
    /// Counter-clockwise from plan x; nil (with reason `position.heading_deg`) when looking nearly straight up/down.
    @Nullable public var headingDeg: Double?
    public init(buildingID: String, xFt: Double, yFt: Double, zFt: Double?, headingDeg: Double?) {
        self.buildingID = buildingID; self.xFt = xFt; self.yFt = yFt; self.zFt = zFt; self.headingDeg = headingDeg
    }
    enum CodingKeys: String, CodingKey {
        case buildingID = "building_id", xFt = "x_ft", yFt = "y_ft", zFt = "z_ft", headingDeg = "heading_deg"
    }
}

/// The v2 fields of one photo or note: one entry of capture_v2.json `photos` / `notes` (keyed by the record's ID).
/// Both fields are always written (each a value or null); every null needs a reason of at least 3 characters in this
/// entry's `nullReasons`, keys `scan_pose`, `position`, `position.z_ft`, `position.heading_deg`.
public struct V2Position: Codable, Equatable, Sendable {
    public var scanPose: ScanPose?
    public var position: PlanPosition?
    public var nullReasons: [String: String]
    public static let reasonKeys: Set<String> = ["scan_pose", "position", "position.z_ft", "position.heading_deg"]
    public init(scanPose: ScanPose?, position: PlanPosition?, nullReasons: [String: String] = [:]) {
        self.scanPose = scanPose; self.position = position; self.nullReasons = nullReasons
    }
    enum CodingKeys: String, CodingKey { case scanPose = "scan_pose", position, nullReasons = "null_reasons" }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        scanPose = try c.decodeIfPresent(ScanPose.self, forKey: .scanPose)
        position = try c.decodeIfPresent(PlanPosition.self, forKey: .position)
        nullReasons = try c.decodeIfPresent([String: String].self, forKey: .nullReasons) ?? [:]
    }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(Nullable(wrappedValue: scanPose), forKey: .scanPose)
        try c.encode(Nullable(wrappedValue: position), forKey: .position)
        try c.encode(nullReasons, forKey: .nullReasons)
    }
}

// MARK: capture_v2.json

/// capture_v2.json: which v2 additions the package holds and the v2 fields of its photos and notes. Present only in a
/// package with v2 additions (a package without it is a plain v0.1 package).
public struct CaptureV2File: Codable, Equatable, Sendable {
    public static let formatName = "site-capture-v2-additions"
    public static let currentVersion = "0.2-draft"
    public var format: String
    public var formatVersion: String
    public var projectNumber: String
    public var visitID: String
    /// In the order mesh, video, scan_frame; never empty.
    public var captureFeatures: [CaptureFeature]
    /// Photo ID → its scan_pose and position. With `scan_frame` in the list, every photo of the package has one.
    public var photos: [String: V2Position]
    /// Note ID → its scan_pose (the iPad when recording started) and position.
    public var notes: [String: V2Position]
    public init(format: String = formatName, formatVersion: String = currentVersion, projectNumber: String,
                visitID: String, captureFeatures: [CaptureFeature], photos: [String: V2Position] = [:],
                notes: [String: V2Position] = [:]) {
        self.format = format; self.formatVersion = formatVersion; self.projectNumber = projectNumber
        self.visitID = visitID; self.captureFeatures = captureFeatures; self.photos = photos; self.notes = notes
    }
    enum CodingKeys: String, CodingKey {
        case format, formatVersion = "format_version", projectNumber = "project_number", visitID = "visit_id"
        case captureFeatures = "capture_features", photos, notes
    }
}

// MARK: scan_frames.json

/// How one scan frame turns into a building's frame: a turn about the vertical plus a shift (4x4, metres).
public struct FrameTie: Codable, Equatable, Sendable {
    public var buildingID: String
    public var method: TieMethod
    public var transformM: [Double]
    public var verticalTied: Bool
    /// two_point only: worst misfit of the reference points, inches.
    @Nullable public var residualIn: Double?
    /// two_point only: how many reference points (at least 2).
    @Nullable public var referencePointCount: Int?
    /// world_map only: the frame whose saved world map the session relocalised in.
    @Nullable public var viaFrameID: String?
    public init(buildingID: String, method: TieMethod, transformM: [Double], verticalTied: Bool, residualIn: Double?,
                referencePointCount: Int?, viaFrameID: String?) {
        self.buildingID = buildingID; self.method = method; self.transformM = transformM
        self.verticalTied = verticalTied; self.residualIn = residualIn
        self.referencePointCount = referencePointCount; self.viaFrameID = viaFrameID
    }
    enum CodingKeys: String, CodingKey {
        case buildingID = "building_id", method, transformM = "transform_m", verticalTied = "vertical_tied"
        case residualIn = "residual_in", referencePointCount = "reference_point_count", viaFrameID = "via_frame_id"
    }
}

public struct ScanFrameRecord: Codable, Equatable, Sendable {
    public var id: String
    public var label: String
    public var kind: ScanFrameKind
    public var startedAt: String
    public var roomIDs: [String]
    @Nullable public var toBuilding: FrameTie?
    public var nullReasons: [String: String]
    @Nullable public var note: String?
    public init(id: String, label: String, kind: ScanFrameKind, startedAt: String, roomIDs: [String] = [],
                toBuilding: FrameTie?, nullReasons: [String: String] = [:], note: String? = nil) {
        self.id = id; self.label = label; self.kind = kind; self.startedAt = startedAt; self.roomIDs = roomIDs
        self.toBuilding = toBuilding; self.nullReasons = nullReasons; self.note = note
    }
    enum CodingKeys: String, CodingKey {
        case id, label, kind, startedAt = "started_at", roomIDs = "room_ids", toBuilding = "to_building"
        case nullReasons = "null_reasons", note
    }
}

public struct ScanFramesFile: Codable, Equatable, Sendable {
    public var formatVersion: String
    public var projectNumber: String
    public var visitID: String
    public var frames: [ScanFrameRecord]
    public init(formatVersion: String = PackageFormat.version, projectNumber: String, visitID: String,
                frames: [ScanFrameRecord] = []) {
        self.formatVersion = formatVersion; self.projectNumber = projectNumber; self.visitID = visitID
        self.frames = frames
    }
    enum CodingKeys: String, CodingKey {
        case formatVersion = "format_version", projectNumber = "project_number", visitID = "visit_id", frames
    }
}

// MARK: meshes/MESH-n.json

public struct MeshCoverage: Codable, Equatable, Sendable {
    public var cellSizeM: Double
    public var cellsCovered: Int
    public var holes: Int
    public init(cellSizeM: Double, cellsCovered: Int, holes: Int) {
        self.cellSizeM = cellSizeM; self.cellsCovered = cellsCovered; self.holes = holes
    }
    enum CodingKeys: String, CodingKey { case cellSizeM = "cell_size_m", cellsCovered = "cells_covered", holes }
}

/// Axis-aligned box in the mesh's scan frame, metres: `min` and `max` are [x, y, z].
public struct MeshBounds: Codable, Equatable, Sendable {
    public var min: [Double]
    public var max: [Double]
    public init(min: [Double], max: [Double]) { self.min = min; self.max = max }
}

public struct MeshMeta: Codable, Equatable, Sendable {
    public var formatVersion: String
    public var id: String
    public var kind: MeshKind
    public var label: String
    public var usdzFile: String
    public var plyFile: String
    public var recordedBy: String
    public var startedAt: String
    public var endedAt: String
    @Nullable public var roomID: String?
    public var checklistItemIDs: [String]
    @Nullable public var scanFrameID: String?
    public var thermalStateMax: ThermalLevel
    public var vertexCount: Int
    public var faceCount: Int
    public var hasClassification: Bool
    public var boundsM: MeshBounds
    @Nullable public var coverage: MeshCoverage?
    public var rangeLimitM: Double
    public var endedBecause: CaptureEndReason
    public var nullReasons: [String: String]
    @Nullable public var note: String?
    @Nullable public var carriedFromVisit: String?

    public init(formatVersion: String = PackageFormat.version, id: String, kind: MeshKind, label: String,
                usdzFile: String, plyFile: String, recordedBy: String, startedAt: String, endedAt: String,
                roomID: String?, checklistItemIDs: [String], scanFrameID: String?, thermalStateMax: ThermalLevel,
                vertexCount: Int, faceCount: Int, hasClassification: Bool, boundsM: MeshBounds, coverage: MeshCoverage?,
                rangeLimitM: Double, endedBecause: CaptureEndReason, nullReasons: [String: String], note: String? = nil,
                carriedFromVisit: String? = nil) {
        self.formatVersion = formatVersion; self.id = id; self.kind = kind; self.label = label
        self.usdzFile = usdzFile; self.plyFile = plyFile; self.recordedBy = recordedBy; self.startedAt = startedAt
        self.endedAt = endedAt; self.roomID = roomID; self.checklistItemIDs = checklistItemIDs
        self.scanFrameID = scanFrameID; self.thermalStateMax = thermalStateMax; self.vertexCount = vertexCount
        self.faceCount = faceCount; self.hasClassification = hasClassification; self.boundsM = boundsM
        self.coverage = coverage; self.rangeLimitM = rangeLimitM; self.endedBecause = endedBecause
        self.nullReasons = nullReasons; self.note = note; self.carriedFromVisit = carriedFromVisit
    }

    enum CodingKeys: String, CodingKey {
        case formatVersion = "format_version", id, kind, label, usdzFile = "usdz_file", plyFile = "ply_file"
        case recordedBy = "recorded_by", startedAt = "started_at", endedAt = "ended_at", roomID = "room_id"
        case checklistItemIDs = "checklist_item_ids", scanFrameID = "scan_frame_id"
        case thermalStateMax = "thermal_state_max", vertexCount = "vertex_count", faceCount = "face_count"
        case hasClassification = "has_classification", boundsM = "bounds_m", coverage, rangeLimitM = "range_limit_m"
        case endedBecause = "ended_because", nullReasons = "null_reasons", note, carriedFromVisit = "carried_from_visit"
    }
}

// MARK: video/VID-n.json and its pose log

/// A resolution and frame rate ("requested" in a video record: what the spec asked for).
public struct VideoFormat: Codable, Equatable, Sendable {
    public var widthPx: Int
    public var heightPx: Int
    public var fps: Double
    public init(widthPx: Int, heightPx: Int, fps: Double) { self.widthPx = widthPx; self.heightPx = heightPx; self.fps = fps }
    enum CodingKeys: String, CodingKey { case widthPx = "width_px", heightPx = "height_px", fps }
}

/// Camera focal length and centre in pixels, at the video's resolution.
public struct CameraIntrinsics: Codable, Equatable, Sendable {
    public var fxPx: Double
    public var fyPx: Double
    public var cxPx: Double
    public var cyPx: Double
    public init(fxPx: Double, fyPx: Double, cxPx: Double, cyPx: Double) {
        self.fxPx = fxPx; self.fyPx = fyPx; self.cxPx = cxPx; self.cyPx = cyPx
    }
    enum CodingKeys: String, CodingKey { case fxPx = "fx_px", fyPx = "fy_px", cxPx = "cx_px", cyPx = "cy_px" }
}

public struct VideoMeta: Codable, Equatable, Sendable {
    public var formatVersion: String
    public var id: String
    public var file: String
    public var poseLog: String
    public var recordedBy: String
    public var startedAt: String
    public var endedAt: String
    @Nullable public var roomID: String?
    public var checklistItemIDs: [String]
    @Nullable public var scanFrameID: String?
    public var thermalStateMax: ThermalLevel
    /// What the device really recorded (read back from the finished file). Never "4K" by claim.
    public var widthPx: Int
    public var heightPx: Int
    public var fpsNominal: Double
    public var frameCount: Int
    public var durationS: Double
    public var codec: String
    public var hasAudio: Bool
    public var requested: VideoFormat
    @Nullable public var intrinsics: CameraIntrinsics?
    public var endedBecause: CaptureEndReason
    @Nullable public var continuesVideoID: String?
    public var nullReasons: [String: String]
    @Nullable public var note: String?
    @Nullable public var carriedFromVisit: String?

    public init(formatVersion: String = PackageFormat.version, id: String, file: String, poseLog: String,
                recordedBy: String, startedAt: String, endedAt: String, roomID: String?, checklistItemIDs: [String],
                scanFrameID: String?, thermalStateMax: ThermalLevel, widthPx: Int, heightPx: Int, fpsNominal: Double,
                frameCount: Int, durationS: Double, codec: String, hasAudio: Bool, requested: VideoFormat,
                intrinsics: CameraIntrinsics?, endedBecause: CaptureEndReason, continuesVideoID: String?,
                nullReasons: [String: String], note: String? = nil, carriedFromVisit: String? = nil) {
        self.formatVersion = formatVersion; self.id = id; self.file = file; self.poseLog = poseLog
        self.recordedBy = recordedBy; self.startedAt = startedAt; self.endedAt = endedAt; self.roomID = roomID
        self.checklistItemIDs = checklistItemIDs; self.scanFrameID = scanFrameID; self.thermalStateMax = thermalStateMax
        self.widthPx = widthPx; self.heightPx = heightPx; self.fpsNominal = fpsNominal; self.frameCount = frameCount
        self.durationS = durationS; self.codec = codec; self.hasAudio = hasAudio; self.requested = requested
        self.intrinsics = intrinsics; self.endedBecause = endedBecause; self.continuesVideoID = continuesVideoID
        self.nullReasons = nullReasons; self.note = note; self.carriedFromVisit = carriedFromVisit
    }

    enum CodingKeys: String, CodingKey {
        case formatVersion = "format_version", id, file, poseLog = "pose_log", recordedBy = "recorded_by"
        case startedAt = "started_at", endedAt = "ended_at", roomID = "room_id", checklistItemIDs = "checklist_item_ids"
        case scanFrameID = "scan_frame_id", thermalStateMax = "thermal_state_max", widthPx = "width_px"
        case heightPx = "height_px", fpsNominal = "fps_nominal", frameCount = "frame_count", durationS = "duration_s"
        case codec, hasAudio = "has_audio", requested, intrinsics, endedBecause = "ended_because"
        case continuesVideoID = "continues_video_id", nullReasons = "null_reasons", note
        case carriedFromVisit = "carried_from_visit"
    }
}

/// One line of video/VID-n.poses.jsonl: one per video frame, in order.
public struct PoseRow: Codable, Equatable, Sendable {
    public var i: Int
    public var tS: Double
    public var tracking: TrackingState
    public var trackingReason: TrackingReason?
    /// Camera-to-frame, 4x4 column-major, metres, in the video's scan frame. nil needs `nullReason`.
    public var transformM: [Double]?
    public var nullReason: String?

    public init(i: Int, tS: Double, tracking: TrackingState, trackingReason: TrackingReason? = nil,
                transformM: [Double]?, nullReason: String? = nil) {
        self.i = i; self.tS = tS; self.tracking = tracking; self.trackingReason = trackingReason
        self.transformM = transformM; self.nullReason = nullReason
    }

    enum CodingKeys: String, CodingKey {
        case i, tS = "t_s", tracking, trackingReason = "tracking_reason", transformM = "transform_m"
        case nullReason = "null_reason"
    }

    /// Keys i, t_s, tracking, transform_m always; tracking_reason only when set or tracking is not normal;
    /// null_reason only when transform_m is null.
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(i, forKey: .i)
        try c.encode(tS, forKey: .tS)
        try c.encode(tracking, forKey: .tracking)
        try c.encode(Nullable(wrappedValue: transformM), forKey: .transformM)
        if trackingReason != nil || tracking != .normal {
            try c.encode(Nullable(wrappedValue: trackingReason), forKey: .trackingReason)
        }
        if transformM == nil { try c.encode(nullReason ?? "", forKey: .nullReason) }
    }
}

// MARK: helpers for VisitDraft

/// An array that decodes as empty when its key is missing (so a draft saved by a v1 app loads). Encodes as the plain
/// array, so the JSON is the same as without the wrapper.
@propertyWrapper
public struct EmptyIfMissing<Element: Codable & Equatable & Sendable>: Codable, Equatable, Sendable {
    public var wrappedValue: [Element]
    public init(wrappedValue: [Element]) { self.wrappedValue = wrappedValue }
    public init(from decoder: Decoder) throws {
        wrappedValue = try decoder.singleValueContainer().decode([Element].self)
    }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(wrappedValue)
    }
}

extension KeyedDecodingContainer {
    /// A missing (or null) key decodes as an empty array.
    public func decode<T>(_ type: EmptyIfMissing<T>.Type, forKey key: Key) throws -> EmptyIfMissing<T> {
        try decodeIfPresent(type, forKey: key) ?? EmptyIfMissing(wrappedValue: [])
    }
}

/// A dictionary that decodes as empty when its key is missing (so a draft saved by an earlier app loads). Encodes as
/// the plain dictionary.
@propertyWrapper
public struct EmptyMapIfMissing<Value: Codable & Equatable & Sendable>: Codable, Equatable, Sendable {
    public var wrappedValue: [String: Value]
    public init(wrappedValue: [String: Value]) { self.wrappedValue = wrappedValue }
    public init(from decoder: Decoder) throws {
        wrappedValue = try decoder.singleValueContainer().decode([String: Value].self)
    }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(wrappedValue)
    }
}

extension KeyedDecodingContainer {
    /// A missing (or null) key decodes as an empty dictionary.
    public func decode<T>(_ type: EmptyMapIfMissing<T>.Type, forKey key: Key) throws -> EmptyMapIfMissing<T> {
        try decodeIfPresent(type, forKey: key) ?? EmptyMapIfMissing(wrappedValue: [:])
    }
}
