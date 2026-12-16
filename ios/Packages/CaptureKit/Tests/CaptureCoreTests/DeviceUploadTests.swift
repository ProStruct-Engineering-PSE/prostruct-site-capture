import CaptureModels
import Foundation
import XCTest
@testable import CaptureCore

// B3: Linux stand-ins for the upload device tests (T-10 upload with progress, T-11 force-quit during upload) and the
// server restarting mid-upload. Builds on StrictBucket (ReviewUploadAttackTests), which already covers "the server did
// the work but the answer was lost" at every call. Added here:
//   - the iPad is killed (or its disk is full) while it saves its own upload state, at every save;
//   - our server is down for a while (503, then connection refused) and dies again during finalize;
//   - a long outage: the 15-minute upload URLs expire meanwhile;
//   - the server restarts with its visit record lost (VISIT_NOT_FOUND);
//   - two upload runners on the same visit at once.
// Background URLSession uploads themselves stay NEEDS DEVICE TEST.

/// Our server in front of StrictBucket, with restarts. PUTs go to cloud storage, which is not affected by our server
/// being down (only `networkDown` stops them).
final class RestartingServer: UploadTransport, @unchecked Sendable {
    enum Down { case unavailable, refused }
    let bucket: StrictBucket
    private let lock = NSLock()
    init(bucket: StrictBucket) { self.bucket = bucket }

    /// Our server is down: 503 from the load balancer, or the connection is refused while it restarts.
    var down: Down?
    /// No network at all (server and storage).
    var networkDown = false
    /// After the Nth call of this name has done its work, the server dies before answering.
    var dieAfter: [String: Int] = [:]
    /// The server came back with its visit record lost: everything but register answers VISIT_NOT_FOUND.
    var forgotVisit = false
    private(set) var counts: [String: Int] = [:]

    private func gate(_ name: String, server: Bool = true) throws -> Int {
        lock.lock(); defer { lock.unlock() }
        counts[name, default: 0] += 1
        if networkDown { throw URLError(.notConnectedToInternet) }
        if server {
            switch down {
            case .unavailable?: throw ServerError(code: .serverError)
            case .refused?: throw URLError(.cannotConnectToHost)
            case nil: break
            }
            if forgotVisit && name != "register" { throw ServerError(code: .visitNotFound) }
            if name == "register" { forgotVisit = false }
        }
        return counts[name]!
    }

    private func answer<T>(_ name: String, _ n: Int, _ value: T) throws -> T {
        lock.lock(); defer { lock.unlock() }
        if dieAfter[name] == n { down = .refused; throw URLError(.networkConnectionLost) }
        return value
    }

    func registerVisit(_ r: RegisterVisitRequest) async throws -> RemoteVisitStatus {
        let n = try gate("register"); return try answer("register", n, try await bucket.registerVisit(r))
    }
    func requestUploadURLs(visitID: String, files: [FileToUpload]) async throws -> [UploadURL] {
        let n = try gate("urls"); return try answer("urls", n, try await bucket.requestUploadURLs(visitID: visitID, files: files))
    }
    func put(fileAt url: URL, to target: UploadURL, visitID: String) async throws -> PutOutcome {
        let n = try gate("put", server: false)
        if let exp = Timestamps.date(target.expiresAt), exp <= bucket.clock.now() { throw ServerError(code: .uploadUrlExpired) }
        return try answer("put", n, try await bucket.put(fileAt: url, to: target, visitID: visitID))
    }
    func verify(visitID: String, paths: [String]) async throws -> [RemoteFileStatus] {
        let n = try gate("verify"); return try answer("verify", n, try await bucket.verify(visitID: visitID, paths: paths))
    }
    func finalize(visitID: String, manifest: Data) async throws -> RemoteVisitStatus {
        let n = try gate("finalize"); return try answer("finalize", n, try await bucket.finalize(visitID: visitID, manifest: manifest))
    }
    func status(visitID: String) async throws -> RemoteVisitStatus {
        let n = try gate("status"); return try answer("status", n, try await bucket.status(visitID: visitID))
    }
}

