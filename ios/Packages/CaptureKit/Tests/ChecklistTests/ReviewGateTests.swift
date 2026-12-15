import Foundation
import XCTest
import CaptureModels
@testable import Checklist

final class ReviewGateTests: XCTestCase {
    func testCompleteSampleVisitCanSeal() throws {
        let r = ReviewGate.evaluate(try sampleDraft())
        XCTAssertEqual(r.blocking, [])
        XCTAssertEqual(r.warnings, [])
        XCTAssertTrue(r.canSeal)
    }

    func testEmptyVisitIsBlockedByEveryRequiredItemAndQuestion() throws {
        let d = try emptyDraft(questions: try sampleQuestions())
        let r = ReviewGate.evaluate(d)
        XCTAssertFalse(r.canSeal)
        let required = d.checklist.filter { $0.required && $0.source == .standard }.map(\.id)
        XCTAssertEqual(r.blocking.compactMap(\.itemID), required + (1...5).map { "PG-stage1:Q\($0)" })
        XCTAssertTrue(r.blocking.allSatisfy { $0.code == .reviewRequiredMissing })
        XCTAssertFalse(r.blocking.contains { $0.itemID == "DM-1" }, "optional items never block")
        XCTAssertTrue(r.blocking.first { $0.itemID == "RF-3" }!.message.contains("not present"))
    }

    func testClosingNeedsAReason() throws {
        var d = try sampleDraft()
        d.progress["FN-2"] = ItemProgress(status: .closedWithReason, reason: " ")
        d.progress["RF-3"] = ItemProgress(status: .closedWithReason, reason: "not present")
        d.progress["WA-1"] = ItemProgress(status: .notDone)
        let r = ReviewGate.evaluate(d)
        XCTAssertEqual(r.blocking.compactMap(\.itemID), ["FN-2", "WA-1"])
    }

    func testEveryQuestionNeedsAnAnswerThatClosesIt() throws {
        var d = try sampleDraft()
        d.answers.removeAll { $0.key == "stage1:Q3" }
        d.answers[0].photos = []                     // Q1 requires a photo
        d.answers[0].answer?["width_in"] = .null     // null without a reason
        let r = ReviewGate.evaluate(d)
        XCTAssertEqual(Set(r.blocking.compactMap(\.itemID)), ["PG-stage1:Q1", "PG-stage1:Q3"])
        XCTAssertEqual(r.blocking.filter { $0.itemID == "PG-stage1:Q1" }.count, 2)
        // Note: J-1 still holds 1.5, so the two places now differ; AnswerRecorder makes that impossible.
    }

    func testAnswerDifferentFromAssumptionWarns() throws {
        var d = try sampleDraft()
        let i = d.answers.firstIndex { $0.key == "stage1:Q5" }!
        d.answers[i].answer = ["value": .string("Yes")]
        let r = ReviewGate.evaluate(d)
        XCTAssertTrue(r.canSeal, "a warning, not a block")
        XCTAssertEqual(r.warnings.map(\.itemID), ["PG-stage1:Q5"])
        XCTAssertTrue(r.warnings[0].message.contains("No, asphalt shingles"))
    }

    /// The lead's SiteAnswer.differsFromAssumption says the sample Q1 answer (1.5 x 7.25 at 16, span 12.1) differs
    /// from "2x8 at 16 in on center"; it doesn't (a 2x8 is 1.5 x 7.25). The gate uses its own comparison.
    func testAssumptionComparison() throws {
        let qs = try sampleQuestions().questions
        let d = try sampleDraft()
        let q1 = qs[0], a1 = d.answers[0]
        XCTAssertEqual(a1.differsFromAssumption(q1), false, "one shared rule since the lead adopted it")
        XCTAssertEqual(ReviewGate.differsFromAssumption(a1, q1), false)
        var bigger = a1
        bigger.answer?["depth_in"] = .number(9.25)
        XCTAssertEqual(ReviewGate.differsFromAssumption(bigger, q1), true, "a 2x10 is not a 2x8")
        var wider = a1
        wider.answer?["spacing_in"] = .number(24)
        XCTAssertEqual(ReviewGate.differsFromAssumption(wider, q1), true)
        let q2 = qs[1]
        var a2 = d.answers[1]
        a2.answer = ["footing_width_in": .number(12), "footing_depth_in": .number(18)]
        XCTAssertEqual(ReviewGate.differsFromAssumption(a2, q2), false)
        a2.answer = ["footing_width_in": .number(12), "footing_depth_in": .number(24)]
        XCTAssertEqual(ReviewGate.differsFromAssumption(a2, q2), true)
        a2.answer = nil
        XCTAssertNil(ReviewGate.differsFromAssumption(a2, q2))
        XCTAssertNil(ReviewGate.differsFromAssumption(d.answers[3], qs[3]), "no assumption")
    }

    func testRecordsNeedMethodsAndNullReasons() throws {
        var d = try sampleDraft()
        d.structure.members[0].evidence.nullReasons = [:]   // species_grade null, no reason
        d.site.utilities[1].values.wallID = nil              // water heater: no wall, no reason
        let r = ReviewGate.evaluate(d)
        XCTAssertEqual(r.blocking.map(\.elementID), ["U-2", "J-1"])
        XCTAssertTrue(r.blocking[0].message.contains("water heater"))
        XCTAssertEqual(r.blocking[1].code, .packageInvalid)
        d.site.utilities[1].evidence.nullReasons["wall_id"] = "Water heater is in a closet on no scanned wall"
        XCTAssertEqual(ReviewGate.evaluate(d).blocking.map(\.elementID), ["J-1"])
    }

    func testWallToBeRemovedNeedsASource() throws {
        var d = try sampleDraft()
        let i = d.floorplan.walls.firstIndex { $0.values.status == .toBeRemoved }!
        d.floorplan.walls[i].values.removalSource = RemovalSource(kind: .planSheet, ref: "  ")
        let r = ReviewGate.evaluate(d)
        XCTAssertEqual(r.blocking.map(\.elementID), [d.floorplan.walls[i].id])
    }

    func testTwoTapeChecksPerBuilding() throws {
        var d = try sampleDraft()
        d.measurements.measurements.removeAll { $0.id == "M-2" }
        d.floorplan.buildings[0].values.tapeCheckIDs = ["M-1"]
        let r = ReviewGate.evaluate(d)
        XCTAssertEqual(r.blocking.map(\.elementID), ["B-1"])
        XCTAssertTrue(r.blocking[0].message.contains("(1 so far)"))
    }

    func testScaleCheckWarnsOver1InchOr2Percent() throws {
        func check(_ tape: Double, _ plan: Double) throws -> [ReviewIssue] {
            var d = try sampleDraft()
            d.measurements.measurements[0].values.lengthFt = tape
            d.measurements.measurements[0].values.planLengthFt = plan
            d.measurements.measurements[0].values.differenceIn = nil
            return ReviewGate.evaluate(d).warnings
        }
        XCTAssertEqual(try check(40, 39.5), [], "6 in on 40 ft is under 2% (9.6 in)")
        XCTAssertEqual(try check(40, 39.1).map(\.elementID), ["M-1"], "10.8 in on 40 ft is over 2%")
        XCTAssertEqual(try check(3, 2.9).map(\.elementID), ["M-1"], "1.2 in on 3 ft is over 1 in")
        XCTAssertEqual(try check(3, 2.95), [], "0.6 in is within 1 in")
    }

    func testSealedVisitCannotSealAgain() throws {
        var d = try sampleDraft()
        d.state = .sealed
        XCTAssertFalse(ReviewGate.evaluate(d).canSeal)
    }
}
