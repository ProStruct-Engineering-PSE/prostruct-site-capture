import Foundation

/// Package format constants.
public enum PackageFormat {
    public static let name = "site-capture-package"
    public static let version = "0.1"
    /// The relative paths of the JSON files every package has.
    public static let manifest = "manifest.json"
    public static let floorplan = "floorplan.json"
    public static let structure = "structure.json"
    public static let site = "site.json"
    public static let measurements = "measurements.json"
    public static let checklist = "checklist.json"
    public static let siteAnswers = "site_answers.json"
    public static func photoImage(_ id: String) -> String { "photos/\(id).jpg" }
    public static func photoMeta(_ id: String) -> String { "photos/\(id).json" }
    public static func noteAudio(_ id: String) -> String { "notes/\(id).m4a" }
    public static func noteMeta(_ id: String) -> String { "notes/\(id).json" }
    public static func roomScan(_ roomID: String) -> String { "scans/\(roomID).usdz" }
    public static func roomScanData(_ roomID: String) -> String { "scans/\(roomID).json" }
    public static func floorPlanModel(_ floor: FloorID) -> String { "floorplan_\(floor.rawValue).usdz" }
    // v2 (docs/PACKAGE_SCHEMA.md §7)
    public static let scanFrames = "scan_frames.json"
    public static func meshMeta(_ id: String) -> String { "meshes/\(id).json" }
    public static func meshUSDZ(_ id: String) -> String { "meshes/\(id).usdz" }
    public static func meshPLY(_ id: String) -> String { "meshes/\(id).ply" }
    public static func videoMeta(_ id: String) -> String { "video/\(id).json" }
    public static func videoFile(_ id: String) -> String { "video/\(id).mov" }
    public static func videoPoseLog(_ id: String) -> String { "video/\(id).poses.jsonl" }
    /// Storage path of a package: `<project number>/<visit id>/`.
    public static func storagePrefix(projectNumber: String, visitID: String) -> String { "\(projectNumber)/\(visitID)/" }

    public static func contentType(forPath path: String) -> String {
        switch (path as NSString).pathExtension.lowercased() {
        case "json": return "application/json"
        case "jpg", "jpeg": return "image/jpeg"
        case "m4a": return "audio/mp4"
        case "usdz": return "model/vnd.usdz+zip"
        case "mov": return "video/quicktime"
        case "ply": return "application/x-ply"
        case "jsonl": return "application/x-ndjson"
        default: return "application/octet-stream"
        }
    }
}

// MARK: manifest.json

public struct Manifest: Codable, Equatable, Sendable {
    public struct FileEntry: Codable, Equatable, Sendable {
        public var path: String
        public var bytes: Int64
        public var sha256: String
        public var contentType: String
        public init(path: String, bytes: Int64, sha256: String, contentType: String) {
            self.path = path; self.bytes = bytes; self.sha256 = sha256; self.contentType = contentType
        }
        enum CodingKeys: String, CodingKey { case path, bytes, sha256, contentType = "content_type" }
    }
    public struct VisitedBy: Codable, Equatable, Sendable {
        public var engineerID: String
        public var name: String
        public init(engineerID: String, name: String) { self.engineerID = engineerID; self.name = name }
        enum CodingKeys: String, CodingKey { case engineerID = "engineer_id", name }
    }
    public struct Device: Codable, Equatable, Sendable {
        public var model: String
        public var osVersion: String
        public var appVersion: String
        public var appBuild: String
        public init(model: String, osVersion: String, appVersion: String, appBuild: String) {
            self.model = model; self.osVersion = osVersion; self.appVersion = appVersion; self.appBuild = appBuild
        }
        enum CodingKeys: String, CodingKey {
            case model, osVersion = "os_version", appVersion = "app_version", appBuild = "app_build"
        }
    }
    public struct ChecklistSummary: Codable, Equatable, Sendable {
        public var requiredTotal: Int
        public var requiredDone: Int
        public var requiredClosedWithReason: Int
        public var optionalTotal: Int
        public var optionalDone: Int
        public init(requiredTotal: Int, requiredDone: Int, requiredClosedWithReason: Int, optionalTotal: Int,
                    optionalDone: Int) {
            self.requiredTotal = requiredTotal; self.requiredDone = requiredDone
            self.requiredClosedWithReason = requiredClosedWithReason; self.optionalTotal = optionalTotal
            self.optionalDone = optionalDone
        }
        enum CodingKeys: String, CodingKey {
            case requiredTotal = "required_total", requiredDone = "required_done"
            case requiredClosedWithReason = "required_closed_with_reason", optionalTotal = "optional_total"
            case optionalDone = "optional_done"
        }
        public init(items: [ChecklistFile.Item]) {
            let req = items.filter(\.required), opt = items.filter { !$0.required }
            self.init(requiredTotal: req.count, requiredDone: req.filter { $0.status == .done }.count,
                      requiredClosedWithReason: req.filter { $0.status == .closedWithReason }.count,
                      optionalTotal: opt.count, optionalDone: opt.filter { $0.status == .done }.count)
        }
    }

