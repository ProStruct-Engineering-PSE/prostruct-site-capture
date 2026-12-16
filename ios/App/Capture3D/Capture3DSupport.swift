#if os(iOS)
import Capture3D
import CaptureModels
import CoreImage
import FloorPlan
import Foundation
import UIKit
#if canImport(ARKit)
import ARKit
#endif

// v2 (Agent B): small helpers shared by the 3D scan and video screens. NEEDS DEVICE TEST (everything that touches
// ARKit). The decisions (policies, frame maths, records, PLY, pose log) are in CaptureKit's Capture3D module, tested
// on Linux; these helpers only turn device values into plain values and back into words on screen.

/// Words for each kind of mesh scan (docs/V2_IMPLEMENTATION_BRIEF.md §5.1 and §5.2: exact labels).
enum MeshKindText {
    /// Button on the visit step: "Scan exterior".
    static func button(_ kind: MeshKind) -> String {
        switch kind {
        case .exterior: return "Scan exterior"
        case .attic: return "Scan attic"
        case .crawlspace: return "Scan crawl space"
        case .other: return "Scan other area"
        }
    }

    /// The area name in the screen title ("Mesh scan: Exterior") and in the record's label.
    static func area(_ kind: MeshKind) -> String {
        switch kind {
        case .exterior: return "Exterior"
        case .attic: return "Attic"
        case .crawlspace: return "Crawl space"
        case .other: return "Other area"
        }
    }

    static func title(_ kind: MeshKind) -> String { "Mesh scan: \(area(kind))" }
}

/// IDs for meshes and videos: `MESH-n`, `VID-n`, never reused in a visit. A number is taken when the draft has it or
/// any file of it is on disk (a discarded or recovered capture keeps its number), the B3 lesson from v1 photo IDs.
enum V2IDs {
    static func number(_ id: String, prefix: String) -> Int? {
        guard id.hasPrefix(prefix + "-") else { return nil }
        return Int(id.dropFirst(prefix.count + 1))
    }

    static func next(prefix: String, used: [String], fileExists: (String) -> Bool) -> String {
        var n = (used.compactMap { number($0, prefix: prefix) }.max() ?? 0) + 1
        while fileExists("\(prefix)-\(n)") { n += 1 }
        return "\(prefix)-\(n)"
    }

    static func nextMeshID(_ writer: VisitWriter) -> String {
        next(prefix: "MESH", used: writer.draft.meshes.map(\.id)) { id in
            [PackageFormat.meshPLY(id), PackageFormat.meshUSDZ(id), PackageFormat.meshMeta(id)]
                .contains { FileManager.default.fileExists(atPath: writer.fileURL($0).path) }
        }
    }

    static func nextVideoID(_ writer: VisitWriter) -> String {
        let folder = V2Paths.visitFolder(writer)
        return next(prefix: "VID", used: writer.draft.videos.map(\.id)) { id in
            [writer.fileURL(PackageFormat.videoFile(id)), writer.fileURL(PackageFormat.videoPoseLog(id)),
             V2Paths.recovered(folder).appendingPathComponent("\(id).mov")]
                .contains { FileManager.default.fileExists(atPath: $0.path) }
        }
    }
}

/// Folders of the v2 captures that are not package files.
enum V2Paths {
    /// `<Visits>/<visit id>/` (the parent of the writer's `files/` folder).
    static func visitFolder(_ writer: VisitWriter) -> URL {
        writer.fileURL("x").deletingLastPathComponent().deletingLastPathComponent()
    }

    /// Saved ARKit world maps, one per scan frame (`SF-n.arworldmap`). Local only, never uploaded, not package data.
    /// Kept outside `files/` so the package assembler and crash recovery never see them.
    static func worldMaps(_ visitFolder: URL) -> URL { visitFolder.appendingPathComponent("worldmaps", isDirectory: true) }

    /// Notes about a video that is being recorded (frame, format, start time), read by `VideoRecovery` after a crash.
    static func recording(_ visitFolder: URL) -> URL {
        visitFolder.appendingPathComponent("v2_recording", isDirectory: true)
    }

    /// Files a crash left behind that could not be recovered (never deleted silently).
    static func recovered(_ visitFolder: URL) -> URL { visitFolder.appendingPathComponent("recovered", isDirectory: true) }

    static func ensure(_ folder: URL) {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }
}

/// The visit's scan frames (`SF-n`), journaled through the writer as `VisitChange.setScanFrames`.
enum ScanFrames {
    static let notPlacedYetReason = "Not placed in the building yet"

