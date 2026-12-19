import CaptureModels
import Foundation
import XCTest
@testable import CaptureCore

final class PackageAssemblerTests: XCTestCase {
    var root: URL!
    let utc = TimeZone(identifier: "UTC")!
    override func setUp() { root = tempDir() }
    override func tearDown() { try? FileManager.default.removeItem(at: root) }

    /// The sample visit, rebuilt in a store (draft + its binary files), not sealed yet.
    func sampleSession(_ store: VisitStore) throws -> VisitSession {
        let s = try store.create(try sampleDraft())
        for path in try sampleBinaries() { try s.importFile(from: samplePackage.appendingPathComponent(path), to: path) }
        return s
    }

    func endedAt() throws -> String {
        try JSONDecoder().decode(Manifest.self, from: Data(contentsOf: samplePackage.appendingPathComponent("manifest.json"))).endedAt
    }

    func testRebuiltSampleAssemblesAndPassesThePythonValidator() throws {
        let log = AppLog(directory: root.appendingPathComponent("Logs"))
        let store = VisitStore(root: root.appendingPathComponent("Visits"), log: log)
        let s = try sampleSession(store)
        let pkg = try PackageAssembler.sealAndAssemble(session: s, endedAt: try endedAt(), timeZone: utc)
        XCTAssertEqual(pkg.directory.lastPathComponent, s.visitID)
        let (code, out) = try runValidator(pkg.directory)
        XCTAssertEqual(code, 0, out)
        XCTAssertTrue(events(log).contains(.packageAssembled))

        // Same files as the sample package, same JSON values.
        let sampleFiles = try RealFileSystem().allFiles(under: samplePackage)
        XCTAssertEqual(try RealFileSystem().allFiles(under: pkg.directory), sampleFiles)
        for name in ["floorplan.json", "structure.json", "site.json", "measurements.json", "checklist.json", "site_answers.json",
                     "framing_plan.json"] {
            let a = try JSONDecoder().decode(JSONValue.self, from: Data(contentsOf: samplePackage.appendingPathComponent(name)))
            let b = try JSONDecoder().decode(JSONValue.self, from: Data(contentsOf: pkg.fileURL(name)))
            XCTAssertEqual(a, b, name)
        }
        XCTAssertEqual(pkg.manifest.checklistSummary, .init(requiredTotal: 38, requiredDone: 35, requiredClosedWithReason: 3,
                                                            optionalTotal: 5, optionalDone: 4))
    }

    func testManifestHasSHA256AndUploadListHasMD5ForEveryFileButItself() throws {
        let s = try sampleSession(VisitStore(root: root))
        let pkg = try PackageAssembler.sealAndAssemble(session: s, endedAt: try endedAt(), timeZone: utc)
        XCTAssertFalse(pkg.manifest.files.contains { $0.path == "manifest.json" })
        XCTAssertFalse(pkg.files.contains { $0.path == "manifest.json" })
        XCTAssertEqual(pkg.files.map(\.path), pkg.manifest.files.map(\.path))
        for f in pkg.files {
            let data = try Data(contentsOf: pkg.fileURL(f.path))
            XCTAssertEqual(f.sha256, Digest.hex(SHA256Hasher.hash(data)))
            XCTAssertEqual(f.md5Base64, Digest.base64(MD5Hasher.hash(data)))
            XCTAssertEqual(f.bytes, Int64(data.count))
        }
        XCTAssertEqual(pkg.manifest.gps, GPSFix(lat: 37.0001, lon: -122.0001, accuracyM: 6.0))
    }

