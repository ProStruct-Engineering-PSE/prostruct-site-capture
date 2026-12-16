import CaptureModels
import Foundation
import XCTest
@testable import CaptureCore

// B3: Linux stand-ins for the device tests T-11 (force-quit during a capture), T-12 (battery dies mid-visit) and the
// "iPad full" case. Each capture is saved the way the app saves it (ios/App/Capture/*): file(s) first (temp file,
// fsync, rename), then the journal line(s) that name them. The app is "killed" after each file-system step, then the
// visit is reopened from disk as a fresh launch. Rules checked every time:
//   - nothing that was saved before is lost, and a capture whose journal line is complete is there with whole files;
//   - nothing half-saved is counted (no draft entry without its whole files, no half file at a real path);
//   - temp files are gone, the journal is clean (new changes append and survive another relaunch);
//   - the capture can be done again after the relaunch.
// These are file-system level checks only: the camera, microphone and RoomPlan themselves stay NEEDS DEVICE TEST.

/// One call into the visit session, as the capture screens make it.
enum CaptureStep {
    case save(Data, String)
    case importFile(URL, String)
    case apply(VisitChange)

    func run(_ s: VisitSession) throws {
        switch self {
        case .save(let data, let path): try s.saveFile(data, at: path)
        case .importFile(let url, let path): try s.importFile(from: url, to: path)
        case .apply(let change): try s.apply(change)
        }
    }
}

/// One capture as the app saves it: an ordered list of steps, plus what must be true once it counts.
struct CaptureRecipe {
    var name: String
    /// The steps, in the app's order.
    var steps: [CaptureStep]
    /// Package-relative path -> exact bytes, for every file this capture writes.
    var files: [String: Data]
    /// Is the capture in the draft (named by the journal)?
    var counted: (VisitDraft) -> Bool
}

/// A kill (or disk-full) point: before step `step`, arm `fault` for writes to paths containing `path`.
struct FaultPoint {
    var label: String
    var step: Int
    var fault: FaultyFileSystem.Fault
    var path: String
    /// The capture counts after relaunch.
    var counted: Bool
    /// Files kept as "recovered" (saved, but no journal line names them).
    var orphans: [String] = []
    /// Make this step's journal line trigger a snapshot rewrite.
    var snapshotOnThisLine = false
}

final class DeviceCaptureCrashTests: XCTestCase {
    var root: URL!
    override func setUp() { root = tempDir() }
    override func tearDown() { try? FileManager.default.removeItem(at: root) }

    // MARK: the captures

