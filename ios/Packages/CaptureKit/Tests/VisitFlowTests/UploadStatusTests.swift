import CaptureModels
import Foundation
import XCTest
@testable import VisitFlow

final class UploadStatusTests: XCTestCase {
    func testPhaseTexts() {
        XCTAssertEqual(UploadDisplayPhase.savedOnDevice.text, "Saved on iPad")
        XCTAssertEqual(UploadDisplayPhase.uploading(percent: 63).text, "Uploading 63%")
        XCTAssertEqual(UploadDisplayPhase.uploading(percent: 63).fraction, 0.63)
        XCTAssertEqual(UploadDisplayPhase.uploaded.text, "Uploaded")
        XCTAssertEqual(UploadDisplayPhase.needsSignIn.text, "Sign in to upload. Your visits are safe on this iPad.")
        XCTAssertEqual(UploadDisplayPhase.blocked(.packageInvalid).text, ErrorCode.packageInvalid.userMessage)
        XCTAssertEqual(UploadDisplayPhase.blocked(.manifestExists).text, "Waiting to upload")
    }

    func testRowsAndUnlinkedBlocked() throws {
        let repo = MemoryVisitRepository()
        let source = MemoryUploadStatus()
        var a = emptyDraft(); a.visitID = "V20261218-AAAAAAAA"; a.state = .sealed
        var b = emptyDraft(); b.visitID = "V20261219-BBBBBBBB"; b.startedAt = "2026-12-19T09:00:00Z"
        var c = emptyDraft(); c.visitID = "V20261217-CCCCCCCC"; c.startedAt = "2026-12-17T09:00:00Z"
        c.state = .sealed; c.project.projectNumber = nil
        for d in [a, b, c] { _ = try repo.create(d) }
        source.phases[a.visitID] = .uploading(percent: 40)
        final class L: VisitListing { let ids: [String]; init(_ i: [String]) { ids = i }; func visitIDs() throws -> [String] { ids } }
        let rows = VisitList.rows(listing: L([a.visitID, b.visitID, c.visitID, "V20260101-ZZZZZZZZ"]), repository: repo,
                                  source: source)
        XCTAssertEqual(rows.map(\.visitID), [b.visitID, a.visitID, c.visitID])
        XCTAssertEqual(rows.map(\.phase), [.notFinished, .uploading(percent: 40), .blocked(.visitNotLinked)])
        XCTAssertEqual(rows[2].phase.text, "Link this visit to a Design Hub project before uploading.")
        XCTAssertTrue(rows[1].canCorrect)
        XCTAssertFalse(rows[0].canCorrect)
    }

    func testFreeSpaceOnlyWhenAllowedAndConfirmed() {
        var d = emptyDraft(); d.state = .sealed
        let source = MemoryUploadStatus()
        source.phases[d.visitID] = .uploaded
        var flow = FreeSpaceFlow(row: VisitList.row(d, source: source))
        XCTAssertEqual(flow.state, .hidden, "uploaded but not confirmed by the storage guard")
        source.freeable = [d.visitID]
        flow = FreeSpaceFlow(row: VisitList.row(d, source: source))
        XCTAssertEqual(flow.state, .offered)
        flow.confirm(source: source)
        XCTAssertEqual(source.freed, [], "nothing without the confirmation step")
        flow.ask()
        XCTAssertEqual(flow.state, .confirming)
        flow.cancel()
        XCTAssertEqual(flow.state, .offered)
        flow.ask()
        let log = MemoryFlowLog()
        flow.confirm(source: source, log: log)
        XCTAssertEqual(flow.state, .done)
        XCTAssertEqual(source.freed, [d.visitID])
        XCTAssertEqual(log.names, [.storeLocalDeleted])
        source.phases[d.visitID] = .uploading(percent: 10)
        XCTAssertEqual(FreeSpaceFlow(row: VisitList.row(d, source: source)).state, .hidden)
    }
}