    /// Phase 1 "done when": a visit written change by change, crashed mid-write, recovered, finished and sealed
    /// produces a package the validator accepts.
    func testVisitWrittenCrashedAndRecoveredProducesAValidPackage() throws {
        let fs = FaultyFileSystem()
        let visits = root.appendingPathComponent("Visits")
        let s = try VisitStore(root: visits, fileSystem: fs).create(try emptySampleDraft())
        let changes = sampleChanges(try sampleDraft())
        XCTAssertGreaterThan(changes.count, 100, "long enough to cross two snapshots")
        let binaries = try sampleBinaries()
        for p in binaries { try s.importFile(from: samplePackage.appendingPathComponent(p), to: p) }
        let crashAt = 77
        for c in changes.prefix(crashAt) { try s.apply(c) }
        fs.inject(.crashAfterBytes(33), onPathContaining: "journal.jsonl")
        XCTAssertThrowsError(try s.apply(changes[crashAt]))

        let log = AppLog(directory: root.appendingPathComponent("Logs"))
        let store2 = VisitStore(root: visits, log: log)
        let r = try store2.open(visitID: s.visitID)
        XCTAssertEqual(r.lastSeq, crashAt)
        XCTAssertGreaterThan(r.recovery.truncatedBytes, 0)
        XCTAssertTrue(events(log).contains(.storeRecoveredAfterCrash))
        // The engineer redoes the last capture and finishes.
        for c in changes[crashAt...] { try r.apply(c) }
        let pkg = try PackageAssembler.sealAndAssemble(session: r, endedAt: try endedAt(), timeZone: utc)
        let (code, out) = try runValidator(pkg.directory)
        XCTAssertEqual(code, 0, out)
    }

    func testAssembleIsIdempotentAndNeedsASealedVisit() throws {
        let s = try sampleSession(VisitStore(root: root))
        XCTAssertThrowsError(try PackageAssembler.assemble(session: s)) { XCTAssertEqual($0 as? AssembleError, .notSealed) }
        let a = try PackageAssembler.sealAndAssemble(session: s, endedAt: try endedAt(), timeZone: utc)
        let b = try PackageAssembler.assemble(session: s, timeZone: utc)
        XCTAssertEqual(a.manifest, b.manifest)
        XCTAssertEqual(a.files, b.files)
        XCTAssertEqual(a.directory.path, b.directory.path)
        // After a restart the existing package is re-read, not rebuilt.
        let again = try VisitStore(root: root).open(visitID: s.visitID)
        let c = try PackageAssembler.assemble(session: again, timeZone: utc)
        XCTAssertEqual(c.manifest, a.manifest)
        XCTAssertEqual(c.files, a.files)
    }

    func testNoQuestionsStillWritesSiteAnswersWithNullSetAndNoAnswers() throws {
        var d = try sampleDraft()
        d.questions = nil
        let store = VisitStore(root: root)
        let s = try store.create(d)
        for p in try sampleBinaries() { try s.importFile(from: samplePackage.appendingPathComponent(p), to: p) }
        let pkg = try PackageAssembler.sealAndAssemble(session: s, endedAt: try endedAt(), timeZone: utc)
        let sa = try JSONSerialization.jsonObject(with: Data(contentsOf: pkg.fileURL("site_answers.json"))) as! [String: Any]
        XCTAssertTrue(sa["question_set_id"] is NSNull)
        XCTAssertEqual((sa["answers"] as? [Any])?.count, 0)
        let cl = try JSONSerialization.jsonObject(with: Data(contentsOf: pkg.fileURL("checklist.json"))) as! [String: Any]
        XCTAssertTrue(cl["question_set_id"] is NSNull)
        let (code, out) = try runValidator(pkg.directory, questions: nil)
        XCTAssertEqual(code, 0, out)
    }

    func testItemsWithoutProgressAreNotDone() throws {
        var d = try sampleDraft()
        d.progress["ARR-1"] = nil
        let items = PackageAssembler.checklistFile(d).items
        XCTAssertEqual(items.first { $0.id == "ARR-1" }?.status, .notDone)
        XCTAssertTrue(PackageChecker.check(draft: d, fileExists: { _ in true })
            .contains("checklist ARR-1: required item not done and no reason"))
    }

    // MARK: checker rules (each mirrors a validator rule)

    func problems(_ edit: (inout VisitDraft) -> Void) throws -> [String] {
        var d = try sampleDraft()
        edit(&d)
        return PackageChecker.check(draft: d, fileExists: { _ in true })
    }

    func testCheckerPassesTheSample() throws {
        XCTAssertEqual(try problems { _ in }, [])
    }

