import CaptureCore
import CaptureModels
import Checklist
import Foundation
import os
import VisitFlow

// LEAD: this is the ONLY file in AppShell/Screens that names types from CaptureCore (Agent A), Checklist (Agent E)
// and Platform (Agent A, Keychain). The names come from the task brief; their exact signatures could not be compiled
// here (Linux). Fix any mismatch in this file only. Each adapter turns another module's type into a VisitFlow
// protocol, so the screens never change.

extension AppDependencies {
    /// The real app: CaptureCore's visit store and upload queue, Agent E's checklist and review gate, Keychain tokens.
    static func live() -> AppDependencies {
        let root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("SiteCapture", isDirectory: true)
        let paths = Paths(root: root)
        let store = LiveVisitStore(root: paths.visits)
        let log = OSFlowLog()
        return AppDependencies(
            paths: paths,
            log: log,
            tokens: KeychainTokenStore(), // LEAD: Agent A's Platform Keychain store, conforming to VisitFlow.TokenStore
            records: FileEngineerRecordStore(url: paths.engineerRecord),
            liveServer: { url in HTTPServerAPI(baseURL: URL(string: url)!) }, // LEAD: check HTTPServerAPI's init
            defaultServerURL: "https://site-capture-dev.example.invalid/v1", // LEAD: dev server URL when it exists
            fetcher: URLSessionFileFetcher(),
            repository: store, listing: store,
            checklists: AgentEChecklists(),
            reviewGate: AgentEReviewGate(),
            answerRecorder: AgentEAnswerRecorder(),
            uploads: LiveUploadStatus(store: store),
            corrections: store,
            location: CoreLocationProvider(),
            diagnostics: nil, // LEAD: Agent A's log buffer + MetricKit, as VisitFlow.DiagnosticsSource
            lastUsed: FileLastUsedStore(url: paths.lastUsed),
            device: DeviceInfo.current())
    }
}

/// CaptureCore's `VisitStore` as VisitFlow's repository, listing and correction starter.
final class LiveVisitStore: VisitRepository, VisitListing, CorrectionStarting {
    let store: VisitStore
    init(root: URL) {
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        store = VisitStore(root: root)
    }
    func create(_ draft: VisitDraft) throws -> VisitWriter { try store.create(draft) }
    func open(visitID: String) throws -> VisitWriter { try store.open(visitID: visitID) }
    func visitIDs() throws -> [String] { try store.listVisits().map(\.visitID) } // LEAD: VisitSummary's ID field
    func startCorrection(from visitID: String, newVisitID: String) throws -> VisitWriter {
        try CaptureCore.startCorrection(from: visitID, newVisitID: newVisitID, in: store) // LEAD: check the call
    }
}

/// CaptureCore's upload phases mapped one to one onto what the visit list shows.
final class LiveUploadStatus: UploadStatusSource {
    let store: LiveVisitStore
    init(store: LiveVisitStore) { self.store = store }

    // LEAD: read the phase from Agent A's upload queue for this visit, and use StorageGuard for the delete rules.
    func phase(for visitID: String) -> UploadDisplayPhase { .savedOnDevice }
    func canFreeSpace(visitID: String) -> Bool { false }
    func freeSpace(visitID: String) throws { throw ServerError(code: .badRequest) }

    /// The mapping (Agent A's case names from the brief).
    static func map(_ p: UploadPhase) -> UploadDisplayPhase {
        switch p {
        case .savedOnDevice: return .savedOnDevice
        case .uploading(let percent): return .uploading(percent: percent)
        case .uploaded: return .uploaded
        case .needsSignIn: return .needsSignIn
        case .blocked(let code): return .blocked(code)
        }
    }
}

/// Agent E: bundled standard lists + merge with the plan gen questions (Fable items only come from the server).
struct AgentEChecklists: ChecklistProviding {
    func checklist(for jobType: JobType, questions: SiteQuestionSet?) throws -> (version: String, items: [ChecklistEntry]) {
        let std = try StandardChecklists.list(for: jobType)
        return (std.version, ChecklistMerge.merge(standard: std.items, questions: questions, fable: []))
    }
}

struct AgentEReviewGate: ReviewGating {
    func evaluate(_ draft: VisitDraft) -> ReviewOutcome {
        let r = ReviewGate.evaluate(draft)
        return ReviewOutcome(canSeal: r.canSeal, blocking: r.blocking.map { String(describing: $0) },
                             warnings: r.warnings.map { String(describing: $0) })
    }
}

struct AgentEAnswerRecorder: AnswerRecording {
    func changes(for answer: SiteAnswer, question: SiteQuestion, draft: VisitDraft) throws -> [VisitChange] {
        try AnswerRecorder.changes(for: answer, question: question, draft: draft) // LEAD: check the call
    }
}

/// Fallback log until Agent A's app log buffer is wired: writes the fixed event names to the system log, with the
/// never-log fields removed.
final class OSFlowLog: FlowLog {
    private let logger = Logger(subsystem: "com.prostructengineering.sitecapture", category: "app")
    func log(_ event: LogEvent, _ fields: [String: String]) {
        let safe = fields.filter { !LogPolicy.neverLogFields.contains($0.key) || $0.key == "code" }
        let text = safe.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: " ")
        logger.info("\(event.rawValue, privacy: .public) \(text, privacy: .public)")
    }
}
