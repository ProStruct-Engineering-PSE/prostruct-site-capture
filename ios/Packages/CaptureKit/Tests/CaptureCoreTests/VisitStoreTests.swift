import CaptureModels
import Foundation
import XCTest
@testable import CaptureCore

final class VisitStoreTests: XCTestCase {
    var root: URL!
    override func setUp() { root = tempDir() }
    override func tearDown() { try? FileManager.default.removeItem(at: root) }

    func memberChange(_ n: Int) -> VisitChange {
        .upsertMember(Record(id: "J-\(n)", values: MemberValues(type: .joist, floorID: .first, location: "Test \(n)",
                                                                 spanFt: Double(n)),
                             evidence: Evidence(method: .measured, recordedBy: "ENG-0007", recordedAt: "2026-12-18T17:20:00Z",
                                                nullReasons: ["nominal": "n", "width_in": "n", "depth_in": "n", "plies": "n",
                                                              "spacing_in": "n", "direction": "n", "species_grade": "n",
                                                              "condition": "n"])))
    }

    func testCreateApplyAndReopenGivesSameDraft() throws {
        let store = VisitStore(root: root)
        let s = try store.create(try emptySampleDraft())
        let full = try sampleDraft()
        for c in sampleChanges(full).prefix(30) { try s.apply(c) }
        let expected = s.draft
        let reopened = try VisitStore(root: root).open(visitID: full.visitID)
        XCTAssertEqual(reopened.draft, expected)
        XCTAssertEqual(reopened.recovery, RecoveryReport(replayedLines: 30))
        XCTAssertFalse(reopened.recovery.repairedAnything)
    }

    func testJournalLinesCarrySequenceAndChecksum() throws {
        let s = try VisitStore(root: root).create(try emptySampleDraft())
        try s.apply(memberChange(1))
        try s.apply(memberChange(2))
        let text = try String(contentsOf: s.visitFolder.appendingPathComponent("journal.jsonl"))
        let lines = text.split(separator: "\n")
        XCTAssertEqual(lines.count, 2)
        for (i, line) in lines.enumerated() {
            let parts = line.split(separator: "\t")
            XCTAssertEqual(parts.count, 2)
            XCTAssertEqual(String(parts[1]), Digest.hex(SHA256Hasher.hash(Data(parts[0].utf8))))
            XCTAssertTrue(parts[0].contains("\"seq\":\(i + 1)"))
        }
    }

    func testSnapshotEvery50LinesAndReplayAfterIt() throws {
        let s = try VisitStore(root: root).create(try emptySampleDraft())
        for n in 1...120 { try s.apply(memberChange(n)) }
        let snap = try JSONSerialization.jsonObject(with: Data(contentsOf: s.visitFolder.appendingPathComponent("snapshot.json"))) as! [String: Any]
        XCTAssertEqual(snap["seq"] as? Int, 100)
        let reopened = try VisitStore(root: root).open(visitID: s.visitID)
        XCTAssertEqual(reopened.recovery.replayedLines, 20)
        XCTAssertEqual(reopened.draft.structure.members.count, 120)
        XCTAssertEqual(reopened.draft, s.draft)
    }

    func testInvalidChangeIsNotJournaled() throws {
        let s = try VisitStore(root: root).create(try emptySampleDraft())
        XCTAssertThrowsError(try s.apply(.linkProject(projectNumber: "12")))
        XCTAssertEqual(s.lastSeq, 0)
        XCTAssertEqual(try Data(contentsOf: s.visitFolder.appendingPathComponent("journal.jsonl")).count, 0)
    }