    func testCheckerCatchesBrokenPackages() throws {
        XCTAssertTrue(try problems { $0.structure.members[0].evidence.nullReasons = [:] }
            .contains { $0.contains("null without a reason") })
        XCTAssertTrue(try problems { $0.floorplan.walls[0].values.thicknessIn = 99 }
            .contains { $0.contains("thickness_in differs from its type") })
        XCTAssertTrue(try problems { $0.floorplan.walls[0].values.wallTypeID = "WT-9" }
            .contains { $0.contains("wall type 'WT-9' does not exist") })
        XCTAssertTrue(try problems { $0.floorplan.buildings[0].values.tapeCheckIDs = ["M-1"] }
            .contains { $0.contains("at least 2 overall tape checks") })
        XCTAssertTrue(try problems { d in
            let i = d.floorplan.walls.firstIndex { $0.values.status == .toBeRemoved }!
            d.floorplan.walls[i].values.removalSource = nil
        }.contains { $0.contains("needs removal_source") })
        XCTAssertTrue(try problems { $0.floorplan.openings[0].values.wallID = "W-99" }
            .contains { $0.contains("wall 'W-99' does not exist") })
        XCTAssertTrue(try problems { $0.structure.members[0].evidence.photos.append("IMG_999") }
            .contains { $0.contains("photo 'IMG_999' is not in this visit") })
        XCTAssertTrue(try problems { $0.notes[0].transcript = "Call the owner on 415-555-0123" }
            .contains { $0.contains("looks like a phone number") })
        XCTAssertTrue(try problems { $0.structure.members[0].evidence.note = "ask owner@example.com" }
            .contains { $0.contains("looks like an email address") })
        XCTAssertTrue(try problems { $0.answers[0].question += "?" }
            .contains { $0.contains("question text must be returned exactly") })
        XCTAssertTrue(try problems { $0.answers.removeFirst() }
            .contains { $0.contains("site-visit question not answered") })
        XCTAssertTrue(try problems { d in
            let i = d.answers.firstIndex { $0.answer?["width_in"] != nil }!
            d.answers[i].answer?["width_in"] = .number(1.75)
        }.contains { $0.contains("'width_in' differs from element") })
        XCTAssertTrue(try problems { $0.progress["ARR-1"] = ItemProgress(status: .closedWithReason, reason: " ") }
            .contains { $0.contains("closed_with_reason without a reason") })
        XCTAssertTrue(try problems { $0.arrivalGPS = nil; $0.arrivalGPSNullReason = nil }
            .contains { $0.contains("gps is null without a reason") })
        // Not linked is fine for SEALING (linked later); the package build refuses it instead (AssembleError.notLinked).
        XCTAssertFalse(try problems { $0.project.projectNumber = nil }.contains { $0.contains("not linked") })
        XCTAssertTrue(try problems { $0.photos[0].gps = nil }.contains { $0.contains("'gps' is null without a reason") })
        var d = try sampleDraft()
        XCTAssertTrue(PackageChecker.check(draft: d, fileExists: { !$0.hasPrefix("photos/IMG_001") })
            .contains { $0.contains("image 'photos/IMG_001.jpg' is missing") })
        d.replaces = d.visitID
        XCTAssertTrue(PackageChecker.check(draft: d, fileExists: { _ in true }).contains("replaces cannot name its own visit"))
    }

    func testSealingRefusesAFailingPackage() throws {
        var d = try sampleDraft()
        d.notes[0].transcript = "Reach me at site.person@example.com"
        let s = try VisitStore(root: root).create(d)
        for p in try sampleBinaries() { try s.importFile(from: samplePackage.appendingPathComponent(p), to: p) }
        XCTAssertThrowsError(try PackageAssembler.sealAndAssemble(session: s, endedAt: try endedAt())) {
            XCTAssertTrue(($0 as? SealRefused)?.problems.contains { $0.contains("email") } ?? false)
        }
        XCTAssertEqual(s.draft.state, .inProgress)
        XCTAssertFalse(FileManager.default.fileExists(atPath: s.visitFolder.appendingPathComponent("package").path))
    }

    // MARK: corrections

