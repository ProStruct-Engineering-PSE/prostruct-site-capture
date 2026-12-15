import CaptureModels
import Foundation
import XCTest
@testable import VisitFlow

final class CorrectionTests: XCTestCase {
    final class FakeStarter: CorrectionStarting {
        var old: VisitDraft
        var wrong = false
        init(_ d: VisitDraft) { old = d }
        func startCorrection(from visitID: String, newVisitID: String) throws -> VisitWriter {
            var d = old
            d.visitID = wrong ? "V20261218-WRONGWRN" : newVisitID
            d.replaces = visitID; d.state = .inProgress; d.endedAt = nil
            for i in d.structure.roofing.indices { d.structure.roofing[i].evidence.carriedFromVisit = visitID }
            return MemoryVisitWriter(d)
        }
    }

    func testCorrectionStartsNewVisitAndKeepsCarriedValues() throws {
        var old = sampleDraft()
        var rf = RoofingForm(buildingID: "B-1"); rf.material.value = .tileClay; rf.roofSheathing.value = .skipBoards
        old.structure.roofing = [try rf.build(id: "RC-1", stamp: Stamp(by: "ENG-0001", at: "2026-11-01T10:00:00Z"))]
        XCTAssertThrowsError(try Correction.start(from: old, using: FakeStarter(old))) {
            XCTAssertEqual($0 as? Correction.Failure, .notSealed)
        }
        old.state = .sealed
        let log = MemoryFlowLog()
        let w = try Correction.start(from: old, using: FakeStarter(old), now: TestClock().now,
                                     newVisitID: "V20261218-NEWNEW22", log: log)
        XCTAssertEqual(w.draft.replaces, old.visitID)
        XCTAssertEqual(log.names, [.visitCorrectionStarted])
        let before = Correction.carriedCounts(w.draft)
        XCTAssertEqual(before.carried, 1)
        // Unchanged: not written, keeps ENG-0001's who/when.
        let saver = FormSaver(writer: w, engineerID: "ENG-0007")
        XCTAssertEqual(try saver.save(RoofingForm(editing: w.draft.structure.roofing[0])), .unchanged(id: "RC-1"))
        XCTAssertEqual(w.draft.structure.roofing[0].evidence.recordedBy, "ENG-0001")
        var edit = RoofingForm(editing: w.draft.structure.roofing[0]); edit.layers.value = 2
        try saver.save(edit)
        XCTAssertEqual(Correction.carriedCounts(w.draft).carried, 0)
        XCTAssertEqual(w.draft.structure.roofing[0].evidence.recordedBy, "ENG-0007")

        let bad = FakeStarter(old); bad.wrong = true
        XCTAssertThrowsError(try Correction.start(from: old, using: bad, newVisitID: "V20261218-NEWNEW22")) {
            XCTAssertEqual($0 as? Correction.Failure, .wrongResult)
        }
    }
}
