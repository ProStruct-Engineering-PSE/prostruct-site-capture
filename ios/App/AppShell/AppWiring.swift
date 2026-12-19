import CaptureCore
import CaptureModels
import Checklist
import FloorPlan
import Foundation
import os
import VisitFlow

// The ONLY file in AppShell/Screens that names types from CaptureCore (Agent A), Checklist (Agent E) and Platform.
// Lead integration: signatures checked against the merged modules. iOS-only; compiled on the macOS CI runner.

/// Everything the live app needs for storage, logging and uploads, made once at launch.
final class LiveSystem {
    static let shared = LiveSystem()

    let paths: AppDependencies.Paths
    let appLog: AppLog
    /// Free space on this iPad against the low-storage thresholds (3 GB / 1 GB / 300 MB).
    let storageGuard: StorageGuard
    let store: VisitStore
    /// The sign-in tokens: the Keychain. Screenshot mode (test builds only) keeps them in memory, because the
    /// unsigned simulator builds used for screenshots can't use the Keychain.
    let keychain: TokenStore = AppDependencies.screenshotMode ? ScreenshotTokenStore() : KeychainTokenStore()
    let records: FileEngineerRecordStore
    let tokens: TokenProvider
    let transport: ResolvingUploadTransport
    /// v2: Wi-Fi vs cellular for the video Wi-Fi rule (NWPathMonitor). NEEDS DEVICE TEST.
    let network = NetworkMonitor()
    let queue: UploadQueue
    let coordinator: UploadCoordinator
    let flowLog: AppFlowLog
    private(set) var scheduler: UploadScheduler?
    private(set) var crashReporter: CrashReporter?

    private init() {
        let root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("SiteCapture", isDirectory: true)
        paths = AppDependencies.Paths(root: root)
        // Protect the whole app folder (visits, logs, project cache, engineer record): readable after the first unlock
        // so background uploads work while locked; excluded from backup. New files inherit the folder's class.
        for dir in [root, paths.visits, paths.projects, root.appendingPathComponent("Logs")] { Self.protectFolder(dir) }
        appLog = AppLog(directory: root.appendingPathComponent("Logs"))
        storageGuard = StorageGuard(source: DeviceFreeSpace(), log: appLog)
        store = VisitStore(root: paths.visits, log: appLog)
        records = FileEngineerRecordStore(url: paths.engineerRecord)
        let records = self.records
        let keychain = self.keychain
        let appVersion = DeviceInfo.current().appVersion
        let policy = AppDependencies.transportPolicy
        // The server the engineer signed in to (nil for the demo server: nothing is uploaded there). Release builds
        // never get a plain-http address here, even from a record a Debug build left behind (security review AS-8).
        let serverURL: @Sendable () -> URL? = {
            guard let rec = try? records.loadRecord() else { return nil }
            return rec.server.baseURL(policy: policy, allowDemo: AppDependencies.isDebugBuild)
        }
        tokens = TokenProvider(tokens: keychain) { refreshToken in
            guard let url = serverURL() else { throw ServerError(code: .networkUnavailable) }
            return try await HTTPServerAPI(baseURL: url, appVersion: appVersion, policy: policy, accessToken: { nil })
                .refresh(refreshToken: refreshToken)
        }
        let tokens = self.tokens
        let network = self.network
        let chunkFallback = root.appendingPathComponent("UploadChunks", isDirectory: true)
        transport = ResolvingUploadTransport(serverURL: serverURL) { url in
            let t = BackgroundUploadTransport(baseURL: url, appVersion: appVersion, policy: policy,
                                              accessToken: { await tokens.accessToken() })
            // Uploads that finished while the app was closed (iOS relaunched it) are handed back to the queue.
            t.onRelaunchCompletion = { visitID, path, outcome in
                Task { try? await LiveSystem.shared.queue.reconcile(visitID: visitID, path: path, outcome: outcome) }
            }
            // v2: large files go in resumable chunks through their own background session.
            let chunks = BackgroundChunkTransport(baseURL: url, appVersion: appVersion, policy: policy, network: network,
                                                  fallbackChunks: chunkFallback,
                                                  accessToken: { await tokens.accessToken() })
            return (t, chunks)
        }
        // With "3D scans and video" off, uploads behave exactly like v1: single signed PUTs, no Wi-Fi rule.
        let v2On: @Sendable () -> Bool = { V2CaptureSetting.isEnabled }
        queue = UploadQueue(store: store, transport: transport, resumable: transport,
                            network: V2GatedNetwork(network, v2Enabled: v2On), v2Enabled: v2On)
        flowLog = AppFlowLog(log: appLog)
        coordinator = UploadCoordinator(store: store, queue: queue, transport: transport, log: flowLog)
        // v2: "video waits for Wi-Fi" in the visit list is read with the same network the queue uses.
        coordinator.network = V2GatedNetwork(network, v2Enabled: v2On)
        // Only the signed-in engineer's visits are uploaded under their session (security review AS-7).
        coordinator.signedInEngineerID = { (try? records.loadRecord())?.engineer.engineerID }
    }

