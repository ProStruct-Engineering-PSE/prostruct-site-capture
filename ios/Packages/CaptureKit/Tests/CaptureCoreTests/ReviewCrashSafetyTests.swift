import CaptureModels
import Foundation
import XCTest
@testable import CaptureCore

// R-02 (review agent F): attacks on crash safety, sealing and corrections. Tests named testFixed_... expose a real bug
// and are expected to FAIL until it is fixed (see the review report).

final class ReviewCrashSafetyTests: XCTestCase {
    var root: URL!
    let utc = TimeZone(identifier: "UTC")!
    override func setUp() { root = tempDir() }
    override func tearDown() { try? FileManager.default.removeItem(at: root) }

    func member(_ n: Int, location: String? = nil) -> VisitChange {
        .upsertMember(Record(id: "J-\(n)", values: MemberValues(type: .joist, floorID: .first, location: location ?? "Joist \(n)",
                                                                 spanFt: Double(n)),
                             evidence: Evidence(method: .measured, recordedBy: "ENG-0007", recordedAt: "2026-12-18T17:20:00Z",
                                                nullReasons: ["nominal": "not seen", "width_in": "not seen", "depth_in": "not seen",
                                                              "plies": "not seen", "spacing_in": "not seen", "direction": "not seen",
                                                              "species_grade": "no stamp", "condition": "not seen"])))
    }

    func journal(_ s: VisitSession) throws -> Data { try Data(contentsOf: s.visitFolder.appendingPathComponent("journal.jsonl")) }

    func sampleSession(_ store: VisitStore, _ draft: VisitDraft? = nil) throws -> VisitSession {
        let s = try store.create(try draft ?? sampleDraft())
        for path in try sampleBinaries() { try s.importFile(from: samplePackage.appendingPathComponent(path), to: path) }
        return s
    }

    func endedAt() throws -> String {
        try JSONDecoder().decode(Manifest.self, from: Data(contentsOf: samplePackage.appendingPathComponent("manifest.json"))).endedAt
    }

    // MARK: kill points

    /// Kill the app at every interesting byte of a journal append: before it, inside it, just before the newline, and
    /// after the whole line. The changes saved before always survive; the journal is clean afterwards.
    func testKillAtEveryByteOfAJournalAppend() throws {
        let probe = try Journal.encodeLine(seq: 4, change: member(4))
        for cut in [0, 1, 17, probe.count / 2, probe.count - 2, probe.count - 1, probe.count] {
            let dir = root.appendingPathComponent("cut\(cut)")
            let fs = FaultyFileSystem()
            let s = try VisitStore(root: dir, fileSystem: fs).create(try emptySampleDraft())
            for n in 1...3 { try s.apply(member(n)) }
            fs.inject(.crashAfterBytes(cut), onPathContaining: "journal.jsonl")
            XCTAssertThrowsError(try s.apply(member(4)))

            let r = try VisitStore(root: dir).open(visitID: s.visitID)
            let ids = r.draft.structure.members.map(\.id)
            if cut == probe.count {
                // The whole line reached the disk before the "crash": the change is kept (the screen showed an error).
                XCTAssertEqual(ids, ["J-1", "J-2", "J-3", "J-4"], "cut \(cut)")
            } else {
                XCTAssertEqual(ids, ["J-1", "J-2", "J-3"], "cut \(cut)")
                XCTAssertEqual(r.recovery.truncatedBytes, cut, "cut \(cut)")
            }
            try r.apply(member(9))
            let again = try VisitStore(root: dir).open(visitID: s.visitID)
            XCTAssertEqual(again.draft.structure.members.last?.id, "J-9", "cut \(cut)")
            XCTAssertFalse(again.recovery.repairedAnything, "cut \(cut)")
        }
    }

