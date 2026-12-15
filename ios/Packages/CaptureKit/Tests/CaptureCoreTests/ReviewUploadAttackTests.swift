import CaptureModels
import Foundation
import XCTest
@testable import CaptureCore

// R-02 (review agent F): attacks on the upload queue. A strict fake of our server + GCS: Content-MD5 checked on PUT,
// objects written once (412 after, whatever the body), verify compares the stored bytes with the registered MD5,
// the manifest is written once. Faults: "kill" after a call has done its work (the answer is lost and the app
// restarts), verify lies once, a different manifest already stored, session expiry on a given call.

struct Killed: Error {}

final class StrictBucket: UploadTransport, @unchecked Sendable {
    let lock = NSLock()
    let clock: TestClock
    init(clock: TestClock) { self.clock = clock }

    var registeredMD5: [String: String] = [:]
    var stored: [String: Data] = [:]
    var storedManifest: Data?
    var calls = 0
    var urlBatches: [Int] = []
    var verifyBatches: [Int] = []
    var storedPuts: [String] = []
    var alreadyPuts: [String] = []
    var finalizeWrites = 0
    // Faults
    /// At this call number the work is done but the answer is lost (Killed is thrown): the app died.
    var killAtCall: Int?
    var verifyMissingOnce: Set<String> = []
    /// The Nth requestUploadURLs call answers AUTH_SESSION_EXPIRED.
    var authExpiresOnURLCall: Int?
    private var urlCalls = 0
    var signedIn = true

    private func after<T>(_ v: T) throws -> T {
        calls += 1
        if killAtCall == calls { throw Killed() }
        return v
    }
    private func locked<T>(_ f: () throws -> T) rethrows -> T { lock.lock(); defer { lock.unlock() }; return try f() }

    func status(_ visitID: String) -> RemoteVisitStatus {
        RemoteVisitStatus(visitID: visitID, projectNumber: "0000000001", state: storedManifest != nil ? .finalized : .uploading,
                          filesTotal: registeredMD5.count, filesVerified: stored.count,
                          manifestWrittenAt: storedManifest != nil ? "2026-12-18T19:30:00Z" : nil,
                          files: stored.keys.sorted().map { RemoteFileStatus(path: $0, state: .verified) })
    }

    func registerVisit(_ r: RegisterVisitRequest) async throws -> RemoteVisitStatus {
        try locked { try after(status(r.visitID)) }
    }

    func requestUploadURLs(visitID: String, files: [FileToUpload]) async throws -> [UploadURL] {
        try locked {
            urlCalls += 1
            if !signedIn || authExpiresOnURLCall == urlCalls { signedIn = false; throw ServerError(code: .authSessionExpired) }
            XCTAssertLessThanOrEqual(files.count, 50)
            urlBatches.append(files.count)
            for f in files { registeredMD5[f.path] = f.md5Base64 }
            let exp = Timestamps.string(clock.now().addingTimeInterval(900))
            return try after(files.map {
                UploadURL(path: $0.path, url: "https://storage.invalid/\($0.path)",
                          headers: ["Content-MD5": $0.md5Base64, "x-goog-if-generation-match": "0"], expiresAt: exp)
            })
        }
    }

    func put(fileAt url: URL, to target: UploadURL, visitID: String) async throws -> PutOutcome {
        let data = try Data(contentsOf: url)
        return try locked {
            guard target.headers["Content-MD5"] == Digest.base64(MD5Hasher.hash(data)) else {
                calls += 1
                throw ServerError(code: .uploadChecksumMismatch)  // GCS BadDigest
            }
            if stored[target.path] != nil { alreadyPuts.append(target.path); return try after(.alreadyExists) }
            stored[target.path] = data
            storedPuts.append(target.path)
            return try after(.stored)
        }
    }

    func verify(visitID: String, paths: [String]) async throws -> [RemoteFileStatus] {
        try locked {
            verifyBatches.append(paths.count)
            let out = paths.map { p -> RemoteFileStatus in
                guard let d = stored[p], verifyMissingOnce.remove(p) == nil else {
                    return RemoteFileStatus(path: p, state: .failed, errorCode: "UPLOAD_FILE_MISSING")
                }
                guard Digest.base64(MD5Hasher.hash(d)) == registeredMD5[p] else {
                    return RemoteFileStatus(path: p, state: .failed, errorCode: "UPLOAD_CHECKSUM_MISMATCH")
                }
                return RemoteFileStatus(path: p, state: .verified)
            }
            return try after(out)
        }
    }

