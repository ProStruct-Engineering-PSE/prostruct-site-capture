import CaptureCore
import CaptureModels
import Foundation
import XCTest
@testable import VisitFlow

// B3: Linux stand-ins for device tests that cross the screens' logic, the store and the upload queue:
//   - T-04 cold start with no network: signed in offline, project cached, a visit starts, captures and finishes, the
//     upload waits, then goes when the network is back;
//   - an expired sign-in with visits waiting: refresh refused, visits stay queued with "Sign in to upload", resume
//     after signing in again, nothing sent twice;
//   - a duplicate upload: the same visit queued from several places at once and finalized twice.
// The real app wiring (ios/App/AppShell/AppWiring.swift) is mirrored with the same VisitFlow/CaptureCore types; the
// device itself (airplane mode, Keychain, background URLSession) stays NEEDS DEVICE TEST.

private let deviceSamplePackage = samplesDir.appendingPathComponent("packages/0000000001/V20261218-K7Q2M9XA")

/// The app's visit repository over the real store, wrapping sessions so sealing queues the upload (as LiveVisitStore).
final class StoreRepository: VisitRepository {
    let store: VisitStore
    let coordinator: UploadCoordinator
    init(store: VisitStore, coordinator: UploadCoordinator) { self.store = store; self.coordinator = coordinator }
    func create(_ draft: VisitDraft) throws -> VisitWriter { coordinator.writer(for: try store.create(draft)) }
    func open(visitID: String) throws -> VisitWriter { coordinator.writer(for: try store.open(visitID: visitID)) }
}

/// Airplane mode for HTTP: every request fails before reaching a server.
struct OfflineHTTPClient: HTTPClient {
    func send(_ request: HTTPRequest) async throws -> HTTPResponse { throw URLError(.notConnectedToInternet) }
    func upload(_ request: HTTPRequest, fromFile file: URL) async throws -> HTTPResponse { throw URLError(.notConnectedToInternet) }
}

/// Upload transport that is offline (the real HTTP transport with no network) until `online` is set.
final class NetworkSwitch: UploadTransport, @unchecked Sendable {
    let offline: UploadTransport
    let online: UploadTransport
    var isOnline = false
    init(offline: UploadTransport, online: UploadTransport) { self.offline = offline; self.online = online }
    var t: UploadTransport { isOnline ? online : offline }
    func registerVisit(_ r: RegisterVisitRequest) async throws -> RemoteVisitStatus { try await t.registerVisit(r) }
    func requestUploadURLs(visitID: String, files: [FileToUpload]) async throws -> [UploadURL] {
        try await t.requestUploadURLs(visitID: visitID, files: files)
    }
    func put(fileAt url: URL, to target: UploadURL, visitID: String) async throws -> PutOutcome {
        try await t.put(fileAt: url, to: target, visitID: visitID)
    }
    func verify(visitID: String, paths: [String]) async throws -> [RemoteFileStatus] { try await t.verify(visitID: visitID, paths: paths) }
    func finalize(visitID: String, manifest: Data) async throws -> RemoteVisitStatus {
        try await t.finalize(visitID: visitID, manifest: manifest)
    }
    func status(visitID: String) async throws -> RemoteVisitStatus { try await t.status(visitID: visitID) }
}

/// Our server's calls need an access token (as APIRequester: no token, AUTH_SESSION_EXPIRED before any request);
/// PUTs to cloud storage do not. Counts every PUT by path and every finalize.
final class TokenCheckedServer: UploadTransport, @unchecked Sendable {
    let inner: FakeBucketTransport
    let token: @Sendable () async -> String?
    private let lock = NSLock()
    private(set) var serverCalls = 0
    private(set) var puts: [String: Int] = [:]
    private(set) var finalizeCalls = 0
    /// Called after each server call that went through, with the running count.
    var afterServerCall: ((Int) -> Void)?
    init(inner: FakeBucketTransport, token: @escaping @Sendable () async -> String?) { self.inner = inner; self.token = token }

