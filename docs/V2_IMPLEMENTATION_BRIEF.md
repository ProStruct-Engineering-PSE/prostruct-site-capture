# v2 implementation brief: work split for two build agents

**Superseded in part by D-30 (review C fixes):** `Manifest.captureFeatures` and `PhotoMeta`/`NoteMeta.v2Position`
below no longer exist. Photo/note v2 fields are `VisitDraft.v2Positions` (journaled with
`VisitChange.setV2Position`), written into the new file `capture_v2.json` (`CaptureV2File`); every v0.1 file stays
exactly v0.1. `V2Records.position` returns a `V2Position` with its null reasons inside. See `docs/PACKAGE_SCHEMA.md` §7.

For **Agent A** (CaptureKit pure logic + server) and **Agent B** (iOS app code). Read first: `CLAUDE.md`,
`docs/V2_ARCHITECTURE.md`, `docs/PACKAGE_SCHEMA.md` §7, `docs/V2_TEST_PLAN.md`. The names, paths and signatures
below are the contract between the two of you: use them exactly so you can work in parallel. If one is wrong or
missing, write it in your report (do not change the other agent's files, `contracts/` or `CLAUDE.md`).

Branch: both work on `claude/site-capture-v2` (each in a worktree branch merged by the lead). Never push to `main`,
never force-push. `make test` before every commit. Nothing on a device is "working" until Talha tests it: mark it
`NEEDS DEVICE TEST`.

## 0. Ownership (no file is owned by both)

| Path | Owner | Notes |
|---|---|---|
| `ios/Packages/CaptureKit/Package.swift` | A | adds target `Capture3D` + `Capture3DTests` |
| `ios/Packages/CaptureKit/Sources/CaptureModels/V2Files.swift` (new) | A | **lead-approved exception** to rule 4 for exactly the types in §2.1 |
| `CaptureModels/PackageFiles.swift`, `CaptureModels/VisitDraft.swift` | A | **lead-approved**: only the additive changes listed in §2.1 |
| `ios/Packages/CaptureKit/Sources/Capture3D/` (new) | A | all of §2.2 |
| `ios/Packages/CaptureKit/Sources/CaptureCore/` | A | v2 changes in §2.3 |
| `ios/Packages/CaptureKit/Sources/VisitFlow/` | A | step, setting, screen models in §2.4 |
| `ios/Packages/CaptureKit/Tests/**` | A | |
| `server/**` | A | §3 |
| `tools/validator/**`, `tools/samples/**`, `tools/schema/**`, `contracts/**` | lead | already done for v2; ask for changes in your report |
| `ios/App/Capture3D/` (new) | B | §4 |
| `ios/App/Capture/`, `ios/App/Screens/`, `ios/App/AppShell/`, `ios/App/Platform/` | B | only the v2 changes in §4 |
| `ios/project.yml` | B | link product `Capture3D`, add `NSCameraUsageDescription` text if changed |
| `docs/PROGRESS.md` | both | add your own rows/lines only; the lead merges |

Generated Swift (`CaptureModels/Generated/*`) already has the v2 error codes and log events. Do not edit it.

**Order.** Agent A's first commit (within the first hour) is the "interface commit": `V2Files.swift`, the
`Capture3D` target with every public type and function of §2.2 present (bodies may `fatalError("V-Ax")` for an
hour), and the `ResumableTransport` / `NetworkStatusSource` protocols of §2.3. Agent B builds against that; until it
lands, B writes the ARKit/AVFoundation adapters, which only need Apple frameworks.

## 1. Task list

| ID | Owner | Task | Tests (see `docs/V2_TEST_PLAN.md`) | Device |
|---|---|---|---|---|
| V-A1 | A | Models: `V2Files.swift`, `PackageFormat` paths, `Manifest.captureFeatures`, photo/note `v2Position`, `VisitDraft` fields, `VisitChange` cases | `V2FilesTests` round-trip the v2 sample | - |
| V-A2 | A | `FrameMath`, `SharedFrame`, `ScanFrameRegistry` | `FrameMathTests`, `SharedFrameTests`, `ScanFrameRegistryTests` | - |
| V-A3 | A | `PlyWriter` (binary little-endian, streaming, index offsets) | `PlyWriterTests` | - |
| V-A4 | A | `CoverageGrid`, `RangeGuidance` | `CoverageGridTests` | - |
| V-A5 | A | `PoseLogWriter`, `PoseLog` (read, torn tail, reconcile) | `PoseLogTests` | - |
| V-A6 | A | `VideoPolicy`, `MeshPolicy`, thresholds, `VideoFormatChooser` | `VideoPolicyTests`, `MeshPolicyTests`, `VideoFormatChooserTests` | - |
| V-A7 | A | `V2Records`, journal changes, assembler + checker v2 rules | `V2AssemblyTests` (Python validator passes an assembled v2 visit) | - |
| V-A8 | A | Resumable upload in `UploadQueue`, `HTTPUploadTransport` conformance, Wi-Fi rule | `ResumableUploadTests`, `WiFiRuleTests` | - |
| V-A9 | A | Server: resumable endpoints, storage interface, GCS + local stand-in | `server/test/resumable.test.ts` | - |
| V-A10 | A | `VisitFlow`: step `.scans3D`, `V2Features`, `Scans3DStepModel`, upload status text | `Scans3DStepTests` | - |
| V-B1 | B | `ARSessionHub` (one session, world maps), photos/voice notes get `scan_pose` + `position` | macOS build | NEEDS DEVICE TEST |
| V-B2 | B | `MeshScanAdapter`, `MeshScanScreen`, USDZ export | macOS build | NEEDS DEVICE TEST |
| V-B3 | B | `FrameTieSheet` (relocalise, reference points, skip) | macOS build | NEEDS DEVICE TEST |
| V-B4 | B | `ARVideoWriter`, `VideoRecorderScreen` | macOS build | NEEDS DEVICE TEST |
| V-B5 | B | `CaptureConditionsMonitor` (thermal, battery, space, app active, AR interruption) | macOS build | NEEDS DEVICE TEST |
| V-B6 | B | `VideoRecovery` at launch | macOS build | NEEDS DEVICE TEST |
| V-B7 | B | `NetworkMonitor`, `BackgroundChunkTransport` | macOS build | NEEDS DEVICE TEST |
| V-B8 | B | Wiring: step view, settings toggle, cellular button, `AppWiring` | macOS build | NEEDS DEVICE TEST |

## 2. Agent A: CaptureKit (Swift, Linux-tested)

Swift style as in v1: `public`, `Sendable`, `Codable` with snake_case `CodingKeys` matching the JSON exactly, no
UIKit/ARKit/AVFoundation imports anywhere in CaptureKit. Units in names: `M` metres, `Ft` feet, `S` seconds.

### 2.1 CaptureModels (`V2Files.swift` new; additive edits in `PackageFiles.swift`, `VisitDraft.swift`)

```swift
// V2Files.swift — JSON shapes of docs/PACKAGE_SCHEMA.md §7. Field names in CodingKeys exactly as in the schema.
public enum CaptureFeature: String, Codable, CaseIterable, Sendable { case mesh, video, scanFrame = "scan_frame" }
public enum ThermalLevel: String, Codable, CaseIterable, Comparable, Sendable { case nominal, fair, serious, critical }
public enum CaptureEndReason: String, Codable, CaseIterable, Sendable {
    case stopped, interrupted, appBackgrounded = "app_backgrounded", thermal, storageLow = "storage_low",
         batteryLow = "battery_low", segmentLimit = "segment_limit", appKilledRecovered = "app_killed_recovered"
}
public enum TieMethod: String, Codable, Sendable { case referenceFrame = "reference_frame", worldMap = "world_map", twoPoint = "two_point" }
public enum ScanFrameKind: String, Codable, Sendable { case roomplanSession = "roomplan_session", arSession = "ar_session" }
public enum TrackingState: String, Codable, Sendable { case normal, limited, notAvailable = "not_available" }
public enum TrackingReason: String, Codable, Sendable {
    case initializing, relocalizing, excessiveMotion = "excessive_motion", insufficientFeatures = "insufficient_features", unknown
}
public enum MeshKind: String, Codable, CaseIterable, Sendable { case exterior, attic, crawlspace, other }

/// 4x4 column-major transform, metres. Encodes as a plain array of 16 numbers.
public struct ScanPose: Codable, Equatable, Sendable { public var frameID: String; public var transformM: [Double] }      // frame_id, transform_m
public struct PlanPosition: Codable, Equatable, Sendable {                                                              // building_id, x_ft, y_ft, z_ft, heading_deg
    public var buildingID: String; public var xFt: Double; public var yFt: Double; public var zFt: Double?; public var headingDeg: Double?
}
/// The two v2 fields of a photo or note. nil on PhotoMeta/NoteMeta = fields absent (a v0.1 record).
public struct V2Position: Codable, Equatable, Sendable { public var scanPose: ScanPose?; public var position: PlanPosition? }
public struct FrameTie: Codable, Equatable, Sendable {
    public var buildingID: String; public var method: TieMethod; public var transformM: [Double]; public var verticalTied: Bool
    public var residualIn: Double?; public var referencePointCount: Int?; public var viaFrameID: String?
}
public struct ScanFrameRecord: Codable, Equatable, Sendable {
    public var id: String; public var label: String; public var kind: ScanFrameKind; public var startedAt: String
    public var roomIDs: [String]; @Nullable public var toBuilding: FrameTie?; public var nullReasons: [String: String]; public var note: String?
}
public struct ScanFramesFile: Codable, Equatable, Sendable {
    public var formatVersion: String; public var projectNumber: String; public var visitID: String; public var frames: [ScanFrameRecord]
}
public struct MeshCoverage: Codable, Equatable, Sendable { public var cellSizeM: Double; public var cellsCovered: Int; public var holes: Int }
public struct MeshBounds: Codable, Equatable, Sendable { public var min: [Double]; public var max: [Double] }
public struct MeshMeta: Codable, Equatable, Sendable {      // meshes/MESH-n.json, every field of §7.4
    public var formatVersion: String; public var id: String; public var kind: MeshKind; public var label: String
    public var usdzFile: String; public var plyFile: String; public var recordedBy: String; public var startedAt: String
    public var endedAt: String; public var roomID: String?; public var checklistItemIDs: [String]; @Nullable public var scanFrameID: String?
    public var thermalStateMax: ThermalLevel; public var vertexCount: Int; public var faceCount: Int; public var hasClassification: Bool
    public var boundsM: MeshBounds; @Nullable public var coverage: MeshCoverage?; public var rangeLimitM: Double
    public var endedBecause: CaptureEndReason; public var nullReasons: [String: String]; public var note: String?; public var carriedFromVisit: String?
}
public struct VideoFormat: Codable, Equatable, Sendable { public var widthPx: Int; public var heightPx: Int; public var fps: Double }   // "requested"
public struct CameraIntrinsics: Codable, Equatable, Sendable { public var fxPx: Double; public var fyPx: Double; public var cxPx: Double; public var cyPx: Double }
public struct VideoMeta: Codable, Equatable, Sendable {     // video/VID-n.json, every field of §7.5
    public var formatVersion: String; public var id: String; public var file: String; public var poseLog: String
    public var recordedBy: String; public var startedAt: String; public var endedAt: String; public var roomID: String?
    public var checklistItemIDs: [String]; @Nullable public var scanFrameID: String?; public var thermalStateMax: ThermalLevel
    public var widthPx: Int; public var heightPx: Int; public var fpsNominal: Double; public var frameCount: Int; public var durationS: Double
    public var codec: String; public var hasAudio: Bool; public var requested: VideoFormat; @Nullable public var intrinsics: CameraIntrinsics?
    public var endedBecause: CaptureEndReason; public var continuesVideoID: String?; public var nullReasons: [String: String]
    public var note: String?; public var carriedFromVisit: String?
}
public struct PoseRow: Codable, Equatable, Sendable {       // one line of video/VID-n.poses.jsonl
    public var i: Int; public var tS: Double; public var tracking: TrackingState; public var trackingReason: TrackingReason?
    public var transformM: [Double]?; public var nullReason: String?
    // Encoding: keys i, t_s, tracking, transform_m always; tracking_reason only when non-nil or tracking != normal;
    // null_reason only when transform_m is nil. Compact, one line.
}
```

`@Nullable` is v1's property wrapper that encodes nil as `null` (not omitted). Use it exactly where the schema
requires the key with a null value.

Additive edits (lead-approved, nothing else):

- `PackageFormat`: `static let scanFrames = "scan_frames.json"`; `static func meshMeta(_ id: String) -> String`
  (`meshes/<id>.json`), `meshUSDZ(_:)`, `meshPLY(_:)`, `videoMeta(_:)` (`video/<id>.json`), `videoFile(_:)`
  (`video/<id>.mov`), `videoPoseLog(_:)` (`video/<id>.poses.jsonl`); `contentType(forPath:)` adds `ply` →
  `application/x-ply`, `jsonl` → `application/x-ndjson` (`mov` is already `video/quicktime`).
- `Manifest`: `public var captureFeatures: [CaptureFeature]?`, encoded with `encodeIfPresent` **after** `files`, so a
  v1 manifest encodes byte-for-byte as before.
- `PhotoMeta` and `NoteMeta`: `public var v2Position: V2Position?`. When nil, no keys are written. When set, both
  `scan_pose` and `position` are written (nil as `null`). Decoding: absent keys → nil; present keys → set.
- `VisitDraft`: `public var meshes: [MeshMeta]`, `public var videos: [VideoMeta]`, `public var scanFrames:
  ScanFramesFile?`, all decoded with `decodeIfPresent` and defaults (`[]`, `[]`, nil) so v1 visits load.
- `VisitChange`: `case addMesh(MeshMeta)`, `case addVideo(VideoMeta)`, `case setScanFrames(ScanFramesFile)`,
  `case removeMesh(id: String)` (a discarded scan before seal). Applying them follows the v1 rules (refused after
  seal).

### 2.2 Capture3D (new target, depends on `CaptureModels`, `CaptureCore` (for `FileSystem`), `FloorPlan`)

```swift
// FrameMath.swift
public struct Vec3: Codable, Equatable, Sendable { public var x, y, z: Double; public init(_ x: Double, _ y: Double, _ z: Double) }
public enum FrameMath {
    public static let metresPerFoot = 0.3048
    /// Level tie matrix (docs/V2_ARCHITECTURE.md §4.3) from a plan turn+shift (metres) and a vertical shift.
    public static func tieMatrix(plan: Transform2D, verticalShiftM: Double) -> [Double]
    /// Inverse of tieMatrix; nil if `m` is not level and rigid.
    public static func planTransform(ofTie m: [Double]) -> (plan: Transform2D, verticalShiftM: Double)?
    public static func isRigid(_ m: [Double], level: Bool = false, tolerance: Double = 1e-3) -> Bool
    public static func multiply(_ a: [Double], _ b: [Double]) -> [Double]
    public static func apply(_ m: [Double], to p: Vec3) -> Vec3
    /// Position and heading (feet, degrees) of a camera pose through a tie, with the null reasons
    /// ("position.z_ft" when !verticalTied, "position.heading_deg" when looking nearly straight up/down).
    public static func position(tie: FrameTie, pose: [Double]) -> (position: PlanPosition, nullReasons: [String: String])
    public static let headingMinHorizontal = 0.2
}
// SharedFrame.swift
public struct ReferencePair3D: Codable, Equatable, Sendable {
    public var label: String          // words shown to the engineer; never logged
    public var building: Vec3         // metres in the building frame (plan x, y; z above the first floor)
    public var session: Vec3          // metres in the AR session frame (ARKit: y up)
}
public enum SharedFrame {
    /// Two or more pairs → two_point tie (uses FloorAlignment.solve on (X, -Z) vs (x, y); tz = mean(z - Y)).
    /// Throws AlignmentError (v1) incl. residualTooLarge when the vertical misfit is over the tolerance.
    public static func solveTwoPoint(_ pairs: [ReferencePair3D], buildingID: String, verticalTied: Bool = true,
                                     toleranceM: Double = FloorAlignment.defaultToleranceM,
                                     minSpanM: Double = FloorAlignment.defaultMinSpanM) throws -> FrameTie
    /// The building's reference RoomPlan session: v1 origin transform; floorYM = RoomPlan floor height in the session (nil = not tied vertically).
    public static func referenceTie(buildingID: String, origin: Transform2D, floorYM: Double?) -> FrameTie
    /// After relocalising with the world map of `via`: same tie, method world_map.
    public static func worldMapTie(copying via: FrameTie, viaFrameID: String) -> FrameTie
}
// ScanFrameRegistry.swift — the visit's frames; journaled as ScanFramesFile via VisitChange.setScanFrames.
public struct ScanFrameRegistry: Equatable, Sendable {
    public init(file: ScanFramesFile?, projectNumber: String, visitID: String)
    public var file: ScanFramesFile { get }
    public mutating func open(kind: ScanFrameKind, label: String, startedAt: String) -> String      // returns "SF-n", never reused
    public mutating func addRoom(_ roomID: String, to frameID: String) throws                     // a room is in one frame only
    public mutating func tie(_ frameID: String, _ tie: FrameTie) throws                           // refuses a non-level tie
    public mutating func markUntied(_ frameID: String, reason: String) throws                    // reason ≥ 3 chars
    public func tie(of frameID: String) -> FrameTie?
    /// Newest tied frame that has a saved world map (the app passes which ones have a map file).
    public func relocalisationCandidate(framesWithMaps: Set<String>) -> String?
}
public enum RegistryError: Error, Equatable, Sendable { case unknownFrame(String), roomInOtherFrame(String, String), notLevel, reasonTooShort }

// PlyWriter.swift
public struct MeshBuffers: Equatable, Sendable {
    public var vertices: [Float]        // x,y,z triples, metres, already in the session frame
    public var faces: [UInt32]          // triangle vertex indices into this chunk's vertices
    public var classification: [UInt8]? // one per face (ARMeshClassification raw value) or nil
}
public enum PlyWriter {
    public static func header(vertexCount: Int, faceCount: Int, withClassification: Bool, frameID: String?) -> String
    /// Streams all chunks into one binary little-endian PLY (indices offset per chunk). Atomic: temp file, fsync, rename.
    public static func write(_ chunks: [MeshBuffers], frameID: String?, to url: URL, fileSystem: FileSystem)
        throws -> (vertexCount: Int, faceCount: Int, bounds: MeshBounds)
}
// CoverageGrid.swift
public struct GridCell: Hashable, Codable, Sendable { public var ix: Int; public var iz: Int }
public struct CoverageGrid: Codable, Equatable, Sendable {
    public static let defaultCellSizeM = 0.5
    public static let defaultMinVerticesPerCell = 30
    public init(cellSizeM: Double = defaultCellSizeM, minVerticesPerCell: Int = defaultMinVerticesPerCell)
    public mutating func add(vertices: [Float])           // x,y,z triples; uses x and z
    public var covered: Set<GridCell> { get }
    public var holes: Set<GridCell> { get }               // uncovered with ≥ 3 of 4 neighbours covered
    public var summary: MeshCoverage { get }
}
public enum RangeHint: Equatable, Sendable { case good, tooFar(distanceM: Double), noSurface
    public var text: String { get }   // exact strings in §5
}
public enum RangeGuidance { public static let limitM = 5.0; public static let warnAtM = 4.5
    public static func hint(distanceM: Double?) -> RangeHint }
public enum MeshSizeGuidance { public static let askToStopAtVertices = 1_500_000 }

// PoseLog.swift
public final class PoseLogWriter {
    public static let flushEveryRows = 30
    public init(url: URL, fileSystem: FileSystem) throws          // creates or appends
    public func append(_ row: PoseRow) throws                    // refuses i != previous + 1 or t_s not rising
    public func flush() throws                                   // write buffered rows + fsync
    public func close() throws
    public var rowsWritten: Int { get }
}
public enum PoseLog {
    public static func encodeLine(_ row: PoseRow) -> Data        // compact JSON + "\n"
    public static func read(url: URL, fileSystem: FileSystem) throws -> (rows: [PoseRow], tornTail: Bool)
    /// Make rows match the video's real frame count: drop extra rows; add not_available rows with
    /// null_reason "Pose not saved before the app stopped" for missing ones (t_s spaced at 1/fps).
    public static func reconcile(_ rows: [PoseRow], frameCount: Int, fps: Double) -> [PoseRow]
    public static func countTolerance(frameCount: Int) -> Int    // max(2, ceil(1%)) — same as the validator
}

// Policy.swift
public struct CaptureConditions: Equatable, Sendable {
    public var freeBytes: Int64; public var thermal: ThermalLevel; public var batteryLevel: Double?   // 0...1, nil = unknown
    public var charging: Bool; public var appActive: Bool; public var sessionInterrupted: Bool
    public var segmentElapsedS: Double; public var segmentBytes: Int64
}
public struct VideoPolicyThresholds: Equatable, Sendable {      // initial picks, NEEDS DEVICE TEST
    public var startMinFreeBytes: Int64 = 2_500_000_000; public var stopBelowFreeBytes: Int64 = 1_500_000_000
    public var warnMinutesLeft: Double = 5; public var assumedBitrateBps: Double = 16_000_000
    public var segmentMaxS: Double = 600; public var segmentMaxBytes: Int64 = 2_147_483_648
    public var batteryWarn = 0.20; public var batteryNoStart = 0.10; public var batteryStop = 0.05
}
public struct MeshPolicyThresholds: Equatable, Sendable {
    public var startMinFreeBytes: Int64 = 1_500_000_000; public var stopBelowFreeBytes: Int64 = 1_200_000_000
    public var batteryWarn = 0.20; public var batteryNoStart = 0.10; public var batteryStop = 0.05
}
public enum CaptureWarning: Equatable, Sendable { case hot, batteryLow(percent: Int), spaceLow(minutesLeft: Int) }
public enum PolicyAction: Equatable, Sendable {
    case carryOn
    case warn([CaptureWarning])
    case finish(CaptureEndReason, ErrorCode?)          // stop and save this file
    case finishAndContinue                              // segment limit: close and start the next segment at once
}
public struct VideoPolicy: Sendable {
    public init(thresholds: VideoPolicyThresholds = .init())
    public func canStart(_ c: CaptureConditions) -> ErrorCode?      // nil = OK; else STORAGE_LOW / CAPTURE_TOO_HOT / CAPTURE_BATTERY_STOP
    public func evaluate(_ c: CaptureConditions) -> PolicyAction
    public func minutesLeft(freeBytes: Int64) -> Double
}
public struct MeshPolicy: Sendable {
    public init(thresholds: MeshPolicyThresholds = .init())
    public func canStart(_ c: CaptureConditions) -> ErrorCode?
    public func evaluate(_ c: CaptureConditions) -> PolicyAction    // never finishAndContinue
}
// VideoFormatChooser.swift
public struct VideoFormatOption: Codable, Equatable, Sendable { public var widthPx: Int; public var heightPx: Int; public var fps: Double }
public enum VideoFormatChooser {
    public static let requested = VideoFormat(widthPx: 3840, heightPx: 2160, fps: 30)
    public static func choose(_ options: [VideoFormatOption], recommended4K: VideoFormatOption?) -> VideoFormatOption?
    public static func bitrateBps(for o: VideoFormatOption) -> Int   // 16 Mbit/s up to 1920x1440, 40 Mbit/s above (initial picks)
    public static func describe(_ o: VideoFormatOption) -> String    // "1920 x 1440, 30 fps" — never says 4K unless width ≥ 3840
}
// V2Records.swift — build records with the null + reason rules enforced (throw on a null without a reason).
public enum V2Records {
    public static func meshMeta(id: String, kind: MeshKind, label: String, engineerID: String, startedAt: String,
                                endedAt: String, roomID: String?, checklistItemIDs: [String], scanFrameID: String?,
                                scanFrameNullReason: String?, thermalMax: ThermalLevel, ply: (vertexCount: Int, faceCount: Int, bounds: MeshBounds),
                                hasClassification: Bool, coverage: MeshCoverage?, coverageNullReason: String?,
                                endedBecause: CaptureEndReason) throws -> MeshMeta
    public static func videoMeta(id: String, engineerID: String, startedAt: String, endedAt: String, roomID: String?,
                                 checklistItemIDs: [String], scanFrameID: String?, scanFrameNullReason: String?,
                                 thermalMax: ThermalLevel, recorded: VideoFormatOption, frameCount: Int, durationS: Double,
                                 codec: String, intrinsics: CameraIntrinsics?, intrinsicsNullReason: String?,
                                 endedBecause: CaptureEndReason, continuesVideoID: String?) throws -> VideoMeta
    /// scan_pose + position for a photo/note, or both null with `reason` when no AR session ran.
    public static func position(pose: ScanPose?, registry: ScanFrameRegistry, noPoseReason: String) -> (V2Position, [String: String])
    public static let noARSessionReason = "Taken with the plain camera, outside an AR session"
}
public enum V2RecordError: Error, Equatable, Sendable { case nullWithoutReason(String) }
```

ID rules: `MESH-n`, `VID-n`, `SF-n` from 1, never reused in a visit (same as v1 photo IDs, which had a reuse bug:
see `docs/PROGRESS.md` B3).

### 2.3 CaptureCore changes

```swift
public enum NetworkKind: String, Codable, Sendable { case unmetered, metered, none }
public protocol NetworkStatusSource: Sendable { func current() -> NetworkKind }
public struct AlwaysUnmetered: NetworkStatusSource { public init(); public func current() -> NetworkKind }
public enum ResumablePolicy {
    public static let thresholdBytes: Int64 = 32 * 1024 * 1024       // files above this go resumable
    public static let chunkBytes: Int64 = 16 * 1024 * 1024           // multiple of 256 KiB
    public static let sessionSafetyMargin: TimeInterval = 3600       // renew when this close to expires_at
    public static let maxShortCommitsInARow = 3                      // then UPLOAD_OFFSET_MISMATCH
    public static func isWiFiOnly(contentType: String) -> Bool       // true for "video/..."
}
public struct ResumableSession: Codable, Equatable, Sendable {     // openapi ResumableSession
    public var uploadID: String; public var path: String; public var sessionURL: URL; public var bytes: Int64
    public var offsetBytes: Int64; public var chunkBytes: Int64; public var state: State; public var expiresAt: Date
    public enum State: String, Codable, Sendable { case active, complete, expired }
}
public enum ChunkOutcome: Equatable, Sendable { case committed(bytes: Int64), complete, sessionGone }
public protocol ResumableTransport: Sendable {
    func startResumable(visitID: String, file: FileToUpload) async throws -> ResumableSession        // POST .../resumable-uploads
    func resumableStatus(visitID: String, uploadID: String) async throws -> ResumableSession        // GET; 410 → ServerError(.uploadSessionExpired)
    func cancelResumable(visitID: String, uploadID: String) async throws                           // DELETE
    func queryOffset(_ session: ResumableSession) async throws -> ChunkOutcome                    // PUT "bytes */N" straight to storage
    func putChunk(fileAt url: URL, range: Range<Int64>, session: ResumableSession) async throws -> ChunkOutcome
}
```

- `HTTPUploadTransport` conforms to `ResumableTransport` (foreground; `URLSessionHTTPClient`). Parse `Range:
  bytes=0-N` → `.committed(bytes: N+1)`, no Range → `.committed(bytes: 0)`, 200/201 → `.complete`, 404/410 →
  `.sessionGone`.
- `QueuedFile` gains `public var resumable: ResumableProgress?` with `struct ResumableProgress: Codable, Equatable,
  Sendable { var uploadID: String; var sessionURL: URL; var committedBytes: Int64; var expiresAt: Date; var
  shortCommits: Int }`, decoded with `decodeIfPresent`. `UploadQueueFile` gains `public var cellularVideoAllowed:
  Bool` (decodeIfPresent, default false).
- `UploadQueue.init(...)` gains two trailing parameters with defaults: `resumable: ResumableTransport? = nil,
  network: NetworkStatusSource = AlwaysUnmetered()`. With `resumable == nil` every file uses the v1 PUT (v1 tests
  unchanged).
- `public func allowCellularVideo(visitID: String) throws` (logs `upload.cellular_allowed`).
- `UploadStatus` gains `public var waitingForWiFiBytes: Int64 = 0`.
- Algorithm per large file: §7.2 of the architecture, offset saved to `queue.json` after every chunk, events
  `upload.resumable_started|resumed|chunk_done|done|session_expired|cancelled`, `upload.waiting_for_wifi` once per run.
- `VisitStore`/`PackageAssembler`/`PackageChecker`: apply the new `VisitChange` cases; copy v2 files from
  `files/meshes/` and `files/video/` into the package; write `scan_frames.json` and `capture_features`; the checker
  enforces §7.7 of `docs/PACKAGE_SCHEMA.md`. Crash recovery lists v2 files no journal line names as "recovered" (v1
  rule), including `.tmp` video segments.

### 2.4 VisitFlow changes

- `VisitStep` (`Steps.swift`) gains `case scans3D` (title **"3D scans and video"**) between `.utilities` and
  `.measurements`. `VisitSteps.visible(v2Enabled: Bool) -> [VisitStep]` hides it when off; every v1 caller uses it so
  the v1 list is unchanged with the setting off. Existing tests that iterate `VisitStep.allCases` must be updated to
  `visible(v2Enabled: false)` (that is the only v1 test change allowed).
- `public enum V2Features { public static let enabledByDefault: Bool }` (true in Debug, false in Release via
  `#if DEBUG`) and `public struct V2Settings: Codable, Equatable, Sendable { public var captureEnabled: Bool }`. The app
  (B) stores it in `UserDefaults` under the key `v2CaptureEnabled`; `SettingsInfo` gets a row "3D scans and video".
- `public struct Scans3DStepModel: Equatable, Sendable` built from a `VisitDraft`: `meshRows: [MeshRow]`,
  `videoRows: [VideoRow]`, each with `id`, `title`, `placement: String` ("Placed in building" / "Not placed: <reason>"),
  `canPlace: Bool`; `startButtons: [MeshKind]` in the order exterior, attic, crawlspace, other.
- Upload status (`UploadStatus.swift`: `UploadDisplayPhase`, `VisitRow`): `VisitRow` gains `waitingForWiFiBytes:
  Int64` and `canUploadVideoOnCellular: Bool`; the status text appends " · video waits for Wi-Fi" when it is over 0.

## 3. Agent A: server (`server/`)

Contract: `contracts/api/openapi.yaml` 0.2.0 (lead-owned; already written). v1 routes and behaviour unchanged.

```ts
// src/storage/types.ts — added to StorageBackend
export interface ResumableStartInfo { sessionUrl: string; expiresAt: string }
export interface ResumableState { state: "active" | "complete" | "expired"; committedBytes: number }
startResumable(objectName: string, file: { contentType: string; md5Base64: string; bytes: number }): Promise<ResumableStartInfo>;
resumableState(sessionUrl: string, bytes: number): Promise<ResumableState>;
cancelResumable(sessionUrl: string): Promise<void>;

// src/storage/gcs.ts — GcsStorage: bucket.file(name).createResumableUpload({ metadata: { contentType, md5Hash },
//   preconditionOpts: { ifGenerationMatch: 0 } }); status = PUT sessionUrl "Content-Range: bytes */N" (308 + Range /
//   200|201 / 404|410); cancel = DELETE sessionUrl. HTTP via an injected fetch (tests use a fake; never the network).
// src/storage/local.ts — LocalFolderStorage: sessions under LOCAL_BUCKET_ROUTE + "/resumable/:token", same
//   Content-Range/308/Range semantics, chunk must start at the committed offset, MD5 checked on completion (400 if not),
//   committed with the same only-if-absent rule as createIfAbsent.

// src/visits/resumable.ts
export interface ResumableSessionBody { upload_id: string; path: string; session_url: string; bytes: number;
  offset_bytes: number; chunk_bytes: number; state: "active" | "complete" | "expired"; expires_at: string }
export class ResumableService {
  constructor(store: Store, storage: StorageBackend, config: Config, clock: Clock);
  start(engineer: EngineerEntry, visitId: string, body: Record<string, unknown>): Promise<{ created: boolean; session: ResumableSessionBody }>;
  status(engineer: EngineerEntry, visitId: string, uploadId: string): Promise<ResumableSessionBody>;
  cancel(engineer: EngineerEntry, visitId: string, uploadId: string): Promise<void>;
}
// src/routes/resumable.ts
export function resumableRoutes(svc: ResumableService): Router;   // mounted in src/app.ts next to the visit routes
```

- Config (`src/config.ts`): `MAX_RESUMABLE_FILE_BYTES` (default 4 GiB, max 5 TiB), `RESUMABLE_CHUNK_BYTES` (default
  16 MiB, must be a multiple of 262144), `RESUMABLE_SESSION_TTL_SEC` (default 6 days). Listed in `docs/DEPLOY.md` by
  the lead after review.
- State store: each visit file record gains optional `resumable: { upload_id, session_url, expires_at }`; old state
  files load unchanged. `upload_id` = `RU-` + 26 random Crockford characters.
- Reuse v1 `packagePathProblem`, the SHA-256 and `md5_base64` checks, `MANIFEST_EXISTS`, `PACKAGE_INVALID` for a
  verified path with other content, per-engineer ownership and the rate limiter.
- Logs: `upload.resumable_started|resumed|done|session_expired|cancelled` with `visit_id`, `path` kind only (e.g.
  `video`), byte counts. The scrubber must drop `session_url` (already in `contracts/log-events.json` `never_log_fields`;
  add a test that proves it is dropped).
- `npm run check:gcs` (live check, never run in CI) gains a resumable start/status/cancel on a throwaway object name.

## 4. Agent B: iOS app (`ios/App/`)

All files start `#if os(iOS)` like v1. No logic that CaptureKit already has: call it. Each file's header comment
says `NEEDS DEVICE TEST`.

| File | Type | What |
|---|---|---|
| `ios/App/Capture3D/ARSessionHub.swift` | `@MainActor final class ARSessionHub` | Owns the one `ARSession`; `func begin(_ use: ARUse, initialWorldMap: ARWorldMap?) -> ARSession`; `func end()`; `var currentFrameID: String?`; `func currentPose() -> ScanPose?`; `func saveWorldMap(frameID: String) async` (at the end of **every** session, tied or not); `func loadWorldMap(frameID: String) -> ARWorldMap?`. `enum ARUse { case roomPlan, mesh, video }`. Replaces `ActiveScan` (keep `ActiveScan` as a thin wrapper until RoomScanScreen moves over) |
| `ios/App/Capture3D/MeshScanAdapter.swift` | `final class MeshScanAdapter: NSObject, ARSessionDelegate` | Scene reconstruction config, copies `ARMeshAnchor`s into `MeshBuffers` every 0.5 s, raycast distance for `RangeGuidance`, tracking state; `func exportUSDZ(_ chunks: [MeshBuffers], to: URL) throws` (ModelIO) |
| `ios/App/Capture3D/MeshScanScreen.swift` | `struct MeshScanScreen: View` | Screen of §5.2; drives `MeshPolicy`, `CoverageGrid`, `PlyWriter`, `V2Records.meshMeta`, journal `addMesh` |
| `ios/App/Capture3D/FrameTieSheet.swift` | `struct FrameTieSheet: View` | Sheet of §5.3; `SharedFrame.solveTwoPoint`, `ScanFrameRegistry.tie/markUntied`, journal `setScanFrames` |
| `ios/App/Capture3D/ARVideoWriter.swift` | `final class ARVideoWriter` | `init(url: URL, format: VideoFormatOption, bitrateBps: Int) throws`; `func append(_ frame: ARFrame) -> Bool` (false = dropped, no pose row); `func finish() async throws -> (frameCount: Int, durationS: Double, width: Int, height: Int)`; HEVC, `movieFragmentInterval` 2 s, no audio |
| `ios/App/Capture3D/VideoRecorderScreen.swift` | `struct VideoRecorderScreen: View` | Screen of §5.4; `VideoFormatChooser`, `VideoPolicy`, `PoseLogWriter`, segments, journal `addVideo` |
| `ios/App/Capture3D/CaptureConditionsMonitor.swift` | `@MainActor final class CaptureConditionsMonitor: ObservableObject` | `@Published var conditions: CaptureConditions`; thermal (`ProcessInfo.thermalStateDidChangeNotification`), battery (`UIDevice`), free space (v1 `FreeSpaceSource`), scene phase, AR interruption; 5 s timer |
| `ios/App/Capture3D/VideoRecovery.swift` | `enum VideoRecovery` | `static func recover(visitFolder: URL, store: VisitStore) async` at launch: frame count via `AVAssetReader`, `PoseLog.reconcile`, `addVideo` with `app_killed_recovered`, or `recovered/` + `CAPTURE_VIDEO_UNREADABLE` |
| `ios/App/Platform/NetworkMonitor.swift` | `final class NetworkMonitor: NetworkStatusSource` | `NWPathMonitor`: Wi-Fi/Ethernet and not `isExpensive` → `.unmetered`; satisfied otherwise → `.metered`; else `.none` |
| `ios/App/Platform/BackgroundChunkTransport.swift` | `final class BackgroundChunkTransport: ResumableTransport` | Background `URLSession`; chunk copied to `upload/chunks/<n>.part`; `allowsExpensiveNetworkAccess = false` for `video/*` unless allowed |
| `ios/App/Capture/PhotoCaptureView.swift` | edit | Any AR session (hub) → `scan_pose` + `position` via `V2Records.position`; disabled while video records ("Stop recording to take a photo") |
| `ios/App/Capture/VoiceNoteButton.swift` | edit | `scan_pose` at record start from the hub |
| `ios/App/Screens/StepViews.swift` | edit | `Scans3DStepView` for `.scans3D` from `Scans3DStepModel` |
| `ios/App/Screens/SettingsScreen.swift` | edit | Toggle **3D scans and video (v2 test)** |
| `ios/App/Screens/VisitListScreen.swift` | edit | Button **Upload video on cellular** + confirm dialog |
| `ios/App/AppShell/AppWiring.swift` | edit | Pass `BackgroundChunkTransport` and `NetworkMonitor` into `UploadQueue`; run `VideoRecovery` at launch |

### 5. Screens and exact labels (shared with `docs/DEVICE_TEST.md` "v2 device tests")

Use these strings exactly; Talha's test steps name them.

**5.1 Visit step "3D scans and video"** (left list, after "Utilities"; only with the setting on)
- Section **Mesh scans**: buttons **Scan exterior**, **Scan attic**, **Scan crawl space**, **Scan other area**. Each
  saved scan is a row: "MESH-1 · Exterior · 6 min" and "Placed in building" or "Not placed: <reason>", with a
  **Place in building** button when not placed.
- Section **Video**: button **Record video**. Rows "VID-1 · 1 min 12 s · 1920 x 1440, 30 fps" plus "Part 2 of VID-1"
  for continued segments.
- When unsupported: grey text "This iPad can't make 3D scans or video with position (it needs LiDAR)." and no buttons.

**5.2 Mesh scan screen** (title "Mesh scan: Exterior" / "Attic" / "Crawl space" / "Other area")
- Live camera with the mesh drawn over it. Range line: **"Good distance"**, **"Move closer: LiDAR reaches about 5 m
  (16 ft)"**, **"Point at a wall, floor or roof"**. Tracking line when limited: **"Move slowly"**.
- Coverage mini-map (bottom right): covered cells green, holes orange; text "Covered: N cells · Holes: M".
- Status chips (top): placement ("Finding earlier scan…" / "Placed: same place as SF-2" / "Not placed yet"), heat
  ("iPad is getting hot" when serious), battery under 20 %, free space.
- Buttons: **Start scan**, **Stop and save**, **Cancel** (confirm "Discard this scan?" → **Discard** / **Keep
  scanning**), **Take photo**.
- Over 1.5 million vertices: banner "This scan is large. Tap Stop and save, then start a new scan for the next area."
- Auto-stop messages: the user messages of `CAPTURE_TOO_HOT`, `CAPTURE_SPACE_STOP`, `CAPTURE_BATTERY_STOP`,
  `CAPTURE_INTERRUPTED` (mesh variant: same text; the scan is saved).

**5.3 Place in building sheet** (opens after **Stop and save** while the session still runs, or from a row's **Place
in building**: then it first starts a session with that scan's saved world map and shows "Finding where this scan
was…  Stand where you scanned." until relocalised, or after 30 s "Couldn't find this place in the earlier scan.
Tap "Use reference points" instead, or "Skip"." (`RELOCALISE_FAILED`), where reference points then tie the new
session's frame and the old scan stays not placed)
- If relocalised: "Placed: same place as SF-n" and **Done**.
- Else: **Use reference points**, **Skip (keep without position)**. Skip asks for a reason (prefilled "Could not find
  reference points").
- Reference points: instruction "Tap a point you can also find on the plan"; after the tap, list **Pick the same point
  on the plan** (wall ends, labelled like "W-1 start"); height choice **At floor level**, **At ceiling level**,
  **Typed height**; button **Add point**. With 2 or more: **Check fit** shows "Fits within 0.9 in" or the
  `FRAME_TIE_FAILED` message; then **Save placement**.

**5.4 Record video screen** (title "Record video")
- Line: "Recording at <describe(format)> (this iPad's best with position tracking)". Never "4K" unless the format is
  ≥ 3840 wide.
- Chips: "About N min of video left", heat, battery. Timer "00:01:12", "Part 2" after a continue.
- Buttons: **Start recording**, **Stop recording**, **Done**. After an interruption: the `CAPTURE_INTERRUPTED` message
  and **Continue video**.
- **Take photo** greyed with "Stop recording to take a photo".

**5.5 Visits on this iPad** (existing screen)
- Status "Uploading 40% · video waits for Wi-Fi"; button **Upload video on cellular** → dialog "Send 1.2 GB of video
  over cellular? This may use your data plan." → **Send now** / **Wait for Wi-Fi**.

**5.6 Settings** (existing screen): toggle **3D scans and video (v2 test)**.

## 6. Done means

- A: `make test` green; every test in `docs/V2_TEST_PLAN.md` marked U/I for your tasks exists and passes; an assembled
  v2 visit (fake device inputs) passes `tools/validator/validate_package.py`; a fake-storage upload of a 100 MiB file
  is killed after each chunk and resumes from the stored offset; v1 tests unchanged.
- B: the app compiles on the macOS CI job (generic iOS device) with the setting on and off; Release build still
  refused while stand-ins are active; every screen of §5 exists with the exact labels; everything marked
  `NEEDS DEVICE TEST` in `docs/PROGRESS.md`.
- Both: `docs/PROGRESS.md` rows for your task IDs, a session-log line, no secrets, no real addresses or GPS.
