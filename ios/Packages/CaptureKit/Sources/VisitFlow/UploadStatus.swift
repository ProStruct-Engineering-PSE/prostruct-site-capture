import CaptureModels
import Foundation

// C-08 Upload status per visit, and the "Free up space" prompt.

/// What the visit list shows. Mirrors CaptureCore's upload phases (`.savedOnDevice`, `.uploading(percent:)`,
/// `.uploaded`, `.needsSignIn`, `.blocked(ErrorCode)`); the app maps them one to one.
public enum UploadDisplayPhase: Equatable, Sendable {
    /// Not sealed yet: still being captured.
    case notFinished
    case savedOnDevice
    case uploading(percent: Int)
    case uploaded
    case needsSignIn
    case blocked(ErrorCode)
    /// Uploaded, and the photos and scans were removed from this iPad (journal and summary kept).
    case spaceFreed

    public var text: String {
        switch self {
        case .notFinished: return "Not finished (saved on iPad)"
        case .savedOnDevice: return "Saved on iPad"
        case .uploading(let p): return "Uploading \(max(0, min(100, p)))%"
        case .uploaded: return "Uploaded"
        case .needsSignIn: return SignInText.signInToUpload
        case .blocked(let code):
            let m = code.userMessage
            return m.isEmpty ? "Waiting to upload" : m
        case .spaceFreed: return "Uploaded (removed from this iPad)"
        }
    }

    public enum Tone: Sendable { case neutral, progress, good, attention }
    public var tone: Tone {
        switch self {
        case .notFinished, .savedOnDevice: return .neutral
        case .uploading: return .progress
        case .uploaded, .spaceFreed: return .good
        case .needsSignIn, .blocked: return .attention
        }
    }

    /// 0...1 for a progress bar, or nil.
    public var fraction: Double? {
        if case .uploading(let p) = self { return Double(max(0, min(100, p))) / 100 }
        return nil
    }
}

/// UX-S15: what a finished visit's upload status means for the engineer, and whether "Upload now" helps.
public struct UploadAdvice: Equatable, Sendable {
    public var title: String
    public var detail: String?
    public var tone: UploadDisplayPhase.Tone
    /// Show "Upload now" (a sealed visit waiting, with a connection).
    public var offersUploadNow: Bool
    /// Show "Link to project".
    public var offersLink: Bool

    public static func of(_ phase: UploadDisplayPhase, online: Bool, demoServer: Bool = false) -> UploadAdvice {
        let offline = "No connection right now. It uploads by itself when you're back online; the visit is safe on this iPad."
        switch phase {
        case .notFinished:
            return UploadAdvice(title: "Not finished", detail: "Saved on this iPad. Open it to carry on.",
                                tone: .neutral, offersUploadNow: false, offersLink: false)
        case .savedOnDevice:
            if demoServer {
                return UploadAdvice(title: "Finished and locked", detail: "Test build on the demo server: nothing is uploaded.",
                                    tone: .neutral, offersUploadNow: false, offersLink: false)
            }
            return UploadAdvice(title: "Waiting to upload",
                                detail: online ? "It starts by itself. Tap Upload now if it hasn't started." : offline,
                                tone: online ? .progress : .attention, offersUploadNow: online, offersLink: false)
        case .uploading(let p):
            return UploadAdvice(title: "Uploading \(max(0, min(100, p)))%",
                                detail: online ? "Keep the app open if you can; it also carries on in the background."
                                               : "Paused: " + offline.prefix(1).lowercased() + offline.dropFirst(),
                                tone: .progress, offersUploadNow: false, offersLink: false)
        case .uploaded:
            return UploadAdvice(title: "Uploaded", detail: "The office has every file.", tone: .good,
                                offersUploadNow: false, offersLink: false)
        case .spaceFreed:
            return UploadAdvice(title: "Uploaded", detail: "Photos and scans were removed from this iPad to free space.",
                                tone: .good, offersUploadNow: false, offersLink: false)
        case .needsSignIn:
            return UploadAdvice(title: "Waiting to upload: sign in",
                                detail: "Your sign-in has run out. Sign in again (Settings) and it uploads by itself. "
                                    + "The visit is safe on this iPad.",
                                tone: .attention, offersUploadNow: false, offersLink: false)
        case .blocked(.visitNotLinked):
            return UploadAdvice(title: "Waiting to upload: link it to a project",
                                detail: "This visit was started from an address. Link it to its Design Hub project and it uploads.",
                                tone: .attention, offersUploadNow: false, offersLink: true)
        case .blocked(let code):
            let m = code.userMessage
            return UploadAdvice(title: "Waiting to upload", detail: m.isEmpty ? (online ? nil : offline) : m,
                                tone: .attention, offersUploadNow: online && code.retry != .never, offersLink: false)
        }
    }
}

/// Upload state per visit, from CaptureCore's upload queue and storage guard (Agent A).
public protocol UploadStatusSource: AnyObject {
    /// UX-S15: try every waiting upload now (ignoring the retry wait). Default: nothing.
    func uploadNow()
    func phase(for visitID: String) -> UploadDisplayPhase
    /// True only when the server confirmed every file and the deletion rules allow it (StorageGuard).
    func canFreeSpace(visitID: String) -> Bool
    /// Remove the visit's files from the iPad, keeping its journal and summary. Called only after confirmation.
    func freeSpace(visitID: String) throws
    /// v2: video bytes of this visit waiting for Wi-Fi (0 = none).
    func waitingForWiFiBytes(visitID: String) -> Int64
}

