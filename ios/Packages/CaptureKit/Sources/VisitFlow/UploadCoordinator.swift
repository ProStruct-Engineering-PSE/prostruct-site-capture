import CaptureCore
import CaptureModels
import Foundation

// Lead integration: joins the screens (VisitFlow) to Agent A's store, assembler and upload queue.
// - `SealingWriter` wraps a VisitSession: when a visit is sealed (or linked to a project after sealing), it builds
//   the package and queues it, then asks the app to run the queue.
// - `UploadCoordinator` is the screens' UploadStatusSource: real phases from the queue files, and the free-space rule
//   from Agent A's DeletionPolicy (server says finalized + every file verified + the engineer confirmed + no
//   correction in progress).

public final class UploadCoordinator: UploadStatusSource, @unchecked Sendable {
    public let store: VisitStore
    public let queue: UploadQueue
    let transport: UploadTransport
    let log: FlowLog?
    private let lock = NSLock()
    private var remote: [String: RemoteVisitStatus] = [:]
    /// Set by the app: run the queue now (e.g. UploadScheduler.kick). Called after a visit is queued.
    public var onQueued: (@Sendable () -> Void)?
    /// Set by the app: who is signed in (AS-7). When set and not nil, only that engineer's visits are uploaded: the
    /// server registers a visit under the session's engineer and refuses a manifest naming someone else, which
    /// would block the visit for good. Other engineers' visits wait until they sign in on this device.
    public var signedInEngineerID: (@Sendable () -> String?)?
    /// v2: the network kind (the app sets its NWPathMonitor-backed source; the same one the queue uses).
    public var network: NetworkStatusSource = AlwaysUnmetered()

    private let notifications: NotificationCenter
    private var signInObserver: NSObjectProtocol?

    /// `notifications` is where `SessionKeeper` announces a sign-in (`.siteCaptureSignedIn`); uploads paused for
    /// sign-in resume then.
    public init(store: VisitStore, queue: UploadQueue, transport: UploadTransport, log: FlowLog? = nil,
                notifications: NotificationCenter = .default) {
        self.store = store; self.queue = queue; self.transport = transport; self.log = log
        self.notifications = notifications
        signInObserver = notifications.addObserver(forName: .siteCaptureSignedIn, object: nil, queue: nil) { [weak self] _ in
            guard let self else { return }
            Task { await self.resumeAfterSignIn() }
        }
    }

    deinit {
        if let o = signInObserver { notifications.removeObserver(o) }
    }

    /// The engineer signed in again: un-pause every visit waiting with "Sign in to upload" and run the queue now
    /// (through the app's scheduler when it is set, as after sealing; otherwise directly).
    public func resumeAfterSignIn() async {
        try? await queue.resumeAfterSignIn()
        if let kick = onQueued { kick() } else { await runAll(ignoringBackoff: true) }
    }

    /// Wrap a session so sealing queues the upload.
    public func writer(for session: VisitSession) -> VisitWriter { SealingWriter(session: session, coordinator: self) }

    private var building: [String: Task<Bool, Error>] = [:]

    /// Build and queue the package of a sealed, linked visit. Idempotent, and one build per visit at a time: a second
    /// caller waits for the running build instead of writing the same package folder at the same moment.
    @discardableResult
    public func queueIfReady(_ session: VisitSession) async throws -> Bool {
        let task = buildTask(for: session)
        defer { finishBuild(session.visitID, task) }
        return try await task.value
    }

    private func buildTask(for session: VisitSession) -> Task<Bool, Error> {
        lock.lock(); defer { lock.unlock() }
        if let t = building[session.visitID] { return t }
        let t = Task { try await self.build(session) }
        building[session.visitID] = t
        return t
    }

    private func finishBuild(_ visitID: String, _ task: Task<Bool, Error>) {
        lock.lock(); defer { lock.unlock() }
        if building[visitID] == task { building[visitID] = nil }
    }

    private func build(_ session: VisitSession) async throws -> Bool {
        let d = session.draft
        guard d.state == .sealed, let pn = d.project.projectNumber, Identifiers.isProjectNumber(pn) else { return false }
        let pkg = try PackageAssembler.assemble(session: session)
        try await queue.enqueue(pkg)
        log?.log(.packageAssembled, ["visit_id": d.visitID, "project_number": pn, "files": "\(pkg.files.count)"])
        onQueued?()
        return true
    }

    /// Queue every sealed, linked visit that has no upload queue yet (the app may have died between sealing and
    /// building the package, or the build failed, e.g. disk full). Safe to call often.
    public func queuePending() async {
        for s in (try? store.listVisits()) ?? [] where s.state == .sealed && s.projectNumber != nil && !s.localFilesDeleted {
            let folder = store.visitFolder(s.visitID)
            guard ((try? UploadQueueFile.load(visitFolder: folder, fileSystem: RealFileSystem())) ?? nil) == nil,
                  let session = try? store.open(visitID: s.visitID) else { continue }
            do { try await queueIfReady(session) } catch {
                log?.log(.packageInvalid, ["visit_id": s.visitID, "code": ErrorCode.packageInvalid.rawValue])
            }
        }
    }