    static func registry(_ draft: VisitDraft) -> ScanFrameRegistry {
        ScanFrameRegistry(file: draft.scanFrames, projectNumber: draft.project.projectNumber ?? "",
                          visitID: draft.visitID)
    }

    /// A new frame for a live AR session. It starts "not placed" with a reason, so the package is valid even if the
    /// engineer never places it; placing it later replaces the reason with the tie.
    static func open(label: String, writer: VisitWriter) throws -> String {
        var reg = registry(writer.draft)
        let id = reg.open(kind: .arSession, label: label, startedAt: CaptureClock.now())
        try reg.markUntied(id, reason: notPlacedYetReason)
        try writer.apply(.setScanFrames(reg.file))
        return id
    }

    static func tie(_ frameID: String, _ tie: FrameTie, writer: VisitWriter) throws {
        var reg = registry(writer.draft)
        try reg.tie(frameID, tie)
        try writer.apply(.setScanFrames(reg.file))
    }

    static func markUntied(_ frameID: String, reason: String, writer: VisitWriter) throws {
        var reg = registry(writer.draft)
        try reg.markUntied(frameID, reason: reason)
        try writer.apply(.setScanFrames(reg.file))
    }

    static func tie(of frameID: String, in draft: VisitDraft) -> FrameTie? { registry(draft).tie(of: frameID) }

    /// The tied frame whose saved world map a new session should start from (§4.4 step 2), if any.
    static func relocalisationCandidate(writer: VisitWriter) -> String? {
        registry(writer.draft).relocalisationCandidate(framesWithMaps: framesWithMaps(writer))
    }

    static func framesWithMaps(_ writer: VisitWriter) -> Set<String> {
        let folder = V2Paths.worldMaps(V2Paths.visitFolder(writer))
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return Set(names.filter { $0.hasSuffix(".arworldmap") }.map { String($0.dropLast(".arworldmap".count)) })
    }

    /// `scan_pose` + `position` for a photo or note: the hub's pose when an AR session runs, else both null with the
    /// reason. Nil (fields left out, a v0.1 record) only when the visit has no scan frames at all.
    static func v2Position(pose: ScanPose?, draft: VisitDraft,
                           reason: String = V2Records.noARSessionReason) -> (V2Position, [String: String])? {
        guard pose != nil || draft.scanFrames != nil else { return nil }
        return V2Records.position(pose: pose, registry: registry(draft), noPoseReason: reason)
    }

    /// A photo or note during a RoomPlan room scan: RoomPlan sessions are not scan frames yet (their pose stays in the
    /// v0.1 `pose` field, frame "scan:R-n").
    static let roomScanReason = "Taken during a room scan: the position is in pose (room scan frame)"
}

/// Words on the capture screens for the policy results (exact strings from §5).
enum CaptureText {
    static let movingSlowly = "Move slowly"
    static let hot = "iPad is getting hot"
    static let findingEarlier = "Finding earlier scan…"
    static let notPlacedYet = "Not placed yet"
    static let findingThisScan = "Finding where this scan was…  Stand where you scanned."
    static let crashWarning = "Stop and save often; a crash loses the scan in progress"
    static let largeScan = "This scan is large. Tap Stop and save, then start a new scan for the next area."
    static let photoBlockedByVideo = "Stop recording to take a photo"

    static func placed(sameAs frameID: String) -> String { "Placed: same place as \(frameID)" }

    static func warning(_ w: CaptureWarning) -> String {
        switch w {
        case .hot: return hot
        case .batteryLow(let percent): return "Battery \(percent) %"
        case .spaceLow(let minutes): return "About \(minutes) min of video left"
        }
    }

    /// The message shown when a capture stopped by itself (the error code's user message).
    static func autoStop(_ reason: CaptureEndReason, _ code: ErrorCode?) -> String? {
        if let code, !code.userMessage.isEmpty { return code.userMessage }
        switch reason {
        case .thermal: return ErrorCode.captureTooHot.userMessage
        case .storageLow: return ErrorCode.captureSpaceStop.userMessage
        case .batteryLow: return ErrorCode.captureBatteryStop.userMessage
        case .interrupted, .appBackgrounded: return ErrorCode.captureInterrupted.userMessage
        default: return nil
        }
    }

    /// "00:01:12".
    static func timer(_ seconds: Double) -> String {
        let s = max(0, Int(seconds))
        return String(format: "%02d:%02d:%02d", s / 3600, (s / 60) % 60, s % 60)
    }

