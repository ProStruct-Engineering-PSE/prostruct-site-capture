import CaptureModels
import Foundation

// Upload queue (docs/OFFLINE_AND_UPLOAD.md §3). Per visit: register, get signed URLs in batches of 50, PUT each file,
// verify, then finalize with the manifest (manifest LAST, never uploaded as a file). Every state change is saved
// atomically to `<visit>/upload/queue.json` before the next network call, so the app can be killed at any point and
// carry on from disk.

/// What the engineer sees for a visit.
public enum UploadPhase: Codable, Equatable, Sendable {
    /// Sealed (or still being captured) and not yet sent: "Saved on iPad".
    case savedOnDevice
    /// "Uploading 63%": by bytes. Stays below 100 until the server has written the manifest.
    case uploading(percent: Double)
    /// The server wrote manifest.json: the package is complete.
    case uploaded
    /// The session expired: "Sign in to upload". Captures are safe.
    case needsSignIn
    /// A problem a retry won't fix (e.g. PACKAGE_INVALID). Shown with the code's user message; Talha is alerted.
    case blocked(ErrorCode)
}

public enum FileUploadState: Codable, Equatable, Sendable {
    case pending
    case urlIssued
    case uploading
    case uploaded
    case verified
    case failed(code: ErrorCode, attempts: Int)
}

public struct QueuedFile: Codable, Equatable, Sendable {
    public var file: FileToUpload
    public var state: FileUploadState
    /// Failed attempts so far (an expired URL is not a failure).
    public var attempts: Int
    public var uploadURL: UploadURL?
    /// v2: a large file's resumable session and the offset storage last reported (nil for v1 single-PUT files).
    public var resumable: ResumableProgress?
    public init(file: FileToUpload) {
        self.file = file; self.state = .pending; self.attempts = 0; self.uploadURL = nil; self.resumable = nil
    }
    enum CodingKeys: String, CodingKey { case file, state, attempts, uploadURL, resumable }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        file = try c.decode(FileToUpload.self, forKey: .file)
        state = try c.decode(FileUploadState.self, forKey: .state)
        attempts = try c.decode(Int.self, forKey: .attempts)
        uploadURL = try c.decodeIfPresent(UploadURL.self, forKey: .uploadURL)
        resumable = try c.decodeIfPresent(ResumableProgress.self, forKey: .resumable)
    }
}

/// The persisted queue of one visit.
public struct UploadQueueFile: Codable, Equatable, Sendable {
    public var visitID: String
    public var projectNumber: String
    public var replaces: String?
    /// Package folder relative to the visit folder (never an absolute path: the app container path can change).
    public var packagePath: String
    public var files: [QueuedFile]
    public var registered: Bool
    public var finalized: Bool
    public var pausedForSignIn: Bool
    public var blockedCode: ErrorCode?
    public var lastError: ErrorCode?
    /// Failed runs in a row (drives the backoff).
    public var consecutiveFailures: Int
    public var nextAttemptAt: Date?
    /// v2: the engineer tapped "Upload video on cellular" for this visit.
    public var cellularVideoAllowed: Bool = false

    enum CodingKeys: String, CodingKey {
        case visitID, projectNumber, replaces, packagePath, files, registered, finalized, pausedForSignIn, blockedCode
        case lastError, consecutiveFailures, nextAttemptAt, cellularVideoAllowed
    }

    public var totalBytes: Int64 { files.reduce(0) { $0 + $1.file.bytes } }

    public var phase: UploadPhase { phase(inFlightBytes: 0) }

    func phase(inFlightBytes: Int64) -> UploadPhase {
        if finalized { return .uploaded }
        if let c = blockedCode { return .blocked(c) }
        if pausedForSignIn { return .needsSignIn }
        guard registered else { return .savedOnDevice }
        let done = files.filter { $0.state == .uploaded || $0.state == .verified }.reduce(Int64(0)) { $0 + $1.file.bytes }
            + files.filter { $0.state != .uploaded && $0.state != .verified }.reduce(Int64(0)) { $0 + ($1.resumable?.committedBytes ?? 0) }
        let total = max(1, totalBytes)
        let pct = 100 * Double(min(total, done + inFlightBytes)) / Double(total)
        return .uploading(percent: min(99, (pct * 10).rounded(.down) / 10))
    }

    static func url(visitFolder: URL) -> URL {
        visitFolder.appendingPathComponent(VisitFiles.upload).appendingPathComponent("queue.json")
    }

    public static func load(visitFolder: URL, fileSystem: FileSystem) throws -> UploadQueueFile? {
        let u = url(visitFolder: visitFolder)
        guard fileSystem.fileExists(u) else { return nil }
        return try JSONDecoder().decode(UploadQueueFile.self, from: fileSystem.read(u))
    }

    func save(visitFolder: URL, fileSystem: FileSystem) throws {
        let dir = visitFolder.appendingPathComponent(VisitFiles.upload)
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys]
        try fileSystem.writeAtomically(try e.encode(self), to: Self.url(visitFolder: visitFolder),
                                       tempDirectory: dir.appendingPathComponent(VisitFiles.tmp))
    }
}