    /// Kill while snapshot.json is rewritten (half the temp file, or before the rename): every change is kept.
    func testKillDuringSnapshotRewriteKeepsEveryChange() throws {
        for fault in [FaultyFileSystem.Fault.crashAfterBytes(30), .crashBeforeRename] {
            let dir = tempDir("snap")
            defer { try? FileManager.default.removeItem(at: dir) }
            let fs = FaultyFileSystem()
            let store = VisitStore(root: dir, fileSystem: fs)
            store.snapshotInterval = 3
            let s = try store.create(try emptySampleDraft())
            for n in 1...5 { try s.apply(member(n)) }   // snapshot written after line 3
            fs.inject(fault, onPathContaining: "snapshot.json")
            // Line 6 is journaled (fsync) before the snapshot is attempted, so apply itself may succeed or report the
            // crash; either way the change must be there after relaunch.
            _ = try? s.apply(member(6))
            XCTAssertTrue(fs.crashed)
            let r = try VisitStore(root: dir).open(visitID: s.visitID)
            XCTAssertEqual(r.draft.structure.members.count, 6, "\(fault)")
            let tmp = r.visitFolder.appendingPathComponent(".tmp").path
            XCTAssertEqual((try? FileManager.default.contentsOfDirectory(atPath: tmp)) ?? [], [],
                           "half-written snapshot temp files are cleaned up")
        }
    }

    /// Kill while a file (exported scan, recorded audio) is imported: no half file at its real path, the temp part is
    /// deleted at relaunch, nothing names it.
    func testKillDuringFileImportLeavesNoHalfFile() throws {
        let fs = FaultyFileSystem()
        let s = try VisitStore(root: root, fileSystem: fs).create(try emptySampleDraft())
        let src = root.appendingPathComponent("rec.m4a")
        try Data(repeating: 7, count: 10_000).write(to: src)
        fs.inject(.crashAfterBytes(4_000), onPathContaining: ".part")
        XCTAssertThrowsError(try s.importFile(from: src, to: "notes/NOTE_001.m4a"))
        let r = try VisitStore(root: root).open(visitID: s.visitID)
        XCTAssertFalse(r.hasFile("notes/NOTE_001.m4a"))
        XCTAssertEqual(r.recovery.tempFilesDeleted, 1)
        XCTAssertEqual(r.orphanFiles, [])
        // The import can be done again after relaunch.
        try r.importFile(from: src, to: "notes/NOTE_001.m4a")
        XCTAssertEqual(try Data(contentsOf: r.fileURL("notes/NOTE_001.m4a")).count, 10_000)
    }

    /// Kill during package assembly at several points (a JSON file, a copied photo, the manifest, the final rename).
    /// After relaunch the visit assembles again into a package the Python validator accepts.
    func testKillDuringPackageAssemblyThenAssembleAgainIsValid() throws {
        let points: [(FaultyFileSystem.Fault, String)] = [
            (.crashAfterBytes(10), "structure.json"), (.crashAfterBytes(100), "IMG_001.jpg"),
            (.crashAfterBytes(5), "manifest.json"), (.crashBeforeRename, "package/V"),
        ]
        for (i, (fault, path)) in points.enumerated() {
            let dir = root.appendingPathComponent("p\(i)")
            let fs = FaultyFileSystem()
            let s = try sampleSession(VisitStore(root: dir, fileSystem: fs))
            try s.apply(.seal(endedAt: try endedAt()))
            fs.inject(fault, onPathContaining: path)
            XCTAssertThrowsError(try PackageAssembler.assemble(session: s, timeZone: utc), "\(path)")
            XCTAssertTrue(fs.crashed, path)

            let s2 = try VisitStore(root: dir).open(visitID: s.visitID)
            XCTAssertEqual(s2.draft.state, .sealed)
            let pkg = try PackageAssembler.assemble(session: s2, timeZone: utc)
            let (code, out) = try runValidator(pkg.directory)
            XCTAssertEqual(code, 0, "\(path): \(out)")
        }
    }

