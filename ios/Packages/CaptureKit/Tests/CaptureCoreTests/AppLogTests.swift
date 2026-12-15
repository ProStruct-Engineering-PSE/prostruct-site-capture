import CaptureModels
import Foundation
import XCTest
@testable import CaptureCore

final class AppLogTests: XCTestCase {
    var dir: URL!
    override func setUp() { dir = tempDir() }
    override func tearDown() { try? FileManager.default.removeItem(at: dir) }

    /// Every byte the log wrote to disk, as text.
    func rawDisk() throws -> String {
        try RealFileSystem().allFiles(under: dir).map { try String(contentsOf: dir.appendingPathComponent($0)) }.joined()
    }

    func testScrubberDropsDeniedFieldsAtAnyDepth() {
        let fields: [String: JSONValue] = [
            "gps": .object(["lat": .number(37.0001), "lon": .number(-122.0001)]),
            "address": .string("100 Example Street"),
            "transcript": .string("Joists are two by eight"),
            "token": .string("abc"), "access_token": .string("abc"), "refresh_token": .string("abc"),
            "email": .string("x"), "phone": .string("x"), "name": .string("Pat"), "code": .string("123456"),
            "street_address": .string("x"), "client_name": .string("x"), "homeAddress": .string("x"),
            "idToken": .string("x"), "device_lat": .number(1), "position_lon": .number(2),
            "nested": .object(["deeper": .array([.object(["latitude": .number(37), "keep": .string("ok"),
                                                         "authorization": .string("Bearer x")])])]),
            "files": .number(3), "path": .string("photos/IMG_001.jpg"),
        ]
        let out = LogScrubber.scrub(fields: fields)
        XCTAssertEqual(Set(out.keys), ["nested", "files", "path"])
        XCTAssertEqual(out["nested"], .object(["deeper": .array([.object(["keep": .string("ok")])])]))
        // `code` survives only as a contract error code.
        XCTAssertEqual(LogScrubber.scrub(fields: ["code": .string("UPLOAD_NETWORK")])["code"], .string("UPLOAD_NETWORK"))
        for f in LogPolicy.neverLogFields { XCTAssertTrue(LogScrubber.isDenied(f), f) }
    }

    func testScrubberMasksSensitivePatternsInText() {
        XCTAssertEqual(LogScrubber.scrub("mail pat.owner@example.com now"), "mail [email] now")
        XCTAssertEqual(LogScrubber.scrub("call (415) 555-0123"), "call [phone]")
        XCTAssertEqual(LogScrubber.scrub("call +1 415.555.0123 ok"), "call [phone] ok")
        XCTAssertEqual(LogScrubber.scrub("at 37.0001, -122.0001"), "at [gps]")
        XCTAssertEqual(LogScrubber.scrub("house at 100 Example Street, Sampletown"), "house at [address], Sampletown")
        XCTAssertEqual(LogScrubber.scrub("1234 N Main St."), "[address]")
        XCTAssertEqual(LogScrubber.scrub("Authorization: Bearer abc.def-ghi"), "Authorization: [token]")
        XCTAssertEqual(LogScrubber.scrub("jwt eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxIn0.sig_x"), "jwt [token]")
        XCTAssertEqual(LogScrubber.scrub("file photos/IMG_001.jpg, 12 files, 3.5 s"), "file photos/IMG_001.jpg, 12 files, 3.5 s")
        XCTAssertTrue(LogScrubber.scrub(String(repeating: "x", count: 10_000)).hasSuffix("...[cut]"))
    }

    func testNothingSensitiveIsEverWrittenToDisk() throws {
        let log = AppLog(directory: dir)
        log.log(.appCrashReport, level: .error, visitID: "V20261218-K7Q2M9XA", projectNumber: "0000000001",
                fields: ["stack": .string("crash near 100 Example Street, owner pat@example.com, 415-555-0123"),
                         "gps": .object(["lat": .number(37.1234), "lon": .number(-122.5678)]),
                         "transcript": .string("SECRET-TRANSCRIPT"), "refresh_token": .string("SECRET-TOKEN"),
                         "detail": .string("at 37.1234, -122.5678 bearer SECRET-BEARER")])
        // IDs that are not a visit ID / project number (e.g. an address passed by mistake) are dropped.
        log.log(.visitStarted, visitID: "100 Example Street", projectNumber: "Pat Client")
        let disk = try rawDisk()
        for secret in ["Example Street", "pat@example.com", "555-0123", "37.1234", "122.5678", "SECRET-TRANSCRIPT",
                       "SECRET-TOKEN", "SECRET-BEARER", "Pat Client"] {
            XCTAssertFalse(disk.contains(secret), secret)
        }
        XCTAssertTrue(disk.contains("V20261218-K7Q2M9XA"))
        let second = log.pendingEntries()[1]
        XCTAssertNil(second.visitID)
        XCTAssertNil(second.projectNumber)
    }

