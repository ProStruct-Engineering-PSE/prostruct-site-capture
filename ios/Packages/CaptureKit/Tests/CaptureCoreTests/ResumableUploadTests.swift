import CaptureModels
import Foundation
import XCTest
@testable import CaptureCore

/// Fake storage resumable sessions with the GCS rules the app relies on: the offset is what storage has committed
/// (it may commit less than sent), a session can vanish (404/410), the finished object is checked against the MD5
/// given at the start, and a completed object lands in the fake server's bucket (so verify sees it).
final class FakeResumableStorage: ResumableTransport, @unchecked Sendable {
    struct Session { var path: String; var bytes: Int64; var md5: String; var sha: String; var data = Data(); var gone = false
        var expiresAt: Date }
    let lock = NSLock()
    let server: FakeServer
    let clock: TestClock
    init(server: FakeServer, clock: TestClock) { self.server = server; self.clock = clock }

    var sessions: [String: Session] = [:]
    /// The bytes each big file had when the test wrote it.
    var original: [String: Data] = [:]
    var counter = 0
    // Recorded
    var starts: [String] = []
    var chunkStarts: [Int64] = []
    var queries = 0
    var cancelled: [String] = []
    var putChunks = 0
    // Scripted faults
    /// Throw "connection lost" on a chunk once this many chunks went through (the app is killed / the network drops).
    var dropAfterChunks: Int?
    /// Commit the chunk, then lose the answer (the app never hears the 308).
    var loseAnswerAfterChunks: Int?
    /// Commit only this many bytes of each chunk (a short commit; a multiple of 256 KiB).
    var commitAtMost: Int64?
    /// The session vanishes before the next chunk.
    var goneBeforeNextChunk = false
    /// Our server lost its record of the visit (restart with empty state): start answers VISIT_NOT_FOUND until the
    /// visit is registered again.
    var serverForgotVisit = false
    /// Sessions start with this lifetime.
    var lifetime: TimeInterval = 6 * 86_400

    func locked<T>(_ f: () throws -> T) rethrows -> T { lock.lock(); defer { lock.unlock() }; return try f() }

    func startResumable(visitID: String, file: FileToUpload) async throws -> ResumableSession {
        try locked {
            if serverForgotVisit {
                guard server.locked({ server.registered }) else { throw ServerError(code: .visitNotFound) }
                serverForgotVisit = false
            }
            starts.append(file.path)
            if let have = server.locked({ server.stored[file.path] }), have == original[file.path] {
                return session("RU-DONE0000000000000000000", file.path, file.bytes, file.bytes, .complete)
            }
            if let (id, s) = sessions.first(where: { $0.value.path == file.path && $0.value.sha == file.sha256 && !$0.value.gone }) {
                return session(id, s.path, s.bytes, Int64(s.data.count), .active)
            }
            counter += 1
            let id = "RU-" + String(format: "%026d", counter)
            sessions[id] = Session(path: file.path, bytes: file.bytes, md5: file.md5Base64, sha: file.sha256,
                                   expiresAt: clock.now().addingTimeInterval(lifetime))
            return session(id, file.path, file.bytes, 0, .active)
        }
    }

    private func session(_ id: String, _ path: String, _ bytes: Int64, _ offset: Int64, _ state: ResumableSession.State) -> ResumableSession {
        ResumableSession(uploadID: id, path: path, sessionURL: URL(string: "https://storage.example/upload/\(id)?upload_id=secret")!,
                         bytes: bytes, offsetBytes: offset, chunkBytes: ResumablePolicy.chunkBytes, state: state,
                         expiresAt: sessions[id]?.expiresAt ?? clock.now().addingTimeInterval(lifetime))
    }

    func resumableStatus(visitID: String, uploadID: String) async throws -> ResumableSession {
        try locked {
            guard let s = sessions[uploadID], !s.gone else { throw ServerError(code: .uploadSessionExpired) }
            return session(uploadID, s.path, s.bytes, Int64(s.data.count), .active)
        }
    }