    func finalize(visitID: String, manifest: Data) async throws -> RemoteVisitStatus {
        try locked {
            calls += 1
            if let m = storedManifest {
                throw ServerError(code: .manifestExists, details: [m == manifest ? "identical" : "different"])
            }
            storedManifest = manifest
            finalizeWrites += 1
            if killAtCall == calls { throw Killed() }
            return status(visitID)
        }
    }

    func status(visitID: String) async throws -> RemoteVisitStatus { try locked { try after(status(visitID)) } }
}

final class ReviewUploadAttackTests: XCTestCase {
    var root: URL!
    var clock: TestClock!
    var bucket: StrictBucket!
    let visitID = "V20261218-K7Q2M9XA"
    override func setUp() { root = tempDir(); clock = TestClock(); bucket = StrictBucket(clock: clock) }
    override func tearDown() { try? FileManager.default.removeItem(at: root) }

    var packageDir: URL { root.appendingPathComponent(visitID).appendingPathComponent("package").appendingPathComponent(visitID) }

    /// A package of `count` files; `sizes` overrides a file's size (0 = a zero-byte file).
    func makePackage(count: Int, sizes: [Int: Int] = [:]) throws -> AssembledPackage {
        try FileManager.default.createDirectory(at: packageDir.appendingPathComponent("photos"), withIntermediateDirectories: true)
        var files: [FileToUpload] = []
        var entries: [Manifest.FileEntry] = []
        for i in 1...count {
            let path = "photos/IMG_\(String(format: "%03d", i)).jpg"
            let data = Data(repeating: UInt8(i % 251), count: sizes[i] ?? 700)
            try data.write(to: packageDir.appendingPathComponent(path))
            let d = FileDigests.of(data)
            files.append(FileToUpload(path: path, bytes: d.bytes, sha256: d.sha256, md5Base64: d.md5Base64, contentType: "image/jpeg"))
            entries.append(.init(path: path, bytes: d.bytes, sha256: d.sha256, contentType: "image/jpeg"))
        }
        var m = try JSONDecoder().decode(Manifest.self, from: Data(contentsOf: samplePackage.appendingPathComponent("manifest.json")))
        m.files = entries
        try PackageJSON.encode(m).write(to: packageDir.appendingPathComponent("manifest.json"))
        return AssembledPackage(visitID: visitID, projectNumber: "0000000001", replaces: nil, directory: packageDir, manifest: m, files: files)
    }

    func newQueue(_ log: AppLog? = nil) -> UploadQueue {
        UploadQueue(visitsRoot: root, transport: bucket, clock: clock, random: MidRandom(), log: log)
    }

    /// Run until uploaded or `limit` runs; each run is a fresh queue (an app restart), past any backoff.
    @discardableResult
    func runUntilUploaded(limit: Int = 200) async -> (UploadStatus?, Int) {
        var s: UploadStatus?
        for i in 1...limit {
            s = await newQueue().run(visitID: visitID)
            if s?.phase == .uploaded { return (s, i) }
            clock.advance(3600)
        }
        return (s, limit)
    }

    // MARK: restarts

    /// The app is killed at server call k, AFTER the server did the work (the answer is lost), and relaunched; for
    /// every k over a whole upload. Then, harder: killed at the k-th call of EVERY run. Either way the package ends
    /// complete: every object written once, the manifest written once.
    func testRestartAtEveryStepWithLostAnswers() async throws {
        // A clean upload of 7 files takes 1 register + 1 urls + 7 puts + 1 verify + 1 finalize = 11 calls.
        for k in 1...11 {
            try? FileManager.default.removeItem(at: root)
            root = tempDir("once\(k)")
            bucket = StrictBucket(clock: clock)
            bucket.killAtCall = k
            try await newQueue().enqueue(try makePackage(count: 7))
            let (s, runs) = await runUntilUploaded(limit: 10)
            XCTAssertEqual(s?.phase, .uploaded, "killed at call \(k), after \(runs) runs")
            XCTAssertEqual(bucket.storedPuts.count, 7, "every object written exactly once (k=\(k))")
            XCTAssertEqual(bucket.finalizeWrites, 1, "manifest written once (k=\(k))")
        }
        // (k = 2 would kill the same first PUT forever: URL request, then that PUT, every run.)
        for k in 3...6 {
            try? FileManager.default.removeItem(at: root)
            root = tempDir("every\(k)")
            bucket = StrictBucket(clock: clock)
            try await newQueue().enqueue(try makePackage(count: 7))
            var s: UploadStatus?
            for _ in 1...60 {
                bucket.killAtCall = bucket.calls + k
                s = await newQueue().run(visitID: visitID)
                if s?.phase == .uploaded { break }
                clock.advance(3600)
            }
            XCTAssertEqual(s?.phase, .uploaded, "killed at the \(k)th call of every run")
            XCTAssertEqual(bucket.storedPuts.count, 7, "k=\(k)")
            XCTAssertEqual(bucket.finalizeWrites, 1, "k=\(k)")
        }
    }