    func testCrashMidJournalWriteCutsTornTailOnOpen() throws {
        let fs = FaultyFileSystem()
        let log = AppLog(directory: root.appendingPathComponent("Logs"))
        let s = try VisitStore(root: root, fileSystem: fs, log: log).create(try emptySampleDraft())
        for n in 1...5 { try s.apply(memberChange(n)) }
        fs.inject(.crashAfterBytes(40), onPathContaining: "journal.jsonl")
        XCTAssertThrowsError(try s.apply(memberChange(6)))
        XCTAssertTrue(fs.crashed)

        // "Relaunch": a new store on the real disk.
        let store2 = VisitStore(root: root, log: log)
        let r = try store2.open(visitID: s.visitID)
        XCTAssertEqual(r.draft.structure.members.map(\.id), ["J-1", "J-2", "J-3", "J-4", "J-5"])
        XCTAssertEqual(r.recovery.truncatedBytes, 40)
        let tail = try XCTUnwrap(r.recovery.tornTailSavedAt)
        XCTAssertEqual(try Data(contentsOf: r.visitFolder.appendingPathComponent(tail)).count, 40, "torn bytes are kept")
        XCTAssertTrue(events(log).contains(.storeJournalTruncated))
        XCTAssertTrue(events(log).contains(.storeRecoveredAfterCrash))
        XCTAssertEqual(log.pendingEntries().first { $0.event == .storeJournalTruncated }?.code, .storeJournalTruncated)

        // The journal is clean again: new changes append and survive another reopen.
        try r.apply(memberChange(6))
        let again = try VisitStore(root: root).open(visitID: s.visitID)
        XCTAssertEqual(again.draft.structure.members.count, 6)
        XCTAssertFalse(again.recovery.repairedAnything)
    }

    func testBadChecksumStopsReplayAtThatLine() throws {
        let s = try VisitStore(root: root).create(try emptySampleDraft())
        for n in 1...5 { try s.apply(memberChange(n)) }
        let url = s.visitFolder.appendingPathComponent("journal.jsonl")
        var lines = try String(contentsOf: url).split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        lines[2] = lines[2].replacingOccurrences(of: "Test 3", with: "Test 9")  // bit rot in line 3
        try lines.joined(separator: "\n").write(to: url, atomically: false, encoding: .utf8)
        let r = try VisitStore(root: root).open(visitID: s.visitID)
        XCTAssertEqual(r.draft.structure.members.map(\.id), ["J-1", "J-2"])
        XCTAssertGreaterThan(r.recovery.truncatedBytes, 0)
        XCTAssertEqual(r.lastSeq, 2)
    }

    func testDiskFullDuringApplyLosesNothingAndJournalStaysClean() throws {
        let fs = FaultyFileSystem()
        let log = AppLog(directory: root.appendingPathComponent("Logs"))
        let s = try VisitStore(root: root, fileSystem: fs, log: log).create(try emptySampleDraft())
        try s.apply(memberChange(1))
        fs.inject(.diskFull(afterBytes: 25), onPathContaining: "journal.jsonl")
        XCTAssertThrowsError(try s.apply(memberChange(2))) { XCTAssertEqual($0 as? StoreError, .writeFailed(diskFull: true)) }
        XCTAssertEqual(s.draft.structure.members.count, 1, "the screen must not show an unsaved change as saved")
        XCTAssertEqual(log.pendingEntries().last?.event, .storeWriteFailed)
        try s.apply(memberChange(3))
        let r = try VisitStore(root: root).open(visitID: s.visitID)
        XCTAssertEqual(r.draft.structure.members.map(\.id), ["J-1", "J-3"])
        XCTAssertEqual(r.recovery.truncatedBytes, 0)
    }

    func testFailedFsyncIsAFailedSave() throws {
        let fs = FaultyFileSystem()
        let s = try VisitStore(root: root, fileSystem: fs).create(try emptySampleDraft())
        fs.inject(.failFsync, onPathContaining: "journal.jsonl")
        XCTAssertThrowsError(try s.apply(memberChange(1))) { XCTAssertEqual($0 as? StoreError, .writeFailed(diskFull: false)) }
        XCTAssertTrue(s.draft.structure.members.isEmpty)
        try s.apply(memberChange(2))
        XCTAssertEqual(try VisitStore(root: root).open(visitID: s.visitID).draft.structure.members.map(\.id), ["J-2"])
    }

