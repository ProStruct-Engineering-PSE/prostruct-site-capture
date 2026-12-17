import CaptureModels
import Foundation
import XCTest
@testable import VisitFlow

let sampleQuestions = try! SiteQuestionsFormat.readQuestions(Data(DemoData.sampleQuestionsJSON.utf8))
func q(_ key: String) -> SiteQuestion { sampleQuestions.questions.first { $0.key == key }! }

func questionSet(withExtra json: String) -> SiteQuestionSet {
    var raw = try! JSONDecoder().decode(JSONValue.self, from: Data(DemoData.sampleQuestionsJSON.utf8)).objectValue!
    var list = raw["questions"]!
    if case .array(var a) = list {
        a.append(try! JSONDecoder().decode(JSONValue.self, from: Data(json.utf8)))
        list = .array(a)
    }
    raw["questions"] = list
    return try! SiteQuestionsFormat.readQuestions(JSONEncoder().encode(JSONValue.object(raw)))
}

final class QuestionFormModelTests: XCTestCase {
    func testMemberQuestionAnswerHidesAssumptionUntilAnswered() throws {
        var m = QuestionFormModel(question: q("stage1:Q1"))
        XCTAssertEqual(m.form.kind, .values)
        XCTAssertEqual(m.fields.map(\.name), ["width_in", "depth_in", "spacing_in", "span_ft", "direction", "species_grade"])
        XCTAssertNil(m.assumedNowVisible, "assumed_now hidden before answering")
        let msgs = (try? m.build(answeredBy: "ENG-0007", answeredAt: "2026-12-18T18:20:00Z")).map { _ in [String]() }
            ?? problems { _ = try m.build(answeredBy: "ENG-0007", answeredAt: "2026-12-18T18:20:00Z") }
        XCTAssertTrue(msgs.contains("Take a photo, or say why there is none."))
        XCTAssertTrue(msgs.contains("Width (in): enter a value, or tap \"Can't check\" and say why."))

        m.fields[0].number = 1.5; m.fields[1].number = 9.25; m.fields[2].number = 16
        m.fields[3].number = 12.1; m.fields[3].method = .scan
        m.fields[4].direction = .x
        m.fields[5].cantCheck = true; m.fields[5].reason = "No grade stamp visible"
        m.photos = ["IMG_014"]; m.elementIDs = ["J-1", "J-2"]
        let w = MemoryVisitWriter(sampleDraft(questions: sampleQuestions))
        let log = MemoryFlowLog()
        let a = try QuestionSaver(writer: w, recorder: AnswerOnlyRecorder(), engineerID: "ENG-0007", log: log,
                                  now: { TestClock().now }).save(&m)
        XCTAssertEqual(a.key, "stage1:Q1")
        XCTAssertEqual(a.question, q("stage1:Q1").question, "exact question text returned")
        XCTAssertEqual(a.answer?["species_grade"], .null)
        XCTAssertEqual(a.nullReasons, ["species_grade": "No grade stamp visible"])
        XCTAssertEqual(a.methodByField, ["span_ft": .scan])
        XCTAssertEqual(a.elementIDs, ["J-1", "J-2"])
        XCTAssertFalse(a.answer!.values.contains(.string("2x8 at 16 in on center")), "assumed_now never copied")
        XCTAssertEqual(m.assumedNowVisible, "2x8 at 16 in on center")
        XCTAssertTrue(m.needsRecheck, "9.25 deep differs from a 2x8")
        m.recheckConfirmed = true
        XCTAssertFalse(m.needsRecheck)
        XCTAssertEqual(w.draft.answers, [a])
        XCTAssertEqual(w.draft.progress["stage1:Q1"]?.status, .done)
        XCTAssertEqual(log.forbiddenFieldsLogged, [])

        // Reopen the saved answer: same form.
        let again = QuestionFormModel(question: q("stage1:Q1"), existing: a)
        XCTAssertEqual(try again.build(answeredBy: "ENG-0007", answeredAt: a.answeredAt), a)
        XCTAssertNotNil(again.assumedNowVisible)
    }