    func cancelResumable(visitID: String, uploadID: String) async throws {
        locked { cancelled.append(uploadID); sessions[uploadID]?.gone = true }
    }

    func queryOffset(_ session: ResumableSession) async throws -> ChunkOutcome {
        locked {
            queries += 1
            guard let s = sessions[session.uploadID], !s.gone else { return .sessionGone }
            if Int64(s.data.count) == s.bytes { return .complete }
            return .committed(bytes: Int64(s.data.count))
        }
    }

    func putChunk(fileAt url: URL, range: Range<Int64>, session: ResumableSession) async throws -> ChunkOutcome {
        let h = try FileHandle(forReadingFrom: url)
        try h.seek(toOffset: UInt64(range.lowerBound))
        let body = h.readData(ofLength: Int(range.count))
        try h.close()
        return try locked {
            XCTAssertFalse(session.sessionURL.absoluteString.isEmpty)
            if let n = dropAfterChunks, putChunks >= n { throw URLError(.networkConnectionLost) }
            if goneBeforeNextChunk { goneBeforeNextChunk = false; sessions[session.uploadID]?.gone = true }
            guard var s = sessions[session.uploadID], !s.gone else { return .sessionGone }
            putChunks += 1
            chunkStarts.append(range.lowerBound)
            let have = Int64(s.data.count)
            // A chunk that starts after what storage has: storage keeps what it has and says so.
            guard range.lowerBound <= have else { return .committed(bytes: have) }
            var take = body.suffix(from: body.startIndex + Int(have - range.lowerBound))
            let isLast = range.upperBound == s.bytes
            if let most = commitAtMost, !isLast, Int64(take.count) > most { take = take.prefix(Int(most)) }
            s.data.append(take)
            sessions[session.uploadID] = s
            if Int64(s.data.count) == s.bytes {
                // Stands in for GCS's MD5 check (the md5 given at start is of the original bytes): byte equality with the
                // package file as it was when the test wrote it.
                guard s.data == original[s.path] else { throw ServerError(code: .uploadChecksumMismatch) }
                server.locked { server.stored[s.path] = s.data }
                if let n = loseAnswerAfterChunks, putChunks >= n { throw URLError(.networkConnectionLost) }
                return .complete
            }
            if let n = loseAnswerAfterChunks, putChunks >= n { throw URLError(.networkConnectionLost) }
            return .committed(bytes: Int64(s.data.count))
        }
    }
}

/// Network kind that a test can switch.
final class FakeNetwork: NetworkStatusSource, @unchecked Sendable {
    private let lock = NSLock()
    private var kind: NetworkKind
    init(_ k: NetworkKind) { kind = k }
    func set(_ k: NetworkKind) { lock.lock(); kind = k; lock.unlock() }
    func current() -> NetworkKind { lock.lock(); defer { lock.unlock() }; return kind }
}

let MiB: Int64 = 1024 * 1024

/// SHA-256 and MD5 of a file through Python's hashlib (fast; the Swift hashers are slow in debug builds).
func fastDigests(_ url: URL) throws -> FileDigests {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/env")
    p.arguments = ["python3", "-c", """
    import hashlib, base64, sys
    d = open(sys.argv[1], 'rb').read()
    print(hashlib.sha256(d).hexdigest(), base64.b64encode(hashlib.md5(d).digest()).decode(), len(d))
    """, url.path]
    let pipe = Pipe()
    p.standardOutput = pipe
    try p.run()
    let out = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).split(separator: " ")
    p.waitUntilExit()
    return FileDigests(bytes: Int64(out[2].trimmingCharacters(in: .whitespacesAndNewlines))!, sha256: String(out[0]),
                       md5Base64: String(out[1]))
}

/// Shared set-up for the resumable and Wi-Fi tests (no tests of its own).
class ResumableTestCase: XCTestCase {
    var root: URL!
    var clock: TestClock!
    var server: FakeServer!
    var storage: FakeResumableStorage!
    let visitID = "V20261218-M3SH8VD2"
    override func setUp() {
        root = tempDir(); clock = TestClock(); server = FakeServer(clock: clock)
        storage = FakeResumableStorage(server: server, clock: clock)
    }
    override func tearDown() { try? FileManager.default.removeItem(at: root) }

