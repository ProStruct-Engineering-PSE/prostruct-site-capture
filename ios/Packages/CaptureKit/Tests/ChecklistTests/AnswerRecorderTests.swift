import Foundation
import XCTest
import CaptureModels
@testable import Checklist

final class AnswerRecorderTests: XCTestCase {
    func ev(_ method: CaptureModels.Method?, at: String, photos: [String], reasons: [String: String] = [:],
            byField: [String: CaptureModels.Method] = [:]) -> Evidence {
        Evidence(method: method, methodByField: byField, photos: photos, recordedBy: "ENG-0007", recordedAt: at,
                 nullReasons: reasons)
    }

    /// The sample visit without its answers, and with J-1 and F-2 not yet measured.
    func unansweredDraft() throws -> VisitDraft {
        var d = try sampleDraft()
        d.answers = []
        let j = d.structure.members.firstIndex { $0.id == "J-1" }!
        d.structure.members[j].values.widthIn = nil; d.structure.members[j].values.depthIn = nil
        d.structure.members[j].values.spacingIn = nil; d.structure.members[j].values.spanFt = nil
        d.structure.members[j].values.direction = nil
        d.structure.members[j].evidence.methodByField = [:]
        for f in ["width_in", "depth_in", "spacing_in", "span_ft", "direction"] {
            d.structure.members[j].evidence.nullReasons[f] = "Not measured yet"
        }
        let f2 = d.structure.foundations.firstIndex { $0.id == "F-2" }!
        d.structure.foundations[f2].values.anchorBoltSpacingIn = nil
        d.structure.foundations[f2].evidence.nullReasons["anchor_bolt_spacing_in"] = "Not measured yet"
        XCTAssertEqual(ReviewGate.recordProblems(d).count, 0)
        return d
    }

    /// Utsav's 5 sample questions answered through AnswerRecorder: answers close their questions, the elements hold
    /// the same values, and the visit can seal.
    func testUtsavsFiveSampleQuestions() throws {
        var d = try unansweredDraft()
        let qs = try sampleQuestions().questions
        let q = { (k: String) in qs.first { $0.key == k }! }

        // Q1 member: J-1 gets the same six values from this one record.
        let c1 = try AnswerRecorder.record(q("stage1:Q1"), values: [
            "width_in": .number(1.5), "depth_in": .number(7.25), "spacing_in": .number(16), "span_ft": .number(12.1),
            "direction": .string("x"), "species_grade": .null,
        ], elementIDs: ["J-1"], evidence: ev(.measured, at: "2026-12-18T17:20:00Z", photos: ["IMG_014", "IMG_015"],
                                             reasons: ["species_grade": "No grade stamp visible"], byField: ["span_ft": .scan]),
           in: d)
        XCTAssertEqual(c1.count, 2)
        guard case .answerQuestion = c1[0], case .upsertMember(let j1) = c1[1] else { return XCTFail("\(c1)") }
        XCTAssertEqual(j1.values.widthIn, 1.5); XCTAssertEqual(j1.values.depthIn, 7.25)
        XCTAssertEqual(j1.values.spacingIn, 16); XCTAssertEqual(j1.values.spanFt, 12.1)
        XCTAssertEqual(j1.values.direction, .x); XCTAssertNil(j1.values.speciesGrade)
        XCTAssertEqual(j1.evidence.nullReasons, ["species_grade": "No grade stamp visible"])
        XCTAssertEqual(j1.evidence.methodByField, ["span_ft": .scan])
        XCTAssertEqual(j1.values.nominal, "2x8", "fields the question doesn't ask for are kept")
        try apply(c1, to: &d)

        // Q2 dimensions, null with a reason: nothing written to F-1.
        let c2 = try AnswerRecorder.record(q("stage1:Q2"), values: nil,
                                           nullReason: "Footing is below grade and could not be dug out during the visit",
                                           elementIDs: ["F-1"], evidence: ev(nil, at: "2026-12-18T17:32:00Z", photos: ["IMG_021"]), in: d)
        XCTAssertEqual(c2.count, 1)
        try apply(c2, to: &d)

        // Q3 choice: no element field is called "value", so only the answer.
        let c3 = try AnswerRecorder.record(q("stage1:Q3"), values: ["value": .string("Perpendicular to the wall, resting on it")],
                                           elementIDs: ["J-1", "W-5"], evidence: ev(.seen, at: "2026-12-18T17:22:00Z", photos: ["IMG_022"]), in: d)
        XCTAssertEqual(c3.count, 1)
        try apply(c3, to: &d)

        // Q4 dimensions: F-2's anchor bolt spacing.
        let c4 = try AnswerRecorder.record(q("stage1:Q4"), values: ["anchor_bolt_spacing_in": .number(48)],
                                           elementIDs: ["F-2"], evidence: ev(.measured, at: "2026-12-18T17:33:00Z", photos: ["IMG_020"]), in: d)
        guard c4.count == 2, case .upsertFoundation(let f2) = c4[1] else { return XCTFail("\(c4)") }
        XCTAssertEqual(f2.values.anchorBoltSpacingIn, 48)
        XCTAssertNil(f2.evidence.nullReasons["anchor_bolt_spacing_in"])
        try apply(c4, to: &d)

        // Q5 yes/no.
        let c5 = try AnswerRecorder.record(q("stage1:Q5"), values: ["value": .string("No")], elementIDs: ["RC-1"],
                                           evidence: ev(.seen, at: "2026-12-18T17:46:00Z", photos: ["IMG_023"]), in: d)
        try apply(c5, to: &d)

        XCTAssertEqual(d.answers.map(\.key), qs.map(\.key))
        for (a, q) in zip(d.answers, qs) { XCTAssertEqual(a.problems(for: q), [], a.key) }
        XCTAssertEqual(try answerElementMismatches(d), [])
        XCTAssertEqual(ReviewGate.recordProblems(d).map(\.0), [])
        let r = ReviewGate.evaluate(d)
        XCTAssertEqual(r.blocking, []); XCTAssertEqual(r.warnings, [])

        // Same answers as the sample package's site_answers.json (written by hand there).
        let sample = try readJSON(SiteAnswersFile.self, samplePackage.appendingPathComponent("site_answers.json")).answers
        XCTAssertEqual(d.answers.map(\.answer), sample.map(\.answer))
        XCTAssertEqual(d.answers.map(\.nullReasons), sample.map(\.nullReasons))
        XCTAssertEqual(d.answers.map(\.methodByField), sample.map(\.methodByField))
    }

