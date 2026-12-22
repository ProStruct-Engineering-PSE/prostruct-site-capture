import CaptureModels
import Foundation
import XCTest
@testable import CaptureCore

/// Fixes for the review findings (lead). Each test pins one fix.
final class ReviewFixTests: XCTestCase {
    var root: URL!
    override func setUp() { root = tempDir() }
    override func tearDown() { try? FileManager.default.removeItem(at: root) }

    /// Finding 1: a journal line written by a newer app (valid checksum, unknown change) must not truncate the journal.
    func testFutureChangeLineRefusesToOpenAndKeepsEveryLine() throws {
        let s = try VisitStore(root: root).create(try emptySampleDraft())
        let changes = sampleChanges(try sampleDraft())
        for c in changes.prefix(3) { try s.apply(c) }
        let url = s.visitFolder.appendingPathComponent("journal.jsonl")
        // Append a line from "the future" (unknown case) with a correct checksum, then a normal later line.
        let future = Data(#"{"seq":4,"change":{"setDroneSurvey":{"_0":{}}}}"#.utf8)
        var bytes = try Data(contentsOf: url)
        bytes.append(future); bytes.append(0x09)
        bytes.append(contentsOf: Array(Digest.hex(SHA256Hasher.hash(future)).utf8)); bytes.append(0x0A)
        try bytes.write(to: url)
        let before = try Data(contentsOf: url)

        XCTAssertThrowsError(try VisitStore(root: root).open(visitID: s.visitID)) {
            XCTAssertEqual($0 as? StoreError, .newerAppVersion(s.visitID))
            XCTAssertEqual(($0 as? StoreError)?.code, .visitNewerApp)
        }
        XCTAssertEqual(try Data(contentsOf: url), before, "nothing cut from the journal")
    }

    /// Finding 2: a reason shorter than 3 characters is not a reason (schema minLength 3).
    func testShortNullReasonIsRejectedLikeTheValidator() throws {
        let d = try sampleDraft()
        var j = d.structure.members[0]
        j.evidence.nullReasons["species_grade"] = "ab"
        XCTAssertEqual(j.evidenceProblems(), ["J-1: the reason for 'species_grade' is too short (at least 3 characters)"])
        j.evidence.nullReasons["species_grade"] = "   "
        XCTAssertFalse(j.evidenceProblems().isEmpty)
        var d2 = d
        d2.arrivalGPS = nil; d2.arrivalGPSNullReason = "no"
        XCTAssertTrue(PackageChecker.check(draft: d2, fileExists: { _ in true }).contains("manifest: gps is null without a reason"))
    }

    /// Finding 4: a sealed visit already linked can't be moved to another project.
    func testSealedLinkedVisitCannotBeRelinked() throws {
        var d = try sampleDraft(state: true)
        XCTAssertThrowsError(try VisitChange.linkProject(projectNumber: "0000000009").apply(to: &d))
        XCTAssertEqual(d.project.projectNumber, "0000000001")
    }

    /// Finding 5: once assembled, a package whose files changed on disk is never rebuilt silently.
    func testChangedPackageIsNotRebuilt() throws {
        let store = VisitStore(root: root)
        let s = try store.create(try sampleDraft())
        for path in try sampleBinaries() { try s.importFile(from: samplePackage.appendingPathComponent(path), to: path) }
        let pkg = try PackageAssembler.sealAndAssemble(session: s, endedAt: "2026-12-18T18:01:00Z",
                                                       timeZone: TimeZone(identifier: "UTC")!)
        try Data("changed".utf8).write(to: pkg.fileURL("photos/IMG_001.jpg"))
        XCTAssertThrowsError(try PackageAssembler.assemble(session: s)) {
            XCTAssertEqual($0 as? AssembleError, .packageChanged(s.visitID))
        }
        XCTAssertEqual(try Data(contentsOf: pkg.fileURL("photos/IMG_001.jpg")), Data("changed".utf8),
                       "left as found for Talha to look at, not overwritten")
    }

    /// Findings 6 and 7: a correction of a correction keeps the first origin; freed files block a correction.
    func testCorrectionOfCorrectionKeepsFirstOriginAndFreedFilesBlock() throws {
        let store = VisitStore(root: root)
        let s = try store.create(try sampleDraft())
        for path in try sampleBinaries() { try s.importFile(from: samplePackage.appendingPathComponent(path), to: path) }
        try s.apply(.seal(endedAt: "2026-12-18T18:01:00Z"))
        // A fixed start, so the fixed seal time below is never before it (the default start is the real clock).
        let c1 = try startCorrection(from: s, newVisitID: "V20261222-P3R8T2WC", in: store, startedAt: "2026-12-22T16:00:00Z")
        try c1.apply(.setArrival(gps: c1.draft.arrivalGPS ?? GPSFix(lat: 37, lon: -122, accuracyM: 5), nullReason: nil,
                                 at: "2026-12-22T16:02:00Z"))
        try c1.apply(.seal(endedAt: "2026-12-22T16:20:00Z"))
        let c2 = try startCorrection(from: c1, newVisitID: "V20261230-A1B2C3D4", in: store)
        XCTAssertEqual(c2.draft.structure.members[0].evidence.carriedFromVisit, s.visitID, "first origin kept")
        XCTAssertEqual(c2.draft.replaces, c1.visitID)

        try FileManager.default.removeItem(at: c1.visitFolder.appendingPathComponent("files/photos"))
        XCTAssertThrowsError(try startCorrection(from: c1, newVisitID: "V20261231-A1B2C3D4", in: store)) {
            guard case .originalFilesFreed? = $0 as? CorrectionError else { return XCTFail("\($0)") }
        }
    }
}