    /// A package with small photos/JSON, a pose log and one large file (`bigBytes`, content type `bigType`).
    func makePackage(bigBytes: Int64, bigPath: String = "video/VID-1.mov", bigType: String = "video/quicktime",
                     extra: [(String, Int, String)] = []) throws -> AssembledPackage {
        let dir = root.appendingPathComponent(visitID).appendingPathComponent("package").appendingPathComponent(visitID)
        var files: [FileToUpload] = []
        var entries: [Manifest.FileEntry] = []
        func add(_ path: String, _ data: Data, _ type: String) throws {
            let url = dir.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url)
            // Large test files are hashed by Python (the Swift hashers are slow in debug builds).
            let d = data.count > 1_000_000 ? try fastDigests(url) : FileDigests.of(data)
            files.append(FileToUpload(path: path, bytes: d.bytes, sha256: d.sha256, md5Base64: d.md5Base64, contentType: type))
            entries.append(.init(path: path, bytes: d.bytes, sha256: d.sha256, contentType: type))
        }
        try add("photos/IMG_001.jpg", Data(repeating: 7, count: 2_000), "image/jpeg")
        try add("video/VID-1.poses.jsonl", Data(#"{"i":0,"t_s":0,"tracking":"normal","transform_m":null}"#.utf8), "application/x-ndjson")
        for (p, n, t) in extra { try add(p, Data(repeating: 3, count: n), t) }
        // Big file: every MiB different, so a misplaced chunk changes the bytes.
        var block = Data(count: Int(MiB))
        block.withUnsafeMutableBytes { raw in
            let b = raw.bindMemory(to: UInt8.self)
            for k in stride(from: 0, to: b.count, by: 4096) { b[k] = UInt8(truncatingIfNeeded: k >> 12) }
        }
        var big = Data(capacity: Int(bigBytes))
        var n: UInt8 = 0
        while big.count < Int(bigBytes) {
            block[1] = n; n &+= 1
            big.append(block.prefix(Int(bigBytes) - big.count))
        }
        try add(bigPath, big, bigType)
        storage.original[bigPath] = big
        var m = try JSONDecoder().decode(Manifest.self, from: Data(contentsOf: samplePackage.appendingPathComponent("manifest.json")))
        m.visitID = visitID
        m.files = entries
        try PackageJSON.encode(m).write(to: dir.appendingPathComponent("manifest.json"))
        return AssembledPackage(visitID: visitID, projectNumber: "0000000001", replaces: nil, directory: dir, manifest: m,
                                files: files)
    }

    func queue(log: AppLog? = nil, resumable: Bool = true, network: NetworkStatusSource = AlwaysUnmetered()) -> UploadQueue {
        UploadQueue(visitsRoot: root, transport: server, clock: clock, random: MidRandom(), log: log,
                    resumable: resumable ? storage : nil, network: network)
    }

    func diskQueue() throws -> UploadQueueFile {
        try XCTUnwrap(UploadQueueFile.load(visitFolder: root.appendingPathComponent(visitID), fileSystem: RealFileSystem()))
    }

    func bigFile() throws -> QueuedFile { try XCTUnwrap(try diskQueue().files.first { $0.file.path == "video/VID-1.mov" }) }
}

final class ResumableUploadTests: ResumableTestCase {
    func testSmallFilesUseV1PutLargeUseResumable() async throws {
        let pkg = try makePackage(bigBytes: 40 * MiB, extra: [("meshes/MESH-1.ply", Int(ResumablePolicy.thresholdBytes), "application/x-ply")])
        let q = queue()
        try await q.enqueue(pkg)
        let s = await q.run(visitID: visitID)
        XCTAssertEqual(s?.phase, .uploaded)
        // Exactly 32 MiB is not "above the threshold": v1 PUT.
        XCTAssertEqual(Set(server.putPaths), ["photos/IMG_001.jpg", "video/VID-1.poses.jsonl", "meshes/MESH-1.ply"])
        XCTAssertEqual(storage.starts, ["video/VID-1.mov"])
        XCTAssertEqual(storage.chunkStarts, [0, 16 * MiB, 32 * MiB])
        XCTAssertEqual(server.stored["video/VID-1.mov"], try Data(contentsOf: pkg.fileURL("video/VID-1.mov")))
        XCTAssertEqual(server.calls.last, "finalize")
        XCTAssertNil(try bigFile().resumable, "the session URL is dropped once the object is complete")
        XCTAssertEqual(try bigFile().state, .verified)
    }