extension UploadQueueFile {
    /// Old queue files (v1) have no v2 fields: they load with defaults.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        visitID = try c.decode(String.self, forKey: .visitID)
        projectNumber = try c.decode(String.self, forKey: .projectNumber)
        replaces = try c.decodeIfPresent(String.self, forKey: .replaces)
        packagePath = try c.decode(String.self, forKey: .packagePath)
        files = try c.decode([QueuedFile].self, forKey: .files)
        registered = try c.decode(Bool.self, forKey: .registered)
        finalized = try c.decode(Bool.self, forKey: .finalized)
        pausedForSignIn = try c.decode(Bool.self, forKey: .pausedForSignIn)
        blockedCode = try c.decodeIfPresent(ErrorCode.self, forKey: .blockedCode)
        lastError = try c.decodeIfPresent(ErrorCode.self, forKey: .lastError)
        consecutiveFailures = try c.decode(Int.self, forKey: .consecutiveFailures)
        nextAttemptAt = try c.decodeIfPresent(Date.self, forKey: .nextAttemptAt)
        cellularVideoAllowed = try c.decodeIfPresent(Bool.self, forKey: .cellularVideoAllowed) ?? false
    }

    func isDone(_ i: Int) -> Bool { files[i].state == .uploaded || files[i].state == .verified }

    /// Bytes of video files not yet uploaded that wait for Wi-Fi on this network.
    public func waitingForWiFiBytes(network: NetworkKind) -> Int64 {
        guard network != .unmetered, !cellularVideoAllowed else { return 0 }
        return files.indices.filter { !isDone($0) && ResumablePolicy.isWiFiOnly(contentType: files[$0].file.contentType) }
            .reduce(Int64(0)) { $0 + files[$1].file.bytes }
    }
}

/// Status for the upload screen.
public struct UploadStatus: Equatable, Sendable {
    public var visitID: String
    public var phase: UploadPhase
    /// When the next automatic retry is due (nil = none scheduled).
    public var nextAttemptAt: Date?
    /// The last error (its `userMessage` is shown with the retry time).
    public var lastError: ErrorCode?
    public var filesTotal: Int
    public var filesVerified: Int
    /// v2: video bytes waiting for Wi-Fi ("video waits for Wi-Fi"); 0 when nothing waits.
    public var waitingForWiFiBytes: Int64 = 0
}

/// What a PUT achieved.
public enum PutOutcome: String, Codable, Equatable, Sendable {
    case stored
    /// HTTP 412: the object is already there (an earlier PUT got through). Counts as done after verify.
    case alreadyExists
}

/// POST /visits body.
public struct RegisterVisitRequest: Codable, Equatable, Sendable {
    public var visitID: String
    public var projectNumber: String
    public var filesTotal: Int
    public var replaces: String?
    public init(visitID: String, projectNumber: String, filesTotal: Int, replaces: String?) {
        self.visitID = visitID; self.projectNumber = projectNumber; self.filesTotal = filesTotal; self.replaces = replaces
    }
    enum CodingKeys: String, CodingKey {
        case visitID = "visit_id", projectNumber = "project_number", filesTotal = "files_total", replaces
    }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(visitID, forKey: .visitID); try c.encode(projectNumber, forKey: .projectNumber)
        try c.encode(filesTotal, forKey: .filesTotal); try c.encode(replaces, forKey: .replaces)
    }
}

/// The network side of uploading. Errors are `ServerError` with a contract code; anything else counts as
/// `UPLOAD_NETWORK`. `HTTPUploadTransport` is the real one; the iOS background-session one is in ios/App/Platform.
public protocol UploadTransport: Sendable {
    func registerVisit(_ request: RegisterVisitRequest) async throws -> RemoteVisitStatus
    /// At most 50 files per call.
    func requestUploadURLs(visitID: String, files: [FileToUpload]) async throws -> [UploadURL]
    /// PUT the file to the signed URL with exactly its headers.
    func put(fileAt url: URL, to target: UploadURL, visitID: String) async throws -> PutOutcome
    func verify(visitID: String, paths: [String]) async throws -> [RemoteFileStatus]
    /// `manifest` is the manifest.json bytes from the package folder.
    func finalize(visitID: String, manifest: Data) async throws -> RemoteVisitStatus
    func status(visitID: String) async throws -> RemoteVisitStatus
}

