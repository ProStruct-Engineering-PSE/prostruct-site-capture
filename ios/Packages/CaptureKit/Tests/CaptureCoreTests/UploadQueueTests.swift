import CaptureModels
import Foundation
import XCTest
@testable import CaptureCore

/// A fake server + bucket that behaves like the contract: signed URLs expire after 15 minutes, objects are written
/// once (412 after), Content-MD5 is checked, the manifest is written once (409 MANIFEST_EXISTS after).
final class FakeServer: UploadTransport, @unchecked Sendable {
    let lock = NSLock()
    let clock: TestClock
    init(clock: TestClock) { self.clock = clock }

    var registered = false
    var stored: [String: Data] = [:]
    var finalized = false
    var finalizedManifest: Data?
    // Recorded calls
    var calls: [String] = []
    var urlBatchSizes: [Int] = []
    var putPaths: [String] = []
    var finalizeCalls = 0
    // Scripted faults
    var registerErrors: [ServerError] = []
    var finalizeErrors: [ServerError] = []
    var statusErrors: [ServerError] = []
    /// Network drops: the next N PUTs fail with no connection.
    var dropPuts = 0
    /// Let this many PUTs through before dropping (with dropPuts).
    var putsBeforeDrop = 0
    /// Paths whose next PUT is corrupted in transit (storage rejects the MD5).
    var corruptOnce: Set<String> = []
    /// Paths whose next PUT gets "URL expired" from storage.
    var expireOnce: Set<String> = []
    /// Paths that verify as missing once.
    var verifyMissingOnce: Set<String> = []
    /// The stored object of a finalized visit (for "already finalized" answers).
    var reportFinalizedOnRegister = false

    func locked<T>(_ f: () throws -> T) rethrows -> T { lock.lock(); defer { lock.unlock() }; return try f() }

    func registerVisit(_ request: RegisterVisitRequest) async throws -> RemoteVisitStatus {
        try locked {
            calls.append("register")
            if !registerErrors.isEmpty { throw registerErrors.removeFirst() }
            registered = true
            return remoteStatus(request.visitID, state: reportFinalizedOnRegister ? "finalized" : "registered")
        }
    }

    func requestUploadURLs(visitID: String, files: [FileToUpload]) async throws -> [UploadURL] {
        try locked {
            calls.append("urls")
            XCTAssertLessThanOrEqual(files.count, 50)
            XCTAssertFalse(files.contains { $0.path == "manifest.json" }, "the manifest is never uploaded as a file")
            urlBatchSizes.append(files.count)
            let exp = Timestamps.string(clock.now().addingTimeInterval(15 * 60))
            return files.map {
                decodeJSON(UploadURL.self, ["path": $0.path, "url": "https://storage.example/b/\(visitID)/\($0.path)?sig=x",
                                            "method": "PUT", "expires_at": exp,
                                            "headers": ["Content-Type": $0.contentType, "Content-MD5": $0.md5Base64,
                                                        "x-goog-if-generation-match": "0"]])
            }
        }
    }

    func put(fileAt url: URL, to target: UploadURL, visitID: String) async throws -> PutOutcome {
        let data = try Data(contentsOf: url)
        return try locked {
            calls.append("put")
            putPaths.append(target.path)
            if let exp = Timestamps.date(target.expiresAt), exp <= clock.now() { throw ServerError(code: .uploadUrlExpired) }
            if putsBeforeDrop > 0 { putsBeforeDrop -= 1 } else if dropPuts > 0 { dropPuts -= 1; throw URLError(.networkConnectionLost) }
            if expireOnce.remove(target.path) != nil { throw ServerError(code: .uploadUrlExpired) }
            if corruptOnce.remove(target.path) != nil { throw ServerError(code: .uploadChecksumMismatch) }
            guard target.headers["Content-MD5"] == Digest.base64(MD5Hasher.hash(data)) else {
                throw ServerError(code: .uploadChecksumMismatch)
            }
            if stored[target.path] != nil { return .alreadyExists }
            stored[target.path] = data
            return .stored
        }
    }

