import CaptureModels
import Foundation
import XCTest
@testable import VisitFlow

final class ReviewTests: XCTestCase {
    func closeAllRequired(_ w: MemoryVisitWriter) throws {
        for i in w.draft.checklist where i.required && i.source != .planGen {
            try ReviewModel.close(i.id, reason: "No access in this test", writer: w)
        }
    }

    func testCantSealWhileRequiredMissingThenReasonsClose() throws {
        let w = MemoryVisitWriter(emptyDraft())
        let log = MemoryFlowLog()
        XCTAssertThrowsError(try ReviewModel.seal(w, gate: BasicReviewGate(), now: Date(), log: log)) {
            XCTAssertEqual(($0 as? ReviewModel.Blocked)?.message, ErrorCode.reviewRequiredMissing.userMessage)
        }
        XCTAssertEqual(log.names.last, .visitReviewBlocked)
        XCTAssertThrowsError(try ReviewModel.close("ARR-1", reason: "no", writer: w))
        try closeAllRequired(w)
        let model = ReviewModel(draft: w.draft, gate: BasicReviewGate())
        XCTAssertTrue(model.outcome.canSeal)
        XCTAssertTrue(model.missingRequired.isEmpty)
        XCTAssertTrue(model.outcome.warnings.contains(ErrorCode.fableFailed.userMessage))
        XCTAssertEqual(model.sections.first?.title, "Arrive")
        XCTAssertEqual(model.sections.flatMap(\.rows).first { $0.id == "RF-3" }?.reasonPresets.first, "Not present")
        try ReviewModel.seal(w, gate: BasicReviewGate(), now: TestClock().now, log: log)
        XCTAssertEqual(w.draft.state, .sealed)
        XCTAssertEqual(w.draft.endedAt, "2026-12-18T17:00:00Z")
        XCTAssertEqual(log.names.last, .visitSealed)
        XCTAssertTrue(ReviewModel(draft: w.draft, gate: BasicReviewGate()).isSealed)
        // Read-only now.
        XCTAssertThrowsError(try ReviewModel.reopen("ARR-1", writer: w))
        XCTAssertEqual(log.forbiddenFieldsLogged, [])
    }

    func testQuestionsMustBeClosedToSeal() throws {
        let w = MemoryVisitWriter(emptyDraft(questions: sampleQuestions))
        try closeAllRequired(w)
        var o = BasicReviewGate().evaluate(w.draft)
        XCTAssertFalse(o.canSeal)
        XCTAssertEqual(o.blocking.count, 5)
        for qq in sampleQuestions.siteVisitQuestions {
            var m = QuestionFormModel(question: qq)
            m.wholeNull = true; m.wholeNullReason = "No access to that area"; m.photoNullReason = "No access"
            try QuestionSaver(writer: w, recorder: AnswerOnlyRecorder(), engineerID: "ENG-0007").save(&m)
        }
        o = BasicReviewGate().evaluate(w.draft)
        XCTAssertTrue(o.canSeal, "\(o.blocking)")
    }

    func testMarkDoneAndReopen() throws {
        let w = MemoryVisitWriter(sampleDraft())
        XCTAssertThrowsError(try ReviewModel.markDone("RM-3", writer: w), "A6: nothing recorded yet")
        var door = OpeningForm(kind: .door, wallID: "W-1")
        door.offsetFt.value = 2; door.widthFt.value = 3; door.heightFt.value = 6.67
        try FormSaver(writer: w, engineerID: "ENG-0007").save(door)
        try w.apply(.setItemProgress(itemID: "RM-3", progress: ItemProgress(status: .notDone, reason: nil, captures: ["O-1"])))
        try ReviewModel.markDone("RM-3", writer: w)
        XCTAssertEqual(ItemState.of(w.draft.checklist.first { $0.id == "RM-3" }!, in: w.draft), .done)
        try ReviewModel.reopen("RM-3", writer: w)
        XCTAssertEqual(ItemState.of(w.draft.checklist.first { $0.id == "RM-3" }!, in: w.draft), .missing)
        XCTAssertEqual(ReviewModel(draft: w.draft, gate: BasicReviewGate()).counts.done, 3, "only BLD-1, BLD-2 and BLD-4 (from the sample building)")
    }

    func testUnlinkedVisitWarnsAndBadRecordBlocks() throws {
        var d = emptyDraft()
        d.project.projectNumber = nil
        var bad = sampleDraft().floorplan.walls[0]
        bad.evidence.nullReasons = [:]
        d.floorplan.walls = [bad]
        let o = BasicReviewGate().evaluate(d)
        XCTAssertTrue(o.warnings.first!.hasPrefix("This visit has no project"))
        XCTAssertTrue(o.blocking.contains("W-1: 'wall_type_id' is null without a reason"))
    }
}