    /// "Free space 3.4 GB".
    static func freeSpace(_ bytes: Int64) -> String { "Free space \(gigabytes(bytes))" }

    static func gigabytes(_ bytes: Int64) -> String {
        if bytes >= 100_000_000 { return String(format: "%.1f GB", Double(bytes) / 1_000_000_000) }
        return "\(max(0, bytes) / 1_000_000) MB"
    }

    /// Battery percent rounded to 5 for logs (docs/V2_ARCHITECTURE.md §9).
    static func batteryForLog(_ level: Double) -> String { "\(Int((level * 100 / 5).rounded()) * 5)" }
}

/// A photo taken from the running mesh or video session (hub): high-resolution AR frame, `scan_pose` in the session's
/// frame and `position` through its tie. The v0.1 `pose` (room scan frame) stays null with a reason.
@MainActor
enum HubPhoto {
    static let v01PoseReason = "Taken during a 3D scan or video: the position is in scan_pose"

    static func take(hub: ARSessionHub, writer: VisitWriter, engineerID: String,
                     context: PhotoContext = PhotoContext()) async throws -> PhotoMeta {
        #if canImport(ARKit)
        guard hub.isRunning else { throw CaptureFailure.noCamera }
        let session = hub.session
        let orientation = PhotoJPEG.uprightOrientation()
        let frame: ARFrame = try await withCheckedThrowingContinuation { cont in
            session.captureHighResolutionFrame { frame, error in
                if let frame { cont.resume(returning: frame) } else { cont.resume(throwing: error ?? CaptureFailure.noImage) }
            }
        }
        let pose = hub.pose(of: frame.camera)
        let image = CIImage(cvPixelBuffer: frame.capturedImage).oriented(orientation)
        guard let jpeg = PhotoJPEG.encode(image) else { throw CaptureFailure.noImage }
        let v2 = ScanFrames.v2Position(pose: pose, draft: writer.draft)
        // A1: a very dark frame is kept during a capture (no time to ask); a blank one is never saved.
        return try PhotoSaver.save(jpeg: jpeg, pose: nil, poseNullReason: v01PoseReason, gps: nil,
                                   gpsNullReason: "Not read during a 3D scan or video", writer: writer,
                                   engineerID: engineerID, context: context, allowDark: true, v2: v2)
        #else
        throw CaptureFailure.noCamera
        #endif
    }
}

#if canImport(ARKit)
/// ARKit's tracking state as the pose log's words.
enum ARTracking {
    static func state(_ s: ARCamera.TrackingState) -> (TrackingState, TrackingReason?) {
        switch s {
        case .normal: return (.normal, nil)
        case .notAvailable: return (.notAvailable, nil)
        case .limited(let reason):
            switch reason {
            case .initializing: return (.limited, .initializing)
            case .relocalizing: return (.limited, .relocalizing)
            case .excessiveMotion: return (.limited, .excessiveMotion)
            case .insufficientFeatures: return (.limited, .insufficientFeatures)
            @unknown default: return (.limited, .unknown)
            }
        }
    }

    static func isRelocalizing(_ s: ARCamera.TrackingState) -> Bool {
        if case .limited(.relocalizing) = s { return true }
        return false
    }

    static func isNormal(_ s: ARCamera.TrackingState) -> Bool {
        if case .normal = s { return true }
        return false
    }
}

/// Watches a session that was started from a saved world map. Such a session starts "relocalizing" and only reports
/// "normal" once it has recognised the saved place, so the first "normal" means relocalised (docs/V2_ARCHITECTURE.md
/// §4.4 step 2). Gives up after `timeoutS` (initial pick 30 s, NEEDS DEVICE TEST).
final class RelocaliseWatcher {
    static let timeoutS: TimeInterval = 30
    private(set) var startedAt: Date?
    private(set) var done = false

    func start() { startedAt = Date(); done = false }

    /// True once, at the moment relocalisation is seen.
    func update(_ state: ARCamera.TrackingState) -> Bool {
        guard startedAt != nil, !done, !timedOut else { return false }
        if ARTracking.isNormal(state) { done = true; return true }
        return false
    }

    var timedOut: Bool {
        guard let startedAt, !done else { return false }
        return Date().timeIntervalSince(startedAt) > Self.timeoutS
    }

    var elapsedS: Int { startedAt.map { Int(Date().timeIntervalSince($0)) } ?? 0 }
    func stop() { startedAt = nil }
}
#endif
#endif