    func testCorrectionCopiesEverythingAndCarriesWhoAndWhen() throws {
        let log = AppLog(directory: root.appendingPathComponent("Logs"))
        let store = VisitStore(root: root.appendingPathComponent("Visits"), log: log)
        let old = try sampleSession(store)
        try old.apply(.seal(endedAt: try endedAt()))
        let newID = "V20261222-P3R8T2WC"
        let c = try startCorrection(from: old, newVisitID: newID, in: store, startedAt: "2026-12-22T16:02:00Z")
        let d = c.draft
        XCTAssertEqual(d.replaces, old.visitID)
        XCTAssertEqual(d.state, .inProgress)
        XCTAssertEqual(d.floorplan.visitID, newID)
        XCTAssertEqual(d.structure.members.count, old.draft.structure.members.count)
        for m in d.structure.members {
            XCTAssertEqual(m.evidence.carriedFromVisit, old.visitID)
            let orig = old.draft.structure.members.first { $0.id == m.id }!
            XCTAssertEqual(m.evidence.recordedAt, orig.evidence.recordedAt)
            XCTAssertEqual(m.evidence.recordedBy, orig.evidence.recordedBy)
        }
        XCTAssertTrue(d.photos.allSatisfy { $0.carriedFromVisit == old.visitID })
        XCTAssertTrue(d.notes.allSatisfy { $0.carriedFromVisit == old.visitID })
        XCTAssertTrue(d.answers.allSatisfy { $0.carriedFromVisit == old.visitID })
        XCTAssertEqual(d.progress, old.draft.progress)
        XCTAssertTrue(c.orphanFiles.isEmpty)
        for p in try sampleBinaries() { XCTAssertTrue(c.hasFile(p), p) }
        XCTAssertTrue(events(log).contains(.visitCorrectionStarted))
        XCTAssertEqual(try store.inProgressCorrections(of: old.visitID), [newID])

        // The engineer re-measures one joist: it loses carried_from_visit and gets new who/when.
        let edited = d.structure.members[0].editedNow(by: "ENG-0008", at: "2026-12-22T16:10:00Z")
        XCTAssertNil(edited.evidence.carriedFromVisit)
        XCTAssertEqual(edited.evidence.recordedBy, "ENG-0008")
        try c.apply(.upsertMember(edited))
        try c.apply(.setArrival(gps: GPSFix(lat: 37.0001, lon: -122.0001, accuracyM: 5), nullReason: nil, at: "2026-12-22T16:02:00Z"))
        // Same value, two places: the answer that names the joist must change with it (same record, same edit).
        let pkg = try PackageAssembler.sealAndAssemble(session: c, endedAt: "2026-12-22T16:20:00Z", timeZone: utc)
        XCTAssertEqual(pkg.manifest.replaces, old.visitID)
        let (code, out) = try runValidator(pkg.directory)
        XCTAssertEqual(code, 0, out)
        let structure = try JSONDecoder().decode(StructureFile.self, from: Data(contentsOf: pkg.fileURL("structure.json")))
        XCTAssertNil(structure.members[0].evidence.carriedFromVisit)
        XCTAssertEqual(structure.members[1].evidence.carriedFromVisit, old.visitID)
    }

    func testCorrectionNeedsASealedOriginal() throws {
        let store = VisitStore(root: root)
        let old = try store.create(try emptySampleDraft())
        XCTAssertThrowsError(try startCorrection(from: old, newVisitID: "V20261222-P3R8T2WC", in: store)) {
            XCTAssertEqual($0 as? CorrectionError, .originalNotSealed)
        }
    }

    func testAnswerEditHelper() throws {
        let a = try sampleDraft().answers[0]
        var carried = a
        carried.carriedFromVisit = "V20261218-K7Q2M9XA"
        let e = carried.editedNow(by: "ENG-0008", at: "2026-12-22T16:11:00Z")
        XCTAssertNil(e.carriedFromVisit)
        XCTAssertEqual(e.answeredBy, "ENG-0008")
        XCTAssertEqual(e.answeredAt, "2026-12-22T16:11:00Z")
    }
}

/// Framing on the plan (round 3, Part D1): the optional package file, corrections and the checks before sealing.
final class FramingPlanPackageTests: XCTestCase {
    var root: URL!
    let utc = TimeZone(identifier: "UTC")!
    override func setUp() { root = tempDir() }
    override func tearDown() { try? FileManager.default.removeItem(at: root) }

    func session(_ edit: (inout VisitDraft) -> Void = { _ in }) throws -> VisitSession {
        var d = try sampleDraft()
        edit(&d)
        let s = try VisitStore(root: root).create(d)
        for path in try sampleBinaries() { try s.importFile(from: samplePackage.appendingPathComponent(path), to: path) }
        return s
    }