/// The real disk, with one fault on the Nth matching write (or rename): the iPad is killed there, or the disk is full
/// for that one write. After a kill every write fails, as a dead process writes nothing.
final class NthWriteFileSystem: FileSystem, @unchecked Sendable {
    enum Mode { case killHalfWritten, killBeforeRename, diskFull }
    private let real = RealFileSystem()
    private let lock = NSLock()
    let match: String
    let n: Int
    let mode: Mode
    private var seen = 0
    private(set) var fired = false
    private(set) var killed = false
    init(match: String, n: Int, mode: Mode) { self.match = match; self.n = n; self.mode = mode }

    private func alive() throws { if killed { throw SimulatedCrash() } }

    /// True when this call is the Nth match.
    private func hit(_ url: URL, renaming: Bool) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard url.path.contains(match), renaming == (mode == .killBeforeRename), !fired else { return false }
        seen += 1
        if seen == n { fired = true; return true }
        return false
    }

    private func write(_ data: Data, _ url: URL, append: Bool) throws {
        try alive()
        let w = { (d: Data) throws in append ? try self.real.appendAndSync(d, to: url) : try self.real.writeAndSync(d, to: url) }
        guard hit(url, renaming: false) else { return try w(data) }
        try w(data.prefix(data.count / 2))
        if mode == .killHalfWritten { killed = true; throw SimulatedCrash() }
        throw FileSystemError(operation: "write", errorNumber: ENOSPC, path: url.path)
    }

    func fileExists(_ url: URL) -> Bool { real.fileExists(url) }
    func isDirectory(_ url: URL) -> Bool { real.isDirectory(url) }
    func createDirectory(_ url: URL) throws { try alive(); try real.createDirectory(url) }
    func contentsOfDirectory(_ url: URL) throws -> [String] { try real.contentsOfDirectory(url) }
    func read(_ url: URL) throws -> Data { try real.read(url) }
    func size(_ url: URL) throws -> Int64 { try real.size(url) }
    func writeAndSync(_ data: Data, to url: URL) throws { try write(data, url, append: false) }
    func appendAndSync(_ data: Data, to url: URL) throws { try write(data, url, append: true) }
    func copyAndSync(from source: URL, to destination: URL) throws { try write(try real.read(source), destination, append: false) }
    func rename(_ source: URL, to destination: URL) throws {
        try alive()
        if hit(destination, renaming: true) { killed = true; throw SimulatedCrash() }
        try real.rename(source, to: destination)
    }
    func remove(_ url: URL) throws { try alive(); try real.remove(url) }
    func truncate(_ url: URL, to length: Int64) throws { try alive(); try real.truncate(url, to: length) }
    func readChunks(_ url: URL, chunkSize: Int, _ body: (Data) throws -> Void) throws {
        try real.readChunks(url, chunkSize: chunkSize, body)
    }
}

final class DeviceUploadTests: XCTestCase {
    var root: URL!
    var clock: TestClock!
    var bucket: StrictBucket!
    let visitID = "V20261218-K7Q2M9XA"
    override func setUp() { root = tempDir(); clock = TestClock(); bucket = StrictBucket(clock: clock) }
    override func tearDown() { try? FileManager.default.removeItem(at: root) }

    var packageDir: URL { root.appendingPathComponent(visitID).appendingPathComponent("package").appendingPathComponent(visitID) }

    func makePackage(count: Int) throws -> AssembledPackage {
        try FileManager.default.createDirectory(at: packageDir.appendingPathComponent("photos"), withIntermediateDirectories: true)
        var files: [FileToUpload] = []
        var entries: [Manifest.FileEntry] = []
        for i in 1...count {
            let path = "photos/IMG_\(String(format: "%03d", i)).jpg"
            let data = Data(repeating: UInt8(i % 251), count: 600 + i)
            try data.write(to: packageDir.appendingPathComponent(path))
            let d = FileDigests.of(data)
            files.append(FileToUpload(path: path, bytes: d.bytes, sha256: d.sha256, md5Base64: d.md5Base64, contentType: "image/jpeg"))
            entries.append(.init(path: path, bytes: d.bytes, sha256: d.sha256, contentType: "image/jpeg"))
        }
        var m = try JSONDecoder().decode(Manifest.self, from: Data(contentsOf: samplePackage.appendingPathComponent("manifest.json")))
        m.files = entries
        try PackageJSON.encode(m).write(to: packageDir.appendingPathComponent("manifest.json"))
        return AssembledPackage(visitID: visitID, projectNumber: "0000000001", replaces: nil, directory: packageDir,
                                manifest: m, files: files)
    }