    static func protectFolder(_ url: URL) {
        let fm = FileManager.default
        let protection: [FileAttributeKey: Any] = [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication]
        try? fm.createDirectory(at: url, withIntermediateDirectories: true, attributes: protection)
        try? fm.setAttributes(protection, ofItemAtPath: url.path)
        var folder = url
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? folder.setResourceValues(values)
    }

    /// Call once at launch: crash reports, upload scheduling (network changes, retries), log shipping.
    @MainActor func start() {
        guard scheduler == nil else { return }
        crashReporter = CrashReporter(log: appLog, stamp: CrashReportStamp(url: paths.lastCrashReport))
        let coordinator = self.coordinator
        let s = UploadScheduler(queue: queue, run: { ignoring in await coordinator.runAll(ignoringBackoff: ignoring) })
        coordinator.onQueued = { [weak s] in Task { @MainActor in s?.kick(ignoringBackoff: true) } }
        s.start()
        scheduler = s
        // v2: capture events (FloorPlan/Capture3D code) go to the app log; videos waiting for Wi-Fi start when it comes
        // back; videos cut off by a crash are recovered (NEEDS DEVICE TEST).
        CaptureEvents.sink = CaptureLogSink(flow: flowLog)
        network.onChanged = { [weak s] in Task { @MainActor in s?.kick(ignoringBackoff: true) } }
        network.start()
        let store = self.store
        Task.detached(priority: .utility) {
            for v in (try? store.listVisits()) ?? [] where v.state != .sealed {
                await VideoRecovery.recover(visitFolder: store.visitFolder(v.visitID), store: store)
            }
        }
    }
}

extension AppDependencies {
    /// Release: https only. Debug: plain http too, for the dev server on the local Wi-Fi (security review AS-3).
    static var transportPolicy: TransportPolicy { TransportPolicy.forBuild(isDebug: isDebugBuild) }

    /// The real app: CaptureCore's visit store and upload queue, Agent E's checklist and review gate, Keychain tokens.
    static func live() -> AppDependencies {
        let sys = LiveSystem.shared
        let appVersion = DeviceInfo.current().appVersion
        let tokens = sys.tokens
        let policy = transportPolicy
        let repo = LiveVisitStore(system: sys)
        return AppDependencies(
            paths: sys.paths,
            log: sys.flowLog,
            tokens: sys.keychain,
            records: sys.records,
            liveServer: { url in
                // An address the build refuses (Release: plain http) becomes an address that never answers.
                HTTPServerAPI(baseURL: policy.serverURL(url) ?? URL(string: "https://invalid.invalid/v1")!,
                              appVersion: appVersion, policy: policy, accessToken: { await tokens.accessToken() })
            },
            // Debug: Talha's Mac on the same Wi-Fi during the device test (server/README.md), editable on the sign-in
            // screen. Release: our server has no public https address yet (docs/DEPLOY.md), so Release has none that
            // answers; Release builds are blocked while stand-ins are active anyway.
            defaultServerURL: isDebugBuild ? (AppDependencies.builtInDevServerURL ?? "http://192.168.1.10:8080/v1") : "https://invalid.invalid/v1",
            // Project files only from https (http too in Debug), never a file on the device (security review AS-9).
            fetcher: PolicyCheckedFetcher(policy: policy, inner: URLSessionFileFetcher()),
            repository: repo, listing: repo,
            checklists: AgentEChecklists(),
            reviewGate: AgentEReviewGate(),
            answerRecorder: AgentEAnswerRecorder(),
            uploads: sys.coordinator,
            corrections: repo,
            location: CoreLocationProvider(),
            diagnostics: LiveDiagnostics(log: sys.appLog, stamp: CrashReportStamp(url: sys.paths.lastCrashReport)),
            lastUsed: FileLastUsedStore(url: sys.paths.lastUsed),
            device: DeviceInfo.current(),
            // v2: the engineer tapped "Upload video on cellular" and confirmed (logs upload.cellular_allowed).
            allowCellularVideo: { visitID in
                // Saves the choice (logs upload.cellular_allowed) and runs that visit's upload at once.
                try await sys.coordinator.allowCellularVideo(visitID: visitID)
            },
            storage: sys.storageGuard)
    }
}

