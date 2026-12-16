import CaptureModels
import Foundation

// Build v2 package records with the "null needs a reason" rule enforced (docs/PACKAGE_SCHEMA.md §7.1), so the device
// code never writes a record the validator would refuse.

public enum V2RecordError: Error, Equatable, Sendable {
    /// The field (JSON name) is null and no reason was given.
    case nullWithoutReason(String)
}

public enum V2Records {
    public static let noARSessionReason = "Taken with the plain camera, outside an AR session"
    public static let unusablePoseReason = "The AR camera position was not usable"

    static func reason(_ text: String?, _ field: String) throws -> String {
        let t = (text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard NullReason.isValid(t) else { throw V2RecordError.nullWithoutReason(field) }
        return t
    }

    public static func meshMeta(id: String, kind: MeshKind, label: String, engineerID: String, startedAt: String,
                                endedAt: String, roomID: String?, checklistItemIDs: [String], scanFrameID: String?,
                                scanFrameNullReason: String?, thermalMax: ThermalLevel,
                                ply: (vertexCount: Int, faceCount: Int, bounds: MeshBounds),
                                hasClassification: Bool, coverage: MeshCoverage?, coverageNullReason: String?,
                                endedBecause: CaptureEndReason) throws -> MeshMeta {
        var reasons: [String: String] = [:]
        if scanFrameID == nil { reasons["scan_frame_id"] = try reason(scanFrameNullReason, "scan_frame_id") }
        if coverage == nil { reasons["coverage"] = try reason(coverageNullReason, "coverage") }
        return MeshMeta(id: id, kind: kind, label: label, usdzFile: PackageFormat.meshUSDZ(id),
                        plyFile: PackageFormat.meshPLY(id), recordedBy: engineerID, startedAt: startedAt,
                        endedAt: endedAt, roomID: roomID, checklistItemIDs: checklistItemIDs, scanFrameID: scanFrameID,
                        thermalStateMax: thermalMax, vertexCount: ply.vertexCount, faceCount: ply.faceCount,
                        hasClassification: hasClassification, boundsM: ply.bounds, coverage: coverage,
                        rangeLimitM: RangeGuidance.limitM, endedBecause: endedBecause, nullReasons: reasons)
    }

    /// `recorded` = what the finished file really has (read back from it). `requested` is always the spec's ask.
    public static func videoMeta(id: String, engineerID: String, startedAt: String, endedAt: String, roomID: String?,
                                 checklistItemIDs: [String], scanFrameID: String?, scanFrameNullReason: String?,
                                 thermalMax: ThermalLevel, recorded: VideoFormatOption, frameCount: Int,
                                 durationS: Double, codec: String, intrinsics: CameraIntrinsics?,
                                 intrinsicsNullReason: String?, endedBecause: CaptureEndReason,
                                 continuesVideoID: String?, note: String? = nil) throws -> VideoMeta {
        var reasons: [String: String] = [:]
        if scanFrameID == nil { reasons["scan_frame_id"] = try reason(scanFrameNullReason, "scan_frame_id") }
        if intrinsics == nil { reasons["intrinsics"] = try reason(intrinsicsNullReason, "intrinsics") }
        return VideoMeta(id: id, file: PackageFormat.videoFile(id), poseLog: PackageFormat.videoPoseLog(id),
                         recordedBy: engineerID, startedAt: startedAt, endedAt: endedAt, roomID: roomID,
                         checklistItemIDs: checklistItemIDs, scanFrameID: scanFrameID, thermalStateMax: thermalMax,
                         widthPx: recorded.widthPx, heightPx: recorded.heightPx, fpsNominal: recorded.fps,
                         frameCount: frameCount, durationS: (durationS * 1000).rounded() / 1000, codec: codec,
                         hasAudio: false, requested: VideoFormatChooser.requested, intrinsics: intrinsics,
                         endedBecause: endedBecause, continuesVideoID: continuesVideoID, nullReasons: reasons,
                         note: note)
    }

    /// The schema has no field for the measured frame rate, so it goes into the video record's `note` next to the
    /// nominal `fps_nominal` (review C): frames written / duration, one decimal.
    public static func measuredFpsNote(_ fps: Double) -> String {
        "Measured frame rate \(String(format: "%.1f", fps)) fps (frames written / duration)"
    }

    /// scan_pose + position for a photo/note (a capture_v2.json entry, D-30), with the null reasons inside: both null
    /// with `noPoseReason` when no AR session ran; position null when the pose's frame is not tied to a building.
    public static func position(pose: ScanPose?, registry: ScanFrameRegistry, noPoseReason: String) -> V2Position {
        guard let pose else {
            let r = NullReason.isValid(noPoseReason) ? noPoseReason : noARSessionReason
            return V2Position(scanPose: nil, position: nil, nullReasons: ["scan_pose": r, "position": r])
        }
        guard pose.transformM.count == 16, FrameMath.isRigid(pose.transformM),
              registry.file.frames.contains(where: { $0.id == pose.frameID }) else {
            return V2Position(scanPose: nil, position: nil,
                              nullReasons: ["scan_pose": unusablePoseReason, "position": unusablePoseReason])
        }
        guard let tie = registry.tie(of: pose.frameID) else {
            return V2Position(scanPose: pose, position: nil,
                              nullReasons: ["position": "Scan frame \(pose.frameID) is not placed in the building"])
        }
        let (p, reasons) = FrameMath.position(tie: tie, pose: pose.transformM)
        return V2Position(scanPose: pose, position: p, nullReasons: reasons)
    }

    /// Next MESH-n: one more than the highest used, skipping numbers whose files are already on disk (a scan saved
    /// just before a crash is kept as an orphan and must not be overwritten). Never reused in a visit.
    public static func nextMeshID(in draft: VisitDraft, fileExists: (String) -> Bool = { _ in false }) -> String {
        var n = (draft.meshes.compactMap { Identifiers.number(in: $0.id) }.max() ?? 0) + 1
        while fileExists(PackageFormat.meshPLY("MESH-\(n)")) || fileExists(PackageFormat.meshUSDZ("MESH-\(n)")) { n += 1 }
        return "MESH-\(n)"
    }

    /// Next VID-n, same rule (an orphaned .mov or pose log keeps its number).
    public static func nextVideoID(in draft: VisitDraft, fileExists: (String) -> Bool = { _ in false }) -> String {
        var n = (draft.videos.compactMap { Identifiers.number(in: $0.id) }.max() ?? 0) + 1
        while fileExists(PackageFormat.videoFile("VID-\(n)")) || fileExists(PackageFormat.videoPoseLog("VID-\(n)")) {
            n += 1
        }
        return "VID-\(n)"
    }
}