    /// Lock-protected update (a plain function: NSLock may not be held across an await).
    private func locked<T>(_ f: () -> T) -> T { lock.lock(); defer { lock.unlock() }; return f() }

    private func authorized<T>(_ body: () async throws -> T) async throws -> T {
        guard await token() != nil else { throw ServerError(code: .authSessionExpired) }
        let r = try await body()
        let n = locked { serverCalls += 1; return serverCalls }
        afterServerCall?(n)
        return r
    }
    func registerVisit(_ r: RegisterVisitRequest) async throws -> RemoteVisitStatus { try await authorized { try await inner.registerVisit(r) } }
    func requestUploadURLs(visitID: String, files: [FileToUpload]) async throws -> [UploadURL] {
        try await authorized { try await inner.requestUploadURLs(visitID: visitID, files: files) }
    }
    func put(fileAt url: URL, to target: UploadURL, visitID: String) async throws -> PutOutcome {
        let r = try await inner.put(fileAt: url, to: target, visitID: visitID)
        if r == .stored { locked { puts["\(visitID)/\(target.path)", default: 0] += 1 } }
        return r
    }
    func verify(visitID: String, paths: [String]) async throws -> [RemoteFileStatus] {
        try await authorized { try await inner.verify(visitID: visitID, paths: paths) }
    }
    func finalize(visitID: String, manifest: Data) async throws -> RemoteVisitStatus {
        locked { finalizeCalls += 1 }
        return try await authorized { try await inner.finalize(visitID: visitID, manifest: manifest) }
    }
    func status(visitID: String) async throws -> RemoteVisitStatus { try await authorized { try await inner.status(visitID: visitID) } }
}

final class DeviceFlowTests: XCTestCase {
    var dir: URL!
    override func setUp() { dir = tempDir() }
    override func tearDown() { try? FileManager.default.removeItem(at: dir) }

    /// The sample visit (complete, sealable), optionally under another visit ID.
    func sampleVisit(_ store: VisitStore, visitID: String? = nil) throws -> VisitSession {
        var d = try flowSampleDraft()
        if let id = visitID {
            d.visitID = id
            d.floorplan.visitID = id; d.structure.visitID = id; d.site.visitID = id; d.measurements.visitID = id
        }
        let s = try store.create(d)
        for path in try flowSampleBinaries() { try s.importFile(from: deviceSamplePackage.appendingPathComponent(path), to: path) }
        return s
    }

    func samplePhoto() throws -> PhotoMeta {
        try JSONDecoder().decode(PhotoMeta.self, from: Data(contentsOf: deviceSamplePackage.appendingPathComponent("photos/IMG_001.json")))
    }

    // MARK: T-04 cold start with no network