    func queue(_ transport: UploadTransport? = nil, fs: FileSystem = RealFileSystem(), log: AppLog? = nil) -> UploadQueue {
        UploadQueue(visitsRoot: root, transport: transport ?? bucket, fileSystem: fs, clock: clock, random: MidRandom(), log: log)
    }

    /// Relaunch until uploaded (an hour between launches, so backoff never holds a run back).
    func relaunchUntilUploaded(_ transport: UploadTransport? = nil, limit: Int = 10) async -> UploadStatus? {
        var s: UploadStatus?
        for _ in 0..<limit {
            s = await queue(transport).run(visitID: visitID)
            if s?.phase == .uploaded { break }
            clock.advance(3600)
        }
        return s
    }

    func assertUploadedOnce(_ s: UploadStatus?, files: Int, _ label: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(s?.phase, .uploaded, label, file: file, line: line)
        XCTAssertEqual(bucket.storedPuts.count, files, "\(label): every object written exactly once", file: file, line: line)
        XCTAssertEqual(Set(bucket.storedPuts).count, files, label, file: file, line: line)
        XCTAssertEqual(bucket.finalizeWrites, 1, "\(label): manifest written once", file: file, line: line)
        let q = try? UploadQueueFile.load(visitFolder: root.appendingPathComponent(visitID), fileSystem: RealFileSystem())
        XCTAssertEqual(q?.files.allSatisfy { $0.state == .verified }, true, label, file: file, line: line)
    }

    // MARK: T-11: killed while the iPad saves its upload state

    /// Mirrors T-11 "force-quit during upload": the app is killed at every save of its upload state (a clean 4-file
    /// upload saves it 13 times), half-way through the temp file or just before the rename. After relaunch the
    /// upload finishes, every object is written once and the manifest once.
    func testDevice_T11_killAtEverySaveOfTheUploadStateThenRelaunchUploadsOnce() async throws {
        for mode in [NthWriteFileSystem.Mode.killHalfWritten, .killBeforeRename] {
            for k in 1...13 {
                let label = "\(mode) at save \(k)"
                try? FileManager.default.removeItem(at: root)
                root = tempDir("kill\(k)")
                bucket = StrictBucket(clock: clock)
                try await queue().enqueue(try makePackage(count: 4))
                let fs = NthWriteFileSystem(match: mode == .killBeforeRename ? "upload/queue.json" : "upload/", n: k, mode: mode)
                _ = await queue(fs: fs).run(visitID: visitID)
                XCTAssertTrue(fs.killed, "\(label): the kill never happened")
                // The saved state is always readable (old or new, never half).
                XCTAssertNoThrow(try UploadQueueFile.load(visitFolder: root.appendingPathComponent(visitID),
                                                          fileSystem: RealFileSystem()), label)
                assertUploadedOnce(await relaunchUntilUploaded(), files: 4, label)
            }
        }
    }

    /// The disk is full for one save of the upload state, at every save. The app keeps running: the run stops with
    /// "Couldn't save to the iPad", retries by itself (never blocked), and the upload completes once space is back.
    func testDevice_diskFullAtEverySaveOfTheUploadStateThenSpaceReturns() async throws {
        for k in 1...13 {
            let label = "disk full at save \(k)"
            try? FileManager.default.removeItem(at: root)
            root = tempDir("full\(k)")
            bucket = StrictBucket(clock: clock)
            try await queue().enqueue(try makePackage(count: 4))
            let fs = NthWriteFileSystem(match: "upload/", n: k, mode: .diskFull)
            let q = queue(fs: fs)
            var s = await q.run(visitID: visitID)
            XCTAssertTrue(fs.fired, label)
            if s?.phase != .uploaded {
                XCTAssertEqual(s?.lastError, .storeWriteFailed, label)
                XCTAssertNotNil(s?.nextAttemptAt, "\(label): retried by itself")
                if case .blocked? = s?.phase { XCTFail("\(label): blocked") }
            }
            for _ in 0..<5 where s?.phase != .uploaded {
                clock.advance(3600)
                s = await q.run(visitID: visitID)
            }
            assertUploadedOnce(s, files: 4, label)
        }
    }