    func testWithoutResumableTransportEverythingUsesV1Put() async throws {
        let q = queue(resumable: false)
        try await q.enqueue(try makePackage(bigBytes: 33 * MiB))
        let s = await q.run(visitID: visitID)
        XCTAssertEqual(s?.phase, .uploaded)
        XCTAssertTrue(server.putPaths.contains("video/VID-1.mov"))
        XCTAssertEqual(storage.starts, [])
    }

    /// Storage commits less than sent: the next chunk starts where storage says, not where the app thought.
    func testOffsetFromStorage() async throws {
        let pkg = try makePackage(bigBytes: 40 * MiB)
        storage.commitAtMost = 8 * MiB
        let q = queue()
        try await q.enqueue(pkg)
        // Every chunk is committed only half: after three short commits in a row → UPLOAD_OFFSET_MISMATCH.
        var s = await q.run(visitID: visitID)
        XCTAssertEqual(s?.lastError, .uploadOffsetMismatch)
        XCTAssertEqual(storage.chunkStarts, [0, 8 * MiB, 16 * MiB])
        XCTAssertEqual(try bigFile().resumable?.committedBytes, 24 * MiB)
        // Storage behaves again: carry on from 24 MiB (asked storage first), finish, verify, finalize.
        storage.commitAtMost = nil
        clock.advance(10)
        s = await q.run(visitID: visitID)
        XCTAssertEqual(s?.phase, .uploaded)
        XCTAssertEqual(storage.chunkStarts, [0, 8 * MiB, 16 * MiB, 24 * MiB])
        XCTAssertEqual(server.stored["video/VID-1.mov"], try Data(contentsOf: pkg.fileURL("video/VID-1.mov")))
        XCTAssertEqual(HTTPUploadTransport.committedBytes(rangeHeader: "bytes=0-16777215"), 16 * MiB)
        XCTAssertEqual(HTTPUploadTransport.committedBytes(rangeHeader: nil), 0)
        XCTAssertEqual(HTTPUploadTransport.committedBytes(rangeHeader: "bytes=5-9"), 0)
    }

    /// Done-means of the brief: a 100 MiB file, the app killed after every chunk (a fresh queue each time), resumes
    /// from the offset in queue.json / storage, never from 0 unless the session is gone.
    func testDevice_killAfterEachChunk() async throws {
        let pkg = try makePackage(bigBytes: 100 * MiB)
        try await queue().enqueue(pkg)
        var runs = 0
        var lastCommitted: Int64 = 0
        while try diskQueue().finalized == false {
            runs += 1
            XCTAssertLessThan(runs, 20)
            storage.putChunks = 0
            storage.dropAfterChunks = 1  // one chunk per "process life"
            let s = await queue().run(visitID: visitID, ignoringBackoff: true)
            if s?.phase == .uploaded { break }
            let committed = try bigFile().resumable?.committedBytes ?? 0
            XCTAssertGreaterThan(committed, lastCommitted, "each life commits one more chunk")
            lastCommitted = committed
        }
        XCTAssertEqual(storage.starts.count, 1, "one session for the whole file")
        XCTAssertEqual(storage.chunkStarts, (0..<7).map { Int64($0) * 16 * MiB })
        XCTAssertEqual(storage.chunkStarts.filter { $0 == 0 }.count, 1, "never restarted from 0")
        XCTAssertEqual(server.stored["video/VID-1.mov"], try Data(contentsOf: pkg.fileURL("video/VID-1.mov")))
        XCTAssertTrue(server.finalized)
    }

