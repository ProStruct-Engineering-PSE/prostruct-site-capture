import CaptureModels
import Foundation

// Low storage (docs/OFFLINE_AND_UPLOAD.md §4) and when local data may be deleted (§5).

/// Free space on the iPad. The device one (`volumeAvailableCapacityForImportantUsage`) is in ios/App/Platform.
public protocol FreeSpaceSource: Sendable {
    func availableBytes() throws -> Int64
}

/// What the engineer is about to capture.
public enum CaptureKind: String, Sendable, CaseIterable {
    case photo, scan, voiceNote, typedValue
}

public enum StorageLevel: Equatable, Sendable {
    case ok
    /// Under 1 GB: warn (STORAGE_LOW).
    case low
    /// Under 300 MB: only voice notes and typed values (STORAGE_CRITICAL), so the visit can still be sealed.
    case critical

    public var code: ErrorCode? {
        switch self { case .ok: return nil; case .low: return .storageLow; case .critical: return .storageCritical }
    }
}

public enum StartVisitCheck: Equatable, Sendable {
    case ok
    /// Less than 3 GB free: the engineer may still start, after seeing how many photos fit.
    case warning(freeBytes: Int64, photosThatFit: Int)
}

public final class StorageGuard: @unchecked Sendable {
    public static let startVisitBytes: Int64 = 3_000_000_000
    public static let lowBytes: Int64 = 1_000_000_000
    public static let criticalBytes: Int64 = 300_000_000
    /// A full-resolution photo with its JSON, for the "how many photos fit" estimate.
    public static let typicalPhotoBytes: Int64 = 5_000_000

    private let source: FreeSpaceSource
    private let log: AppLog?
    private let lock = NSLock()
    private var lastLevel: StorageLevel = .ok

    public init(source: FreeSpaceSource, log: AppLog? = nil) { self.source = source; self.log = log }

    /// Unknown free space counts as plenty: a failing check must never stop a visit.
    private func free() -> Int64 { (try? source.availableBytes()) ?? Int64.max }

    public func checkBeforeVisit(typicalPhotoBytes: Int64 = StorageGuard.typicalPhotoBytes) -> StartVisitCheck {
        let f = free()
        guard f < Self.startVisitBytes else { return .ok }
        let usable = max(0, f - Self.criticalBytes)
        return .warning(freeBytes: f, photosThatFit: Int(usable / max(1, typicalPhotoBytes)))
    }

    /// Check before every capture. Logs once each time the level gets worse.
    public func level(visitID: String? = nil, projectNumber: String? = nil) -> StorageLevel {
        let f = free()
        let level: StorageLevel = f < Self.criticalBytes ? .critical : (f < Self.lowBytes ? .low : .ok)
        lock.lock()
        let previous = lastLevel
        lastLevel = level
        lock.unlock()
        if level != previous {
            switch level {
            case .low: log?.log(.storeSpaceLow, level: .warn, visitID: visitID, projectNumber: projectNumber, code: .storageLow)
            case .critical:
                log?.log(.storeSpaceCritical, level: .warn, visitID: visitID, projectNumber: projectNumber,
                         code: .storageCritical)
            case .ok: break
            }
        }
        return level
    }

    /// May this capture go ahead? At the critical level only voice notes and typed values are allowed.
    public func allows(_ kind: CaptureKind, visitID: String? = nil, projectNumber: String? = nil) -> Bool {
        switch level(visitID: visitID, projectNumber: projectNumber) {
        case .ok, .low: return true
        case .critical: return kind == .voiceNote || kind == .typedValue
        }
    }
}

public struct DeletionDecision: Equatable, Sendable {
    public enum Reason: String, Equatable, Sendable {
        case serverNotFinalized = "server_not_finalized"
        case filesNotVerified = "files_not_verified"
        case notConfirmed = "not_confirmed"
        case correctionInProgress = "correction_in_progress"
        case noUploadQueue = "no_upload_queue"
    }
    public var refusedBecause: [Reason]
    public var allowed: Bool { refusedBecause.isEmpty }
}

/// Local files may be deleted only when ALL hold: the server says the visit is finalized (manifest written), every
/// file is verified (server and local queue), the engineer tapped "Free up space" and confirmed, and no
/// in-progress correction depends on the visit. Never automatic.
public enum DeletionPolicy {
    public static func canDeleteLocal(serverStatus: RemoteVisitStatus?, queue: UploadQueueFile?,
                                      engineerConfirmed: Bool, inProgressCorrections: [String]) -> DeletionDecision {
        var r: [DeletionDecision.Reason] = []
        if serverStatus?.state != .finalized || serverStatus?.manifestWrittenAt == nil { r.append(.serverNotFinalized) }
        if let q = queue {
            let serverVerified = Set((serverStatus?.files ?? []).filter { $0.state == .verified }.map(\.path))
            let allLocal = q.finalized && q.files.allSatisfy { $0.state == .verified }
            let allServer = q.files.allSatisfy { serverVerified.contains($0.file.path) }
            if !allLocal || !allServer || (serverStatus?.filesVerified ?? -1) < q.files.count { r.append(.filesNotVerified) }
        } else {
            r.append(.noUploadQueue)
        }
        if !engineerConfirmed { r.append(.notConfirmed) }
        if !inProgressCorrections.isEmpty { r.append(.correctionInProgress) }
        return DeletionDecision(refusedBecause: r)
    }

    /// Convenience: reads the queue and corrections from the store.
    public static func canDeleteLocal(visitID: String, in store: VisitStore, serverStatus: RemoteVisitStatus?,
                                      engineerConfirmed: Bool) -> DeletionDecision {
        let q = try? UploadQueueFile.load(visitFolder: store.visitFolder(visitID), fileSystem: store.fs)
        let corrections = (try? store.inProgressCorrections(of: visitID)) ?? ["unknown"]
        return canDeleteLocal(serverStatus: serverStatus, queue: q ?? nil, engineerConfirmed: engineerConfirmed,
                              inProgressCorrections: corrections)
    }
}