    /// Background completions delivered twice, and a stale failure arriving after the success: the package still ends
    /// complete and correct.
    func testDuplicateAndOutOfOrderCompletions() async throws {
        let q = newQueue()
        try await q.enqueue(try makePackage(count: 3))
        let path = "photos/IMG_002.jpg"
        // iOS relaunches the app with completions for a PUT that did happen.
        bucket.stored[path] = try Data(contentsOf: packageDir.appendingPathComponent(path))
        try await q.reconcile(visitID: visitID, path: path, outcome: .stored)
        try await q.reconcile(visitID: visitID, path: path, outcome: .stored)
        try await q.reconcile(visitID: visitID, path: path, outcome: nil)       // stale failure, out of order
        try await q.reconcile(visitID: visitID, path: "photos/NOPE.jpg", outcome: .stored)  // unknown path: ignored
        let (s, _) = await runUntilUploaded()
        XCTAssertEqual(s?.phase, .uploaded)
        XCTAssertEqual(bucket.stored.count, 3)
        XCTAssertEqual(bucket.finalizeWrites, 1)
    }

    // MARK: 412, verify, finalize

    /// Every object is already there with the right bytes (an earlier run got through): 412 on every PUT counts as
    /// done after verify.
    func test412OnEveryFileWithSameBytesIsDone() async throws {
        let pkg = try makePackage(count: 4)
        for f in pkg.files { bucket.stored[f.path] = try Data(contentsOf: pkg.fileURL(f.path)) }
        try await newQueue().enqueue(pkg)
        let s = await newQueue().run(visitID: visitID)
        XCTAssertEqual(s?.phase, .uploaded)
        XCTAssertEqual(bucket.alreadyPuts.count, 4)
        XCTAssertEqual(bucket.storedPuts, [])
    }

    /// 412 on every file but the stored objects hold OTHER bytes: verify fails, the visit is never reported uploaded
    /// and the manifest is never sent.
    func test412WithDifferentBytesNeverFinalizes() async throws {
        let pkg = try makePackage(count: 2)
        for f in pkg.files { bucket.stored[f.path] = Data("other bytes".utf8) }
        try await newQueue().enqueue(pkg)
        let (s, _) = await runUntilUploaded(limit: 5)
        XCTAssertNotEqual(s?.phase, .uploaded)
        XCTAssertEqual(s?.lastError, .uploadChecksumMismatch)
        XCTAssertNil(bucket.storedManifest)
    }

    /// Verify says a file is missing right after its PUT said "stored": it is sent again, then all is well.
    func testVerifyMissingAfterStoredPutIsSentAgain() async throws {
        try await newQueue().enqueue(try makePackage(count: 3))
        bucket.verifyMissingOnce = ["photos/IMG_003.jpg"]
        var s = await newQueue().run(visitID: visitID)
        XCTAssertNotEqual(s?.phase, .uploaded)
        XCTAssertEqual(s?.lastError, .uploadFileMissing)
        // The fake still has the object, so the second PUT is a 412; verify then passes.
        clock.advance(60)
        s = await newQueue().run(visitID: visitID)
        XCTAssertEqual(s?.phase, .uploaded)
        XCTAssertEqual(bucket.alreadyPuts, ["photos/IMG_003.jpg"])
    }