/// Screenshot mode only (test builds): sign-in tokens in memory, gone when the app closes.
final class ScreenshotTokenStore: TokenStore, @unchecked Sendable {
    private var tokens: SessionTokens?
    func loadTokens() throws -> SessionTokens? { tokens }
    func saveTokens(_ tokens: SessionTokens) throws { self.tokens = tokens }
    func clearTokens() throws { tokens = nil }
}

/// The Keychain store (Platform) as VisitFlow's token store.
extension KeychainTokenStore: TokenStore {
    func loadTokens() throws -> SessionTokens? { load() }
    func saveTokens(_ tokens: SessionTokens) throws { try save(tokens) }
    func clearTokens() throws { try clear() }
}

/// CaptureCore's `VisitStore` as VisitFlow's repository, listing and correction starter. Every session handed to the
/// screens is wrapped so that sealing queues the upload.
final class LiveVisitStore: VisitRepository, VisitListing, CorrectionStarting {
    let system: LiveSystem
    init(system: LiveSystem) { self.system = system }
    func create(_ draft: VisitDraft) throws -> VisitWriter {
        system.coordinator.writer(for: try system.store.create(draft))
    }
    func open(visitID: String) throws -> VisitWriter {
        system.coordinator.writer(for: try system.store.open(visitID: visitID))
    }
    func visitIDs() throws -> [String] { try system.store.listVisits().map(\.visitID) }
    func startCorrection(from visitID: String, newVisitID: String) throws -> VisitWriter {
        let old = try system.store.open(visitID: visitID)
        return system.coordinator.writer(for: try CaptureCore.startCorrection(from: old, newVisitID: newVisitID,
                                                                               in: system.store))
    }
}

/// Builds the background transports for the server the engineer signed in to (made again if that server changes):
/// whole-file PUTs (v1) and, v2, resumable chunks for large files.
final class ResolvingUploadTransport: UploadTransport, ResumableTransport, @unchecked Sendable {
    typealias Pair = (files: UploadTransport, chunks: ResumableTransport)
    private let serverURL: @Sendable () -> URL?
    private let make: (URL) -> Pair
    private let lock = NSLock()
    private var current: (url: URL, pair: Pair)?

    init(serverURL: @escaping @Sendable () -> URL?, make: @escaping (URL) -> Pair) {
        self.serverURL = serverURL; self.make = make
    }

    private func resolvePair() throws -> Pair {
        guard let url = serverURL() else { throw ServerError(code: .networkUnavailable) }
        lock.lock(); defer { lock.unlock() }
        if let c = current, c.url == url { return c.pair }
        let p = make(url)
        current = (url, p)
        return p
    }

    /// The live transport, or an error when signed in to the demo server (nothing is uploaded there).
    func resolve() throws -> UploadTransport { try resolvePair().files }
    func resolveChunks() throws -> ResumableTransport { try resolvePair().chunks }

    var background: BackgroundUploadTransport? { (try? resolve()) as? BackgroundUploadTransport }
    var backgroundChunks: BackgroundChunkTransport? { (try? resolveChunks()) as? BackgroundChunkTransport }

    // v2: ResumableTransport
    func startResumable(visitID: String, file: FileToUpload) async throws -> ResumableSession {
        try await resolveChunks().startResumable(visitID: visitID, file: file)
    }
    func resumableStatus(visitID: String, uploadID: String) async throws -> ResumableSession {
        try await resolveChunks().resumableStatus(visitID: visitID, uploadID: uploadID)
    }
    func cancelResumable(visitID: String, uploadID: String) async throws {
        try await resolveChunks().cancelResumable(visitID: visitID, uploadID: uploadID)
    }
    func queryOffset(_ session: ResumableSession) async throws -> ChunkOutcome {
        try await resolveChunks().queryOffset(session)
    }
    func putChunk(fileAt url: URL, range: Range<Int64>, session: ResumableSession) async throws -> ChunkOutcome {
        try await resolveChunks().putChunk(fileAt: url, range: range, session: session)
    }