    let photoBytes = Data((0..<40_000).map { UInt8(truncatingIfNeeded: $0 &* 31) })
    let audioBytes = Data((0..<30_000).map { UInt8(truncatingIfNeeded: $0 &* 7) })
    let usdzBytes = Data((0..<25_000).map { UInt8(truncatingIfNeeded: $0 &* 13) })
    let roomJSON = Data(#"{"identifier":"made-up room data","walls":[]}"#.utf8)

    func photoMeta(_ n: Int) throws -> PhotoMeta {
        var p = try XCTUnwrap(sampleDraft().photos.first)
        p.id = Identifiers.photoID(n)
        p.file = PackageFormat.photoImage(p.id)
        return p
    }

    func noteMeta(_ n: Int, transcript: String?) throws -> NoteMeta {
        var m = try XCTUnwrap(sampleDraft().notes.first)
        m.id = Identifiers.noteID(n)
        m.audioFile = PackageFormat.noteAudio(m.id)
        m.transcript = transcript
        m.nullReasons = transcript == nil ? ["transcript": "Transcription did not finish"] : [:]
        return m
    }

    /// PhotoCaptureView: JPEG saved atomically, then `.addPhoto`.
    func photo(_ n: Int) throws -> CaptureRecipe {
        let meta = try photoMeta(n)
        let bytes = photoBytes
        return CaptureRecipe(name: "photo", steps: [
            .save(bytes, meta.file),
            .apply(.addPhoto(meta)),
        ], files: [meta.file: bytes], counted: { $0.photos.contains { $0.id == meta.id } })
    }

    /// VoiceNoteButton: the recorder's file is imported (copy to files/.tmp/*.part, fsync, rename), then the note
    /// without a transcript, then the same note again with the on-device transcript.
    func voiceNote(_ n: Int) throws -> CaptureRecipe {
        let first = try noteMeta(n, transcript: nil)
        let final = try noteMeta(n, transcript: "Made-up transcript: joists run north to south")
        let src = root.appendingPathComponent("recording-\(n).m4a")
        try audioBytes.write(to: src)
        return CaptureRecipe(name: "voice note", steps: [
            .importFile(src, first.audioFile),
            .apply(.addNote(first)),
            .apply(.addNote(final)),
        ], files: [first.audioFile: audioBytes], counted: { $0.notes.contains { $0.id == first.id } })
    }

    /// RoomScanScreen.save: the exported USDZ is imported, Apple's room JSON is saved, then `.addRoomScan`.
    func roomScan(_ roomID: String) throws -> CaptureRecipe {
        let src = root.appendingPathComponent("export-\(roomID).usdz")
        try usdzBytes.write(to: src)
        let json = roomJSON
        return CaptureRecipe(name: "room scan", steps: [
            .importFile(src, PackageFormat.roomScan(roomID)),
            .save(json, PackageFormat.roomScanData(roomID)),
            .apply(.addRoomScan(roomID: roomID)),
        ], files: [PackageFormat.roomScan(roomID): usdzBytes, PackageFormat.roomScanData(roomID): json],
           counted: { $0.scannedRooms.contains(roomID) })
    }

    // MARK: runner

    /// A visit with one earlier capture of the same kind already saved (it must survive everything).
    func visitWithEarlierCapture(_ dir: URL, fs: FileSystem, log: AppLog? = nil,
                                 earlier: CaptureRecipe) throws -> (VisitStore, VisitSession) {
        let store = VisitStore(root: dir, fileSystem: fs, log: log)
        let s = try store.create(try emptySampleDraft())
        for step in earlier.steps { try step.run(s) }
        return (store, s)
    }

    /// Run the steps from `from`, stopping at the first error. Returns the index of the step that threw, if any.
    @discardableResult
    func run(_ recipe: CaptureRecipe, on s: VisitSession, from: Int = 0) -> (index: Int, error: Error)? {
        for i in from..<recipe.steps.count {
            do { try recipe.steps[i].run(s) } catch { return (i, error) }
        }
        return nil
    }

    /// The checks every relaunch must pass.
    func assertSafeAfterRelaunch(_ r: VisitSession, earlier: CaptureRecipe, capture: CaptureRecipe, counted: Bool,
                                 orphans: [String], _ label: String, file: StaticString = #filePath, line: UInt = #line) throws {
        XCTAssertTrue(earlier.counted(r.draft), "\(label): the earlier capture is lost", file: file, line: line)
        XCTAssertEqual(capture.counted(r.draft), counted, "\(label): counted", file: file, line: line)
        // Every file the draft names is whole (nothing half-saved is counted).
        for (path, bytes) in earlier.files {
            XCTAssertEqual(try? Data(contentsOf: r.fileURL(path)), bytes, "\(label): earlier \(path)", file: file, line: line)
        }
        if counted {
            for (path, bytes) in capture.files {
                XCTAssertEqual(try? Data(contentsOf: r.fileURL(path)), bytes, "\(label): \(path) not whole", file: file, line: line)
            }
        }
        for path in VisitFiles.referencedFiles(r.draft) where capture.files[path] != nil || earlier.files[path] != nil {
            XCTAssertTrue(r.hasFile(path), "\(label): the draft names \(path) but it is missing", file: file, line: line)
        }
        // A file at its real path is always whole (a rename is all-or-nothing).
        for (path, bytes) in capture.files where r.hasFile(path) {
            XCTAssertEqual(try? Data(contentsOf: r.fileURL(path)), bytes, "\(label): half file at \(path)", file: file, line: line)
        }
        XCTAssertEqual(r.orphanFiles, orphans, "\(label): recovered files", file: file, line: line)
        for tmp in [r.fileURL(".tmp"), r.visitFolder.appendingPathComponent(".tmp")] {
            XCTAssertEqual((try? FileManager.default.contentsOfDirectory(atPath: tmp.path)) ?? [], [],
                           "\(label): temp files left at \(tmp.lastPathComponent)", file: file, line: line)
        }
    }

    /// Kill at each point, relaunch, check, then prove the journal is clean and the capture can be redone.
    func killAtEachPoint(_ make: (Int) throws -> CaptureRecipe, _ points: [FaultPoint]) throws {
        for (n, p) in points.enumerated() {
            let dir = root.appendingPathComponent("kill\(n)")
            let fs = FaultyFileSystem()
            let earlier = try make(1)
            let capture = try make(2)
            let (store, s) = try visitWithEarlierCapture(dir, fs: fs, earlier: earlier)
            if p.snapshotOnThisLine { store.snapshotInterval = 1 }
            runBefore(p.step, capture, on: s)
            if case .crashAfterBytes(-1) = p.fault {
                // "Kill after the whole journal line is on disk": arm with the exact length of that line.
                guard case .apply(let change) = capture.steps[p.step] else { return XCTFail("\(p.label): not a journal step") }
                fs.inject(.crashAfterBytes(try Journal.encodeLine(seq: s.lastSeq + 1, change: change).count),
                          onPathContaining: p.path)
            } else {
                fs.inject(p.fault, onPathContaining: p.path)
            }
            run(capture, on: s, from: p.step)
            XCTAssertTrue(fs.crashed, "\(capture.name) / \(p.label): the fault never fired")

            // Relaunch on the real disk.
            let r = try VisitStore(root: dir).open(visitID: s.visitID)
            try assertSafeAfterRelaunch(r, earlier: earlier, capture: capture, counted: p.counted, orphans: p.orphans,
                                        "\(capture.name) / \(p.label)")

            // The journal is clean: a new change appends and the next launch repairs nothing.
            try r.apply(.removeElement(id: "X-1"))
            let again = try VisitStore(root: dir).open(visitID: s.visitID)
            XCTAssertEqual(again.recovery.truncatedBytes, 0, "\(capture.name) / \(p.label)")
            XCTAssertEqual(again.recovery.tempFilesDeleted, 0, "\(capture.name) / \(p.label)")
            XCTAssertEqual(again.draft, r.draft, "\(capture.name) / \(p.label)")

            // The engineer does the capture again: it saves and survives a relaunch. A recovered photo or note is
            // never overwritten, so the redo takes the next ID (as the app does) and the recovered file stays listed.
            let keepsOrphan = again.orphanFiles.contains { $0.hasPrefix("photos/") || $0.hasPrefix("notes/") }
            let redo = try make(keepsOrphan ? 3 : 2)
            XCTAssertNil(run(redo, on: again).map { "\($0.error)" }, "\(capture.name) / \(p.label): redo failed")
            let final = try VisitStore(root: dir).open(visitID: s.visitID)
            try assertSafeAfterRelaunch(final, earlier: earlier, capture: redo, counted: true,
                                        orphans: keepsOrphan ? p.orphans : [], "\(capture.name) / \(p.label) after redo")
        }
    }

    /// Run the steps before `step` (they must succeed).
    func runBefore(_ step: Int, _ recipe: CaptureRecipe, on s: VisitSession) {
        for i in 0..<step {
            do { try recipe.steps[i].run(s) } catch { XCTFail("\(recipe.name): step \(i) failed before the fault: \(error)") }
        }
    }

    // MARK: T-11 / T-12: killed at each file-system step

    /// Mirrors T-11 "force-quit during a photo" and T-12 "battery dies mid-visit": killed while the photo's temp file
    /// is written, before its rename, after the rename but before the journal, mid journal line, after the whole line,
    /// and while the snapshot that follows is rewritten.
    func testDevice_T11_killAtEachStepOfSavingAPhoto() throws {
        try killAtEachPoint(photo, [
            FaultPoint(label: "temp file half written", step: 0, fault: .crashAfterBytes(1_000), path: "files/.tmp", counted: false),
            FaultPoint(label: "before rename", step: 0, fault: .crashBeforeRename, path: "photos/IMG_002.jpg", counted: false),
            FaultPoint(label: "renamed, journal not written", step: 1, fault: .crashAfterBytes(0), path: "journal.jsonl",
                       counted: false, orphans: ["photos/IMG_002.jpg"]),
            FaultPoint(label: "journal line half written", step: 1, fault: .crashAfterBytes(30), path: "journal.jsonl",
                       counted: false, orphans: ["photos/IMG_002.jpg"]),
            FaultPoint(label: "whole journal line, then killed", step: 1, fault: .crashAfterBytes(-1), path: "journal.jsonl",
                       counted: true),
            FaultPoint(label: "snapshot half written", step: 1, fault: .crashAfterBytes(40), path: "snapshot.json",
                       counted: true, snapshotOnThisLine: true),
            FaultPoint(label: "snapshot before rename", step: 1, fault: .crashBeforeRename, path: "snapshot.json",
                       counted: true, snapshotOnThisLine: true),
        ])
    }

    /// Mirrors T-11/T-12 for a voice note (T-09): killed during the audio import, before its rename, around the first
    /// journal line, and around the second line that adds the transcript (the note must stay, without transcript).
    func testDevice_T11_killAtEachStepOfSavingAVoiceNote() throws {
        try killAtEachPoint(voiceNote, [
            FaultPoint(label: "audio copy half written", step: 0, fault: .crashAfterBytes(1_000), path: ".part", counted: false),
            FaultPoint(label: "audio before rename", step: 0, fault: .crashBeforeRename, path: "notes/NOTE_002.m4a", counted: false),
            FaultPoint(label: "renamed, journal not written", step: 1, fault: .crashAfterBytes(0), path: "journal.jsonl",
                       counted: false, orphans: ["notes/NOTE_002.m4a"]),
            FaultPoint(label: "first journal line half written", step: 1, fault: .crashAfterBytes(25), path: "journal.jsonl",
                       counted: false, orphans: ["notes/NOTE_002.m4a"]),
            FaultPoint(label: "first line whole, then killed", step: 1, fault: .crashAfterBytes(-1), path: "journal.jsonl",
                       counted: true),
            FaultPoint(label: "transcript line half written", step: 2, fault: .crashAfterBytes(25), path: "journal.jsonl",
                       counted: true),
        ])
        // The note saved before transcription keeps its "did not finish" reason after a kill mid transcript line.
        let dir = root.appendingPathComponent("transcript")
        let fs = FaultyFileSystem()
        let (_, s) = try visitWithEarlierCapture(dir, fs: fs, earlier: try voiceNote(1))
        let note = try voiceNote(2)
        runBefore(2, note, on: s)
        fs.inject(.crashAfterBytes(25), onPathContaining: "journal.jsonl")
        run(note, on: s, from: 2)
        let r = try VisitStore(root: dir).open(visitID: s.visitID)
        let saved = try XCTUnwrap(r.draft.notes.first { $0.id == "NOTE_002" })
        XCTAssertNil(saved.transcript)
        XCTAssertEqual(saved.nullReasons["transcript"], "Transcription did not finish", "a null always has its reason")
    }

    /// Mirrors T-11/T-12 for a room scan (T-07): killed during the USDZ import, before its rename, while Apple's room
    /// JSON is written, before its rename, and around the `.addRoomScan` journal line.
    func testDevice_T11_killAtEachStepOfSavingARoomScan() throws {
        let both = ["scans/R-2.json", "scans/R-2.usdz"]
        try killAtEachPoint({ try self.roomScan("R-\($0)") }, [
            FaultPoint(label: "usdz copy half written", step: 0, fault: .crashAfterBytes(500), path: ".part", counted: false),
            FaultPoint(label: "usdz before rename", step: 0, fault: .crashBeforeRename, path: "scans/R-2.usdz", counted: false),
            FaultPoint(label: "room json half written", step: 1, fault: .crashAfterBytes(10), path: "R-2.json",
                       counted: false, orphans: ["scans/R-2.usdz"]),
            FaultPoint(label: "room json before rename", step: 1, fault: .crashBeforeRename, path: "scans/R-2.json",
                       counted: false, orphans: ["scans/R-2.usdz"]),
            FaultPoint(label: "files saved, journal not written", step: 2, fault: .crashAfterBytes(0), path: "journal.jsonl",
                       counted: false, orphans: both),
            FaultPoint(label: "journal line half written", step: 2, fault: .crashAfterBytes(20), path: "journal.jsonl",
                       counted: false, orphans: both),
            FaultPoint(label: "whole journal line, then killed", step: 2, fault: .crashAfterBytes(-1), path: "journal.jsonl",
                       counted: true),
        ])
    }

    // MARK: iPad full at each step

    /// The disk fills up at each write step of each capture. The save fails with "Couldn't save to the iPad" (disk
    /// full), the screen state does not show the capture, nothing half-written is left (no relaunch needed), the
    /// earlier work is intact; once space is back the same capture saves, and a relaunch shows it once.
    func testDevice_diskFullAtEachStepOfAPhotoVoiceNoteAndRoomScan() throws {
        let cases: [(String, (Int) throws -> CaptureRecipe, [FaultPoint])] = [
            ("photo", photo, [
                FaultPoint(label: "photo temp file", step: 0, fault: .diskFull(afterBytes: 1_000), path: "files/.tmp", counted: false),
                FaultPoint(label: "journal line", step: 1, fault: .diskFull(afterBytes: 10), path: "journal.jsonl", counted: false),
                FaultPoint(label: "snapshot", step: 1, fault: .diskFull(afterBytes: 10), path: "snapshot.json", counted: true,
                           snapshotOnThisLine: true),
            ]),
            ("voice note", voiceNote, [
                FaultPoint(label: "audio copy", step: 0, fault: .diskFull(afterBytes: 1_000), path: ".part", counted: false),
                FaultPoint(label: "first journal line", step: 1, fault: .diskFull(afterBytes: 10), path: "journal.jsonl", counted: false),
                FaultPoint(label: "transcript line", step: 2, fault: .diskFull(afterBytes: 10), path: "journal.jsonl", counted: true),
            ]),
            ("room scan", { try self.roomScan("R-\($0)") }, [
                FaultPoint(label: "usdz copy", step: 0, fault: .diskFull(afterBytes: 500), path: ".part", counted: false),
                FaultPoint(label: "room json", step: 1, fault: .diskFull(afterBytes: 5), path: "R-2.json", counted: false),
                FaultPoint(label: "journal line", step: 2, fault: .diskFull(afterBytes: 10), path: "journal.jsonl", counted: false),
            ]),
        ]
        for (kind, make, points) in cases {
            for (n, p) in points.enumerated() {
                let label = "\(kind) / \(p.label)"
                let dir = root.appendingPathComponent("full-\(kind.filter(\.isLetter))-\(n)")
                let fs = FaultyFileSystem()
                let log = AppLog(directory: dir.appendingPathComponent("Logs"))
                let earlier = try make(1)
                let capture = try make(2)
                let (store, s) = try visitWithEarlierCapture(dir, fs: fs, log: log, earlier: earlier)
                if p.snapshotOnThisLine { store.snapshotInterval = 1 }
                runBefore(p.step, capture, on: s)
                let before = s.draft
                fs.inject(p.fault, onPathContaining: p.path)
                let failure = run(capture, on: s, from: p.step)
                XCTAssertFalse(fs.crashed, label)
                XCTAssertTrue(log.pendingEntries().contains { $0.event == .storeWriteFailed }, "\(label): logged")
                if p.snapshotOnThisLine {
                    // The journal holds the change; only the snapshot failed. The save succeeded.
                    XCTAssertNil(failure.map { "\($0.error)" }, label)
                    XCTAssertTrue(capture.counted(s.draft), label)
                } else {
                    XCTAssertEqual(failure?.index, p.step, label)
                    XCTAssertEqual(failure?.error as? StoreError, .writeFailed(diskFull: true), label)
                    XCTAssertEqual(s.draft, before, "\(label): a failed save changes nothing on screen")
                    XCTAssertEqual(capture.counted(s.draft), p.counted, label)
                }
                // Nothing half-written, right away.
                for tmp in [s.fileURL(".tmp"), s.visitFolder.appendingPathComponent(".tmp")] {
                    XCTAssertEqual((try? FileManager.default.contentsOfDirectory(atPath: tmp.path)) ?? [], [], "\(label): temp files")
                }
                for (path, bytes) in capture.files where s.hasFile(path) {
                    XCTAssertEqual(try? Data(contentsOf: s.fileURL(path)), bytes, "\(label): half file at \(path)")
                }

                // Space is back: the engineer saves the same capture again.
                XCTAssertNil(run(try make(2), on: s).map { "\($0.error)" }, "\(label): retry failed")
                let r = try VisitStore(root: dir).open(visitID: s.visitID)
                try assertSafeAfterRelaunch(r, earlier: earlier, capture: capture, counted: true, orphans: [], label)
                XCTAssertEqual(r.recovery.truncatedBytes, 0, "\(label): the journal was left clean")
                XCTAssertEqual(r.draft, s.draft, "\(label): what the screen showed is what was saved")
            }
        }
    }

    /// The disk is full when the engineer taps Start (T-04-style day with a nearly full iPad): every write of a new
    /// visit is tried full. Start fails with "Couldn't save to the iPad" and leaves no visit behind: the list must not
    /// show an empty "in progress" visit the engineer never saw start (found by this test: it did, for 3 of 4 points).
    /// Once space is back, Start works with the same visit ID.
    func testDevice_diskFullWhileStartingAVisit() throws {
        let draft = try emptySampleDraft()
        for (n, path) in ["base.json", "snapshot.json", "journal.jsonl", "summary.json"].enumerated() {
            let dir = root.appendingPathComponent("start\(n)")
            let fs = FaultyFileSystem()
            fs.inject(.diskFull(afterBytes: 0), onPathContaining: path)
            XCTAssertThrowsError(try VisitStore(root: dir, fileSystem: fs).create(draft), path) {
                XCTAssertEqual($0 as? StoreError, .writeFailed(diskFull: true), path)
            }
            let store = VisitStore(root: dir)
            XCTAssertEqual(try store.listVisits().map(\.visitID), [], "\(path): a failed Start leaves no visit")
            XCTAssertThrowsError(try store.open(visitID: draft.visitID), path)
            // Space is back.
            let s = try store.create(draft)
            try s.apply(.removeElement(id: "X-1"))
            XCTAssertEqual(try VisitStore(root: dir).open(visitID: draft.visitID).lastSeq, 1, path)
        }
    }

    // MARK: retake after a crash

    /// After a kill between "photo file renamed" and "journal line written", the photo file is kept as recovered
    /// (orphan) because no journal line names it. The app picks the next photo ID from the draft
    /// (FloorPlan `CaptureMeta.nextPhotoID`), which is the SAME ID, so the next photo is written over the recovered
    /// file. The recovered photo is then lost, and the session still lists the path as an orphan, so "discard" would
    /// delete the new, journaled photo.
    ///
    /// KNOWN BUG (reported to the lead; the orphan/recovery logic in VisitStore.swift and FloorPlan are being changed
    /// by others right now, so it is not fixed here). This test skips while the bug is present and passes once fixed.
    func testDevice_T11_retakeAfterCrashKeepsTheRecoveredPhoto() throws {
        let fs = FaultyFileSystem()
        let (_, s) = try visitWithEarlierCapture(root, fs: fs, earlier: try photo(1))
        let crashed = try photo(2)
        runBefore(1, crashed, on: s)
        fs.inject(.crashAfterBytes(0), onPathContaining: "journal.jsonl")
        run(crashed, on: s, from: 1)
        let r = try VisitStore(root: root).open(visitID: s.visitID)
        XCTAssertEqual(r.orphanFiles, ["photos/IMG_002.jpg"])

        // The engineer takes the next photo. Saving over the recovered file is refused, and the app's ID rule
        // (CaptureMeta.nextPhotoID(in:fileExists:)) skips numbers whose file is on disk.
        var nextNumber = (r.draft.photos.compactMap { Identifiers.number(in: $0.id) }.max() ?? 0) + 1
        XCTAssertThrowsError(try r.saveFile(Data([1]), at: try photoMeta(nextNumber).file), "never over an orphan")
        while r.hasFile(try photoMeta(nextNumber).file) { nextNumber += 1 }
        var meta = try photoMeta(nextNumber)
        meta.takenAt = "2026-12-18T18:30:00Z"
        let newBytes = Data(repeating: 0x5A, count: 12_345)
        try r.saveFile(newBytes, at: meta.file)
        try r.apply(.addPhoto(meta))
        XCTAssertEqual(try Data(contentsOf: r.fileURL("photos/IMG_002.jpg")), photoBytes, "the recovered photo is kept")
    }
}