    func testReAnsweringUpdatesBothPlaces() throws {
        var d = try sampleDraft()
        let q1 = try sampleQuestions().questions[0]
        let c = try AnswerRecorder.record(q1, values: [
            "width_in": .number(1.5), "depth_in": .number(9.25), "spacing_in": .number(24), "span_ft": .number(13),
            "direction": .string("y"), "species_grade": .string("DF No. 2"),
        ], elementIDs: ["J-1"], evidence: ev(.measured, at: "2026-12-18T17:40:00Z", photos: ["IMG_016"]), in: d)
        try apply(c, to: &d)
        let j1 = d.structure.members.first { $0.id == "J-1" }!
        XCTAssertEqual(j1.values.depthIn, 9.25); XCTAssertEqual(j1.values.speciesGrade, "DF No. 2")
        XCTAssertEqual(j1.evidence.nullReasons, [:], "species_grade has a value now")
        XCTAssertEqual(j1.evidence.methodByField, [:], "span_ft is taped now, like the rest")
        XCTAssertEqual(j1.evidence.photos, ["IMG_014", "IMG_015", "IMG_016"])
        XCTAssertEqual(d.answers.filter { $0.key == q1.key }.count, 1)
        XCTAssertEqual(try answerElementMismatches(d), [])
        XCTAssertEqual(ReviewGate.recordProblems(d).map(\.0), [])
    }

    func testRefusals() throws {
        let d = try sampleDraft()
        let q1 = try sampleQuestions().questions[0]
        let e = ev(.measured, at: "2026-12-18T17:40:00Z", photos: ["IMG_016"])
        XCTAssertThrowsError(try AnswerRecorder.record(q1, values: ["width_in": .number(1.5)], elementIDs: ["J-99"],
                                                       evidence: e, in: d)) {
            XCTAssertEqual($0 as? AnswerRecorder.RecordError, .unknownElement("J-99"))
        }
        XCTAssertThrowsError(try AnswerRecorder.record(q1, values: ["width_in": .string("two by")], elementIDs: ["J-1"],
                                                       evidence: e, in: d)) {
            XCTAssertEqual($0 as? AnswerRecorder.RecordError, .valueDoesNotFit(element: "J-1", field: "width_in"))
        }
        XCTAssertThrowsError(try AnswerRecorder.record(q1, values: ["colour": .string("red")], elementIDs: ["J-1"],
                                                       evidence: e, in: d)) {
            XCTAssertEqual($0 as? AnswerRecorder.RecordError, .unexpectedFields(["colour"]))
        }
        XCTAssertThrowsError(try AnswerRecorder.record(q1, values: nil, nullReason: "", elementIDs: [], evidence: e, in: d)) {
            XCTAssertEqual($0 as? AnswerRecorder.RecordError, .nullAnswerNeedsReason)
        }
    }

    func testMissingFieldsAreWrittenAsNull() throws {
        let d = try sampleDraft()
        let q1 = try sampleQuestions().questions[0]
        let c = try AnswerRecorder.record(q1, values: ["width_in": .number(1.5)], elementIDs: [],
                                          evidence: ev(.measured, at: "2026-12-18T17:40:00Z", photos: ["IMG_016"]), in: d)
        guard case .answerQuestion(let a) = c[0] else { return XCTFail() }
        XCTAssertEqual(a.answer?.count, 6)
        XCTAssertEqual(a.answer?["depth_in"], .null)
        XCTAssertFalse(a.problems(for: q1).isEmpty, "nulls without reasons still block at review")
    }
}