    /// Mirrors T-04 "download, then airplane mode, everything still opens" at a cold start: the engineer signed in and
    /// downloaded the project yesterday; today the app starts with no network and an expired access token. Still
    /// signed in, the project opens from the cache, a visit starts and keeps a photo across a relaunch, a finished
    /// visit seals and waits as "Saved on iPad" (retry scheduled, nothing lost), and uploads when the network is back.
    func testDevice_T04_coldStartOfflineSignedInStartCaptureFinishThenUploadWaits() async throws {
        let clock = TestClock()
        let recordURL = dir.appendingPathComponent("engineer.json")
        let tokens = MemoryTokenStore()   // stands in for the Keychain, which survives relaunches
        let projects = dir.appendingPathComponent("Projects")
        // Yesterday, online.
        do {
            let keeper = SessionKeeper(tokens: tokens, records: FileEngineerRecordStore(url: recordURL), now: { clock.now })
            try keeper.completeSignIn(makeTokens(accessIn: 3600, refreshIn: 30 * 86400, now: clock.now), email: "e@x.co",
                                      server: .demo)
            try await ProjectDownloader(api: DemoServerAPI(fileDirectory: dir), cache: ProjectCache(root: projects),
                                        fetcher: LocalFileFetcher()).download(projectNumber: "0000000001", jobType: .remodel)
        }
        clock.advance(20 * 3600)

        // Today: cold start, airplane mode. Fresh objects, everything read from disk.
        let api = FakeServerAPI(dir: dir)
        api.failRefresh = Offline()
        api.failProjects = Offline()
        let keeper = SessionKeeper(tokens: tokens, records: FileEngineerRecordStore(url: recordURL), now: { clock.now })
        XCTAssertTrue(keeper.canStartVisit, "signed in from the local record, no network")
        let access = await keeper.uploadAccess(api: api)
        XCTAssertEqual(access, .offline, "no connection to refresh: not a sign-in problem")
        let cache = ProjectCache(root: projects)
        XCTAssertNotNil(cache.detail("0000000001"))
        XCTAssertNotNil(cache.checklist("0000000001"))
        switch cache.status("0000000001") {
        case .ready, .readyMissingFiles: break
        case let other: XCTFail("project not ready offline: \(other)")
        }

        // The app's wiring: real store, queue and coordinator; the transport is the real HTTP one with no network.
        let store = VisitStore(root: dir.appendingPathComponent("Visits"))
        let provider = TokenProvider(tokens: tokens, now: { clock.now }) { try await api.refresh(refreshToken: $0) }
        let http = HTTPUploadTransport(baseURL: URL(string: "https://server.invalid/v1")!, appVersion: "0.1.0",
                                       client: OfflineHTTPClient(), accessToken: { await provider.accessToken() })
        let bucket = FakeBucketTransport(bucket: dir.appendingPathComponent("bucket"))
        let network = NetworkSwitch(offline: http, online: bucket)
        let queue = UploadQueue(store: store, transport: network)
        let coordinator = UploadCoordinator(store: store, queue: queue, transport: network)

        // Start a visit from the cached project and take a photo.
        let starter = VisitStarter(cache: cache, checklists: DemoChecklistProvider(), device: testDevice, standins: ["hub_auth"])
        let started = try starter.start(origin: .project(projectNumber: "0000000001"), jobType: .remodel,
                                        signedIn: keeper.signedIn, repository: StoreRepository(store: store, coordinator: coordinator),
                                        now: clock.now)
        let photo = try samplePhoto()
        let jpeg = Data(repeating: 0xD8, count: 20_000)
        try started.saveFile(jpeg, at: photo.file)
        try started.apply(.addPhoto(photo))
        let startedID = started.draft.visitID
        // Relaunch (still offline): the photo is there.
        let reopened = try VisitStore(root: store.root).open(visitID: startedID)
        XCTAssertEqual(reopened.draft.photos.map(\.id), [photo.id])
        XCTAssertEqual(try Data(contentsOf: reopened.fileURL(photo.file)), jpeg)
        XCTAssertEqual(reopened.draft.project.projectNumber, "0000000001")

        // Finish a visit offline (the complete sample: sealing needs every required item, which this test cannot
        // capture by hand). Seal through the screens' writer; the package is built and queued with no network.
        let finished = try sampleVisit(store)
        try coordinator.writer(for: finished).apply(.seal(endedAt: "2026-12-18T18:01:00Z"))
        try await coordinator.queueIfReady(finished)
        await coordinator.runAll()
        XCTAssertEqual(coordinator.phase(for: finished.visitID), .savedOnDevice, "waits as Saved on iPad")
        let waiting = await queue.status(visitID: finished.visitID)
        XCTAssertEqual(waiting?.lastError, .uploadNetwork)
        XCTAssertNotNil(waiting?.nextAttemptAt, "retries by itself")
        XCTAssertEqual(coordinator.phase(for: startedID), .notFinished, "the open visit is untouched")
        XCTAssertFalse(coordinator.canFreeSpace(visitID: finished.visitID))
        let stored = await bucket.stored
        XCTAssertTrue(stored.isEmpty)

        // The network is back (the network monitor kicks the queue, ignoring the backoff).
        network.isOnline = true
        await coordinator.runAll(ignoringBackoff: true)
        XCTAssertEqual(coordinator.phase(for: finished.visitID), .uploaded)
        XCTAssertTrue(FileManager.default.fileExists(
            atPath: dir.appendingPathComponent("bucket/0000000001/\(finished.visitID)/manifest.json").path))
        XCTAssertEqual(coordinator.phase(for: startedID), .notFinished)
    }