    /// The app dies after storage committed a chunk but before it heard the answer: queue.json is one chunk behind;
    /// the next life asks storage and continues from storage's offset (no chunk sent twice).
    func testLostAnswerResumesFromStorageNotFromDisk() async throws {
        let pkg = try makePackage(bigBytes: 40 * MiB)
        try await queue().enqueue(pkg)
        storage.loseAnswerAfterChunks = 2
        _ = await queue().run(visitID: visitID)
        XCTAssertEqual(try bigFile().resumable?.committedBytes, 16 * MiB, "disk is behind storage")
        storage.loseAnswerAfterChunks = nil
        clock.advance(10)
        let s = await queue().run(visitID: visitID)
        XCTAssertEqual(s?.phase, .uploaded)
        XCTAssertEqual(storage.chunkStarts, [0, 16 * MiB, 32 * MiB])
        XCTAssertGreaterThanOrEqual(storage.queries, 1)
    }

    /// Storage forgot the session (404/410) or it is near expires_at: a new session from 0, not a failure.
    func testSessionExpired() async throws {
        let pkg = try makePackage(bigBytes: 40 * MiB)
        let log = AppLog(directory: root.appendingPathComponent("Logs"), clock: clock)
        try await queue(log: log).enqueue(pkg)
        storage.dropAfterChunks = 1
        _ = await queue(log: log).run(visitID: visitID)
        XCTAssertEqual(try bigFile().resumable?.committedBytes, 16 * MiB)
        // Gone at storage: the next life finds out, starts a new session and sends everything again.
        storage.dropAfterChunks = nil
        for id in storage.sessions.keys { storage.sessions[id]?.gone = true }
        clock.advance(10)
        var s = await queue(log: log).run(visitID: visitID)
        XCTAssertEqual(s?.phase, .uploaded)
        XCTAssertEqual(storage.starts.count, 2)
        XCTAssertEqual(storage.chunkStarts, [0, 0, 16 * MiB, 32 * MiB])
        XCTAssertTrue(events(log).contains(.uploadResumableSessionExpired))
        XCTAssertNil(s?.lastError)

        // Near expiry: a stored session within the safety margin is replaced before any chunk.
        let root2 = tempDir(); root = root2
        server = FakeServer(clock: clock); storage = FakeResumableStorage(server: server, clock: clock)
        let pkg2 = try makePackage(bigBytes: 40 * MiB)
        try await queue().enqueue(pkg2)
        storage.lifetime = 2 * 3600
        storage.dropAfterChunks = 1
        _ = await queue().run(visitID: visitID)
        storage.dropAfterChunks = nil
        clock.advance(3600 + 1)
        s = await queue().run(visitID: visitID, ignoringBackoff: true)
        XCTAssertEqual(s?.phase, .uploaded)
        XCTAssertEqual(storage.starts.count, 2, "renewed: the old session was within an hour of expiring")
    }

    func testSessionGoneMidFileStartsAgain() async throws {
        let pkg = try makePackage(bigBytes: 40 * MiB)
        let q = queue()
        try await q.enqueue(pkg)
        storage.dropAfterChunks = 2
        _ = await q.run(visitID: visitID)
        storage.dropAfterChunks = nil
        storage.goneBeforeNextChunk = true
        clock.advance(10)
        let s = await q.run(visitID: visitID)
        XCTAssertEqual(s?.phase, .uploaded)
        XCTAssertEqual(storage.starts.count, 2)
    }