    func testCrashWhileSavingPhotoLeavesOnlyTempFileWhichRecoveryDeletes() throws {
        let fs = FaultyFileSystem()
        let s = try VisitStore(root: root, fileSystem: fs).create(try emptySampleDraft())
        fs.inject(.crashAfterBytes(10), onPathContaining: "files/.tmp")
        XCTAssertThrowsError(try s.saveFile(Data(repeating: 7, count: 1000), at: "photos/IMG_001.jpg"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: s.fileURL("photos/IMG_001.jpg").path), "never a half photo")
        let r = try VisitStore(root: root).open(visitID: s.visitID)
        XCTAssertEqual(r.recovery.tempFilesDeleted, 1)
        XCTAssertTrue(r.recovery.orphanFiles.isEmpty)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: r.fileURL(".tmp").path), [])
    }

    func testCrashBeforeRenameLeavesNoHalfFile() throws {
        let fs = FaultyFileSystem()
        let s = try VisitStore(root: root, fileSystem: fs).create(try emptySampleDraft())
        fs.inject(.crashBeforeRename, onPathContaining: "photos/IMG_001.jpg")
        XCTAssertThrowsError(try s.saveFile(Data(repeating: 7, count: 1000), at: "photos/IMG_001.jpg"))
        let r = try VisitStore(root: root).open(visitID: s.visitID)
        XCTAssertFalse(r.hasFile("photos/IMG_001.jpg"))
        XCTAssertEqual(r.recovery.tempFilesDeleted, 1)
    }

    // A7: the merged floor model (floorplan_first.usdz) is saved as soon as a room of that floor is scanned, before
    // any floor record exists. It was listed as an orphan on every reopen, so a normal reopen logged
    // store.recovered_after_crash.
    func testFloorModelOfAScannedFloorIsNotAnOrphanOnANormalReopen() throws {
        let log = AppLog(directory: root.appendingPathComponent("Logs"))
        let s = try VisitStore(root: root, log: log).create(try emptySampleDraft())
        try s.saveFile(Data([1, 2, 3]), at: PackageFormat.roomScan("R-1"))
        try s.saveFile(Data([4, 5, 6]), at: PackageFormat.roomScanData("R-1"))
        try s.apply(.addRoomScan(roomID: "R-1"))
        try s.apply(.upsertRoom(Record(id: "R-1", values: RoomValues(name: "Kitchen", floorID: .first,
                                                                      scanFile: PackageFormat.roomScan("R-1"),
                                                                      wallIDs: [], ceilingHeightFt: 8.1),
                                       evidence: Evidence(method: .scan, recordedBy: "ENG-0007",
                                                          recordedAt: "2026-12-18T17:10:00Z"))))
        try s.saveFile(Data([7, 8, 9]), at: PackageFormat.floorPlanModel(.first))
        XCTAssertTrue(s.draft.floorplan.floors.isEmpty, "no floor record yet")
        let r = try VisitStore(root: root, log: log).open(visitID: s.visitID)
        XCTAssertEqual(r.orphanFiles, [])
        XCTAssertFalse(r.recovery.repairedAnything)
        XCTAssertFalse(events(log).contains(.storeRecoveredAfterCrash), "a normal reopen is not a crash")
        // A floor model with no scanned room on that floor is still an orphan (really recovered).
        try r.saveFile(Data([1]), at: PackageFormat.floorPlanModel(.second))
        let again = try VisitStore(root: root, log: log).open(visitID: s.visitID)
        XCTAssertEqual(again.orphanFiles, [PackageFormat.floorPlanModel(.second)])
    }

    // B3 known bug: after a crash between saving a photo file and journaling it, the next photo got the same ID and
    // overwrote the recovered photo. Saving over a listed orphan is refused, and the next ID skips files on disk.
    func testSavingOverARecoveredOrphanIsRefused() throws {
        let s = try VisitStore(root: root).create(try emptySampleDraft())
        try s.saveFile(Data([1, 2, 3]), at: "photos/IMG_001.jpg")
        let r = try VisitStore(root: root).open(visitID: s.visitID)
        XCTAssertEqual(r.orphanFiles, ["photos/IMG_001.jpg"])
        XCTAssertThrowsError(try r.saveFile(Data([9]), at: "photos/IMG_001.jpg"))
        XCTAssertEqual(try Data(contentsOf: r.fileURL("photos/IMG_001.jpg")), Data([1, 2, 3]))
    }

    func testFileSavedButChangeNotJournaledIsListedAsOrphanNeverDeleted() throws {
        let log = AppLog(directory: root.appendingPathComponent("Logs"))
        let s = try VisitStore(root: root, log: log).create(try emptySampleDraft())
        try s.saveFile(Data([1, 2, 3]), at: "photos/IMG_001.jpg")
        // App dies here: the addPhoto change never reached the journal.
        let r = try VisitStore(root: root, log: log).open(visitID: s.visitID)
        XCTAssertEqual(r.orphanFiles, ["photos/IMG_001.jpg"])
        XCTAssertTrue(r.hasFile("photos/IMG_001.jpg"), "never deleted silently")
        XCTAssertTrue(events(log).contains(.storeOrphanFile))
        XCTAssertTrue(events(log).contains(.storeRecoveredAfterCrash))
        // The engineer discards it explicitly.
        try r.discardOrphan("photos/IMG_001.jpg")
        XCTAssertFalse(r.hasFile("photos/IMG_001.jpg"))
    }

    func testCrashWhileWritingSnapshotKeepsEveryChange() throws {
        let fs = FaultyFileSystem()
        let store = VisitStore(root: root, fileSystem: fs)
        store.snapshotInterval = 5
        let s = try store.create(try emptySampleDraft())
        for n in 1...4 { try s.apply(memberChange(n)) }
        fs.inject(.crashAfterBytes(100), onPathContaining: "/.tmp/")
        XCTAssertNoThrow(try s.apply(memberChange(5)), "the change is journaled; a snapshot failure is not a save failure")
        XCTAssertTrue(fs.crashed)
        let r = try VisitStore(root: root).open(visitID: s.visitID)
        XCTAssertEqual(r.draft.structure.members.count, 5)
        XCTAssertEqual(r.recovery.tempFilesDeleted, 1)
    }

    func testUnreadableSnapshotFallsBackToBaseAndWholeJournal() throws {
        let store = VisitStore(root: root)
        store.snapshotInterval = 3
        let s = try store.create(try emptySampleDraft())
        for n in 1...7 { try s.apply(memberChange(n)) }
        try Data("{garbage".utf8).write(to: s.visitFolder.appendingPathComponent("snapshot.json"))
        let r = try VisitStore(root: root).open(visitID: s.visitID)
        XCTAssertTrue(r.recovery.snapshotUnreadable)
        XCTAssertEqual(r.recovery.replayedLines, 7)
        XCTAssertEqual(r.draft, s.draft)
    }

    func testSnapshotAheadOfADamagedJournalKeepsNewChanges() throws {
        let store = VisitStore(root: root)
        store.snapshotInterval = 3
        let s = try store.create(try emptySampleDraft())
        for n in 1...7 { try s.apply(memberChange(n)) }  // snapshot at 6
        let url = s.visitFolder.appendingPathComponent("journal.jsonl")
        let lines = try String(contentsOf: url).split(separator: "\n")
        try (lines.prefix(4).joined(separator: "\n") + "\n").write(to: url, atomically: false, encoding: .utf8)
        let r = try VisitStore(root: root).open(visitID: s.visitID)
        XCTAssertEqual(r.draft.structure.members.count, 6, "the snapshot holds 1-6; line 7 was lost with the journal")
        try r.apply(memberChange(8))
        let again = try VisitStore(root: root).open(visitID: s.visitID)
        XCTAssertEqual(again.draft.structure.members.map(\.id), ["J-1", "J-2", "J-3", "J-4", "J-5", "J-6", "J-8"])
    }

    func testSaveFileRejectsPathsOutsideTheVisit() throws {
        let s = try VisitStore(root: root).create(try emptySampleDraft())
        for bad in ["../x.jpg", "/etc/x", "photos/../../x", "", ".tmp/x", "photos//x"] {
            XCTAssertThrowsError(try s.saveFile(Data([1]), at: bad), bad)
        }
        try s.saveFile(Data([1]), at: "photos/IMG_001.jpg")
        XCTAssertEqual(try Data(contentsOf: s.fileURL("photos/IMG_001.jpg")), Data([1]))
    }

    func testImportFileCopiesAtomically() throws {
        let s = try VisitStore(root: root).create(try emptySampleDraft())
        let src = root.appendingPathComponent("rec.m4a")
        try Data(repeating: 9, count: 5000).write(to: src)
        try s.importFile(from: src, to: "notes/NOTE_001.m4a")
        XCTAssertEqual(try Data(contentsOf: s.fileURL("notes/NOTE_001.m4a")).count, 5000)
    }

    func testCreateTwiceIsRefusedAndOpenReturnsTheSameSession() throws {
        let store = VisitStore(root: root)
        let s = try store.create(try emptySampleDraft())
        XCTAssertThrowsError(try store.create(try emptySampleDraft())) {
            XCTAssertEqual($0 as? StoreError, .visitExists(s.visitID))
        }
        XCTAssertTrue(try store.open(visitID: s.visitID) === s)
        XCTAssertThrowsError(try store.open(visitID: "V20261218-AAAAAAAA"))
        XCTAssertThrowsError(try store.create(VisitDraft(visitID: "bad", project: s.draft.project, engineer: s.draft.engineer,
                                                         startedAt: "x", device: s.draft.device, standinsActive: [],
                                                         checklist: [], standardListVersion: "", fable: s.draft.fable,
                                                         questions: nil)))
    }

    func testSealRefusedWhileChecksFailThenAccepted() throws {
        let s = try VisitStore(root: root).create(try emptySampleDraft())
        XCTAssertThrowsError(try s.apply(.seal(endedAt: "2026-12-18T18:01:00Z"))) { e in
            let problems = (e as? SealRefused)?.problems ?? []
            XCTAssertTrue(problems.contains { $0.contains("required item not done") })
            XCTAssertTrue(problems.contains { $0.contains("gps is null without a reason") })
        }
        XCTAssertEqual(s.draft.state, .inProgress)
        XCTAssertEqual(s.lastSeq, 0, "a refused seal is not journaled")
    }

    func testListVisitsShowsSummaries() throws {
        let store = VisitStore(root: root)
        let a = try store.create(try emptySampleDraft())
        var other = try emptySampleDraft()
        other.visitID = "V20261219-AAAAAAAA"
        other.startedAt = "2026-12-19T10:00:00Z"
        other.project.projectNumber = nil
        _ = try store.create(other)
        let list = try VisitStore(root: root).listVisits()
        XCTAssertEqual(list.map(\.visitID), ["V20261219-AAAAAAAA", a.visitID])
        XCTAssertEqual(list[1].projectNumber, "0000000001")
        XCTAssertEqual(list[1].state, .inProgress)
        XCTAssertEqual(list[1].uploadPhase, .savedOnDevice)
        XCTAssertNil(list[0].projectNumber)
        try store.open(visitID: "V20261219-AAAAAAAA").apply(.linkProject(projectNumber: "0000000002"))
        XCTAssertEqual(try store.listVisits()[0].projectNumber, "0000000002")
    }
}