    public var format: String = PackageFormat.name
    public var formatVersion: String = PackageFormat.version
    public var projectNumber: String
    public var visitID: String
    /// The visit this one corrects, or nil.
    @Nullable public var replaces: String?
    /// Local date of the visit, yyyy-mm-dd.
    public var date: String
    public var startedAt: String
    public var endedAt: String
    public var visitedBy: VisitedBy
    public var jobType: JobType
    /// Street address of the property only.
    public var address: String
    @Nullable public var gps: GPSFix?
    public var nullReasons: [String: String]
    public var device: Device
    public var checklistSummary: ChecklistSummary
    public var standinsActive: [String]
    @Nullable public var hubProjectLink: String?
    public var files: [FileEntry]
    /// v2: which optional additions the package holds (nil = none: the key is not written, a plain v0.1 manifest).
    public var captureFeatures: [CaptureFeature]?

    public init(projectNumber: String, visitID: String, replaces: String?, date: String, startedAt: String,
                endedAt: String, visitedBy: VisitedBy, jobType: JobType, address: String, gps: GPSFix?,
                nullReasons: [String: String], device: Device, checklistSummary: ChecklistSummary,
                standinsActive: [String], hubProjectLink: String?, files: [FileEntry],
                captureFeatures: [CaptureFeature]? = nil) {
        self.projectNumber = projectNumber; self.visitID = visitID; self.replaces = replaces; self.date = date
        self.startedAt = startedAt; self.endedAt = endedAt; self.visitedBy = visitedBy; self.jobType = jobType
        self.address = address; self.gps = gps; self.nullReasons = nullReasons; self.device = device
        self.checklistSummary = checklistSummary; self.standinsActive = standinsActive
        self.hubProjectLink = hubProjectLink; self.files = files; self.captureFeatures = captureFeatures
    }

    enum CodingKeys: String, CodingKey {
        case format, formatVersion = "format_version", projectNumber = "project_number", visitID = "visit_id"
        case replaces, date, startedAt = "started_at", endedAt = "ended_at", visitedBy = "visited_by"
        case jobType = "job_type", address, gps, nullReasons = "null_reasons", device
        case checklistSummary = "checklist_summary", standinsActive = "standins_active"
        case hubProjectLink = "hub_project_link", files, captureFeatures = "capture_features"
    }
}

// MARK: checklist.json

public struct ChecklistFile: Codable, Equatable, Sendable {
    public enum Source: String, Codable, Sendable { case standard, planGen = "plan_gen", fable }
    public enum How: String, Codable, CaseIterable, Sendable { case scan, photo, measurement, note, form, auto }
    public enum Status: String, Codable, Sendable { case done, closedWithReason = "closed_with_reason", notDone = "not_done" }
    public enum FableStatus: String, Codable, Sendable { case ok, failed, standin }

    public struct Item: Codable, Equatable, Sendable {
        public var id: String
        public var source: Source
        public var section: String
        public var title: String
        public var how: How
        public var required: Bool
        public var status: Status
        @Nullable public var reason: String?
        /// IDs of photos, notes, scans and elements that answer this item.
        public var captures: [String]
        public init(id: String, source: Source, section: String, title: String, how: How, required: Bool,
                    status: Status, reason: String?, captures: [String]) {
            self.id = id; self.source = source; self.section = section; self.title = title; self.how = how
            self.required = required; self.status = status; self.reason = reason; self.captures = captures
        }
    }
    public struct Fable: Codable, Equatable, Sendable {
        public var status: FableStatus
        @Nullable public var schemaVersion: String?
        public init(status: FableStatus, schemaVersion: String?) { self.status = status; self.schemaVersion = schemaVersion }
        enum CodingKeys: String, CodingKey { case status, schemaVersion = "schema_version" }
    }