    func testEntryShapeMatchesTheContract() throws {
        let log = AppLog(directory: dir, clock: TestClock())
        log.log(.uploadFileFailed, level: .warn, visitID: "V20261218-K7Q2M9XA", projectNumber: "0000000001",
                code: .uploadChecksumMismatch, fields: ["attempts": .number(2)])
        let e = try XCTUnwrap(log.pendingEntries().first)
        let o = try JSONSerialization.jsonObject(with: JSONEncoder().encode(e)) as! [String: Any]
        XCTAssertEqual(Set(o.keys), ["ts", "level", "event", "visit_id", "project_number", "code", "fields"])
        XCTAssertEqual(o["event"] as? String, "upload.file_failed")
        XCTAssertEqual(o["code"] as? String, "UPLOAD_CHECKSUM_MISMATCH")
        XCTAssertEqual(o["ts"] as? String, "2026-12-18T19:00:00Z")
        XCTAssertEqual(o["level"] as? String, "warn")
    }

    func testDebugIsDroppedAtInfoLevel() {
        let log = AppLog(directory: dir)
        log.log(.uploadFileStarted, level: .debug)
        log.log(.uploadFileDone)
        XCTAssertEqual(events(log), [.uploadFileDone])
        let debug = AppLog(directory: tempDir(), minimumLevel: .debug)
        debug.log(.uploadFileStarted, level: .debug)
        XCTAssertEqual(events(debug), [.uploadFileStarted])
    }

    func testRingBufferDropsOldestAndCountsDrops() throws {
        let log = AppLog(directory: dir, maxBytes: 8_000)
        for i in 0..<300 { log.log(.captureFormSaved, fields: ["n": .number(Double(i))]) }
        let total = try RealFileSystem().allFiles(under: dir).filter { $0.hasPrefix("seg-") }
            .reduce(Int64(0)) { $0 + (try RealFileSystem().size(dir.appendingPathComponent($1))) }
        XCTAssertLessThanOrEqual(total, 8_000)
        let left = log.pendingEntries()
        XCTAssertEqual(Int64(left.count) + log.droppedCount, 300, "every entry is either kept or counted as dropped")
        XCTAssertGreaterThan(log.droppedCount, 0)
        XCTAssertEqual(left.last?.fields["n"], .number(299), "newest kept")
        XCTAssertEqual(AppLog(directory: dir, maxBytes: 8_000).droppedCount, log.droppedCount, "drop count survives restart")
    }

    final class Sender: LogSender, @unchecked Sendable {
        var fail = false
        var batches: [[LogEntry]] = []
        func postLogs(_ entries: [LogEntry]) async throws {
            if fail { throw ServerError(code: .uploadNetwork) }
            batches.append(entries)
        }
    }

    func testBatchesAreDeletedOnlyAfterTheServerAccepts() async throws {
        let log = AppLog(directory: dir)
        for i in 0..<12 { log.log(.captureFormSaved, fields: ["n": .number(Double(i))]) }
        let sender = Sender()
        sender.fail = true
        do { try await log.flush(to: sender, batchSize: 5); XCTFail("should throw") } catch {}
        XCTAssertEqual(log.pendingEntries().count, 12, "nothing deleted when the send failed")
        sender.fail = false
        let sent = try await log.flush(to: sender, batchSize: 5)
        XCTAssertEqual(sent, 12)
        XCTAssertEqual(sender.batches.map(\.count), [5, 5, 2])
        XCTAssertEqual(log.pendingEntries().count, 0)
        XCTAssertEqual(AppLog(directory: dir).pendingEntries().count, 0, "acknowledged entries stay gone after restart")
        log.log(.captureFormSaved)
        XCTAssertEqual(AppLog(directory: dir).pendingEntries().count, 1)
    }

    func testLoggingNeverThrowsWhenTheDiskFails() {
        let fs = FaultyFileSystem()
        let log = AppLog(directory: dir, fileSystem: fs)
        fs.inject(.diskFull(afterBytes: 0))
        log.log(.captureFormSaved)
        XCTAssertNotNil(log.lastWriteError)
    }
}
