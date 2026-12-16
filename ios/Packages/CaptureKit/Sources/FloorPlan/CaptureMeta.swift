import CaptureModels
import Foundation

/// Builds the tags of a photo or voice note (photos/IMG_nnn.json, notes/NOTE_nnn.json) the same way every time, so the
/// device code (ios/App/Capture) stays thin. A null GPS, pose or transcript always gets a reason.
public enum CaptureMeta {
    public static let poseOutsideScanReason = "Taken outside a room scan (shared scan frame is v2)"
    public static let gpsUnavailableReason = "Location not available on the iPad when the photo was taken"
    public static let transcriptUnavailableReason = "On-device speech recognition was not available"
    public static let transcriptFailedReason = "On-device speech recognition failed for this note"
    public static let transcriptEmptyReason = "No speech recognised in the recording"

    public enum Problem: Error, Equatable, Sendable {
        case badImageSize
        case badPose
        case reasonTooShort(field: String)
    }

    /// Next photo ID in the visit: one more than the highest IMG number used.
    /// The next photo ID. `fileExists` (package-relative path) lets it skip IDs whose file is already on disk: a photo
    /// saved just before a crash, never journaled, is kept as an orphan and must not be overwritten.
    public static func nextPhotoID(in draft: VisitDraft, fileExists: (String) -> Bool = { _ in false }) -> String {
        var n = (draft.photos.compactMap { Identifiers.number(in: $0.id) }.max() ?? 0) + 1
        while fileExists(PackageFormat.photoImage(Identifiers.photoID(n))) { n += 1 }
        return Identifiers.photoID(n)
    }

    public static func nextNoteID(in draft: VisitDraft, fileExists: (String) -> Bool = { _ in false }) -> String {
        var n = (draft.notes.compactMap { Identifiers.number(in: $0.id) }.max() ?? 0) + 1
        while fileExists(PackageFormat.noteAudio(Identifiers.noteID(n))) { n += 1 }
        return Identifiers.noteID(n)
    }

    /// Camera position for a photo taken during a room scan: in that scan's frame ("scan:R-3").
    public static func cameraPose(roomID: String, transform: [Double]) -> CameraPose? {
        guard transform.count == 16, transform.allSatisfy(\.isFinite) else { return nil }
        return CameraPose(frame: "scan:\(roomID)", transform: transform)
    }

    public static func photo(id: String, takenAt: String, takenBy: String, roomID: String?, checklistItemIDs: [String],
                             elementIDs: [String], wallID: String?, gps: GPSFix?, gpsNullReason: String?,
                             pose: CameraPose?, poseNullReason: String?, widthPx: Int,
                             heightPx: Int) throws -> PhotoMeta {
        guard widthPx >= 1, heightPx >= 1 else { throw Problem.badImageSize }
        if let p = pose, p.transform.count != 16 || p.frame.isEmpty { throw Problem.badPose }
        var reasons: [String: String] = [:]
        if gps == nil { reasons["gps"] = try reason(gpsNullReason ?? gpsUnavailableReason, "gps") }
        if pose == nil { reasons["pose"] = try reason(poseNullReason ?? poseOutsideScanReason, "pose") }
        return PhotoMeta(id: id, takenAt: takenAt, takenBy: takenBy, roomID: roomID, checklistItemIDs: checklistItemIDs,
                         elementIDs: elementIDs, wallID: wallID, gps: gps, pose: pose, widthPx: widthPx,
                         heightPx: heightPx, nullReasons: reasons)
    }

    public static func note(id: String, recordedAt: String, recordedBy: String, durationS: Double, roomID: String?,
                            photoID: String?, checklistItemID: String?, transcript: String?,
                            transcriptNullReason: String?, locale: String) throws -> NoteMeta {
        let text = transcript?.trimmingCharacters(in: .whitespacesAndNewlines)
        let kept = (text?.isEmpty ?? true) ? nil : text
        var reasons: [String: String] = [:]
        if kept == nil {
            reasons["transcript"] = try reason(transcriptNullReason
                                               ?? (transcript == nil ? transcriptUnavailableReason : transcriptEmptyReason),
                                               "transcript")
        }
        return NoteMeta(id: id, recordedAt: recordedAt, recordedBy: recordedBy,
                        durationS: max(0, (durationS * 10).rounded() / 10), roomID: roomID, photoID: photoID,
                        checklistItemID: checklistItemID, transcript: kept, locale: locale, nullReasons: reasons)
    }

    private static func reason(_ r: String, _ field: String) throws -> String {
        let t = r.trimmingCharacters(in: .whitespaces)
        guard t.count >= 3 else { throw Problem.reasonTooShort(field: field) }
        return t
    }
}