    /// Storage refuses the finished object (MD5): if the local file changed, the visit stops (PACKAGE_INVALID) and the
    /// session is cancelled.
    func testLocalFileChangedIsPackageInvalid() async throws {
        let pkg = try makePackage(bigBytes: 40 * MiB)
        let q = queue()
        try await q.enqueue(pkg)
        storage.dropAfterChunks = 2
        _ = await q.run(visitID: visitID)
        // The local copy changes after sealing (should never happen).
        let h = try FileHandle(forWritingTo: pkg.fileURL("video/VID-1.mov"))
        try h.seek(toOffset: 39 * UInt64(MiB)); h.write(Data(repeating: 0xEE, count: 100)); try h.close()
        storage.dropAfterChunks = nil
        clock.advance(10)
        let s = await q.run(visitID: visitID)
        XCTAssertEqual(s?.phase, .blocked(.packageInvalid))
        XCTAssertEqual(storage.cancelled.count, 1)
    }

    func testAlreadyCompleteGoesStraightToVerify() async throws {
        let pkg = try makePackage(bigBytes: 40 * MiB)
        server.stored["video/VID-1.mov"] = try Data(contentsOf: pkg.fileURL("video/VID-1.mov"))
        let q = queue()
        try await q.enqueue(pkg)
        let s = await q.run(visitID: visitID)
        XCTAssertEqual(s?.phase, .uploaded)
        XCTAssertEqual(storage.chunkStarts, [])
    }

    /// Our server restarts mid-upload. Chunks go straight to storage, so a live session carries on without it; if
    /// the server also lost the visit and the session is gone, the visit is registered again and a new session starts.
    func testServerRestartMidUpload() async throws {
        let pkg = try makePackage(bigBytes: 40 * MiB)
        let q = queue()
        try await q.enqueue(pkg)
        storage.dropAfterChunks = 1
        _ = await q.run(visitID: visitID)
        // Restart with the session still live: no call to our server is needed to carry on.
        server.registered = false
        storage.dropAfterChunks = 1
        storage.putChunks = 0
        clock.advance(10)
        _ = await q.run(visitID: visitID)
        XCTAssertEqual(storage.starts.count, 1)
        XCTAssertEqual(try bigFile().resumable?.committedBytes, 32 * MiB)
        // Restart that lost the visit, and storage forgot the session too.
        storage.dropAfterChunks = nil
        storage.serverForgotVisit = true
        for id in storage.sessions.keys { storage.sessions[id]?.gone = true }
        clock.advance(10)
        let s = await q.run(visitID: visitID)
        XCTAssertEqual(s?.phase, .uploaded)
        XCTAssertEqual(storage.starts.count, 2)
        XCTAssertEqual(server.calls.filter { $0 == "register" }.count, 2, "registered again after VISIT_NOT_FOUND")
        XCTAssertEqual(server.stored["video/VID-1.mov"], try Data(contentsOf: pkg.fileURL("video/VID-1.mov")))
    }

    func testOldQueueFileLoads() throws {
        // A v1 queue.json: no `resumable` on files, no `cellularVideoAllowed`.
        let json = """
        {"visitID":"V20261218-K7Q2M9XA","projectNumber":"0000000001","packagePath":"package/V20261218-K7Q2M9XA",
         "files":[{"file":{"path":"photos/IMG_001.jpg","bytes":10,"sha256":"\(String(repeating: "a", count: 64))",
                   "md5_base64":"AAAAAAAAAAAAAAAAAAAAAA==","content_type":"image/jpeg"},"state":{"pending":{}},"attempts":0}],
         "registered":false,"finalized":false,"pausedForSignIn":false,"consecutiveFailures":0}
        """
        let q = try JSONDecoder().decode(UploadQueueFile.self, from: Data(json.utf8))
        XCTAssertFalse(q.cellularVideoAllowed)
        XCTAssertNil(q.files[0].resumable)
        XCTAssertEqual(q.files[0].state, .pending)
        // And a v2 one round-trips.
        var v2 = q
        v2.cellularVideoAllowed = true
        v2.files[0].resumable = ResumableProgress(uploadID: "RU-1", sessionURL: URL(string: "https://storage.example/u")!,
                                                  committedBytes: 5, expiresAt: Date(timeIntervalSince1970: 1_800_000_000))
        XCTAssertEqual(try JSONDecoder().decode(UploadQueueFile.self, from: JSONEncoder().encode(v2)), v2)
    }

