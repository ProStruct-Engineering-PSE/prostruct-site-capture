import CaptureCore
import CaptureModels
import Foundation

// Low-storage warnings for the screens (spec "Offline mode": "It warns before storage runs low";
// docs/OFFLINE_AND_UPLOAD.md §4). The thresholds live in CaptureCore's StorageGuard: 3 GB to start a visit without a
// warning, 1 GB = low (warn), 300 MB = critical (no new photos or scans; voice notes and typed values still work, so
// the visit can always be finished and sealed).

/// Free-space checks the screens use. CaptureCore's StorageGuard is the real one; tests use a fake.
public protocol StorageChecking: AnyObject {
    func startVisitCheck() -> StartVisitCheck
    /// Checked before every capture; logs `store.space_low` / `store.space_critical` when the level gets worse.
    func currentLevel(visitID: String?, projectNumber: String?) -> StorageLevel
}

extension StorageGuard: StorageChecking {
    public func startVisitCheck() -> StartVisitCheck { checkBeforeVisit() }
    public func currentLevel(visitID: String?, projectNumber: String?) -> StorageLevel {
        level(visitID: visitID, projectNumber: projectNumber)
    }
}

public enum StorageAdvice {
    // UX-S17: the three limits, said the same way everywhere, and explained once (Settings, and "Why?" in the alerts).
    public static let startText = "3 GB"
    public static let lowText = "1 GB"
    public static let criticalText = "300 MB"
    public static let freeUpHow = "To free up space: Visits tab → \"Free up space\" on visits already uploaded, "
        + "or delete videos and apps you don't need in the iPad's Settings."

    /// The one explanation of the limits.
    public static let explanation = "Photos and room scans need space on this iPad. Aim for \(startText) free "
        + "before a visit: with less, the app warns you before you start. Under \(lowText) free it warns you on the "
        + "visit screen. Under \(criticalText) free it stops new photos and room scans, but voice notes and typed "
        + "values still work, so you can always finish the visit. " + freeUpHow

    /// Shown before a visit starts with less than 3 GB free. nil = enough space.
    public static func startVisitWarning(_ check: StartVisitCheck) -> String? {
        guard case .warning(let free, let photos) = check else { return nil }
        return "Only \(gigabytes(free)) free on this iPad: about \(photos) photo\(photos == 1 ? "" : "s") fit "
            + "(a visit should start with \(startText) free). " + freeUpHow + " Or start anyway."
    }

    /// The banner on the visit screen. nil = enough space.
    public static func banner(_ level: StorageLevel) -> String? {
        switch level {
        case .ok: return nil
        case .low: return "Less than \(lowText) free on this iPad. Photos and scans may run out: free up space soon."
        case .critical: return "Less than \(criticalText) free: no more photos or room scans. Voice notes and typed "
            + "values still work, so you can still finish this visit."
        }
    }

    /// Why this capture can't start, or nil if it can. Voice notes and typed values are always allowed, so a visit
    /// can be finished and sealed even when the iPad is almost full.
    public static func blocked(_ kind: CaptureKind, at level: StorageLevel) -> String? {
        guard level == .critical, kind == .photo || kind == .scan else { return nil }
        return "Less than \(criticalText) free, so no more \(kind == .photo ? "photos" : "room scans"). "
            + "Voice notes and typed values still work, so you can still finish this visit. " + freeUpHow
    }

    /// "2.1 GB", "850 MB" (decimal units, as the iPad's Settings shows them).
    public static func gigabytes(_ bytes: Int64) -> String {
        if bytes >= 1_000_000_000 { return String(format: "%.1f GB", Double(bytes) / 1_000_000_000) }
        return "\(max(0, bytes) / 1_000_000) MB"
    }
}
