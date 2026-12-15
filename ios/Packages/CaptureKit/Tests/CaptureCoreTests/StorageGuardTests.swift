import CaptureModels
import Foundation
import XCTest
@testable import CaptureCore

final class FakeSpace: FreeSpaceSource, @unchecked Sendable {
    var bytes: Int64
    var fail = false
    init(_ b: Int64) { bytes = b }
    func availableBytes() throws -> Int64 {
        if fail { throw FileSystemError(operation: "statfs", errorNumber: EIO, path: "/") }
        return bytes
    }
}

final class StorageGuardTests: XCTestCase {
    func testStartVisitNeeds3GBElseWarnsWithPhotoCount() {
        XCTAssertEqual(StorageGuard(source: FakeSpace(3_500_000_000)).checkBeforeVisit(), .ok)
        XCTAssertEqual(StorageGuard(source: FakeSpace(3_000_000_000)).checkBeforeVisit(), .ok)
        XCTAssertEqual(StorageGuard(source: FakeSpace(2_000_000_000)).checkBeforeVisit(),
                       .warning(freeBytes: 2_000_000_000, photosThatFit: 340))
        XCTAssertEqual(StorageGuard(source: FakeSpace(200_000_000)).checkBeforeVisit(),
                       .warning(freeBytes: 200_000_000, photosThatFit: 0))
    }

    func testLevelsAndWhatMayBeCaptured() {
        let space = FakeSpace(5_000_000_000)
        let dir = tempDir()
        let log = AppLog(directory: dir)
        let g = StorageGuard(source: space, log: log)
        XCTAssertEqual(g.level(), .ok)
        XCTAssertTrue(CaptureKind.allCases.allSatisfy { g.allows($0) })
        space.bytes = 999_999_999
        XCTAssertEqual(g.level(), .low)
        XCTAssertEqual(g.level().code, .storageLow)
        XCTAssertTrue(g.allows(.photo))
        space.bytes = 299_999_999
        XCTAssertEqual(g.level(), .critical)
        XCTAssertEqual(g.level().code, .storageCritical)
        XCTAssertFalse(g.allows(.photo))
        XCTAssertFalse(g.allows(.scan))
        XCTAssertTrue(g.allows(.voiceNote))
        XCTAssertTrue(g.allows(.typedValue))
        XCTAssertEqual(events(log), [.storeSpaceLow, .storeSpaceCritical], "logged once per change of level")
        space.fail = true
        XCTAssertEqual(g.level(), .ok, "an unknown free space never blocks a visit")
        try? FileManager.default.removeItem(at: dir)
    }

    func finishedQueue(verified: Bool = true) -> UploadQueueFile {
        let f = FileToUpload(path: "photos/IMG_001.jpg", bytes: 1, sha256: "", md5Base64: "", contentType: "image/jpeg")
        var qf = QueuedFile(file: f)
        qf.state = verified ? .verified : .uploaded
        return UploadQueueFile(visitID: "V20261218-K7Q2M9XA", projectNumber: "0000000001", replaces: nil, packagePath: "p",
                               files: [qf], registered: true, finalized: verified, pausedForSignIn: false, blockedCode: nil,
                               lastError: nil, consecutiveFailures: 0, nextAttemptAt: nil)
    }

    func testDeletionOnlyWhenEverythingHolds() {
        let done = remoteStatus("V20261218-K7Q2M9XA", state: "finalized", files: [("photos/IMG_001.jpg", "verified")],
                                manifestWritten: true)
        XCTAssertTrue(DeletionPolicy.canDeleteLocal(serverStatus: done, queue: finishedQueue(), engineerConfirmed: true,
                                                    inProgressCorrections: []).allowed)
        XCTAssertEqual(DeletionPolicy.canDeleteLocal(serverStatus: done, queue: finishedQueue(), engineerConfirmed: false,
                                                     inProgressCorrections: []).refusedBecause, [.notConfirmed])
        XCTAssertEqual(DeletionPolicy.canDeleteLocal(serverStatus: done, queue: finishedQueue(), engineerConfirmed: true,
                                                     inProgressCorrections: ["V20261222-P3R8T2WC"]).refusedBecause,
                       [.correctionInProgress])
        let uploading = remoteStatus("V20261218-K7Q2M9XA", state: "verifying", files: [("photos/IMG_001.jpg", "verified")])
        XCTAssertEqual(DeletionPolicy.canDeleteLocal(serverStatus: uploading, queue: finishedQueue(), engineerConfirmed: true,
                                                     inProgressCorrections: []).refusedBecause, [.serverNotFinalized])
        XCTAssertTrue(DeletionPolicy.canDeleteLocal(serverStatus: done, queue: finishedQueue(verified: false),
                                                    engineerConfirmed: true, inProgressCorrections: [])
            .refusedBecause.contains(.filesNotVerified))
        let missing = remoteStatus("V20261218-K7Q2M9XA", state: "finalized", files: [], manifestWritten: true)
        XCTAssertEqual(DeletionPolicy.canDeleteLocal(serverStatus: missing, queue: finishedQueue(), engineerConfirmed: true,
                                                     inProgressCorrections: []).refusedBecause, [.filesNotVerified])
        XCTAssertFalse(DeletionPolicy.canDeleteLocal(serverStatus: nil, queue: nil, engineerConfirmed: true,
                                                     inProgressCorrections: []).allowed)
    }

    func testFreeingLocalFilesKeepsHistory() throws {
        let root = tempDir()
        defer { try? FileManager.default.removeItem(at: root) }
        let log = AppLog(directory: root.appendingPathComponent("Logs"))
        let store = VisitStore(root: root.appendingPathComponent("Visits"), log: log)
        let s = try store.create(try emptySampleDraft())
        try s.saveFile(Data([1, 2]), at: "photos/IMG_001.jpg")
        try finishedQueue().save(visitFolder: s.visitFolder, fileSystem: RealFileSystem())
        let done = remoteStatus(s.visitID, state: "finalized", files: [("photos/IMG_001.jpg", "verified")], manifestWritten: true)

        let refused = DeletionPolicy.canDeleteLocal(visitID: s.visitID, in: store, serverStatus: done, engineerConfirmed: false)
        try store.freeLocalFiles(visitID: s.visitID, decision: refused)
        XCTAssertTrue(s.hasFile("photos/IMG_001.jpg"), "a refused decision deletes nothing")

        let ok = DeletionPolicy.canDeleteLocal(visitID: s.visitID, in: store, serverStatus: done, engineerConfirmed: true)
        XCTAssertTrue(ok.allowed)
        try store.freeLocalFiles(visitID: s.visitID, decision: ok)
        XCTAssertFalse(s.hasFile("photos/IMG_001.jpg"))
        XCTAssertTrue(FileManager.default.fileExists(atPath: s.visitFolder.appendingPathComponent("journal.jsonl").path))
        let row = try XCTUnwrap(store.listVisits().first)
        XCTAssertTrue(row.localFilesDeleted)
        XCTAssertEqual(row.uploadPhase, .uploaded)
        XCTAssertTrue(events(log).contains(.storeLocalDeleted))
    }
}