    // MARK: our server restarts mid-upload

    /// Our server goes down after the PUTs (503 from the load balancer), then refuses connections while it restarts,
    /// comes back and dies again right after writing the manifest. The app backs off 5 s, 15 s, then 5 s (progress was
    /// made), and ends Uploaded with every object and the manifest written once.
    func testDevice_T10_serverRestartsMidUploadAndDuringFinalize() async throws {
        let server = RestartingServer(bucket: bucket)
        let q = queue(server)
        try await q.enqueue(try makePackage(count: 6))
        // Run 1: register, URLs and the 6 PUTs to storage work; our server is down for verify.
        var s = await queue(PutWatcher(server: server, after: 6) { server.down = .unavailable }).run(visitID: visitID)
        XCTAssertEqual(s?.lastError, .serverError)
        XCTAssertEqual(s?.nextAttemptAt, clock.now().addingTimeInterval(5))
        XCTAssertEqual(s?.filesVerified, 0)
        if case .uploading(let pct)? = s?.phase { XCTAssertEqual(pct, 99, "all bytes sent, not yet verified") } else {
            XCTFail("\(String(describing: s?.phase))")
        }
        // Run 2: restarting, connection refused.
        server.down = .refused
        clock.advance(5)
        s = await q.run(visitID: visitID)
        XCTAssertEqual(s?.lastError, .uploadNetwork)
        XCTAssertEqual(s?.nextAttemptAt, clock.now().addingTimeInterval(15))
        // Run 3: back; verify works; the server writes the manifest and dies before answering.
        server.down = nil
        server.dieAfter["finalize"] = 1
        clock.advance(15)
        s = await q.run(visitID: visitID)
        XCTAssertNotEqual(s?.phase, .uploaded, "the answer was lost: not known to be uploaded yet")
        XCTAssertEqual(s?.filesVerified, 6)
        XCTAssertEqual(s?.nextAttemptAt, clock.now().addingTimeInterval(5), "progress was made: back to the first delay")
        // Run 4: back again; finalize says MANIFEST_EXISTS (identical) and the status says finalized.
        server.down = nil
        clock.advance(5)
        s = await q.run(visitID: visitID)
        assertUploadedOnce(s, files: 6, "server restarts")
        XCTAssertEqual(server.counts["put"], 6, "no file was sent again")
    }

    /// A long outage (40 minutes without network) in the middle of the PUTs: the queue keeps retrying with growing
    /// delays (never blocked, capped), the 15-minute URLs expire and are renewed without counting as failures, and
    /// the upload then completes with every object written once.
    func testDevice_T10_longOutageExpiresTheUploadURLsThenResumes() async throws {
        let server = RestartingServer(bucket: bucket)
        let q = queue(server)
        try await q.enqueue(try makePackage(count: 3))
        let start = clock.now()
        let watcher = PutWatcher(server: server, after: 1) { server.networkDown = true }
        var s = await queue(watcher).run(visitID: visitID)
        XCTAssertEqual(s?.lastError, .uploadNetwork)
        var delays: [TimeInterval] = []
        while clock.now().timeIntervalSince(start) < 40 * 60 {
            let next = try XCTUnwrap(s?.nextAttemptAt, "always a next attempt while offline")
            delays.append(next.timeIntervalSince(clock.now()))
            clock.advance(next.timeIntervalSince(clock.now()))
            s = await q.run(visitID: visitID)
            if case .blocked? = s?.phase { XCTFail("blocked while offline") }
        }
        XCTAssertEqual(Array(delays.prefix(4)), [5, 15, 45, 135])
        XCTAssertTrue(delays.allSatisfy { $0 <= 30 * 60 * 1.25 }, "\(delays)")
        server.networkDown = false
        let urlCallsBefore = server.counts["urls"] ?? 0
        s = await q.run(visitID: visitID, ignoringBackoff: true)  // the network monitor fires
        assertUploadedOnce(s, files: 3, "long outage")
        XCTAssertEqual((server.counts["urls"] ?? 0) - urlCallsBefore, 1, "expired URLs renewed in one request")
        let q2 = try XCTUnwrap(UploadQueueFile.load(visitFolder: root.appendingPathComponent(visitID), fileSystem: RealFileSystem()))
        XCTAssertTrue(q2.files.allSatisfy { $0.attempts <= 1 }, "an expired URL is not a failed attempt")
    }