extension UploadStatusSource {
    public func waitingForWiFiBytes(visitID: String) -> Int64 { 0 }
}

extension UploadStatusSource {
    public func uploadNow() {}
}

/// A fixed status for previews and tests.
public final class MemoryUploadStatus: UploadStatusSource {
    public var phases: [String: UploadDisplayPhase] = [:]
    public var freeable: Set<String> = []
    public var waitingForWiFi: [String: Int64] = [:]
    public private(set) var freed: [String] = []
    public init() {}
    public func waitingForWiFiBytes(visitID: String) -> Int64 { waitingForWiFi[visitID] ?? 0 }
    public func phase(for visitID: String) -> UploadDisplayPhase { phases[visitID] ?? .savedOnDevice }
    public func canFreeSpace(visitID: String) -> Bool { freeable.contains(visitID) }
    public func freeSpace(visitID: String) throws {
        guard freeable.contains(visitID) else { throw ServerError(code: .badRequest) }
        freed.append(visitID); freeable.remove(visitID); phases[visitID] = .spaceFreed
    }
}

/// Lists the visits on this iPad. Wired by the app to Agent A's `VisitStore.listVisits()`.
public protocol VisitListing: AnyObject {
    func visitIDs() throws -> [String]
}

/// One row of the visit list.
public struct VisitRow: Equatable, Sendable, Identifiable {
    public var visitID: String
    public var projectNumber: String?
    public var address: String
    public var jobType: JobType
    public var startedAt: String
    public var sealed: Bool
    public var replaces: String?
    public var phase: UploadDisplayPhase
    public var canFreeSpace: Bool
    /// v2: video bytes waiting for Wi-Fi.
    public var waitingForWiFiBytes: Int64 = 0
    /// v2: show "Upload video on cellular" (video is waiting for Wi-Fi).
    public var canUploadVideoOnCellular: Bool = false
    public var id: String { visitID }
    /// The status line: "Uploading 40% · video waits for Wi-Fi" while video waits.
    public var statusText: String {
        waitingForWiFiBytes > 0 && phase != .uploaded ? phase.text + CellularVideo.waitingSuffix : phase.text
    }
    /// A sealed visit can be corrected (a new visit that replaces it).
    public var canCorrect: Bool { sealed }
    public var title: String { projectNumber.map { "Project \($0)" } ?? "No project yet" }
    /// UX-S18: lists lead with the street address; the project number is a detail under it.
    public var headline: String { address.isEmpty ? title : address }
    public var detailLine: String {
        [projectNumber.map { "Project \($0)" } ?? "Not linked to a project yet", jobType.label].joined(separator: " · ")
    }
}

public enum VisitList {
    /// The phase to show: an unsealed visit is "not finished"; a sealed visit with no project is blocked until it is
    /// linked; otherwise the upload queue's phase.
    public static func phase(_ d: VisitDraft, source: UploadStatusSource) -> UploadDisplayPhase {
        guard d.state == .sealed else { return .notFinished }
        if let code = ProjectLink.uploadBlocker(d) { return .blocked(code) }
        return source.phase(for: d.visitID)
    }

    public static func row(_ d: VisitDraft, source: UploadStatusSource) -> VisitRow {
        let p = phase(d, source: source)
        let waiting = d.state == .sealed ? source.waitingForWiFiBytes(visitID: d.visitID) : 0
        return VisitRow(visitID: d.visitID, projectNumber: d.project.projectNumber, address: d.project.address,
                        jobType: d.project.jobType, startedAt: d.startedAt, sealed: d.state == .sealed,
                        replaces: d.replaces, phase: p,
                        canFreeSpace: p == .uploaded && source.canFreeSpace(visitID: d.visitID),
                        waitingForWiFiBytes: waiting, canUploadVideoOnCellular: waiting > 0 && p != .uploaded)
    }

    /// Newest first. A visit that can't be opened is skipped (it shows in the store's recovery list instead).
    public static func rows(listing: VisitListing, repository: VisitRepository, source: UploadStatusSource) -> [VisitRow] {
        let ids = (try? listing.visitIDs()) ?? []
        return ids.compactMap { id in (try? repository.open(visitID: id)).map { row($0.draft, source: source) } }
            .sorted { $0.startedAt > $1.startedAt }
    }
}

/// "Free up space": shown only when allowed, and always asks first.
public struct FreeSpaceFlow: Equatable, Sendable {
    public enum State: Equatable, Sendable { case hidden, offered, confirming, done, failed(String) }
    public private(set) var state: State
    public let visitID: String

    public static let confirmTitle = "Remove this visit's photos and scans from the iPad?"
    public static let confirmMessage = "The server has every file. The visit stays in your list. This can't be undone."

    public init(row: VisitRow) {
        visitID = row.visitID
        state = row.canFreeSpace ? .offered : .hidden
    }

    public mutating func ask() { if state == .offered { state = .confirming } }
    public mutating func cancel() { if state == .confirming { state = .offered } }

    public mutating func confirm(source: UploadStatusSource, log: FlowLog = NoFlowLog()) {
        guard state == .confirming else { return }
        guard source.canFreeSpace(visitID: visitID) else { state = .hidden; return }
        do {
            try source.freeSpace(visitID: visitID)
            log.log(.storeLocalDeleted, ["visit_id": visitID])
            state = .done
        } catch {
            state = .failed("Couldn't free the space. Nothing was removed.")
        }
    }
}