    public var formatVersion: String = PackageFormat.version
    public var projectNumber: String
    public var visitID: String
    public var jobType: JobType
    public var standardListVersion: String
    @Nullable public var questionSetID: String?
    public var fable: Fable
    public var items: [Item]
    public init(projectNumber: String, visitID: String, jobType: JobType, standardListVersion: String,
                questionSetID: String?, fable: Fable, items: [Item]) {
        self.projectNumber = projectNumber; self.visitID = visitID; self.jobType = jobType
        self.standardListVersion = standardListVersion; self.questionSetID = questionSetID; self.fable = fable
        self.items = items
    }
    enum CodingKeys: String, CodingKey {
        case formatVersion = "format_version", projectNumber = "project_number", visitID = "visit_id"
        case jobType = "job_type", standardListVersion = "standard_list_version", questionSetID = "question_set_id"
        case fable, items
    }
}

// MARK: photos/IMG_nnn.json and notes/NOTE_nnn.json

public struct CameraPose: Codable, Equatable, Sendable {
    /// Which coordinate frame, e.g. "scan:R-1". The shared scan frame across rooms is v2.
    public var frame: String
    /// 4x4 camera transform, column-major (as simd_float4x4 columns).
    public var transform: [Double]
    public init(frame: String, transform: [Double]) { self.frame = frame; self.transform = transform }
}

public struct PhotoMeta: Codable, Equatable, Sendable {
    public var formatVersion: String = PackageFormat.version
    public var id: String
    public var file: String
    public var takenAt: String
    public var takenBy: String
    @Nullable public var roomID: String?
    public var checklistItemIDs: [String]
    public var elementIDs: [String]
    @Nullable public var wallID: String?
    @Nullable public var gps: GPSFix?
    @Nullable public var pose: CameraPose?
    public var widthPx: Int
    public var heightPx: Int
    public var nullReasons: [String: String]
    @Nullable public var carriedFromVisit: String?
    /// v2 `scan_pose` + `position`. nil = neither key is written (a v0.1 photo).
    public var v2Position: V2Position?
    public init(id: String, takenAt: String, takenBy: String, roomID: String?, checklistItemIDs: [String],
                elementIDs: [String], wallID: String?, gps: GPSFix?, pose: CameraPose?, widthPx: Int, heightPx: Int,
                nullReasons: [String: String], carriedFromVisit: String? = nil) {
        self.id = id; self.file = PackageFormat.photoImage(id); self.takenAt = takenAt; self.takenBy = takenBy
        self.roomID = roomID; self.checklistItemIDs = checklistItemIDs; self.elementIDs = elementIDs
        self.wallID = wallID; self.gps = gps; self.pose = pose; self.widthPx = widthPx; self.heightPx = heightPx
        self.nullReasons = nullReasons; self.carriedFromVisit = carriedFromVisit
    }
    enum CodingKeys: String, CodingKey {
        case formatVersion = "format_version", id, file, takenAt = "taken_at", takenBy = "taken_by"
        case roomID = "room_id", checklistItemIDs = "checklist_item_ids", elementIDs = "element_ids"
        case wallID = "wall_id", gps, pose, widthPx = "width_px", heightPx = "height_px"
        case nullReasons = "null_reasons", carriedFromVisit = "carried_from_visit"
        case scanPose = "scan_pose", position
    }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        formatVersion = try c.decode(String.self, forKey: .formatVersion)
        id = try c.decode(String.self, forKey: .id)
        file = try c.decode(String.self, forKey: .file)
        takenAt = try c.decode(String.self, forKey: .takenAt)
        takenBy = try c.decode(String.self, forKey: .takenBy)
        _roomID = try c.decode(Nullable<String>.self, forKey: .roomID)
        checklistItemIDs = try c.decode([String].self, forKey: .checklistItemIDs)
        elementIDs = try c.decode([String].self, forKey: .elementIDs)
        _wallID = try c.decode(Nullable<String>.self, forKey: .wallID)
        _gps = try c.decode(Nullable<GPSFix>.self, forKey: .gps)
        _pose = try c.decode(Nullable<CameraPose>.self, forKey: .pose)
        widthPx = try c.decode(Int.self, forKey: .widthPx)
        heightPx = try c.decode(Int.self, forKey: .heightPx)
        nullReasons = try c.decode([String: String].self, forKey: .nullReasons)
        _carriedFromVisit = try c.decode(Nullable<String>.self, forKey: .carriedFromVisit)
        v2Position = try V2Position.decodeIfPresent(c, scanPose: .scanPose, position: .position)
    }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(formatVersion, forKey: .formatVersion)
        try c.encode(id, forKey: .id)
        try c.encode(file, forKey: .file)
        try c.encode(takenAt, forKey: .takenAt)
        try c.encode(takenBy, forKey: .takenBy)
        try c.encode(_roomID, forKey: .roomID)
        try c.encode(checklistItemIDs, forKey: .checklistItemIDs)
        try c.encode(elementIDs, forKey: .elementIDs)
        try c.encode(_wallID, forKey: .wallID)
        try c.encode(_gps, forKey: .gps)
        try c.encode(_pose, forKey: .pose)
        try c.encode(widthPx, forKey: .widthPx)
        try c.encode(heightPx, forKey: .heightPx)
        try c.encode(nullReasons, forKey: .nullReasons)
        try c.encode(_carriedFromVisit, forKey: .carriedFromVisit)
        try v2Position?.encode(into: &c, scanPose: .scanPose, position: .position)
    }
}