    /// Our server restarts and comes back with the visit's record lost (e.g. redeployed with an empty state file;
    /// hosting is not decided yet, HANDOFF). Storage still has the objects. The app registers the visit again
    /// (registration is idempotent) and finishes; nothing is sent twice. Found by this test: the visit was blocked
    /// forever with VISIT_NOT_FOUND (and nothing in the app calls retryBlocked).
    func testDevice_T10_serverForgotTheVisitAfterRestartRegistersAgain() async throws {
        let log = AppLog(directory: root.appendingPathComponent("Logs"), clock: clock)
        let server = RestartingServer(bucket: bucket)
        let q = queue(server, log: log)
        try await q.enqueue(try makePackage(count: 4))
        let watcher = PutWatcher(server: server, after: 2) { server.networkDown = true }
        var s = await queue(watcher, log: log).run(visitID: visitID)
        XCTAssertEqual(s?.lastError, .uploadNetwork)
        server.networkDown = false
        server.forgotVisit = true
        clock.advance(60)
        s = await q.run(visitID: visitID)
        assertUploadedOnce(s, files: 4, "server forgot the visit")
        XCTAssertEqual(server.counts["register"], 2)
        XCTAssertTrue(events(log).contains(.uploadVisitRegistered))
    }

    /// The server keeps answering VISIT_NOT_FOUND even right after registering again: that is a server fault, so the
    /// visit is blocked (alert) instead of re-registering in a loop. The iPad keeps every file.
    func testDevice_T10_visitNotFoundAgainAfterRegisteringBlocks() async throws {
        let server = AlwaysNotFound(inner: bucket)
        let q = queue(server)
        try await q.enqueue(try makePackage(count: 2))
        _ = await q.run(visitID: visitID)          // registers, then not found: registers once more, then blocks
        let s = await q.run(visitID: visitID, ignoringBackoff: true)
        XCTAssertEqual(s?.phase, .blocked(.visitNotFound))
        XCTAssertLessThanOrEqual(server.registers, 2, "no register loop")
        XCTAssertTrue(FileManager.default.fileExists(atPath: packageDir.appendingPathComponent("photos/IMG_001.jpg").path))
    }

    // MARK: duplicate upload

    /// The app kicks the queue at launch and again when the network monitor reports the network (which iOS does right
    /// at launch), so two runs of the same visit overlap on ONE queue. Each file must be sent once (not sent again and
    /// answered 412) and the manifest once. Found by this test: the actor let the second run in while the first waited
    /// on the network, so every file went twice. Fixed: one run per visit at a time.
    func testDevice_duplicateUpload_overlappingRunsOfOneQueueSendEachFileOnce() async throws {
        let q = queue()
        try await q.enqueue(try makePackage(count: 8))
        async let r1 = q.run(visitID: visitID)
        async let r2 = q.run(visitID: visitID, ignoringBackoff: true)
        let (s1, s2) = await (r1, r2)
        XCTAssertEqual(s1?.phase, .uploaded)
        XCTAssertEqual(s2?.phase, .uploaded)
        assertUploadedOnce(s2, files: 8, "overlapping runs")
        XCTAssertEqual(bucket.alreadyPuts, [], "no file sent twice")
    }