    func testSessionURLNotLogged() async throws {
        let log = AppLog(directory: root.appendingPathComponent("Logs"), clock: clock)
        try await queue(log: log).enqueue(try makePackage(bigBytes: 40 * MiB))
        storage.dropAfterChunks = 1
        _ = await queue(log: log).run(visitID: visitID)
        storage.dropAfterChunks = nil
        clock.advance(10)
        _ = await queue(log: log).run(visitID: visitID)
        let text = String(decoding: try JSONEncoder().encode(log.pendingEntries()), as: UTF8.self)
        XCTAssertFalse(text.contains("storage.example/upload"))
        XCTAssertFalse(text.contains("upload_id=secret"))
        for e: LogEvent in [.uploadResumableStarted, .uploadResumableResumed, .uploadResumableChunkDone, .uploadResumableDone] {
            XCTAssertTrue(events(log).contains(e), "\(e)")
        }
        // The scrubber drops a field named session_url even if code ever passed one.
        XCTAssertNil(LogScrubber.scrub(fields: ["session_url": .string("https://storage.example/upload/x")])["session_url"])
    }

    // MARK: HTTP mapping of storage answers

    func testChunkOutcomeMapping() throws {
        XCTAssertEqual(try HTTPUploadTransport.chunkOutcome(HTTPResponse(status: 308, headers: ["range": "bytes=0-262143"])),
                       .committed(bytes: 262_144))
        XCTAssertEqual(try HTTPUploadTransport.chunkOutcome(HTTPResponse(status: 308)), .committed(bytes: 0))
        XCTAssertEqual(try HTTPUploadTransport.chunkOutcome(HTTPResponse(status: 200)), .complete)
        XCTAssertEqual(try HTTPUploadTransport.chunkOutcome(HTTPResponse(status: 201)), .complete)
        XCTAssertEqual(try HTTPUploadTransport.chunkOutcome(HTTPResponse(status: 404)), .sessionGone)
        XCTAssertEqual(try HTTPUploadTransport.chunkOutcome(HTTPResponse(status: 410)), .sessionGone)
        XCTAssertThrowsError(try HTTPUploadTransport.chunkOutcome(HTTPResponse(status: 400, body: Data("<Code>BadDigest</Code>".utf8)))) {
            XCTAssertEqual(($0 as? ServerError)?.code, .uploadChecksumMismatch)
        }
        XCTAssertThrowsError(try HTTPUploadTransport.chunkOutcome(HTTPResponse(status: 503))) {
            XCTAssertEqual(($0 as? ServerError)?.code, .storageUnavailable)
        }
    }

    /// Review C: the background chunk transport reads storage's answer with the same pure function (status, Range
    /// header, body), so a refused MD5 or a 412 is never reported as a network drop.
    func testSharedChunkOutcomeForTheBackgroundTransport() throws {
        func outcome(_ status: Int, _ range: String? = nil, _ body: String = "") throws -> ChunkOutcome {
            try HTTPUploadTransport.chunkOutcome(status: status, rangeHeader: range, body: Data(body.utf8))
        }
        XCTAssertEqual(try outcome(308, "bytes=0-99"), .committed(bytes: 100))
        XCTAssertEqual(try outcome(308), .committed(bytes: 0))
        XCTAssertEqual(try outcome(201), .complete)
        XCTAssertEqual(try outcome(410), .sessionGone)
        for (status, body) in [(400, "<Error><Code>BadDigest</Code></Error>"), (412, "")] {
            XCTAssertThrowsError(try outcome(status, nil, body)) {
                XCTAssertEqual(($0 as? ServerError)?.code, .uploadChecksumMismatch, "\(status)")
            }
        }
        for status in [400, 403, 500, 503] {
            XCTAssertThrowsError(try outcome(status)) { XCTAssertNotEqual(($0 as? ServerError)?.code, .uploadNetwork) }
        }
    }
}