    func verify(visitID: String, paths: [String]) async throws -> [RemoteFileStatus] {
        locked {
            calls.append("verify")
            return paths.map { p in
                let ok = stored[p] != nil && verifyMissingOnce.remove(p) == nil
                return decodeJSON(RemoteFileStatus.self, ["path": p, "state": ok ? "verified" : "failed",
                                                          "error_code": ok ? NSNull() : "UPLOAD_FILE_MISSING" as Any])
            }
        }
    }

    func finalize(visitID: String, manifest: Data) async throws -> RemoteVisitStatus {
        try locked {
            calls.append("finalize")
            finalizeCalls += 1
            if !finalizeErrors.isEmpty { throw finalizeErrors.removeFirst() }
            if finalized { throw ServerError(code: .manifestExists, details: ["identical"]) }
            XCTAssertNoThrow(try JSONDecoder().decode(Manifest.self, from: manifest))
            finalized = true
            finalizedManifest = manifest
            return remoteStatus(visitID, state: "finalized", files: stored.keys.map { ($0, "verified") }, manifestWritten: true)
        }
    }

    func status(visitID: String) async throws -> RemoteVisitStatus {
        try locked {
            calls.append("status")
            if !statusErrors.isEmpty { throw statusErrors.removeFirst() }
            return remoteStatus(visitID, state: finalized ? "finalized" : "uploading",
                                files: stored.keys.sorted().map { ($0, "verified") }, manifestWritten: finalized)
        }
    }
}

final class UploadQueueTests: XCTestCase {
    var root: URL!
    var clock: TestClock!
    var server: FakeServer!
    let visitID = "V20261218-K7Q2M9XA"
    override func setUp() { root = tempDir(); clock = TestClock(); server = FakeServer(clock: clock) }
    override func tearDown() { try? FileManager.default.removeItem(at: root) }