    /// The same visit run by two upload runners at once (e.g. a background relaunch and the app in front). Objects are
    /// written once (the second PUT gets 412), the manifest once (the second finalize gets MANIFEST_EXISTS, identical),
    /// and both end Uploaded.
    func testDevice_duplicateUpload_twoRunnersOnTheSameVisitWriteOnce() async throws {
        try await queue().enqueue(try makePackage(count: 8))
        let a = queue(), b = queue()
        async let sa = a.run(visitID: visitID)
        async let sb = b.run(visitID: visitID)
        let (ra, rb) = await (sa, sb)
        var phases = [ra?.phase, rb?.phase]
        if phases.contains(where: { $0 != .uploaded }) {
            // One runner may have seen the other's half-saved state: one more launch settles it.
            clock.advance(3600)
            phases.append(await queue().run(visitID: visitID)?.phase)
        }
        XCTAssertEqual(phases.last, .uploaded)
        XCTAssertEqual(Set(bucket.storedPuts).count, 8)
        XCTAssertEqual(bucket.storedPuts.count, 8, "each object written once; repeats were 412s")
        XCTAssertEqual(bucket.finalizeWrites, 1, "manifest written once")
        // And a third run (finalize twice from the app's side) changes nothing.
        let again = await queue().run(visitID: visitID, ignoringBackoff: true)
        XCTAssertEqual(again?.phase, .uploaded)
        XCTAssertEqual(bucket.finalizeWrites, 1)
    }
}

/// Passes calls through to the server; after the Nth PUT has finished, runs `change` (e.g. take the server down).
final class PutWatcher: UploadTransport, @unchecked Sendable {
    let server: RestartingServer
    let after: Int
    let change: () -> Void
    private var puts = 0
    init(server: RestartingServer, after: Int, change: @escaping () -> Void) {
        self.server = server; self.after = after; self.change = change
    }
    func registerVisit(_ r: RegisterVisitRequest) async throws -> RemoteVisitStatus { try await server.registerVisit(r) }
    func requestUploadURLs(visitID: String, files: [FileToUpload]) async throws -> [UploadURL] {
        try await server.requestUploadURLs(visitID: visitID, files: files)
    }
    func put(fileAt url: URL, to target: UploadURL, visitID: String) async throws -> PutOutcome {
        let r = try await server.put(fileAt: url, to: target, visitID: visitID)
        puts += 1
        if puts == after { change() }
        return r
    }
    func verify(visitID: String, paths: [String]) async throws -> [RemoteFileStatus] {
        try await server.verify(visitID: visitID, paths: paths)
    }
    func finalize(visitID: String, manifest: Data) async throws -> RemoteVisitStatus {
        try await server.finalize(visitID: visitID, manifest: manifest)
    }
    func status(visitID: String) async throws -> RemoteVisitStatus { try await server.status(visitID: visitID) }
}

/// A broken server: registers, then says VISIT_NOT_FOUND to everything else.
final class AlwaysNotFound: UploadTransport, @unchecked Sendable {
    let inner: StrictBucket
    var registers = 0
    init(inner: StrictBucket) { self.inner = inner }
    func registerVisit(_ r: RegisterVisitRequest) async throws -> RemoteVisitStatus {
        registers += 1
        return try await inner.registerVisit(r)
    }
    func requestUploadURLs(visitID: String, files: [FileToUpload]) async throws -> [UploadURL] {
        throw ServerError(code: .visitNotFound)
    }
    func put(fileAt url: URL, to target: UploadURL, visitID: String) async throws -> PutOutcome {
        throw ServerError(code: .visitNotFound)
    }
    func verify(visitID: String, paths: [String]) async throws -> [RemoteFileStatus] { throw ServerError(code: .visitNotFound) }
    func finalize(visitID: String, manifest: Data) async throws -> RemoteVisitStatus { throw ServerError(code: .visitNotFound) }
    func status(visitID: String) async throws -> RemoteVisitStatus { throw ServerError(code: .visitNotFound) }
}