    // MARK: expired sign-in with visits waiting

    /// Two sealed visits wait to upload. The session expires in the middle of the first upload: the refresh is refused,
    /// so both visits stay queued and show "Sign in to upload"; network kicks do not send anything. The engineer
    /// signs in again: both uploads resume by themselves and finish, and no file or manifest is sent twice.
    /// Found by this test: nothing resumed the queue after signing in again (UploadQueue.resumeAfterSignIn had no
    /// caller), so the visits stayed "Sign in to upload" for good.
    func testDevice_expiredSignInWithVisitsWaitingResumesAfterSignInWithoutDuplicates() async throws {
        let clock = TestClock()
        let tokens = MemoryTokenStore()
        let center = NotificationCenter()
        let keeper = SessionKeeper(tokens: tokens, records: MemoryEngineerRecordStore(), now: { clock.now },
                                   notifications: center)
        try keeper.completeSignIn(makeTokens(accessIn: 3600, refreshIn: 86400, now: clock.now), email: "e@x.co", server: .demo)
        let api = FakeServerAPI(dir: dir)
        let provider = TokenProvider(tokens: tokens, now: { clock.now }) { try await api.refresh(refreshToken: $0) }
        let bucket = FakeBucketTransport(bucket: dir.appendingPathComponent("bucket"))
        let server = TokenCheckedServer(inner: bucket, token: { await provider.accessToken() })
        let store = VisitStore(root: dir.appendingPathComponent("Visits"))
        let queue = UploadQueue(store: store, transport: server)
        let coordinator = UploadCoordinator(store: store, queue: queue, transport: server, notifications: center)

        let a = try sampleVisit(store)
        let b = try sampleVisit(store, visitID: "V20261218-B2C3D4E5")
        for s in [a, b] {
            try coordinator.writer(for: s).apply(.seal(endedAt: "2026-12-18T18:01:00Z"))
            try await coordinator.queueIfReady(s)
        }
        // After register + URLs of the first visit, two hours pass and the server refuses the refresh token.
        server.afterServerCall = { n in
            if n == 2 { clock.advance(2 * 3600); api.failRefresh = ServerError(code: .authSessionExpired) }
        }
        await coordinator.runAll(ignoringBackoff: true)
        XCTAssertEqual(coordinator.phase(for: a.visitID), .needsSignIn)
        XCTAssertEqual(coordinator.phase(for: b.visitID), .needsSignIn)
        XCTAssertEqual(UploadDisplayPhase.needsSignIn.text, SignInText.signInToUpload)
        let access = await keeper.uploadAccess(api: api)
        XCTAssertEqual(access, .needsSignIn, "the sign-in prompt")
        XCTAssertTrue(keeper.canStartVisit, "capture never needs a token")
        // Network changes keep kicking the queue: nothing is sent while signed out.
        let callsWhileOut = server.serverCalls
        clock.advance(600)
        await coordinator.runAll(ignoringBackoff: true)
        XCTAssertEqual(server.serverCalls, callsWhileOut)
        XCTAssertEqual(coordinator.phase(for: a.visitID), .needsSignIn)

        // The engineer signs in again (sign-in screen). The coordinator hears it and asks the app to run the queue.
        let resumed = expectation(description: "queue kicked after sign-in")
        resumed.assertForOverFulfill = false
        coordinator.onQueued = { resumed.fulfill() }
        let signIn = SignInModel(api: DemoServerAPI(fileDirectory: dir, now: { clock.now }), server: .demo, keeper: keeper,
                                 deviceID: "install-1")
        await signIn.sendCode(email: "e@x.co")
        await signIn.verify(code: "123456")
        XCTAssertEqual(signIn.step, .signedIn(DemoServerAPI.engineer))
        await fulfillment(of: [resumed], timeout: 5)
        await coordinator.runAll(ignoringBackoff: true)   // what the app's scheduler does when kicked

        XCTAssertEqual(coordinator.phase(for: a.visitID), .uploaded)
        XCTAssertEqual(coordinator.phase(for: b.visitID), .uploaded)
        XCTAssertEqual(server.puts.values.filter { $0 > 1 }, [], "no file stored twice")
        let perVisit = try XCTUnwrap(UploadQueueFile.load(visitFolder: a.visitFolder, fileSystem: RealFileSystem())).files.count
        XCTAssertEqual(server.puts.count, 2 * perVisit, "every file of both visits stored")
        let finalized = await bucket.finalized
        XCTAssertEqual(finalized, [a.visitID, b.visitID])
        XCTAssertEqual(server.finalizeCalls, 2, "one finalize per visit")
    }

