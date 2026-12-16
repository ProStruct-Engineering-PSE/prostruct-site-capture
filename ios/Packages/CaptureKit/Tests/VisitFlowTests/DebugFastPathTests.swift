import Checklist
import CaptureModels
import XCTest
@testable import VisitFlow

#if DEBUG
final class DebugFastPathTests: XCTestCase {
    func testCloseAllRemainingLeavesNoMissingItemAndKeepsDoneOnes() throws {
        let w = MemoryVisitWriter(emptyDraft(questions: sampleQuestions))
        try w.apply(.addPhoto(photo("IMG_001", items: ["ARR-1"])))
        try AutoProgress.apply(w)
        let closed = try ReviewModel.debugCloseAllRemaining(writer: w)
        XCTAssertGreaterThan(closed, 20)
        XCTAssertEqual(w.draft.progress["ARR-1"]?.status, .done, "done items are not touched")
        XCTAssertTrue(w.draft.checklist.allSatisfy { ItemState.of($0, in: w.draft).isClosed })
        XCTAssertFalse(BasicReviewGate().evaluate(w.draft).blocking.contains { $0.hasPrefix("Missing:") })
        XCTAssertEqual(try ReviewModel.debugCloseAllRemaining(writer: w), 0)
    }
}
#endif