    func testFramingFileIsWrittenListedAndValid() throws {
        let s = try session()
        let pkg = try PackageAssembler.sealAndAssemble(session: s, endedAt: "2026-12-18T18:01:00Z", timeZone: utc)
        let entry = try XCTUnwrap(pkg.manifest.files.first { $0.path == "framing_plan.json" })
        XCTAssertEqual(entry.contentType, "application/json")
        let file = try JSONDecoder().decode(FramingPlanFile.self, from: Data(contentsOf: pkg.fileURL("framing_plan.json")))
        XCTAssertEqual(file.runs.map(\.id), ["FP-1", "FP-2", "FP-3", "FP-4", "FP-5", "FP-6"])
        XCTAssertEqual(file.visitID, s.visitID); XCTAssertEqual(file.projectNumber, "0000000001")
        let (code, out) = try runValidator(pkg.directory)
        XCTAssertEqual(code, 0, out)
    }

    func testNothingPlacedWritesNoFile() throws {
        let s = try session { $0.framingRuns = nil }
        let pkg = try PackageAssembler.sealAndAssemble(session: s, endedAt: "2026-12-18T18:01:00Z", timeZone: utc)
        XCTAssertFalse(pkg.manifest.files.contains { $0.path == "framing_plan.json" }, "exactly like a package from before the file existed")
        XCTAssertFalse(FileManager.default.fileExists(atPath: pkg.fileURL("framing_plan.json").path))
        let (code, out) = try runValidator(pkg.directory)
        XCTAssertEqual(code, 0, out)
    }

    func testRunsSurviveACrashBecauseTheyAreJournaled() throws {
        let store = VisitStore(root: root)
        let s = try store.create(try emptySampleDraft())
        let full = try sampleDraft()
        for c in sampleChanges(full) { try s.apply(c) }
        for r in full.runs { try s.apply(.upsertFramingRun(r)) }
        try s.apply(.removeFramingRun(id: "FP-4"))
        // A new store reads the journal back, as after a crash.
        let again = try VisitStore(root: root).open(visitID: s.visitID)
        XCTAssertEqual(again.draft.runs.map(\.id), ["FP-1", "FP-2", "FP-3", "FP-5", "FP-6"])
        XCTAssertEqual(again.draft.runs, full.runs.filter { $0.id != "FP-4" })
    }

    func testBrokenFramingStopsSealingWithTheValidatorsWords() throws {
        let s = try session { d in d.framingRuns![5].evidence.nullReasons = [:] }
        XCTAssertThrowsError(try PackageAssembler.sealAndAssemble(session: s, endedAt: "2026-12-18T18:01:00Z", timeZone: utc)) { e in
            XCTAssertEqual((e as? SealRefused)?.problems, ["framing run FP-6: 'points' is null without a reason"], "\(e)")
        }
    }

    func testNoEmailOrPhoneInARunNote() throws {
        let d = try { () -> VisitDraft in var d = try sampleDraft(); d.framingRuns![0].evidence.note = "call 555-123-4567"; return d }()
        XCTAssertTrue(PackageChecker.check(draft: d, fileExists: { _ in true }).contains { $0.contains("framing_plan.json") && $0.contains("phone") })
    }

    func testCorrectionCarriesTheRunsWithTheirOrigin() throws {
        let store = VisitStore(root: root)
        let old = try store.create(try sampleDraft())
        for path in try sampleBinaries() { try old.importFile(from: samplePackage.appendingPathComponent(path), to: path) }
        _ = try PackageAssembler.sealAndAssemble(session: old, endedAt: "2026-12-18T18:01:00Z", timeZone: utc)
        let new = try startCorrection(from: old, newVisitID: "V20261222-P3R8T2WC", in: store, startedAt: "2026-12-22T16:02:00Z")
        XCTAssertEqual(new.draft.runs.map(\.id), old.draft.runs.map(\.id))
        XCTAssertEqual(Set(new.draft.runs.map(\.evidence.carriedFromVisit)), [old.visitID])
        XCTAssertEqual(new.draft.runs.map(\.evidence.recordedAt), old.draft.runs.map(\.evidence.recordedAt), "who and when are kept")
        XCTAssertEqual(new.draft.runs.map(\.values), old.draft.runs.map(\.values))
        XCTAssertEqual(FramingRules.problems(new.draft), [])
        // The same content as the hand-made correction sample.
        let sample = try JSONDecoder().decode(FramingPlanFile.self, from: Data(contentsOf: repoRoot.appendingPathComponent("samples/packages/0000000001/V20261222-P3R8T2WC/framing_plan.json")))
        XCTAssertEqual(new.draft.framingPlanFile?.runs, sample.runs)
    }
}