    // MARK: duplicate upload

    /// The same visit is queued from every place that can queue it, at the same moment (the seal's own task, the
    /// review screen, the launch's "queue anything pending"), then two queue runs overlap (launch and network-back).
    /// Later the upload state on the iPad is lost (e.g. restored from a backup) and the visit is queued and finalized
    /// a second time. One package, each file stored once, one manifest, and the visit stays Uploaded.
    func testDevice_duplicateUpload_sameVisitQueuedTwiceAndFinalizedTwice() async throws {
        let bucket = FakeBucketTransport(bucket: dir.appendingPathComponent("bucket"))
        let server = TokenCheckedServer(inner: bucket, token: { "token" })
        let store = VisitStore(root: dir.appendingPathComponent("Visits"))
        let coordinator = UploadCoordinator(store: store, queue: UploadQueue(store: store, transport: server), transport: server)
        let s = try sampleVisit(store)
        try coordinator.writer(for: s).apply(.seal(endedAt: "2026-12-18T18:01:00Z"))   // starts its own queue task
        async let q1 = coordinator.queueIfReady(s)
        async let q2: Void = coordinator.queuePending()
        _ = try await (q1, q2)
        async let r1: Void = coordinator.runAll(ignoringBackoff: true)
        async let r2: Void = coordinator.runAll()
        _ = await (r1, r2)
        await coordinator.runAll()   // settles anything one of the overlapping runs left for later
        XCTAssertEqual(coordinator.phase(for: s.visitID), .uploaded)
        let fileCount = try XCTUnwrap(UploadQueueFile.load(visitFolder: s.visitFolder, fileSystem: RealFileSystem())).files.count
        XCTAssertEqual(server.puts.count, fileCount)
        XCTAssertEqual(server.finalizeCalls, 1, "overlapping runs of one visit do not both finalize")
        XCTAssertEqual(server.puts.values.filter { $0 > 1 }, [], "each file stored once")
        let packages = try FileManager.default.contentsOfDirectory(atPath: s.visitFolder.appendingPathComponent("package").path)
        XCTAssertEqual(packages, [s.visitID], "one package")
        let manifestURL = dir.appendingPathComponent("bucket/0000000001/\(s.visitID)/manifest.json")
        let manifest = try Data(contentsOf: manifestURL)

        // The iPad loses its upload state: the visit is queued and finalized again.
        try FileManager.default.removeItem(at: s.visitFolder.appendingPathComponent("upload"))
        XCTAssertEqual(coordinator.phase(for: s.visitID), .savedOnDevice)
        await coordinator.runAll(ignoringBackoff: true)
        XCTAssertEqual(coordinator.phase(for: s.visitID), .uploaded, "MANIFEST_EXISTS (identical) counts as uploaded")
        XCTAssertEqual(server.puts.values.filter { $0 > 1 }, [], "repeats were 412s, nothing stored twice")
        XCTAssertEqual(server.finalizeCalls, 2)
        XCTAssertEqual(try Data(contentsOf: manifestURL), manifest, "the stored manifest never changes")
        XCTAssertTrue(coordinator.canFreeSpace(visitID: s.visitID), "the server confirmed: freeing space is allowed")
    }
}