    /// finalize answers MANIFEST_EXISTS because a DIFFERENT manifest is already stored (server message "a different
    /// manifest is already written", alert raised). The queue asks for status, sees "finalized" and reports the visit
    /// Uploaded (and later allows freeing the iPad's copy), though the stored package is not the one on this iPad.
    func testFixed_manifestExistsWithADifferentManifestIsNotReportedUploaded() async throws {
        try await newQueue().enqueue(try makePackage(count: 2))
        bucket.storedManifest = Data(#"{"format":"site-capture-package","visit_id":"V20261218-K7Q2M9XA","files":[]}"#.utf8)
        let s = await newQueue().run(visitID: visitID)
        XCTAssertNotEqual(s?.phase, .uploaded, "a different manifest is stored; this package did not land as sent")
    }

    // MARK: sessions and batching

    /// The session expires in the middle of a 120-file visit (second batch of URLs): the queue pauses with "Sign in to
    /// upload", resumes after sign-in, never sends a file twice, and keeps batches at 50.
    func testSessionExpiresMidBatchThenResumes() async throws {
        let q = newQueue()
        try await q.enqueue(try makePackage(count: 120))
        bucket.authExpiresOnURLCall = 2
        var s = await q.run(visitID: visitID)
        XCTAssertEqual(s?.phase, .needsSignIn)
        // Paused: runs do nothing until sign-in.
        let calls = bucket.calls
        clock.advance(3600)
        s = await q.run(visitID: visitID, ignoringBackoff: true)
        XCTAssertEqual(bucket.calls, calls)
        bucket.signedIn = true
        bucket.authExpiresOnURLCall = nil
        try await q.resumeAfterSignIn()
        s = await q.run(visitID: visitID)
        XCTAssertEqual(s?.phase, .uploaded)
        XCTAssertEqual(bucket.storedPuts.count, 120)
        XCTAssertEqual(Set(bucket.storedPuts).count, 120)
        XCTAssertTrue(bucket.urlBatches.allSatisfy { $0 <= 50 })
        XCTAssertTrue(bucket.verifyBatches.allSatisfy { $0 <= 50 })
    }

    func testMoreThan50FilesUseBatches() async throws {
        try await newQueue().enqueue(try makePackage(count: 120))
        let s = await newQueue().run(visitID: visitID)
        XCTAssertEqual(s?.phase, .uploaded)
        XCTAssertEqual(bucket.urlBatches, [50, 50, 20])
        XCTAssertEqual(bucket.verifyBatches, [50, 50, 20])
    }

    func testZeroByteFileUploads() async throws {
        let pkg = try makePackage(count: 3, sizes: [2: 0])
        XCTAssertEqual(pkg.files[1].bytes, 0)
        XCTAssertEqual(pkg.files[1].md5Base64, "1B2M2Y8AsgTpgAmY7PhCfg==")
        try await newQueue().enqueue(pkg)
        let s = await newQueue().run(visitID: visitID)
        XCTAssertEqual(s?.phase, .uploaded)
        XCTAssertEqual(bucket.stored["photos/IMG_002.jpg"], Data())
    }

    /// A file in the package folder changes on disk after assembly. The PUT carries the ORIGINAL MD5, so storage
    /// refuses the new bytes: nothing changes silently, the visit never completes, and the error says why.
    func testFileChangedAfterAssemblyIsRefusedNotSilentlyUploaded() async throws {
        let pkg = try makePackage(count: 3)
        try await newQueue().enqueue(pkg)
        try Data(repeating: 9, count: 700).write(to: pkg.fileURL("photos/IMG_002.jpg"))
        let (s, _) = await runUntilUploaded(limit: 4)
        XCTAssertNotEqual(s?.phase, .uploaded)
        // The local copy no longer matches the manifest: retrying can never work, so the visit stops (not forever).
        XCTAssertEqual(s?.phase, .blocked(.packageInvalid))
        XCTAssertNil(bucket.stored["photos/IMG_002.jpg"])
        XCTAssertNil(bucket.storedManifest)
    }

    // MARK: clock

    /// The iPad clock jumps BACK a day after a retry was scheduled (manual change, wrong NTP). The retry waits for the
    /// whole jump instead of at most the 30-minute cap (only a network change, which ignores backoff, gets it going).
    func testFixed_clockMovingBackwardsDoesNotDelayRetriesBeyondTheCap() async throws {
        try await newQueue().enqueue(try makePackage(count: 2))
        bucket.authExpiresOnURLCall = nil
        bucket.verifyMissingOnce = ["photos/IMG_001.jpg"]
        var s = await newQueue().run(visitID: visitID)
        XCTAssertEqual(s?.lastError, .uploadFileMissing)
        clock.advance(-86_400)            // the clock moves back one day
        clock.advance(31 * 60)            // then more than the 30-minute cap passes
        s = await newQueue().run(visitID: visitID)
        XCTAssertEqual(s?.phase, .uploaded, "retry still waiting for \(String(describing: s?.nextAttemptAt))")
    }
}