    /// Queue anything pending, run every queued upload once, then refresh the server status of visits that finished
    /// (for the free-space rules).
    public func runAll(ignoringBackoff: Bool = false) async {
        await queuePending()
        let statuses: [UploadStatus]
        if let who = signedInEngineerID?() {
            let store = self.store
            statuses = await queue.runAll(ignoringBackoff: ignoringBackoff) { store.engineerID(of: $0) == who }
        } else {
            statuses = await queue.runAll(ignoringBackoff: ignoringBackoff)
        }
        for s in statuses where s.phase == .uploaded { await refreshRemote(visitID: s.visitID) }
    }

    public func refreshRemote(visitID: String) async {
        guard let s = try? await transport.status(visitID: visitID) else { return }
        setRemote(s, for: visitID)
    }

    private func setRemote(_ s: RemoteVisitStatus, for visitID: String) { lock.lock(); remote[visitID] = s; lock.unlock() }

    func remoteStatus(_ visitID: String) -> RemoteVisitStatus? { lock.lock(); defer { lock.unlock() }; return remote[visitID] }

    // MARK: UploadStatusSource

    public func phase(for visitID: String) -> UploadDisplayPhase {
        guard let s = (try? store.listVisits())?.first(where: { $0.visitID == visitID }) else { return .savedOnDevice }
        if s.localFilesDeleted { return .spaceFreed }
        if s.state == .inProgress { return .notFinished }
        if s.projectNumber == nil { return .blocked(.visitNotLinked) }
        return Self.map(s.uploadPhase)
    }

    /// UX-S15 "Upload now": run the queue now, ignoring the retry wait.
    public func uploadNow() {
        if let kick = onQueued { kick() } else { Task { await self.runAll(ignoringBackoff: true) } }
    }

    public func canFreeSpace(visitID: String) -> Bool {
        DeletionPolicy.canDeleteLocal(visitID: visitID, in: store, serverStatus: remoteStatus(visitID),
                                      engineerConfirmed: true).allowed
    }

    /// Called only after the engineer confirmed in the app.
    public func freeSpace(visitID: String) throws {
        let decision = DeletionPolicy.canDeleteLocal(visitID: visitID, in: store, serverStatus: remoteStatus(visitID),
                                                     engineerConfirmed: true)
        guard decision.allowed else { throw ServerError(code: .badRequest) }
        try store.freeLocalFiles(visitID: visitID, decision: decision)
        log?.log(.storeLocalDeleted, ["visit_id": visitID])
    }

    /// v2: video bytes of the visit waiting for Wi-Fi now.
    public func waitingForWiFiBytes(visitID: String) -> Int64 {
        guard let q = (try? UploadQueueFile.load(visitFolder: store.visitFolder(visitID), fileSystem: RealFileSystem())) ?? nil,
              !q.finalized else { return 0 }
        return q.waitingForWiFiBytes(network: network.current())
    }

    /// v2: the engineer confirmed "Send now" in the "Upload video on cellular" dialog: allow cellular for the visit's
    /// video and run its upload now.
    public func allowCellularVideo(visitID: String) async throws {
        try await queue.allowCellularVideo(visitID: visitID)
        await queue.run(visitID: visitID, ignoringBackoff: true)
    }

    public static func map(_ p: UploadPhase) -> UploadDisplayPhase {
        switch p {
        case .savedOnDevice: return .savedOnDevice
        case .uploading(let percent): return .uploading(percent: Int(percent.rounded(.down)))
        case .uploaded: return .uploaded
        case .needsSignIn: return .needsSignIn
        case .blocked(let code): return .blocked(code)
        }
    }
}

/// A VisitWriter that queues the upload when the visit is sealed, or linked after sealing.
public final class SealingWriter: VisitWriter {
    public let session: VisitSession
    let coordinator: UploadCoordinator
    init(session: VisitSession, coordinator: UploadCoordinator) { self.session = session; self.coordinator = coordinator }

    public var draft: VisitDraft { session.draft }

    public func apply(_ change: VisitChange) throws {
        try session.apply(change)
        let queueNow: Bool
        switch change {
        case .seal: queueNow = true
        case .linkProject: queueNow = session.draft.state == .sealed
        default: queueNow = false
        }
        guard queueNow else { return }
        let session = self.session, coordinator = self.coordinator
        Task {
            do { try await coordinator.queueIfReady(session) } catch {
                coordinator.log?.log(.packageInvalid, ["visit_id": session.visitID, "code": ErrorCode.packageInvalid.rawValue])
            }
        }
    }

    public func saveFile(_ data: Data, at relativePath: String) throws { try session.saveFile(data, at: relativePath) }
    public func importFile(from url: URL, to relativePath: String) throws { try session.importFile(from: url, to: relativePath) }
    public func fileURL(_ relativePath: String) -> URL { session.fileURL(relativePath) }
}
