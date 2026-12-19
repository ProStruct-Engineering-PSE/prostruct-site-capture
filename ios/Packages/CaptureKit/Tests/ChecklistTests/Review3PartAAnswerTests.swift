import Foundation
import XCTest
import CaptureModels
@testable import Checklist

/// Round 3 review, Part A: an office question that asks for one of the round 3 values (the fields the plan generator
/// has a path for) must reach the record it names, like every older value does.
final class Review3PartAAnswerTests: XCTestCase {
    private func ev(reasons: [String: String] = [:]) -> Evidence {
        Evidence(method: .seen, methodByField: [:], photos: [], recordedBy: "ENG-0007",
                 recordedAt: "2026-12-18T18:00:00Z", nullReasons: reasons)
    }

    private func question(_ fields: [String]) throws -> SiteQuestion {
        var q = try sampleQuestions().questions[0]
        q.answerFields = fields
        return q
    }

    /// F-2 in the sample says "sill_species: null, No grade stamp visible". The answer to an office question then
    /// gives the species: the record must take it, or the package says two different things.
    func testReview3_AnswerReplacesAnOptionalValueThatWasNullWithAReason() throws {
        var d = try sampleDraft()
        d.answers = []
        let before = try XCTUnwrap(d.structure.foundations.first { $0.id == "F-2" })
        XCTAssertNil(before.values.sillSpecies)
        XCTAssertNotNil(before.evidence.nullReasons["sill_species"])
        let changes = try AnswerRecorder.record(try question(["sill_species"]), values: ["sill_species": .string("hem_fir")],
                                                elementIDs: ["F-2"], evidence: ev(), in: d)
        try apply(changes, to: &d)
        let after = try XCTUnwrap(d.structure.foundations.first { $0.id == "F-2" })
        XCTAssertEqual(after.values.sillSpecies, .hemFir)
        XCTAssertNil(after.evidence.nullReasons["sill_species"])
        XCTAssertEqual(after.evidenceProblems(), [])
        XCTAssertEqual(try answerElementMismatches(d), [], "the answer and the record say the same")
    }

    /// A record from before round 3 has no such field at all: the answer still lands on it.
    func testReview3_AnswerFillsAnOptionalValueThatWasNeverRecorded() throws {
        var d = try sampleDraft()
        d.answers = []
        let i = try XCTUnwrap(d.floorplan.buildings.indices.first)
        d.floorplan.buildings[i].values.exteriorWallFinish = nil
        d.floorplan.buildings[i].evidence.nullReasons["exterior_wall_finish"] = nil
        let id = d.floorplan.buildings[i].id
        let changes = try AnswerRecorder.record(try question(["exterior_wall_finish"]),
                                                values: ["exterior_wall_finish": .string("stucco")],
                                                elementIDs: [id], evidence: ev(), in: d)
        try apply(changes, to: &d)
        XCTAssertEqual(d.floorplan.buildings[i].values.exteriorWallFinish, .stucco)
        XCTAssertEqual(d.floorplan.buildings[i].evidenceProblems(), [])
    }

    /// "Can't check" as the answer: the record's value goes to null with the answer's reason.
    func testReview3_NullAnswerFieldClosesTheOptionalValueWithItsReason() throws {
        var d = try sampleDraft()
        d.answers = []
        let changes = try AnswerRecorder.record(try question(["sill_species"]), values: ["sill_species": .null],
                                                elementIDs: ["F-1"],
                                                evidence: ev(reasons: ["sill_species": "Stamp painted over"]), in: d)
        try apply(changes, to: &d)
        let f1 = try XCTUnwrap(d.structure.foundations.first { $0.id == "F-1" })
        XCTAssertNil(f1.values.sillSpecies)
        XCTAssertEqual(f1.evidence.nullReasons["sill_species"], "Stamp painted over")
        XCTAssertEqual(f1.evidenceProblems(), [])
        XCTAssertEqual(try answerElementMismatches(d), [])
    }

    /// A word that is not one of the choices is refused, as for the older fields.
    func testReview3_AnOptionalValueThatDoesNotFitIsRefused() throws {
        var d = try sampleDraft()
        d.answers = []
        XCTAssertThrowsError(try AnswerRecorder.record(try question(["sill_species"]),
                                                       values: ["sill_species": .string("unknown")],
                                                       elementIDs: ["F-2"], evidence: ev(), in: d))
    }

    /// A field the record's kind does not have is still "no overlap": nothing is written to the record.
    func testReview3_AFieldOfAnotherKindOfRecordIsStillNoOverlap() throws {
        var d = try sampleDraft()
        d.answers = []
        let changes = try AnswerRecorder.record(try question(["exterior_wall_finish"]),
                                                values: ["exterior_wall_finish": .string("stucco")],
                                                elementIDs: ["F-2"], evidence: ev(), in: d)
        XCTAssertEqual(changes.count, 1)
    }
}