/// Runs uploads. An actor, and one run per visit at a time: an actor alone is not enough, because it lets a second
/// call in while the first waits on the network, so two triggers (app launch + network back, which iOS reports right at
/// launch) would upload the same visit twice at once. `run` makes the second caller wait for the first.
public actor UploadQueue {
    public let visitsRoot: URL
    private let fs: FileSystem
    private let transport: UploadTransport
    private let clock: ClockSource
    private let random: RandomSource
    private let backoff: Backoff
    private let log: AppLog?
    /// v2: nil = every file uses the v1 single PUT.
    private let resumableTransport: ResumableTransport?
    /// v2: the "3D scans and video" setting (D-29). Off = no resumable sessions and no Wi-Fi rule: every file goes by
    /// the v1 single signed PUT, exactly like v1 (review C). Read on every run, so the setting applies at once.
    private let v2Enabled: @Sendable () -> Bool
    private let networkSource: NetworkStatusSource
    private var resumable: ResumableTransport? { v2Enabled() ? resumableTransport : nil }
    private var network: NetworkStatusSource { V2GatedNetwork(networkSource, v2Enabled: v2Enabled) }
    public static let batchSize = 50
    /// A URL this close to expiry is renewed before the PUT.
    public static let urlSafetyMargin: TimeInterval = 60
    private var inFlight: [String: [String: Int64]] = [:]
    /// The run in progress for each visit.
    private var running: [String: Task<UploadStatus?, Never>] = [:]

    public init(visitsRoot: URL, transport: UploadTransport, fileSystem: FileSystem = RealFileSystem(),
                clock: ClockSource = SystemClock(), random: RandomSource = SystemRandom(), backoff: Backoff = Backoff(),
                log: AppLog? = nil, resumable: ResumableTransport? = nil, network: NetworkStatusSource = AlwaysUnmetered(),
                v2Enabled: @escaping @Sendable () -> Bool = { true }) {
        self.visitsRoot = visitsRoot; self.transport = transport; self.fs = fileSystem; self.clock = clock
        self.random = random; self.backoff = backoff; self.log = log; self.resumableTransport = resumable
        self.networkSource = network; self.v2Enabled = v2Enabled
    }

    public init(store: VisitStore, transport: UploadTransport, clock: ClockSource = SystemClock(),
                random: RandomSource = SystemRandom(), backoff: Backoff = Backoff(),
                resumable: ResumableTransport? = nil, network: NetworkStatusSource = AlwaysUnmetered(),
                v2Enabled: @escaping @Sendable () -> Bool = { true }) {
        self.init(visitsRoot: store.root, transport: transport, fileSystem: store.fs, clock: clock, random: random,
                  backoff: backoff, log: store.log, resumable: resumable, network: network, v2Enabled: v2Enabled)
    }

    private func folder(_ visitID: String) -> URL { visitsRoot.appendingPathComponent(visitID, isDirectory: true) }

    // MARK: public API

    /// Queue an assembled package. Idempotent: an existing queue is kept as it is.
    public func enqueue(_ package: AssembledPackage) throws {
        let f = folder(package.visitID)
        if try UploadQueueFile.load(visitFolder: f, fileSystem: fs) != nil { return }
        let files = package.files.filter { $0.path != PackageFormat.manifest }  // the manifest goes with finalize
        let q = UploadQueueFile(visitID: package.visitID, projectNumber: package.projectNumber, replaces: package.replaces,
                                packagePath: "\(VisitFiles.package)/\(package.visitID)", files: files.map(QueuedFile.init),
                                registered: false, finalized: false, pausedForSignIn: false, blockedCode: nil,
                                lastError: nil, consecutiveFailures: 0, nextAttemptAt: nil)
        try q.save(visitFolder: f, fileSystem: fs)
    }

    public func status(visitID: String) -> UploadStatus? {
        guard let q = try? UploadQueueFile.load(visitFolder: folder(visitID), fileSystem: fs) else { return nil }
        return status(q)
    }

    /// Visits with a queue on disk.
    public func queuedVisitIDs() -> [String] {
        ((try? fs.contentsOfDirectory(visitsRoot)) ?? []).filter {
            Identifiers.isVisitID($0) && fs.fileExists(UploadQueueFile.url(visitFolder: folder($0)))
        }
    }

    /// Run every queued visit that is due. Call at launch and when `nextWake` passes. When the network comes back,
    /// pass `ignoringBackoff: true` so waiting visits go now (signed-out and blocked visits still wait).
    @discardableResult
    public func runAll(ignoringBackoff: Bool = false,
                       including: @Sendable (String) -> Bool = { _ in true }) async -> [UploadStatus] {
        var out: [UploadStatus] = []
        for id in queuedVisitIDs() where including(id) { if let s = await run(visitID: id, ignoringBackoff: ignoringBackoff) { out.append(s) } }
        return out
    }

    /// The earliest scheduled retry over all visits (for a timer).
    public func nextWake() -> Date? {
        queuedVisitIDs().compactMap { id -> Date? in
            guard let q = try? UploadQueueFile.load(visitFolder: folder(id), fileSystem: fs),
                  !q.finalized, q.blockedCode == nil, !q.pausedForSignIn else { return nil }
            return q.nextAttemptAt
        }.min()
    }

    /// After the engineer signs in again: un-pause every visit and retry now.
    public func resumeAfterSignIn() throws {
        for id in queuedVisitIDs() {
            guard var q = try UploadQueueFile.load(visitFolder: folder(id), fileSystem: fs), q.pausedForSignIn else { continue }
            q.pausedForSignIn = false; q.nextAttemptAt = nil
            try q.save(visitFolder: folder(id), fileSystem: fs)
        }
    }

    /// The engineer tapped "Upload video on cellular" (and confirmed): this visit's video may now use cellular data.
    /// Run the visit afterwards (`run(visitID:ignoringBackoff: true)`).
    public func allowCellularVideo(visitID: String) throws {
        guard var q = try UploadQueueFile.load(visitFolder: folder(visitID), fileSystem: fs) else { return }
        guard !q.cellularVideoAllowed else { return }
        let waiting = q.waitingForWiFiBytes(network: network.current())
        q.cellularVideoAllowed = true
        q.nextAttemptAt = nil
        if q.lastError == .uploadWaitingForWifi { q.lastError = nil }
        try q.save(visitFolder: folder(visitID), fileSystem: fs)
        log?.log(.uploadCellularAllowed, visitID: visitID, projectNumber: q.projectNumber,
                 fields: ["bytes": .number(Double(waiting))])
    }

    /// A person fixed the cause of a block (e.g. linked the project): try again.
    public func retryBlocked(visitID: String) throws {
        guard var q = try UploadQueueFile.load(visitFolder: folder(visitID), fileSystem: fs) else { return }
        q.blockedCode = nil; q.nextAttemptAt = nil; q.consecutiveFailures = 0
        try q.save(visitFolder: folder(visitID), fileSystem: fs)
    }

    /// Bytes sent so far for a file in flight (from a URLSession delegate), for the percentage.
    public func reportProgress(visitID: String, path: String, sentBytes: Int64) {
        inFlight[visitID, default: [:]][path] = sentBytes
    }

    /// A background upload finished while the app was not running (iOS relaunched it): record the result.
    /// `outcome` nil = it failed; the file goes back to pending and is retried.
    public func reconcile(visitID: String, path: String, outcome: PutOutcome?) throws {
        guard var q = try UploadQueueFile.load(visitFolder: folder(visitID), fileSystem: fs),
              let i = q.files.firstIndex(where: { $0.file.path == path }) else { return }
        guard q.files[i].state != .verified else { return }
        if outcome != nil {
            q.files[i].state = .uploaded
            log?.log(.uploadFileDone, visitID: visitID, projectNumber: q.projectNumber, fields: ["path": .string(path)])
        } else {
            q.files[i].state = .pending; q.files[i].uploadURL = nil
        }
        try q.save(visitFolder: folder(visitID), fileSystem: fs)
    }

    // MARK: the state machine

    private struct Stop: Error { var code: ErrorCode }

    /// Do as much as possible for one visit now. Returns nil if the visit has no queue. If a run for this visit is in
    /// progress, waits for it (and returns its result) instead of running alongside it; a caller that ignores the
    /// backoff (network back) then runs once more if needed.
    @discardableResult
    public func run(visitID: String, ignoringBackoff: Bool = false) async -> UploadStatus? {
        if let current = running[visitID] {
            let result = await current.value
            if !ignoringBackoff || result?.phase == .uploaded { return result }
            if let next = running[visitID] { return await next.value }
        }
        let task = Task { await self.runOnce(visitID: visitID, ignoringBackoff: ignoringBackoff) }
        running[visitID] = task
        let result = await task.value
        if running[visitID] == task { running[visitID] = nil }
        return result
    }

    private func runOnce(visitID: String, ignoringBackoff: Bool) async -> UploadStatus? {
        let f = folder(visitID)
        guard var q = try? UploadQueueFile.load(visitFolder: f, fileSystem: fs) else { return nil }
        if q.finalized || q.blockedCode != nil || q.pausedForSignIn { return status(q) }
        let now = clock.now()
        // A retry scheduled further ahead than the longest backoff means the clock moved backwards: retry now.
        if !ignoringBackoff, let next = q.nextAttemptAt, now < next,
           next.timeIntervalSince(now) <= backoff.cap * (1 + backoff.jitter) { return status(q) }

        // After a restart, a file caught mid-PUT is sent again (a 412 tells us it had arrived). A resumable file goes
        // back to pending and resumes from the offset storage reports.
        for i in q.files.indices where q.files[i].state == .uploading {
            q.files[i].state = usesResumable(q.files[i]) ? .pending : .urlIssued
        }

        var progressed = false
        let registeredBefore = q.registered
        do {
            do {
                try await steps(&q, folder: f, progressed: &progressed)
            } catch let stop as Stop where stop.code == .visitNotFound && registeredBefore {
                // Registered in an earlier run, but now the server does not know the visit (it restarted with its
                // record lost). Registration is idempotent: register again and carry on, once. A second
                // VISIT_NOT_FOUND right after registering is a server fault and blocks the visit (alert).
                log?.log(.uploadFileFailed, level: .warn, visitID: visitID, projectNumber: q.projectNumber,
                         code: .visitNotFound, fields: ["action": .string("register_again")])
                q.registered = false
                try await steps(&q, folder: f, progressed: &progressed)
            }
            q.consecutiveFailures = 0; q.nextAttemptAt = nil; q.lastError = nil
        } catch let stop as Stop {
            handle(stop.code, &q, progressed: progressed)
        } catch {
            handle(.storeWriteFailed, &q, progressed: progressed)
        }
        inFlight[visitID] = nil
        try? q.save(visitFolder: f, fileSystem: fs)
        let st = status(q)
        log?.log(.uploadQueueStatus, visitID: visitID, projectNumber: q.projectNumber, code: q.lastError,
                 fields: ["files_total": .number(Double(st.filesTotal)),
                          "files_verified": .number(Double(st.filesVerified)),
                          "phase": .string(Self.phaseName(st.phase))])
        return st
    }

    private func status(_ q: UploadQueueFile) -> UploadStatus {
        let flying = inFlight[q.visitID]?.values.reduce(0, +) ?? 0
        return UploadStatus(visitID: q.visitID, phase: q.phase(inFlightBytes: flying),
                            nextAttemptAt: q.finalized ? nil : q.nextAttemptAt, lastError: q.lastError,
                            filesTotal: q.files.count, filesVerified: q.files.filter { $0.state == .verified }.count,
                            waitingForWiFiBytes: q.finalized ? 0 : q.waitingForWiFiBytes(network: network.current()))
    }

    static func phaseName(_ p: UploadPhase) -> String {
        switch p {
        case .savedOnDevice: return "saved_on_device"
        case .uploading: return "uploading"
        case .uploaded: return "uploaded"
        case .needsSignIn: return "needs_sign_in"
        case .blocked: return "blocked"
        }
    }

    private func handle(_ code: ErrorCode, _ q: inout UploadQueueFile, progressed: Bool) {
        q.lastError = code
        switch code {
        case .authSessionExpired:
            q.pausedForSignIn = true; q.nextAttemptAt = nil
            log?.log(.authSessionExpired, level: .warn, visitID: q.visitID, projectNumber: q.projectNumber, code: code)
        case .uploadWaitingForWifi:
            // Not a failure: everything else is up; the video goes when Wi-Fi is back (the app runs the queue on
            // every network change) or when the engineer allows cellular.
            q.nextAttemptAt = nil
            if progressed { q.consecutiveFailures = 0 }
        case _ where code.retry == .never || code == .visitNotLinked:
            q.blockedCode = code; q.nextAttemptAt = nil
            log?.log(code == .packageInvalid ? .packageInvalid : .uploadFileFailed, level: .error, visitID: q.visitID,
                     projectNumber: q.projectNumber, code: code, fields: ["blocked": .bool(true)])
        default:
            q.consecutiveFailures = progressed ? 1 : q.consecutiveFailures + 1
            let delay = backoff.delay(attempt: q.consecutiveFailures, unit: random.nextUnit())
            q.nextAttemptAt = clock.now().addingTimeInterval(delay)
            log?.log(.uploadRetryScheduled, level: .info, visitID: q.visitID, projectNumber: q.projectNumber, code: code,
                     fields: ["delay_s": .number(delay.rounded()), "attempt": .number(Double(q.consecutiveFailures))])
        }
    }

    private func save(_ q: UploadQueueFile, _ f: URL) throws {
        do { try q.save(visitFolder: f, fileSystem: fs) } catch { throw Stop(code: .storeWriteFailed) }
    }

    /// Calls the transport and turns any error into a contract code.
    private func call<T>(_ body: () async throws -> T) async throws -> T {
        do { return try await body() } catch let e as ServerError { throw Stop(code: e.code) } catch is CancellationError {
            throw Stop(code: .uploadNetwork)
        } catch { throw Stop(code: .uploadNetwork) }
    }

    /// v2: does this file go through a resumable session? Only with a resumable transport, for files over the
    /// threshold (or already started that way).
    private func usesResumable(_ f: QueuedFile) -> Bool {
        resumable != nil && (ResumablePolicy.isResumable(bytes: f.file.bytes) || f.resumable != nil)
    }

    private static func session(_ p: ResumableProgress, _ file: FileToUpload) -> ResumableSession {
        ResumableSession(uploadID: p.uploadID, path: file.path, sessionURL: p.sessionURL, bytes: file.bytes,
                         offsetBytes: p.committedBytes, chunkBytes: ResumablePolicy.chunkBytes, state: .active,
                         expiresAt: p.expiresAt)
    }

    /// One large file through a resumable session (docs/V2_ARCHITECTURE.md §7.2). The offset always comes from storage;
    /// it is saved to queue.json after every chunk, so a kill resumes from there (never from 0 unless the session is
    /// gone). A session gone or near expiry means a new session, not a failure. The session URL is never logged.
    private func uploadResumable(_ q: inout UploadQueueFile, index i: Int, folder f: URL,
                                 progressed: inout Bool) async throws {
        guard let rt = resumable else { return }
        let vid = q.visitID, pn = q.projectNumber
        let file = q.files[i].file
        let local = f.appendingPathComponent(q.packagePath).appendingPathComponent(file.path)
        let fields: [String: JSONValue] = ["path": .string(file.path), "bytes": .number(Double(file.bytes))]
        func fieldsWith(_ extra: [String: JSONValue]) -> [String: JSONValue] { fields.merging(extra) { _, b in b } }

        var askStorageFirst = q.files[i].resumable != nil
        if let p = q.files[i].resumable, p.expiresAt.timeIntervalSince(clock.now()) < ResumablePolicy.sessionSafetyMargin {
            log?.log(.uploadResumableSessionExpired, level: .info, visitID: vid, projectNumber: pn,
                     code: .uploadSessionExpired, fields: fieldsWith(["reason": .string("near_expiry")]))
            q.files[i].resumable = nil
            askStorageFirst = false
        }
        q.files[i].state = .uploading
        try save(q, f)

        func finished() throws {
            q.files[i].state = .uploaded
            q.files[i].resumable = nil  // the session URL is a credential: dropped once the object is complete
            progressed = true
            try save(q, f)
            log?.log(.uploadResumableDone, visitID: vid, projectNumber: pn, fields: fields)
            log?.log(.uploadFileDone, visitID: vid, projectNumber: pn,
                     fields: ["path": .string(file.path), "already_there": .bool(false)])
        }
        /// Does the local file still match the manifest? If not, retrying can never work: PACKAGE_INVALID (alert).
        /// Checked whenever storage may have refused the whole object: a checksum refusal, a short read, the final
        /// chunk failing in any way (a background transport may only see "network"), or a session that vanished after
        /// the final chunk (storage forgets a session after refusing its MD5). Never re-send a multi-GB file that can't
        /// succeed.
        func stopIfLocalFileChanged(uploadID: String?) async throws {
            guard !FileDigests.matches(file: local, bytes: file.bytes, sha256: file.sha256, fileSystem: fs) else { return }
            if let uploadID { try? await rt.cancelResumable(visitID: vid, uploadID: uploadID) }
            log?.log(.uploadResumableCancelled, level: .error, visitID: vid, projectNumber: pn,
                     code: .packageInvalid, fields: fieldsWith(["reason": .string("local_file_changed")]))
            throw Stop(code: .packageInvalid)
        }
        func sessionGone() async throws {
            log?.log(.uploadResumableSessionExpired, level: .info, visitID: vid, projectNumber: pn,
                     code: .uploadSessionExpired, fields: fieldsWith(["reason": .string("gone")]))
            // Storage forgets a session after refusing the finished object's MD5: if the final chunk may have been sent,
            // compare the local file before starting again from 0 (mid-file, a gone session is just expired).
            if let p = q.files[i].resumable, p.committedBytes + ResumablePolicy.chunkBytes >= file.bytes {
                try await stopIfLocalFileChanged(uploadID: nil)
            }
            q.files[i].resumable = nil
            try save(q, f)
        }

        var newSessions = 0
        outer: while true {
            if q.files[i].resumable == nil {
                newSessions += 1
                if newSessions > ResumablePolicy.maxNewSessionsPerRun { throw Stop(code: .uploadSessionExpired) }
                let s = try await call { try await rt.startResumable(visitID: vid, file: file) }
                if s.state == .complete { try finished(); return }
                if s.state == .expired { continue outer }
                q.files[i].resumable = ResumableProgress(uploadID: s.uploadID, sessionURL: s.sessionURL,
                                                         committedBytes: max(0, min(s.offsetBytes, file.bytes)),
                                                         expiresAt: s.expiresAt)
                try save(q, f)
                log?.log(.uploadResumableStarted, visitID: vid, projectNumber: pn,
                         fields: fieldsWith(["offset_bytes": .number(Double(s.offsetBytes))]))
                // A repeated start returns the live session: its offset came from storage already.
            } else if askStorageFirst, let p = q.files[i].resumable {
                askStorageFirst = false
                // After a drop, a restart or a background resume: how far did storage get?
                switch try await call({ try await rt.queryOffset(Self.session(p, file)) }) {
                case .complete: try finished(); return
                case .sessionGone: try await sessionGone(); continue outer
                case .committed(let n):
                    q.files[i].resumable?.committedBytes = n
                    try save(q, f)
                    log?.log(.uploadResumableResumed, visitID: vid, projectNumber: pn,
                             fields: fieldsWith(["offset_bytes": .number(Double(n))]))
                }
            }
            guard var p = q.files[i].resumable else { continue outer }
            while p.committedBytes < file.bytes {
                // Wi-Fi went away mid-file: a video stops here (offset saved) until Wi-Fi or "Upload video on cellular".
                if ResumablePolicy.isWiFiOnly(contentType: file.contentType), !q.cellularVideoAllowed,
                   network.current() != .unmetered {
                    q.files[i].state = .pending
                    try save(q, f)
                    log?.log(.uploadWaitingForWifi, visitID: vid, projectNumber: pn, code: .uploadWaitingForWifi,
                             fields: fieldsWith(["offset_bytes": .number(Double(p.committedBytes))]))
                    throw Stop(code: .uploadWaitingForWifi)
                }
                let start = p.committedBytes
                let end = min(start + ResumablePolicy.chunkBytes, file.bytes)
                let outcome: ChunkOutcome
                do {
                    outcome = try await rt.putChunk(fileAt: local, range: start..<end, session: Self.session(p, file))
                } catch {
                    let code = (error as? ServerError)?.code ?? .uploadNetwork
                    if code == .uploadChecksumMismatch || code == .uploadFileMissing || end == file.bytes {
                        // Storage refused the finished object (MD5), the local file is short, or the final chunk
                        // failed: if the local copy no longer matches the manifest, retrying can never work.
                        try await stopIfLocalFileChanged(uploadID: p.uploadID)
                    }
                    if code == .uploadChecksumMismatch || code == .uploadFileMissing {
                        // Same bytes locally: the session is spoiled; start again next time.
                        q.files[i].resumable = nil
                        q.files[i].attempts += 1
                        q.files[i].state = .failed(code: code, attempts: q.files[i].attempts)
                        try save(q, f)
                    }
                    log?.log(.uploadFileFailed, level: .warn, visitID: vid, projectNumber: pn, code: code,
                             fields: fieldsWith(["offset_bytes": .number(Double(start))]))
                    throw Stop(code: code)
                }
                switch outcome {
                case .complete:
                    try finished(); return
                case .sessionGone:
                    try await sessionGone(); continue outer
                case .committed(let n):
                    // The offset always comes from storage, even when it is lower than what was sent.
                    p.shortCommits = n < end ? p.shortCommits + 1 : 0
                    p.committedBytes = max(0, min(n, file.bytes))
                    if n > start { progressed = true }
                    let tooMany = p.shortCommits >= ResumablePolicy.maxShortCommitsInARow
                    if tooMany { p.shortCommits = 0 }
                    q.files[i].resumable = p
                    try save(q, f)
                    log?.log(.uploadResumableChunkDone, visitID: vid, projectNumber: pn,
                             fields: fieldsWith(["offset_bytes": .number(Double(p.committedBytes))]))
                    if tooMany {
                        log?.log(.uploadFileFailed, level: .warn, visitID: vid, projectNumber: pn,
                                 code: .uploadOffsetMismatch, fields: fieldsWith(["offset_bytes": .number(Double(n))]))
                        throw Stop(code: .uploadOffsetMismatch)
                    }
                }
            }
            // Every byte committed but no 200 yet: ask storage once more.
            switch try await call({ try await rt.queryOffset(Self.session(p, file)) }) {
            case .complete: try finished(); return
            case .sessionGone: try await sessionGone(); continue outer
            case .committed: throw Stop(code: .storageUnavailable)
            }
        }
    }

    private func steps(_ q: inout UploadQueueFile, folder f: URL, progressed: inout Bool) async throws {
        let pn = q.projectNumber, vid = q.visitID
        // 1. Register (idempotent on the server).
        if !q.registered {
            let req = RegisterVisitRequest(visitID: vid, projectNumber: pn, filesTotal: q.files.count, replaces: q.replaces)
            let remote = try await call { try await transport.registerVisit(req) }
            q.registered = true
            log?.log(.uploadVisitRegistered, visitID: vid, projectNumber: pn)
            if remote.state == .finalized {
                // Already complete (e.g. local queue state was lost after a successful finalize)? Only if the stored
                // manifest is OURS: ask the server to compare (it answers MANIFEST_EXISTS with "identical"/"different").
                let manifestURL = f.appendingPathComponent(q.packagePath).appendingPathComponent(PackageFormat.manifest)
                guard let manifest = try? fs.read(manifestURL) else { throw Stop(code: .packageInvalid) }
                do { _ = try await transport.finalize(visitID: vid, manifest: manifest) } catch let e as ServerError
                    where e.code == .manifestExists {
                    guard e.details.contains("identical") else {
                        log?.log(.uploadManifestExists, level: .error, visitID: vid, projectNumber: pn,
                                 code: .manifestExists, fields: ["identical": .bool(false)])
                        throw Stop(code: .manifestExists)
                    }
                }
                for i in q.files.indices { q.files[i].state = .verified }
                q.finalized = true
                try save(q, f)
                return
            }
            try save(q, f)
        }

        // v2: large files go through a resumable session (2b); video waits for Wi-Fi unless the engineer allowed
        // cellular for this visit. Neither is part of the v1 single-PUT rounds below.
        let net = network.current()
        let viaSession = Set(q.files.indices.filter { usesResumable(q.files[$0]) })
        let waiting: Set<Int> = net == .unmetered || q.cellularVideoAllowed ? [] : Set(q.files.indices.filter {
            !q.isDone($0) && ResumablePolicy.isWiFiOnly(contentType: q.files[$0].file.contentType)
        })
        let notByPut = viaSession.union(waiting)

        // 2. URLs and PUTs. An expired URL is renewed, not counted as a failure (a few rounds per run).
        var round = 0
        while q.files.indices.contains(where: { !notByPut.contains($0) && !q.isDone($0) }) {
            round += 1
            if round > 3 { throw Stop(code: .uploadUrlExpired) }
            let now = clock.now()
            for i in q.files.indices where q.files[i].state == .urlIssued {
                let exp = q.files[i].uploadURL.flatMap { Timestamps.date($0.expiresAt) } ?? .distantPast
                if exp.timeIntervalSince(now) < Self.urlSafetyMargin { q.files[i].state = .pending; q.files[i].uploadURL = nil }
            }
            let need = q.files.indices.filter {
                guard !notByPut.contains($0) else { return false }
                switch q.files[$0].state { case .pending, .failed: return true; default: return false }
            }
            for chunk in stride(from: 0, to: need.count, by: Self.batchSize) {
                let idx = Array(need[chunk..<min(chunk + Self.batchSize, need.count)])
                let urls = try await call { try await transport.requestUploadURLs(visitID: vid, files: idx.map { q.files[$0].file }) }
                let byPath = Dictionary(urls.map { ($0.path, $0) }, uniquingKeysWith: { a, _ in a })
                for i in idx { if let u = byPath[q.files[i].file.path] { q.files[i].uploadURL = u; q.files[i].state = .urlIssued } }
                try save(q, f)
                log?.log(.uploadUrlIssued, visitID: vid, projectNumber: pn, fields: ["count": .number(Double(urls.count))])
            }
            var expired = false
            var softFailure: ErrorCode?
            for i in q.files.indices where q.files[i].state == .urlIssued && !notByPut.contains(i) {
                guard let target = q.files[i].uploadURL else { q.files[i].state = .pending; continue }
                let path = q.files[i].file.path
                q.files[i].state = .uploading
                try save(q, f)
                log?.log(.uploadFileStarted, level: .debug, visitID: vid, projectNumber: pn, fields: ["path": .string(path)])
                // Only the PUT itself is inside this do/catch: a failure to save our own state afterwards (disk full)
                // is a store error, not a network error, and must not mark a stored file as failed.
                let outcome: PutOutcome
                do {
                    outcome = try await transport.put(fileAt: f.appendingPathComponent(q.packagePath).appendingPathComponent(path),
                                                      to: target, visitID: vid)
                } catch {
                    let code = (error as? ServerError)?.code ?? .uploadNetwork
                    switch code {
                    case .uploadUrlExpired:
                        q.files[i].state = .pending; q.files[i].uploadURL = nil
                        expired = true
                        try save(q, f)
                    case .uploadChecksumMismatch, .storageUnavailable, .serverError, .uploadFileMissing:
                        // A checksum refusal can mean the local copy changed on disk. Check it: if the file no longer
                        // matches the manifest, retrying can never work: stop the visit (PACKAGE_INVALID, alert).
                        if code == .uploadChecksumMismatch {
                            let local = try? FileDigests.of(file: f.appendingPathComponent(q.packagePath)
                                .appendingPathComponent(path), fileSystem: fs)
                            if local?.sha256 != q.files[i].file.sha256 {
                                log?.log(.packageInvalid, level: .error, visitID: vid, projectNumber: pn,
                                         code: .packageInvalid, fields: ["path": .string(path),
                                                                         "reason": .string("local_file_changed")])
                                throw Stop(code: .packageInvalid)
                            }
                        }
                        // This file failed; carry on with the others, then back off.
                        q.files[i].attempts += 1
                        q.files[i].state = .failed(code: code, attempts: q.files[i].attempts)
                        softFailure = softFailure ?? code
                        try save(q, f)
                        log?.log(.uploadFileFailed, level: .warn, visitID: vid, projectNumber: pn, code: code,
                                 fields: ["path": .string(path), "attempts": .number(Double(q.files[i].attempts))])
                    default:
                        // Offline, signed out or a permanent error: stop this run.
                        q.files[i].attempts += 1
                        q.files[i].state = .failed(code: code, attempts: q.files[i].attempts)
                        try save(q, f)
                        log?.log(.uploadFileFailed, level: .warn, visitID: vid, projectNumber: pn, code: code,
                                 fields: ["path": .string(path), "attempts": .number(Double(q.files[i].attempts))])
                        throw Stop(code: code)
                    }
                    continue
                }
                q.files[i].state = .uploaded
                q.files[i].uploadURL = nil
                progressed = true
                try save(q, f)
                log?.log(.uploadFileDone, visitID: vid, projectNumber: pn,
                         fields: ["path": .string(path), "already_there": .bool(outcome == .alreadyExists)])
            }
            if let code = softFailure { throw Stop(code: code) }
            if !expired && q.files.indices.contains(where: { !notByPut.contains($0) && !q.isDone($0) }) {
                // URLs were not issued for some files: try again later.
                throw Stop(code: .uploadUrlExpired)
            }
        }

        // 2b. Large files: resumable sessions, chunk by chunk, offset from storage, saved after every chunk.
        for i in q.files.indices where viaSession.contains(i) && !waiting.contains(i) && !q.isDone(i) {
            try await uploadResumable(&q, index: i, folder: f, progressed: &progressed)
        }

        // 3. Verify what was uploaded.
        let toVerify = q.files.indices.filter { q.files[$0].state == .uploaded }
        for chunk in stride(from: 0, to: toVerify.count, by: Self.batchSize) {
            let idx = Array(toVerify[chunk..<min(chunk + Self.batchSize, toVerify.count)])
            let results = try await call { try await transport.verify(visitID: vid, paths: idx.map { q.files[$0].file.path }) }
            let byPath = Dictionary(results.map { ($0.path, $0) }, uniquingKeysWith: { a, _ in a })
            for i in idx {
                let path = q.files[i].file.path
                if byPath[path]?.state == .verified {
                    q.files[i].state = .verified
                    progressed = true
                    log?.log(.uploadFileVerified, level: .debug, visitID: vid, projectNumber: pn, fields: ["path": .string(path)])
                } else {
                    let code = byPath[path]?.errorCode.flatMap(ErrorCode.init(rawValue:)) ?? .uploadFileMissing
                    q.files[i].attempts += 1
                    q.files[i].state = .failed(code: code, attempts: q.files[i].attempts)
                    q.files[i].uploadURL = nil
                    log?.log(.uploadVerifyFailed, level: .warn, visitID: vid, projectNumber: pn, code: code,
                             fields: ["path": .string(path), "attempts": .number(Double(q.files[i].attempts))])
                }
            }
            try save(q, f)
        }
        if !waiting.isEmpty {
            // Once per run: everything else is up and verified; the video waits for Wi-Fi.
            let bytes = waiting.reduce(Int64(0)) { $0 + q.files[$1].file.bytes }
            log?.log(.uploadWaitingForWifi, visitID: vid, projectNumber: pn, code: .uploadWaitingForWifi,
                     fields: ["files": .number(Double(waiting.count)), "bytes": .number(Double(bytes)),
                              "network": .string(net.rawValue)])
            throw Stop(code: .uploadWaitingForWifi)
        }
        if let bad = q.files.first(where: { $0.state != .verified }) {
            if case .failed(let code, _) = bad.state { throw Stop(code: code) }
            throw Stop(code: .uploadFileMissing)
        }

        // 4. Finalize: only now, with every file verified. The manifest is never PUT as a file.
        let manifestURL = f.appendingPathComponent(q.packagePath).appendingPathComponent(PackageFormat.manifest)
        guard let manifest = try? fs.read(manifestURL) else { throw Stop(code: .packageInvalid) }
        do {
            _ = try await transport.finalize(visitID: vid, manifest: manifest)
            q.finalized = true
            try save(q, f)
            log?.log(.uploadFinalized, visitID: vid, projectNumber: pn)
        } catch let e as ServerError where e.code == .manifestExists {
            // Finalized before (our earlier call got through but the answer was lost)? Only if the server says the
            // stored manifest is IDENTICAL to ours. A different one means this package did not land as sent: block,
            // so the iPad copy is kept and Talha is alerted (never shown as Uploaded).
            let identical = e.details.contains("identical")
            let remote = try await call { try await transport.status(visitID: vid) }
            log?.log(.uploadManifestExists, level: identical && remote.state == .finalized ? .info : .error,
                     visitID: vid, projectNumber: pn, code: .manifestExists,
                     fields: ["server_state": .string(remote.state.rawValue), "identical": .bool(identical)])
            guard identical, remote.state == .finalized else { throw Stop(code: .manifestExists) }
            q.finalized = true
            try save(q, f)
        } catch let e as ServerError where e.code == .uploadFileMissing {
            // The server is missing files we thought verified: send them again.
            let remote = try await call { try await transport.status(visitID: vid) }
            let verified = Set(remote.files.filter { $0.state == .verified }.map(\.path))
            for i in q.files.indices where !verified.contains(q.files[i].file.path) {
                q.files[i].attempts += 1
                q.files[i].state = .failed(code: .uploadFileMissing, attempts: q.files[i].attempts)
            }
            try save(q, f)
            throw Stop(code: .uploadFileMissing)
        } catch let e as ServerError {
            throw Stop(code: e.code)
        } catch let s as Stop {
            throw s
        } catch {
            throw Stop(code: .uploadNetwork)
        }
    }
}
