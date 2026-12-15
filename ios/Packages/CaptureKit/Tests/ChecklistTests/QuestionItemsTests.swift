import Foundation
import XCTest
import CaptureModels
@testable import Checklist

final class QuestionItemsTests: XCTestCase {
    /// Utsav's 5 sample questions, read with the lead's SiteQuestionsFormat, become 5 required items.
    func testSampleQuestionsBecomeRequiredItems() throws {
        let qs = try sampleQuestions()
        let items = ChecklistMerge.questionEntries(qs)
        XCTAssertEqual(items.map(\.id), ["PG-stage1:Q1", "PG-stage1:Q2", "PG-stage1:Q3", "PG-stage1:Q4", "PG-stage1:Q5"])
        XCTAssertEqual(items.map(\.questionKey), qs.questions.map(\.key))
        XCTAssertEqual(items.map(\.title), qs.questions.map(\.question), "exact text")
        for (e, q) in zip(items, qs.questions) {
            XCTAssertEqual(e.source, .planGen); XCTAssertTrue(e.required); XCTAssertEqual(e.how, .form)
            XCTAssertEqual(e.section, "Plan gen questions"); XCTAssertEqual(e.values, q.answerFields)
            XCTAssertEqual(e.why, "Plan gen question, step 2: Existing building and site")
            if let assumed = q.assumedNow {
                XCTAssertFalse(String(describing: e).contains(assumed), "assumed_now is hidden until answered")
            }
        }
        XCTAssertEqual(ChecklistMerge.unknownTypeQuestions(qs).count, 0)
        XCTAssertEqual(ChecklistMerge.questionEntries(nil), [])
    }

    func testOnlySiteVisitQuestionsAndNoneDropped() throws {
        var raw = try readJSON(JSONValue.self, sampleQuestionsURL).objectValue!
        guard case .array(var qs) = raw["questions"]! else { return XCTFail() }
        var q3 = qs[2].objectValue!; q3["answer_type"] = .string("sketch"); qs[2] = .object(q3)
        var client = qs[0].objectValue!
        client["key"] = .string("stage2:Q9"); client["who_can_answer"] = .string("client")
        qs.append(.object(client))
        qs.append(qs[0]) // a repeated key is kept, with "-2"
        raw["questions"] = .array(qs)
        let set = try SiteQuestionsFormat.readQuestions(JSONEncoder().encode(JSONValue.object(raw)))
        let ids = ChecklistMerge.questionEntries(set).map(\.id)
        XCTAssertEqual(ids, ["PG-stage1:Q1", "PG-stage1:Q2", "PG-stage1:Q3", "PG-stage1:Q4", "PG-stage1:Q5",
                             "PG-stage1:Q1-2"])
        XCTAssertEqual(ChecklistMerge.unknownTypeQuestions(set).map(\.key), ["stage1:Q3"])
        XCTAssertEqual(set.questions[2].form.kind, .plainText)
    }

    func testUnknownVersionIsRefused() throws {
        var raw = try readJSON(JSONValue.self, sampleQuestionsURL).objectValue!
        raw["format_version"] = .string("0.3-draft")
        XCTAssertThrowsError(try SiteQuestionsFormat.readQuestions(JSONEncoder().encode(JSONValue.object(raw)))) {
            XCTAssertEqual($0 as? SiteQuestionsFormat.ReadError, .unsupportedVersion("0.3-draft"))
        }
    }
}