    func registerVisit(_ r: RegisterVisitRequest) async throws -> RemoteVisitStatus { try await resolve().registerVisit(r) }
    func requestUploadURLs(visitID: String, files: [FileToUpload]) async throws -> [UploadURL] {
        try await resolve().requestUploadURLs(visitID: visitID, files: files)
    }
    func put(fileAt url: URL, to target: UploadURL, visitID: String) async throws -> PutOutcome {
        try await resolve().put(fileAt: url, to: target, visitID: visitID)
    }
    func verify(visitID: String, paths: [String]) async throws -> [RemoteFileStatus] {
        try await resolve().verify(visitID: visitID, paths: paths)
    }
    func finalize(visitID: String, manifest: Data) async throws -> RemoteVisitStatus {
        try await resolve().finalize(visitID: visitID, manifest: manifest)
    }
    func status(visitID: String) async throws -> RemoteVisitStatus { try await resolve().status(visitID: visitID) }
}

/// Agent E: bundled standard lists + merge with the office (plan gen) questions (extra items only come from the server).
struct AgentEChecklists: ChecklistProviding {
    func checklist(for jobType: JobType, questions: SiteQuestionSet?) throws -> (version: String, items: [ChecklistEntry]) {
        let std = try StandardChecklists.list(for: jobType)
        return (std.version, ChecklistMerge.merge(standard: std.items, questions: questions, fable: []))
    }
}

struct AgentEReviewGate: ReviewGating {
    func evaluate(_ draft: VisitDraft) -> ReviewOutcome {
        let r = ReviewGate.evaluate(draft)
        // UX-S10: keep what each message is about, so the review can open its step.
        var targets: [String: ReviewTarget] = [:]
        for i in r.blocking where targets[i.message] == nil {
            targets[i.message] = ReviewTarget(itemID: i.itemID, elementID: i.elementID)
        }
        return ReviewOutcome(canSeal: r.canSeal, blocking: r.blocking.map(\.message), warnings: r.warnings.map(\.message),
                             targets: targets)
    }
}

/// Agent E's AnswerRecorder writes the answer AND the matching elements from one record.
struct AgentEAnswerRecorder: AnswerRecording {
    func changes(for answer: SiteAnswer, question: SiteQuestion, draft: VisitDraft) throws -> [VisitChange] {
        let evidence = Evidence(method: answer.method, methodByField: answer.methodByField, photos: answer.photos,
                                recordedBy: answer.answeredBy, recordedAt: answer.answeredAt,
                                nullReasons: answer.nullReasons, note: answer.note)
        return try AnswerRecorder.record(question, values: answer.answer, nullReason: answer.nullReason,
                                         elementIDs: answer.elementIDs, evidence: evidence,
                                         photoNullReason: answer.photoNullReason, in: draft)
    }
}

/// Screens' log calls go to Agent A's on-disk app log (scrubbed there, sent to the server later).
final class AppFlowLog: FlowLog {
    let log: AppLog
    init(log: AppLog) { self.log = log }
    func log(_ event: LogEvent, _ fields: [String: String]) {
        var f = fields.mapValues { JSONValue.string($0) }
        let visitID = fields["visit_id"], project = fields["project_number"]
        let code = fields["code"].flatMap(ErrorCode.init(rawValue:))
        f["visit_id"] = nil; f["project_number"] = nil; f["code"] = nil
        let name = event.rawValue
        let level: LogLevel = ["failed", "invalid", "truncated", "stuck", "blocked", "denied", "unavailable"]
            .contains { name.contains($0) } ? .warn : .info
        log.log(event, level: level, visitID: visitID, projectNumber: project, code: code, fields: f)
    }
}

/// v2: FloorPlan's `CaptureEvents` (capture screens) into the app log, through the same scrubbed path as the screens.
final class CaptureLogSink: CaptureEventSink, @unchecked Sendable {
    let flow: AppFlowLog
    init(flow: AppFlowLog) { self.flow = flow }
    func record(_ event: LogEvent, fields: [String: String]) { flow.log(event, fields) }
}

final class LiveDiagnostics: DiagnosticsSource {
    let log: AppLog
    let stamp: CrashReportStamp
    init(log: AppLog, stamp: CrashReportStamp) { self.log = log; self.stamp = stamp }
    var bufferedLogLines: Int { log.pendingEntries().count }
    var droppedLogLines: Int { Int(log.droppedCount) }
    /// B2: from the crash reporter's stamp file (MetricKit, NEEDS DEVICE TEST).
    var lastCrashReportAt: String? { stamp.lastAt }
}