    /// A crash in assembly leaves `package/.staging-<uuid>/`, a full copy of every photo and scan. Nothing ever
    /// deletes it (recovery cleans only files/.tmp and .tmp), so each crash wastes the size of the whole visit.
    func testFixed_crashDuringAssemblyLeavesAStagingCopyForever() throws {
        let fs = FaultyFileSystem()
        let s = try sampleSession(VisitStore(root: root, fileSystem: fs))
        try s.apply(.seal(endedAt: try endedAt()))
        fs.inject(.crashAfterBytes(5), onPathContaining: "manifest.json")
        XCTAssertThrowsError(try PackageAssembler.assemble(session: s, timeZone: utc))
        let s2 = try VisitStore(root: root).open(visitID: s.visitID)
        _ = try PackageAssembler.assemble(session: s2, timeZone: utc)
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: s2.visitFolder.appendingPathComponent("package").path)
            .filter { $0.hasPrefix(".staging-") }
        XCTAssertEqual(leftovers, [], "staging copies left behind after a crash")
    }

    /// Recovery itself is killed (while saving the torn tail), twice; the third launch finishes the repair.
    func testCrashDuringRecoveryTwiceThenRecovers() throws {
        let fs = FaultyFileSystem()
        let s = try VisitStore(root: root, fileSystem: fs).create(try emptySampleDraft())
        for n in 1...4 { try s.apply(member(n)) }
        fs.inject(.crashAfterBytes(25), onPathContaining: "journal.jsonl")
        XCTAssertThrowsError(try s.apply(member(5)))
        for _ in 0..<2 {
            let f2 = FaultyFileSystem()
            f2.inject(.crashAfterBytes(3), onPathContaining: "recovered")
            XCTAssertThrowsError(try VisitStore(root: root, fileSystem: f2).open(visitID: s.visitID))
            XCTAssertTrue(f2.crashed)
        }
        let r = try VisitStore(root: root).open(visitID: s.visitID)
        XCTAssertEqual(r.draft.structure.members.map(\.id), ["J-1", "J-2", "J-3", "J-4"])
        XCTAssertEqual(r.recovery.truncatedBytes, 25)
        try r.apply(member(5))
        let again = try VisitStore(root: root).open(visitID: s.visitID)
        XCTAssertEqual(again.draft.structure.members.count, 5)
        XCTAssertFalse(again.recovery.repairedAnything)
    }

    /// Disk full mid-visit: a photo save and a journal line fail cleanly; earlier work is intact; once space is back
    /// the visit continues, and nothing half-written is left.
    func testDiskFullMidVisitThenSpaceReturns() throws {
        let fs = FaultyFileSystem()
        let s = try VisitStore(root: root, fileSystem: fs).create(try emptySampleDraft())
        try s.apply(member(1))
        fs.inject(.diskFull(afterBytes: 500), onPathContaining: "IMG_001")
        XCTAssertThrowsError(try s.saveFile(Data(repeating: 1, count: 5_000), at: "photos/IMG_001.jpg")) {
            XCTAssertEqual($0 as? StoreError, .writeFailed(diskFull: true))
        }
        XCTAssertFalse(s.hasFile("photos/IMG_001.jpg"))
        fs.inject(.diskFull(afterBytes: 10), onPathContaining: "journal.jsonl")
        XCTAssertThrowsError(try s.apply(member(2)))
        XCTAssertEqual(s.draft.structure.members.count, 1)
        // Space is back.
        try s.saveFile(Data(repeating: 1, count: 5_000), at: "photos/IMG_001.jpg")
        try s.apply(member(2))
        let r = try VisitStore(root: root).open(visitID: s.visitID)
        XCTAssertEqual(r.draft.structure.members.map(\.id), ["J-1", "J-2"])
        XCTAssertFalse(r.recovery.truncatedBytes > 0)
        XCTAssertEqual(r.recovery.tempFilesDeleted, 0)
        XCTAssertEqual(r.orphanFiles, ["photos/IMG_001.jpg"], "a saved photo whose change was never journaled is listed")
    }

    /// A journal line written by a NEWER app version (valid checksum, a change kind this version does not know),
    /// followed by good lines. Today the reader stops there and truncates the journal, dropping every later change
    /// (they survive only as bytes in recovered/). Expected: never lose them; refuse to open (or keep them) instead.
    func testFixed_futureVersionChangeLineMustNotTruncateLaterChanges() throws {
        let s = try VisitStore(root: root).create(try emptySampleDraft())
        try s.apply(member(1))
        // A line from a future version, correctly checksummed.
        let future = #"{"change":{"setVideoClip":{"_0":{"id":"VID_001"}}},"seq":2}"#
        var line = Data(future.utf8)
        line.append(0x09)
        line.append(contentsOf: Array(Digest.hex(SHA256Hasher.hash(Data(future.utf8))).utf8))
        line.append(0x0A)
        let url = s.visitFolder.appendingPathComponent("journal.jsonl")
        let h = try FileHandle(forWritingTo: url)
        h.seekToEndOfFile(); h.write(line)
        h.write(try Journal.encodeLine(seq: 3, change: member(3)))
        try h.close()
        let before = try Data(contentsOf: url)

        let reopened: VisitSession
        do { reopened = try VisitStore(root: root).open(visitID: s.visitID) } catch {
            // Refusing to open is acceptable, as long as the journal was not cut.
            XCTAssertEqual(try Data(contentsOf: url), before, "journal must not be truncated")
            return
        }
        XCTAssertEqual(try Data(contentsOf: url), before, "journal must not be truncated")
        XCTAssertTrue(reopened.draft.structure.members.contains { $0.id == "J-3" }, "the change after the unknown line was dropped")
    }

    // MARK: clock

    /// The iPad clock moved backwards between arrival and sealing (manual change, time zone bug): the package says the
    /// visit ended before it started. Neither the app checks nor the validator catch it.
    func testFixed_sealWithEndedAtBeforeStartedAtIsAccepted() throws {
        let s = try sampleSession(VisitStore(root: root))
        let started = s.draft.startedAt
        let before = Timestamps.string(Timestamps.date(started)!.addingTimeInterval(-3600))
        XCTAssertThrowsError(try s.apply(.seal(endedAt: before)), "ended_at (\(before)) is before started_at (\(started))")
    }

    // MARK: sealing

    func testSealRefusedForMissingRequiredItemDifferingAnswerAndUnreasonedNull() throws {
        // 1. A required checklist item left not done.
        var d1 = try sampleDraft()
        let req = try XCTUnwrap(d1.checklist.first { $0.required })
        d1.progress[req.id] = ItemProgress()
        var s = try sampleSession(VisitStore(root: root.appendingPathComponent("a")), d1)
        XCTAssertThrowsError(try s.apply(.seal(endedAt: try endedAt()))) {
            XCTAssertTrue(($0 as? SealRefused)?.problems.contains { $0.contains(req.id) } ?? false, "\($0)")
        }
        XCTAssertEqual(s.draft.state, .inProgress)

        // 2. An answer whose value differs from its element (J-1 edited after answering).
        var d2 = try sampleDraft()
        let i = try XCTUnwrap(d2.structure.members.firstIndex { $0.id == "J-1" })
        d2.structure.members[i].values.spacingIn = 24
        s = try sampleSession(VisitStore(root: root.appendingPathComponent("b")), d2)
        XCTAssertThrowsError(try s.apply(.seal(endedAt: try endedAt()))) {
            XCTAssertTrue(($0 as? SealRefused)?.problems.contains { $0.contains("spacing_in") && $0.contains("J-1") } ?? false, "\($0)")
        }

        // 3. A null value with no reason.
        var d3 = try sampleDraft()
        d3.structure.members[i].evidence.nullReasons["species_grade"] = nil
        s = try sampleSession(VisitStore(root: root.appendingPathComponent("c")), d3)
        XCTAssertThrowsError(try s.apply(.seal(endedAt: try endedAt()))) {
            XCTAssertTrue(($0 as? SealRefused)?.problems.contains { $0.contains("species_grade") } ?? false, "\($0)")
        }
    }

    /// A null reason the app accepts must also pass the validator. The schema needs at least 3 characters; the app
    /// only checks that a reason exists, so "ab" seals, assembles, and then the package fails validation.
    func testFixed_shortNullReasonSealsButFailsTheValidator() throws {
        var d = try sampleDraft()
        let i = try XCTUnwrap(d.structure.members.firstIndex { $0.id == "J-1" })
        d.structure.members[i].evidence.nullReasons["species_grade"] = "ab"
        // Keep the answer that names J-1 identical (same value, two places).
        if let a = d.answers.firstIndex(where: { $0.elementIDs.contains("J-1") }) { d.answers[a].nullReasons["species_grade"] = "ab" }
        let s = try sampleSession(VisitStore(root: root), d)
        let pkg: AssembledPackage
        do { pkg = try PackageAssembler.sealAndAssemble(session: s, endedAt: try endedAt(), timeZone: utc) } catch {
            return  // refused on the iPad: that is the fix
        }
        let (code, out) = try runValidator(pkg.directory)
        XCTAssertEqual(code, 0, "the iPad sealed a package the validator rejects:\n\(out)")
    }

    func testEditingAfterSealIsRefusedAndNotJournaled() throws {
        let s = try sampleSession(VisitStore(root: root))
        try s.apply(.seal(endedAt: try endedAt()))
        let j = try journal(s)
        for c: VisitChange in [member(99), .removeElement(id: "J-1"), .setYard(Yard()), .seal(endedAt: "2026-12-01T18:00:00Z"),
                               .answerQuestion(s.draft.answers[0]), .setItemProgress(itemID: "ARR-1", progress: ItemProgress())] {
            XCTAssertThrowsError(try s.apply(c)) { XCTAssertEqual($0 as? VisitChangeError, .visitSealed) }
        }
        XCTAssertEqual(try journal(s), j)
        // Reopen: still sealed, same content.
        let r = try VisitStore(root: root).open(visitID: s.visitID)
        XCTAssertEqual(r.draft.state, .sealed)
        XCTAssertEqual(r.draft, s.draft)
    }

    /// A sealed visit that is already linked can be re-linked to ANOTHER project: its package would then go to the
    /// wrong project's folder ("never mix captures between projects").
    func testFixed_sealedLinkedVisitCanBeRelinkedToAnotherProject() throws {
        let s = try sampleSession(VisitStore(root: root))
        try s.apply(.seal(endedAt: try endedAt()))
        XCTAssertThrowsError(try s.apply(.linkProject(projectNumber: "0000000002")))
        XCTAssertEqual(s.draft.project.projectNumber, "0000000001")
    }

    /// A visit started on site from an address is meant to be sealed on site and linked later (VisitStart.swift,
    /// VisitDraft.apply, the Review screen's warning, SealingWriter's link-after-seal path). The seal check refuses
    /// it ("visit is not linked"), so the engineer cannot finish an unlinked visit offline, and ended_at becomes the
    /// time of linking.
    func testFixed_unlinkedVisitCannotBeSealedThoughDesignAllowsIt() throws {
        var d = try sampleDraft()
        d.project.projectNumber = nil
        let s = try sampleSession(VisitStore(root: root), d)
        XCTAssertNoThrow(try s.apply(.seal(endedAt: try endedAt())))
        XCTAssertEqual(s.draft.state, .sealed)
    }

    // MARK: package assembly after queueing

    /// Once assembled (and possibly partly uploaded), the package must never be rebuilt. If any file in it no longer
    /// matches, `assemble` silently deletes and rebuilds the folder, with the manifest date taken from the CURRENT
    /// time zone. Expected: refuse (or return the original manifest unchanged).
    func testFixed_assembleNeverRebuildsAnExistingPackage() throws {
        let s = try sampleSession(VisitStore(root: root))
        let first = try PackageAssembler.sealAndAssemble(session: s, endedAt: try endedAt(), timeZone: utc)
        // A file in the package folder changes on disk after assembly.
        let photo = first.fileURL("photos/IMG_001.jpg")
        var bytes = try Data(contentsOf: photo)
        bytes[bytes.count / 2] ^= 0xFF
        try bytes.write(to: photo)
        // The engineer flew home: the app restarts in another time zone and assembles again (e.g. linking, retry).
        let far = TimeZone(identifier: "Pacific/Kiritimati")!
        if let again = try? PackageAssembler.assemble(session: s, timeZone: far) {
            XCTAssertEqual(again.manifest, first.manifest, "the package was rebuilt with a different manifest")
        }
    }

    /// The package must never change silently: a file changed on disk after assembly is detected when the package is
    /// loaded again.
    func testChangedPackageFileIsDetectedOnReload() throws {
        let s = try sampleSession(VisitStore(root: root))
        let pkg = try PackageAssembler.sealAndAssemble(session: s, endedAt: try endedAt(), timeZone: utc)
        let photo = pkg.fileURL("photos/IMG_001.jpg")
        var bytes = try Data(contentsOf: photo)
        bytes[0] ^= 0x01
        try bytes.write(to: photo)
        XCTAssertThrowsError(try PackageAssembler.loadExisting(pkg.directory, visitID: pkg.visitID, projectNumber: pkg.projectNumber,
                                                               replaces: nil, fs: RealFileSystem()))
    }

    // MARK: corrections

    /// A correction of a correction: values carried twice must keep their ORIGINAL visit in carried_from_visit, as
    /// they keep their original recorded_by and recorded_at. Today the middle visit overwrites it.
    func testFixed_correctionOfACorrectionKeepsTheEarliestCarriedFromVisit() throws {
        let store = VisitStore(root: root)
        let a = try sampleSession(store)
        try a.apply(.seal(endedAt: try endedAt()))
        let b = try startCorrection(from: a, newVisitID: "V20261222-P3R8T2WC", in: store, startedAt: "2026-12-22T16:02:00Z")
        try b.apply(.setArrival(gps: GPSFix(lat: 37.0001, lon: -122.0001, accuracyM: 5), nullReason: nil, at: "2026-12-22T16:02:00Z"))
        try b.apply(.seal(endedAt: "2026-12-22T16:30:00Z"))
        let c = try startCorrection(from: b, newVisitID: "V20261223-QQQQ2222", in: store, startedAt: "2026-12-23T16:02:00Z")
        let m = try XCTUnwrap(c.draft.structure.members.first)
        let orig = try XCTUnwrap(a.draft.structure.members.first { $0.id == m.id })
        XCTAssertEqual(m.evidence.recordedAt, orig.evidence.recordedAt, "who/when kept")
        XCTAssertEqual(m.evidence.carriedFromVisit, a.visitID, "value was recorded in \(a.visitID), not \(b.visitID)")
    }

    /// Correcting a visit whose local files were freed copies no photos, scans or audio, but the new visit still
    /// names them: it can never be sealed. Expected: refuse to start the correction (and say why).
    func testFixed_correctionOfAFreedVisitIsRefused() throws {
        let store = VisitStore(root: root)
        let a = try sampleSession(store)
        try a.apply(.seal(endedAt: try endedAt()))
        try store.freeLocalFiles(visitID: a.visitID, decision: DeletionDecision(refusedBecause: []))
        XCTAssertThrowsError(try startCorrection(from: a, newVisitID: "V20261222-P3R8T2WC", in: store),
                             "a correction without the original files can never be sealed")
    }
}