    func testMatchingAnswerNeedsNoRecheck() throws {
        var m = QuestionFormModel(question: q("stage1:Q2"))
        m.fields[0].number = 12; m.fields[1].number = 18; m.photoNullReason = "Footing buried, photo shows only soil"
        let w = MemoryVisitWriter(sampleDraft(questions: sampleQuestions))
        try QuestionSaver(writer: w, recorder: AnswerOnlyRecorder(), engineerID: "ENG-0007").save(&m)
        XCTAssertFalse(m.needsRecheck)
        XCTAssertEqual(w.draft.answers[0].photoNullReason, "Footing buried, photo shows only soil")
    }

    func testWholeNullWithReasonClosesQuestion() throws {
        var m = QuestionFormModel(question: q("stage1:Q2"))
        m.wholeNull = true
        m.photos = ["IMG_021"]
        XCTAssertEqual(problems { _ = try m.build(answeredBy: "ENG-0007", answeredAt: "2026-12-18T18:35:00Z") },
                       ["Say why this question can't be answered."])
        m.wholeNullReason = "Footing is below grade and could not be dug out during the visit"
        let w = MemoryVisitWriter(sampleDraft(questions: sampleQuestions))
        let a = try QuestionSaver(writer: w, recorder: AnswerOnlyRecorder(), engineerID: "ENG-0007").save(&m)
        XCTAssertNil(a.answer)
        XCTAssertNil(a.method)
        XCTAssertEqual(w.draft.progress["stage1:Q2"]?.status, .closedWithReason)
        XCTAssertEqual(w.draft.progress["stage1:Q2"]?.reason, a.nullReason)
        let json = String(data: try PackageJSON.encode(a), encoding: .utf8)!
        XCTAssertTrue(json.contains("\"null_reason\" : \"Footing is below grade"))
        XCTAssertNil(m.differsFromAssumptionForTest)
    }

    func testChoiceAndNoChoiceFits() throws {
        var m = QuestionFormModel(question: q("stage1:Q3"))
        XCTAssertEqual(m.form.kind, .choice)
        m.photos = ["IMG_030"]
        m.choice = "Something else"
        XCTAssertFalse(problems { _ = try m.build(answeredBy: "ENG-0007", answeredAt: "2026-12-18T18:35:00Z") }.isEmpty)
        m.choice = "Parallel to the wall"
        XCTAssertEqual(try m.build(answeredBy: "ENG-0007", answeredAt: "2026-12-18T18:35:00Z").answer,
                       ["value": .string("Parallel to the wall")])
        m.noChoiceFits = true; m.wholeNullReason = "Joists run at 45 degrees"
        let a = try m.build(answeredBy: "ENG-0007", answeredAt: "2026-12-18T18:35:00Z")
        XCTAssertNil(a.answer)
        XCTAssertEqual(a.nullReason, "None of these fits: Joists run at 45 degrees")
        let back = QuestionFormModel(question: q("stage1:Q3"), existing: a)
        XCTAssertTrue(back.noChoiceFits)
        XCTAssertEqual(back.wholeNullReason, "Joists run at 45 degrees")
    }

    func testYesNoRecheck() throws {
        var m = QuestionFormModel(question: q("stage1:Q5"))
        XCTAssertEqual(m.form.choices, ["Yes", "No"])
        m.choice = "Yes"; m.photos = ["IMG_040"]
        let w = MemoryVisitWriter(sampleDraft(questions: sampleQuestions))
        try QuestionSaver(writer: w, recorder: AnswerOnlyRecorder(), engineerID: "ENG-0007").save(&m)
        XCTAssertEqual(m.assumedNowVisible, "No, asphalt shingles")
        XCTAssertTrue(m.needsRecheck)
    }