public struct NoteMeta: Codable, Equatable, Sendable {
    public var formatVersion: String = PackageFormat.version
    public var id: String
    public var audioFile: String
    public var recordedAt: String
    public var recordedBy: String
    public var durationS: Double
    @Nullable public var roomID: String?
    @Nullable public var photoID: String?
    @Nullable public var checklistItemID: String?
    /// On-device transcript. Package data only: never logged.
    @Nullable public var transcript: String?
    public var locale: String
    public var nullReasons: [String: String]
    @Nullable public var carriedFromVisit: String?
    /// v2 `scan_pose` (the iPad when recording started) + `position`. nil = neither key is written (a v0.1 note).
    public var v2Position: V2Position?
    public init(id: String, recordedAt: String, recordedBy: String, durationS: Double, roomID: String?,
                photoID: String?, checklistItemID: String?, transcript: String?, locale: String,
                nullReasons: [String: String], carriedFromVisit: String? = nil) {
        self.id = id; self.audioFile = PackageFormat.noteAudio(id); self.recordedAt = recordedAt
        self.recordedBy = recordedBy; self.durationS = durationS; self.roomID = roomID; self.photoID = photoID
        self.checklistItemID = checklistItemID; self.transcript = transcript; self.locale = locale
        self.nullReasons = nullReasons; self.carriedFromVisit = carriedFromVisit
    }
    enum CodingKeys: String, CodingKey {
        case formatVersion = "format_version", id, audioFile = "audio_file", recordedAt = "recorded_at"
        case recordedBy = "recorded_by", durationS = "duration_s", roomID = "room_id", photoID = "photo_id"
        case checklistItemID = "checklist_item_id", transcript, locale, nullReasons = "null_reasons"
        case carriedFromVisit = "carried_from_visit"
        case scanPose = "scan_pose", position
    }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        formatVersion = try c.decode(String.self, forKey: .formatVersion)
        id = try c.decode(String.self, forKey: .id)
        audioFile = try c.decode(String.self, forKey: .audioFile)
        recordedAt = try c.decode(String.self, forKey: .recordedAt)
        recordedBy = try c.decode(String.self, forKey: .recordedBy)
        durationS = try c.decode(Double.self, forKey: .durationS)
        _roomID = try c.decode(Nullable<String>.self, forKey: .roomID)
        _photoID = try c.decode(Nullable<String>.self, forKey: .photoID)
        _checklistItemID = try c.decode(Nullable<String>.self, forKey: .checklistItemID)
        _transcript = try c.decode(Nullable<String>.self, forKey: .transcript)
        locale = try c.decode(String.self, forKey: .locale)
        nullReasons = try c.decode([String: String].self, forKey: .nullReasons)
        _carriedFromVisit = try c.decode(Nullable<String>.self, forKey: .carriedFromVisit)
        v2Position = try V2Position.decodeIfPresent(c, scanPose: .scanPose, position: .position)
    }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(formatVersion, forKey: .formatVersion)
        try c.encode(id, forKey: .id)
        try c.encode(audioFile, forKey: .audioFile)
        try c.encode(recordedAt, forKey: .recordedAt)
        try c.encode(recordedBy, forKey: .recordedBy)
        try c.encode(durationS, forKey: .durationS)
        try c.encode(_roomID, forKey: .roomID)
        try c.encode(_photoID, forKey: .photoID)
        try c.encode(_checklistItemID, forKey: .checklistItemID)
        try c.encode(_transcript, forKey: .transcript)
        try c.encode(locale, forKey: .locale)
        try c.encode(nullReasons, forKey: .nullReasons)
        try c.encode(_carriedFromVisit, forKey: .carriedFromVisit)
        try v2Position?.encode(into: &c, scanPose: .scanPose, position: .position)
    }
}
