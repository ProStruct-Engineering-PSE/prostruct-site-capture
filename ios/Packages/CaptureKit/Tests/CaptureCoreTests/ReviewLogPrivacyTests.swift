import CaptureModels
import Foundation
import XCTest
@testable import CaptureCore

// R-02 (review agent F): privacy sweep. A whole visit's life (capture, crash, recovery, orphan, refused seal, seal,
// assembly, upload with failures, MANIFEST_EXISTS, correction, free space) is run with one AppLog; then every byte the
// log wrote to disk is searched for GPS-like pairs, emails, the address, transcripts and names.

final class ReviewLogPrivacyTests: XCTestCase {
    var root: URL!
    override func setUp() { root = tempDir() }
    override func tearDown() { try? FileManager.default.removeItem(at: root) }

    static let gpsPair = try! NSRegularExpression(pattern: #"-?\d{1,3}\.\d{3,}\s*[, ]\s*-?\d{1,3}\.\d{3,}"#)
    static let email = try! NSRegularExpression(pattern: #"[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}"#)

    func rawLogText(_ dir: URL) throws -> String {
        try RealFileSystem().allFiles(under: dir).map { try String(contentsOf: dir.appendingPathComponent($0)) }.joined(separator: "\n")
    }

    func assertClean(_ text: String, file: StaticString = #filePath, line: UInt = #line) {
        let r = NSRange(text.startIndex..., in: text)
        XCTAssertNil(Self.gpsPair.firstMatch(in: text, range: r), "GPS-like pair in the app log", file: file, line: line)
        XCTAssertNil(Self.email.firstMatch(in: text, range: r), "email in the app log", file: file, line: line)
        for bad in ["Example Street", "Sampletown", "37.0001", "-122.0001", "two by eight", "Joists over the kitchen",
                    "Sample Engineer", "photos/IMG_001.jpg\u{0}"] {
            XCTAssertFalse(text.contains(bad), "'\(bad)' in the app log", file: file, line: line)
        }
    }

    func testWholeVisitLifeLeavesNoPrivateDataInTheAppLog() async throws {
        let logDir = root.appendingPathComponent("Logs")
        let clock = TestClock()
        let log = AppLog(directory: logDir, clock: clock)
        let fs = FaultyFileSystem()
        let store = VisitStore(root: root.appendingPathComponent("Visits"), fileSystem: fs, log: log)
        var d = try sampleDraft()
        d.notes[0].transcript = "Owner says call me, joists are two by eight"   // a transcript with words
        let s = try store.create(d)
        for p in try sampleBinaries() { try s.importFile(from: samplePackage.appendingPathComponent(p), to: p) }
        // A torn journal line, then recovery (store.journal_truncated, store.recovered_after_crash).
        fs.inject(.crashAfterBytes(30), onPathContaining: "journal.jsonl")
        XCTAssertThrowsError(try s.apply(.setArrival(gps: GPSFix(lat: 37.0001, lon: -122.0001, accuracyM: 5), nullReason: nil,
                                                     at: "2026-12-18T17:02:00Z")))
        let store2 = VisitStore(root: root.appendingPathComponent("Visits"), log: log)
        let s2 = try store2.open(visitID: s.visitID)
        // An orphan file (store.orphan_file logs its path).
        try s2.saveFile(Data("x".utf8), at: "photos/IMG_099.jpg")
        _ = try VisitStore(root: root.appendingPathComponent("Visits"), log: log).open(visitID: "V20261218-K7Q2M9XA")
        // A refused seal (package.invalid) then a good one.
        try s2.apply(.setItemProgress(itemID: "ARR-1", progress: ItemProgress()))
        XCTAssertThrowsError(try s2.apply(.seal(endedAt: "2026-12-18T18:01:00Z")))
        try s2.apply(.setItemProgress(itemID: "ARR-1", progress: d.progress["ARR-1"]!))
        let pkg = try PackageAssembler.sealAndAssemble(session: s2, endedAt: "2026-12-18T18:01:00Z",
                                                       timeZone: TimeZone(identifier: "UTC")!)
        // Upload with a lost verify, a session expiry, and a different manifest already stored.
        let bucket = StrictBucket(clock: clock)
        let queue = UploadQueue(visitsRoot: store2.root, transport: bucket, clock: clock, random: MidRandom(), log: log)
        try await queue.enqueue(pkg)
        bucket.authExpiresOnURLCall = 1
        _ = await queue.run(visitID: pkg.visitID)
        bucket.signedIn = true; bucket.authExpiresOnURLCall = nil
        try await queue.resumeAfterSignIn()
        bucket.verifyMissingOnce = ["photos/IMG_001.jpg"]
        _ = await queue.run(visitID: pkg.visitID)
        clock.advance(3600)
        bucket.storedManifest = Data("{}".utf8)
        _ = await queue.run(visitID: pkg.visitID)
        // A correction, and freeing the space.
        _ = try startCorrection(from: s2, newVisitID: "V20261222-P3R8T2WC", in: store2)
        XCTAssertGreaterThan(log.pendingEntries().count, 10)
        assertClean(try rawLogText(logDir))
    }

    /// The app scrubber masks "37.0001, -122.0001" but not the same pair written with a space only, a common way
    /// coordinates are printed (e.g. "37.77493 -122.41942" from a description of a CLLocation).
    func testFixed_scrubberMasksSpaceSeparatedCoordinatePairs() {
        let out = LogScrubber.scrub("fix at 37.77493 -122.41942 (5 m)")
        XCTAssertFalse(out.contains("37.77493"), out)
    }

    func testScrubberDropsSensitiveNamesAndMasksText() {
        let f = LogScrubber.scrub(fields: [
            "home_address": .string("100 Example Street"), "gps_fix": .string("x"), "Latitude": .number(37.0001),
            "idToken": .string("abc"), "note": .string("at 100 Example Street, 37.0001, -122.0001, a@b.example, 415-555-0134"),
            "code": .string("482913"), "path": .string("photos/IMG_001.jpg"),
        ])
        XCTAssertNil(f["home_address"]); XCTAssertNil(f["gps_fix"]); XCTAssertNil(f["Latitude"]); XCTAssertNil(f["idToken"])
        XCTAssertNil(f["code"], "a sign-in code under `code` is dropped")
        let note = f["note"]?.stringValue ?? ""
        assertClean(note)
        XCTAssertFalse(note.contains("415-555"), note)
        XCTAssertEqual(f["path"], .string("photos/IMG_001.jpg"))
    }
}