    func testUnknownTypeBecomesPlainTextAndIsLogged() throws {
        let set = questionSet(withExtra: """
        {"key": "stage1:Q9", "question": "Describe the attic access.", "step": 2, "step_name": "x",
         "who_can_answer": "site visit", "answer_type": "sketch", "answer_fields": ["value"], "choices": null,
         "assumed_now": null, "photo_required": false}
        """)
        var d = sampleDraft(questions: set)
        XCTAssertTrue(d.checklist.contains { $0.questionKey == "stage1:Q9" }, "never dropped")
        let log = MemoryFlowLog()
        let list = QuestionListModel(draft: d, log: log)
        XCTAssertEqual(list.rows.count, 6)
        XCTAssertEqual(list.rows.last?.unknownType, "sketch")
        XCTAssertEqual(log.names, [.checklistQuestionUnknownType])
        var m = QuestionFormModel(question: set.questions.last!)
        XCTAssertTrue(m.isUnknownType)
        XCTAssertEqual(m.form.kind, .plainText)
        m.fields[0].text = "Hatch in the hall closet, 22 x 30"
        m.method = .seen
        let a = try m.build(answeredBy: "ENG-0007", answeredAt: "2026-12-18T18:35:00Z")
        XCTAssertEqual(a.answer, ["value": .string("Hatch in the hall closet, 22 x 30")])
        d.answers = [a]
        XCTAssertEqual(QuestionListModel(draft: d).rows.last?.state, .answered)
    }

    func testNoQuestionsWorks() {
        let list = QuestionListModel(draft: sampleDraft(questions: nil))
        XCTAssertTrue(list.isEmpty)
        XCTAssertTrue(list.allClosed)
        XCTAssertNil(list.questionSetID)
    }

    func testElementPickerPrefillAndMismatch() throws {
        var d = sampleDraft(questions: sampleQuestions)
        var j = MemberForm(type: .joist, floorID: .second)
        j.location = "Over the kitchen"; j.setNominal("2x8"); j.spacingIn.value = 16; j.spanFt.value = 12.1
        j.direction.value = .x; j.condition.value = .good
        d.structure.members = [try j.build(id: "J-1", stamp: stamp)]
        let opts = ElementLookup.options(for: q("stage1:Q1"), in: d)
        XCTAssertEqual(opts.first?.id, "J-1")
        XCTAssertTrue(opts.first!.suggested)
        XCTAssertFalse(opts.first { $0.id == "W-1" }!.suggested)

        var m = QuestionFormModel(question: q("stage1:Q1"))
        m.elementIDs = ["J-1"]
        m.prefill(from: ElementLookup.json("J-1", in: d)!)
        XCTAssertEqual(m.fields.map(\.name).filter { n in m.fields.first { $0.name == n }!.jsonValue != nil },
                       ["width_in", "depth_in", "spacing_in", "span_ft", "direction"])
        m.fields[5].cantCheck = true; m.fields[5].reason = "No grade stamp visible"; m.photos = ["IMG_1"]
        XCTAssertEqual(m.mismatches(in: d), [])
        m.fields[2].number = 24
        XCTAssertEqual(m.mismatches(in: d).count, 1)
        XCTAssertTrue(m.mismatches(in: d)[0].hasSuffix(": Spacing (in)"))
        XCTAssertFalse(m.mismatches(in: d)[0].contains("J-1"), "no internal IDs")
    }

    func testQuestionTextLabels() {
        XCTAssertEqual(QuestionText.label("footing_width_in"), "Footing width (in)")
        XCTAssertEqual(QuestionText.label("span_ft"), "Span (ft)")
        XCTAssertEqual(QuestionText.label("value"), "Value")
    }
}

extension QuestionFormModel {
    var differsFromAssumptionForTest: Bool? { saved.flatMap { $0.differsFromAssumption(question) } }
}