    /// A package folder with `count` files (the first is big, so percentages are by bytes, not file count).
    func makePackage(count: Int) throws -> AssembledPackage {
        let dir = root.appendingPathComponent(visitID).appendingPathComponent("package").appendingPathComponent(visitID)
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("photos"), withIntermediateDirectories: true)
        var files: [FileToUpload] = []
        var entries: [Manifest.FileEntry] = []
        for i in 1...count {
            let path = "photos/IMG_\(String(format: "%03d", i)).jpg"
            let data = Data(repeating: UInt8(i % 251), count: i == 1 ? 9_000 : 1_000)
            try data.write(to: dir.appendingPathComponent(path))
            let d = FileDigests.of(data)
            files.append(FileToUpload(path: path, bytes: d.bytes, sha256: d.sha256, md5Base64: d.md5Base64, contentType: "image/jpeg"))
            entries.append(.init(path: path, bytes: d.bytes, sha256: d.sha256, contentType: "image/jpeg"))
        }
        var m = try JSONDecoder().decode(Manifest.self, from: Data(contentsOf: samplePackage.appendingPathComponent("manifest.json")))
        m.files = entries
        try PackageJSON.encode(m).write(to: dir.appendingPathComponent("manifest.json"))
        return AssembledPackage(visitID: visitID, projectNumber: "0000000001", replaces: nil, directory: dir, manifest: m, files: files)
    }

    func queue(_ log: AppLog? = nil) -> UploadQueue {
        UploadQueue(visitsRoot: root, transport: server, clock: clock, random: MidRandom(), log: log)
    }

    func diskQueue() throws -> UploadQueueFile {
        try XCTUnwrap(UploadQueueFile.load(visitFolder: root.appendingPathComponent(visitID), fileSystem: RealFileSystem()))
    }

    func testHappyPathRegistersUploadsInBatchesVerifiesThenFinalizesLast() async throws {
        let log = AppLog(directory: root.appendingPathComponent("Logs"), clock: clock)
        let q = queue(log)
        try await q.enqueue(try makePackage(count: 64))
        let before = await q.status(visitID: visitID)
        XCTAssertEqual(before?.phase, .savedOnDevice)
        let s = await q.run(visitID: visitID)
        XCTAssertEqual(s?.phase, .uploaded)
        XCTAssertEqual(s?.filesVerified, 64)
        XCTAssertEqual(server.urlBatchSizes, [50, 14])
        XCTAssertEqual(server.putPaths.count, 64)
        XCTAssertEqual(server.calls.first, "register")
        XCTAssertEqual(server.calls.last, "finalize", "manifest last")
        XCTAssertEqual(server.finalizeCalls, 1)
        XCTAssertFalse(server.putPaths.contains("manifest.json"))
        let ev = events(log)
        for e: LogEvent in [.uploadVisitRegistered, .uploadUrlIssued, .uploadFileDone, .uploadFinalized, .uploadQueueStatus] {
            XCTAssertTrue(ev.contains(e), "\(e)")
        }
        // Running again does nothing.
        _ = await q.run(visitID: visitID)
        XCTAssertEqual(server.finalizeCalls, 1)
    }

    func testDroppedConnectionBacksOffThenContinues() async throws {
        let q = queue()
        try await q.enqueue(try makePackage(count: 5))
        server.putsBeforeDrop = 2
        server.dropPuts = 3
        var s = await q.run(visitID: visitID)
        XCTAssertEqual(s?.lastError, .uploadNetwork)
        XCTAssertEqual(s?.nextAttemptAt, clock.now().addingTimeInterval(5))
        guard case .uploading(let pct)? = s?.phase else { return XCTFail("\(String(describing: s?.phase))") }
        XCTAssertEqual(pct, 100 * 10_000 / 13_000, accuracy: 0.1, "by bytes: the big file and one small one are up")

        // Not due yet: nothing is sent.
        let callsBefore = server.calls.count
        _ = await q.run(visitID: visitID)
        XCTAssertEqual(server.calls.count, callsBefore)

        // Still offline: 15 s, then 45 s.
        clock.advance(5)
        s = await q.run(visitID: visitID)
        XCTAssertEqual(s?.nextAttemptAt, clock.now().addingTimeInterval(15))
        clock.advance(15)
        s = await q.run(visitID: visitID)
        XCTAssertEqual(s?.nextAttemptAt, clock.now().addingTimeInterval(45))
        let nextWake = await q.nextWake()
        XCTAssertEqual(nextWake, s?.nextAttemptAt)

        // Back online (the network monitor fires): no need to wait out the 45 s.
        clock.advance(1)
        let all = await q.runAll(ignoringBackoff: true)
        s = all.first
        XCTAssertEqual(s?.phase, .uploaded)
        XCTAssertNil(s?.nextAttemptAt)
        XCTAssertEqual(Set(server.stored.keys).count, 5)
    }

    func testRestartMidUploadContinuesFromDisk() async throws {
        let pkg = try makePackage(count: 8)
        var q: UploadQueue? = queue()
        try await q!.enqueue(pkg)
        server.putsBeforeDrop = 3
        server.dropPuts = 1
        _ = await q!.run(visitID: visitID)
        q = nil  // the app is killed

        // The app was killed during a PUT that actually reached storage: the queue on disk says "uploading".
        var file = try diskQueue()
        let i = file.files.firstIndex { $0.state != .uploaded }!
        file.files[i].state = .uploading
        server.stored[file.files[i].file.path] = try Data(contentsOf: pkg.fileURL(file.files[i].file.path))
        try file.save(visitFolder: root.appendingPathComponent(visitID), fileSystem: RealFileSystem())

        let q2 = queue()
        clock.advance(10)
        let s = await q2.run(visitID: visitID)
        XCTAssertEqual(s?.phase, .uploaded)
        XCTAssertEqual(server.stored.count, 8)
        XCTAssertEqual(server.finalizeCalls, 1)
        XCTAssertTrue(try diskQueue().files.allSatisfy { $0.state == .verified })
    }

    func testExpiredURLGetsANewURLAndIsNotAFailure() async throws {
        let q = queue()
        try await q.enqueue(try makePackage(count: 3))
        server.expireOnce = ["photos/IMG_002.jpg"]
        let s = await q.run(visitID: visitID)
        XCTAssertEqual(s?.phase, .uploaded)
        XCTAssertEqual(server.urlBatchSizes, [3, 1], "a fresh URL for the expired one")
        XCTAssertTrue(try diskQueue().files.allSatisfy { $0.attempts == 0 }, "expiry is not counted as a failure")
    }

    func testURLsOlderThan15MinutesAreRenewedBeforeThePut() async throws {
        let q = queue()
        try await q.enqueue(try makePackage(count: 3))
        server.putsBeforeDrop = 1
        server.dropPuts = 1
        _ = await q.run(visitID: visitID)  // URLs issued, one sent, then the network drops
        clock.advance(20 * 60)           // the remaining URLs have expired
        let s = await q.run(visitID: visitID)
        XCTAssertEqual(s?.phase, .uploaded)
        XCTAssertEqual(server.urlBatchSizes, [3, 2])
    }

    func testChecksumMismatchIsRetriedWithBackoff() async throws {
        let log = AppLog(directory: root.appendingPathComponent("Logs"), clock: clock)
        let q = queue(log)
        try await q.enqueue(try makePackage(count: 3))
        server.corruptOnce = ["photos/IMG_003.jpg"]
        var s = await q.run(visitID: visitID)
        XCTAssertEqual(s?.lastError, .uploadChecksumMismatch)
        XCTAssertNotNil(s?.nextAttemptAt)
        let f = try diskQueue().files.first { $0.file.path == "photos/IMG_003.jpg" }!
        XCTAssertEqual(f.state, .failed(code: .uploadChecksumMismatch, attempts: 1))
        XCTAssertTrue(log.pendingEntries().contains { $0.event == .uploadFileFailed && $0.code == .uploadChecksumMismatch })
        clock.advance(10)
        s = await q.run(visitID: visitID)
        XCTAssertEqual(s?.phase, .uploaded)
    }

    func testDuplicateFinalizeCountsAsUploadedWhenServerSaysFinalized() async throws {
        let log = AppLog(directory: root.appendingPathComponent("Logs"), clock: clock)
        let q = queue(log)
        try await q.enqueue(try makePackage(count: 2))
        // Our first finalize got through but the answer was lost (connection dropped).
        server.finalizeErrors = [ServerError(code: .uploadNetwork)]
        var s = await q.run(visitID: visitID)
        XCTAssertEqual(s?.lastError, .uploadNetwork)
        server.finalized = true
        clock.advance(10)
        s = await q.run(visitID: visitID)
        XCTAssertEqual(s?.phase, .uploaded)
        XCTAssertTrue(events(log).contains(.uploadManifestExists))
    }

    func testManifestExistsButServerNotFinalizedBlocks() async throws {
        let q = queue()
        try await q.enqueue(try makePackage(count: 2))
        server.finalizeErrors = [ServerError(code: .manifestExists)]
        let s = await q.run(visitID: visitID)
        XCTAssertEqual(s?.phase, .blocked(.manifestExists))
    }

    func testSessionExpiryPausesUntilSignIn() async throws {
        let q = queue()
        try await q.enqueue(try makePackage(count: 2))
        server.registerErrors = [ServerError(code: .authSessionExpired)]
        var s = await q.run(visitID: visitID)
        XCTAssertEqual(s?.phase, .needsSignIn)
        XCTAssertNil(s?.nextAttemptAt, "no automatic retry while signed out")
        clock.advance(3600)
        s = await q.run(visitID: visitID)
        XCTAssertEqual(s?.phase, .needsSignIn)
        XCTAssertEqual(server.calls, ["register"])
        let list = try VisitStore(root: root).listVisits()
        XCTAssertTrue(list.isEmpty, "no visit folder here, only a queue: listVisits needs base.json")
        try await q.resumeAfterSignIn()
        s = await q.run(visitID: visitID)
        XCTAssertEqual(s?.phase, .uploaded)
    }

    func testPermanentServerErrorBlocksAndLogs() async throws {
        let log = AppLog(directory: root.appendingPathComponent("Logs"), clock: clock)
        let q = queue(log)
        try await q.enqueue(try makePackage(count: 2))
        server.finalizeErrors = [ServerError(code: .packageInvalid)]
        var s = await q.run(visitID: visitID)
        XCTAssertEqual(s?.phase, .blocked(.packageInvalid))
        XCTAssertNil(s?.nextAttemptAt)
        XCTAssertTrue(log.pendingEntries().contains { $0.event == .packageInvalid && $0.level == .error })
        clock.advance(86_400)
        s = await q.run(visitID: visitID)
        XCTAssertEqual(server.finalizeCalls, 1, "never retried by itself")
        try await q.retryBlocked(visitID: visitID)
        s = await q.run(visitID: visitID)
        XCTAssertEqual(s?.phase, .uploaded)
    }

    func testVerifyFailureSendsTheFileAgain() async throws {
        let q = queue()
        try await q.enqueue(try makePackage(count: 3))
        server.verifyMissingOnce = ["photos/IMG_001.jpg"]
        var s = await q.run(visitID: visitID)
        XCTAssertEqual(s?.lastError, .uploadFileMissing)
        XCTAssertEqual(server.finalizeCalls, 0, "never finalize before every file is verified")
        clock.advance(10)
        s = await q.run(visitID: visitID)
        XCTAssertEqual(s?.phase, .uploaded)
        XCTAssertEqual(server.putPaths.filter { $0 == "photos/IMG_001.jpg" }.count, 2, "sent again; storage answered 412")
    }

    func testAlreadyFinalizedOnRegisterIsUploaded() async throws {
        let q = queue()
        try await q.enqueue(try makePackage(count: 2))
        server.reportFinalizedOnRegister = true
        let s = await q.run(visitID: visitID)
        XCTAssertEqual(s?.phase, .uploaded)
        XCTAssertEqual(server.putPaths, [])
    }

    func testReconcileAfterBackgroundCompletion() async throws {
        let q = queue()
        try await q.enqueue(try makePackage(count: 2))
        try await q.reconcile(visitID: visitID, path: "photos/IMG_001.jpg", outcome: .stored)
        XCTAssertEqual(try diskQueue().files[0].state, .uploaded)
        try await q.reconcile(visitID: visitID, path: "photos/IMG_002.jpg", outcome: nil)
        XCTAssertEqual(try diskQueue().files[1].state, .pending)
    }

    func testProgressReportedWhileAFileIsInFlight() async throws {
        let q = queue()
        try await q.enqueue(try makePackage(count: 2))
        server.dropPuts = 1
        _ = await q.run(visitID: visitID)  // registered, nothing uploaded
        await q.reportProgress(visitID: visitID, path: "photos/IMG_001.jpg", sentBytes: 5_000)
        let s = await q.status(visitID: visitID)
        XCTAssertEqual(s?.phase, .uploading(percent: 50))
    }

    func testEnqueueIsIdempotentAndListVisitsShowsThePhase() async throws {
        let store = VisitStore(root: root)
        let pkgRoot = root.appendingPathComponent(visitID)
        var d = try emptySampleDraft()
        d.visitID = visitID
        _ = try store.create(d)
        XCTAssertTrue(FileManager.default.fileExists(atPath: pkgRoot.path))
        let q = UploadQueue(store: store, transport: server, clock: clock, random: MidRandom())
        let pkg = try makePackage(count: 2)
        try await q.enqueue(pkg)
        server.dropPuts = 1
        _ = await q.run(visitID: visitID)
        try await q.enqueue(pkg)
        XCTAssertTrue(try diskQueue().registered, "an existing queue is kept")
        guard case .uploading? = try store.listVisits().first?.uploadPhase else { return XCTFail() }
        clock.advance(10)
        _ = await q.runAll()
        XCTAssertEqual(try store.listVisits().first?.uploadPhase, .uploaded)
    }
}
