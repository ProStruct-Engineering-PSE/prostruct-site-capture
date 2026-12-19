import Foundation
import XCTest
@testable import CaptureModels

/// Repo root, found from this file's path (ios/Packages/CaptureKit/Tests/CaptureModelsTests/...).
let repoRoot: URL = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
let samplePackage = repoRoot.appendingPathComponent("samples/packages/0000000001/V20261218-K7Q2M9XA")
let correctionPackage = repoRoot.appendingPathComponent("samples/packages/0000000001/V20261222-P3R8T2WC")

func json(_ url: URL) throws -> JSONValue { try JSONDecoder().decode(JSONValue.self, from: Data(contentsOf: url)) }

/// Decode with a Swift type, encode again, compare as JSON trees (key order and number style don't matter).
func assertRoundTrip<T: Codable>(_ type: T.Type, _ url: URL, ignoring: Set<String> = [],
                                  file: StaticString = #filePath, line: UInt = #line) throws {
    let data = try Data(contentsOf: url)
    let decoded = try JSONDecoder().decode(T.self, from: data)
    let back = try JSONDecoder().decode(JSONValue.self, from: PackageJSON.encode(decoded))
    var original = try JSONDecoder().decode(JSONValue.self, from: data)
    if case .object(var o) = original { for k in ignoring { o[k] = nil }; original = .object(o) }
    if back != original {
        XCTFail("\(url.lastPathComponent) does not round-trip:\n\(diff(original, back))", file: file, line: line)
    }
}

func diff(_ a: JSONValue, _ b: JSONValue, path: String = "$") -> String {
    switch (a, b) {
    case (.object(let x), .object(let y)):
        var out = ""
        for k in Set(x.keys).union(y.keys).sorted() {
            switch (x[k], y[k]) {
            case (nil, _): out += "\(path).\(k): only in Swift output\n"
            case (_, nil): out += "\(path).\(k): missing from Swift output\n"
            case (let p?, let q?): out += diff(p, q, path: "\(path).\(k)")
            }
        }
        return out
    case (.array(let x), .array(let y)):
        if x.count != y.count { return "\(path): array length \(x.count) vs \(y.count)\n" }
        return zip(x, y).enumerated().map { diff($1.0, $1.1, path: "\(path)[\($0)]") }.joined()
    default:
        return a == b ? "" : "\(path): \(a) vs \(b)\n"
    }
}

final class PackageRoundTripTests: XCTestCase {
    func testEveryPackageFileRoundTrips() throws {
        for pkg in [samplePackage, correctionPackage] {
            try assertRoundTrip(Manifest.self, pkg.appendingPathComponent("manifest.json"))
            try assertRoundTrip(FloorplanFile.self, pkg.appendingPathComponent("floorplan.json"))
            try assertRoundTrip(StructureFile.self, pkg.appendingPathComponent("structure.json"))
            try assertRoundTrip(SiteFile.self, pkg.appendingPathComponent("site.json"))
            try assertRoundTrip(MeasurementsFile.self, pkg.appendingPathComponent("measurements.json"))
            try assertRoundTrip(ChecklistFile.self, pkg.appendingPathComponent("checklist.json"))
            try assertRoundTrip(SiteAnswersFile.self, pkg.appendingPathComponent("site_answers.json"))
            try assertRoundTrip(FramingPlanFile.self, pkg.appendingPathComponent("framing_plan.json"))
            for name in try FileManager.default.contentsOfDirectory(atPath: pkg.appendingPathComponent("photos").path)
            where name.hasSuffix(".json") {
                try assertRoundTrip(PhotoMeta.self, pkg.appendingPathComponent("photos/\(name)"))
            }
            for name in try FileManager.default.contentsOfDirectory(atPath: pkg.appendingPathComponent("notes").path)
            where name.hasSuffix(".json") {
                try assertRoundTrip(NoteMeta.self, pkg.appendingPathComponent("notes/\(name)"))
            }
        }
    }

    func testUtsavsAnswerSampleRoundTrips() throws {
        // Only his "_note" (sample label) is not carried; every real field must round-trip.
        try assertRoundTrip(SiteAnswersFile.self, repoRoot.appendingPathComponent("samples/site_answers_SAMPLE_v2.json"),
                            ignoring: ["_note"])
    }

    func testValueFieldsMatchSchema() throws {
        // valueFields in Swift must equal the x-value fields in the JSON schema.
        let dir = repoRoot.appendingPathComponent("contracts/package-schema/v0.1")
        func xValues(_ file: String, _ list: String) throws -> Set<String> {
            guard case .object(let s) = try json(dir.appendingPathComponent(file)),
                  case .object(let props)? = s["properties"], case .object(let arr)? = props[list],
                  case .object(let items)? = arr["items"], case .object(let p)? = items["properties"] else {
                XCTFail("schema shape"); return []
            }
            return Set(p.compactMap { k, v in v.objectValue?["x-value"] == .bool(true) ? k : nil })
        }
        let pairs: [(String, String, [String])] = [
            ("floorplan.schema.json", "buildings", BuildingValues.valueFields),
            ("floorplan.schema.json", "floors", FloorValues.valueFields),
            ("floorplan.schema.json", "wall_types", WallTypeValues.valueFields),
            ("floorplan.schema.json", "walls", WallValues.valueFields),
            ("floorplan.schema.json", "openings", OpeningValues.valueFields),
            ("floorplan.schema.json", "rooms", RoomValues.valueFields),
            ("structure.schema.json", "members", MemberValues.valueFields),
            ("structure.schema.json", "foundations", FoundationValues.valueFields),
            ("structure.schema.json", "sheathing", SheathingValues.valueFields),
            ("structure.schema.json", "hardware", HardwareValues.valueFields),
            ("structure.schema.json", "chimneys", ChimneyValues.valueFields),
            ("structure.schema.json", "roofing", RoofingValues.valueFields),
            ("site.schema.json", "ground_slopes", GroundSlopeValues.valueFields),
            ("site.schema.json", "property_lines", PropertyLineValues.valueFields),
            ("site.schema.json", "nearby_structures", NearbyStructureValues.valueFields),
            ("site.schema.json", "utilities", UtilityValues.valueFields),
            ("measurements.schema.json", "measurements", MeasurementValues.valueFields),
        ]
        for (file, list, swift) in pairs {
            XCTAssertEqual(try xValues(file, list), Set(swift), "\(file) \(list)")
        }
    }

    func testEvidenceRulesMatchValidator() throws {
        let s = try JSONDecoder().decode(StructureFile.self,
                                         from: Data(contentsOf: samplePackage.appendingPathComponent("structure.json")))
        for m in s.members { XCTAssertEqual(m.evidenceProblems(), [], m.id) }
        var j = s.members[0]
        j.evidence.nullReasons = [:]
        XCTAssertEqual(j.evidenceProblems(), ["J-1: 'species_grade' is null without a reason"])
        j = s.members[0]
        j.evidence.methodByField["width_in"] = .measured
        XCTAssertTrue(j.evidenceProblems().contains("J-1: method_by_field 'width_in' repeats the main method"))
    }

    func testNullValuesAreWrittenAsNull() throws {
        let rec = Record(id: "J-9", values: MemberValues(type: .joist, floorID: .first, location: "Test"),
                         evidence: Evidence(method: nil, recordedBy: "ENG-0007", recordedAt: "2026-12-18T17:00:00Z"))
        guard case .object(let o) = try PackageJSON.tree(rec) else { return XCTFail() }
        XCTAssertEqual(o["span_ft"], .null)
        XCTAssertEqual(o["method"], .null)
        XCTAssertNil(o["carried_from_visit"], "only written in corrections")
    }
}

final class UnitsTests: XCTestCase {
    func testFeetInchesFormat() {
        XCTAssertEqual(Units.feetInches(12.1042), "12' 1 1/4\"")
        XCTAssertEqual(Units.feetInches(8), "8' 0\"")
        XCTAssertEqual(Units.feetInches(0.0417), "0' 1/2\"")
        XCTAssertEqual(Units.feetInches(18.0469), "18' 0 9/16\"")
        XCTAssertEqual(try XCTUnwrap(Units.parseFeet("18' 0 9/16\"")), 18.0469, accuracy: 0.001)
        XCTAssertEqual(Units.inchesText(7.25), "7 1/4\"")
        XCTAssertEqual(Units.inchesText(1.5), "1 1/2\"")
    }

    func testParseFeet() {
        XCTAssertEqual(Units.parseFeet("12' 1 1/4\"")!, 12 + 1.25 / 12, accuracy: 1e-9)
        XCTAssertEqual(Units.parseFeet("12'1.25\"")!, 12 + 1.25 / 12, accuracy: 1e-9)
        XCTAssertEqual(Units.parseFeet("12 1 1/4")!, 12 + 1.25 / 12, accuracy: 1e-9)
        XCTAssertEqual(Units.parseFeet("12.1")!, 12.1, accuracy: 1e-9)
        XCTAssertEqual(Units.parseFeet("145.25\"")!, 145.25 / 12, accuracy: 1e-9)
        XCTAssertEqual(Units.parseFeet("12'")!, 12, accuracy: 1e-9)
        XCTAssertNil(Units.parseFeet("abc"))
        XCTAssertNil(Units.parseFeet("12' 13\""), "13 inches is not a valid inch part")
        XCTAssertNil(Units.parseFeet(""))
    }

    func testParseInches() {
        XCTAssertEqual(Units.parseInches("7 1/4")!, 7.25, accuracy: 1e-9)
        XCTAssertEqual(Units.parseInches("1/2\"")!, 0.5, accuracy: 1e-9)
        XCTAssertNil(Units.parseInches("1/0"))
    }

    func testRoundTripThroughDisplay() {
        for v in stride(from: 0.0, through: 40, by: 0.37) {
            let back = Units.parseFeet(Units.feetInches(v))!
            XCTAssertEqual(back, v, accuracy: 1.0 / 16 / 12 / 2 + 1e-9, "\(v)")
        }
    }

    func testLumberSizes() {
        XCTAssertEqual(Units.actualLumberSize(nominal: "2x8")!.depth, 7.25)
        XCTAssertEqual(Units.actualLumberSize(nominal: "4x4")!.width, 3.5)
        XCTAssertNil(Units.actualLumberSize(nominal: "2x5"))
    }
}

final class IdentifierTests: XCTestCase {
    struct Fixed: RandomNumberGenerator {
        var state: UInt64 = 42
        mutating func next() -> UInt64 { state = state &* 6364136223846793005 &+ 1; return state }
    }

    func testVisitIDShape() {
        var g = Fixed()
        let date = Timestamps.date("2026-12-18T17:02:00Z")!
        let id = Identifiers.newVisitID(date: date, timeZone: TimeZone(identifier: "UTC")!, using: &g)
        XCTAssertTrue(id.hasPrefix("V20261218-"))
        XCTAssertTrue(Identifiers.isVisitID(id), id)
        XCTAssertFalse(Identifiers.isVisitID("VISIT-001"))
        XCTAssertNotEqual(Identifiers.newVisitID(), Identifiers.newVisitID())
    }

    func testNextIDs() {
        XCTAssertEqual(Identifiers.next(prefix: .wall, existing: ["W-1", "W-14", "WT-2"]), "W-15")
        XCTAssertEqual(Identifiers.next(prefix: .wallType, existing: ["W-1"]), "WT-1")
        XCTAssertEqual(Identifiers.photoID(14), "IMG_014")
        XCTAssertEqual(Identifiers.photoID(1234), "IMG_1234")
        XCTAssertTrue(Identifiers.isProjectNumber("0000000001"))
        XCTAssertFalse(Identifiers.isProjectNumber("123"))
    }

    func testDirection() throws {
        XCTAssertEqual(Direction.fromDegrees(180), .x)
        XCTAssertEqual(Direction.fromDegrees(-90), .y)
        XCTAssertEqual(Direction.fromDegrees(30), .degrees(30))
        XCTAssertThrowsError(try JSONDecoder().decode([Direction].self, from: Data("[\"north\"]".utf8)))
        XCTAssertThrowsError(try JSONDecoder().decode([Direction].self, from: Data("[400]".utf8)))
    }
}

final class SiteQuestionTests: XCTestCase {
    let questionsURL = repoRoot.appendingPathComponent("samples/site_questions_SAMPLE_v2.json")

    func testReadsUtsavsSample() throws {
        let set = try SiteQuestionsFormat.readQuestions(Data(contentsOf: questionsURL))
        XCTAssertEqual(set.questionSetID, "QS-0000000001-001")
        XCTAssertEqual(set.siteVisitQuestions.count, 5)
        XCTAssertEqual(set.questions[0].form.kind, .values)
        XCTAssertEqual(set.questions[0].form.fields.map(\.kind), [.inches, .inches, .inches, .feet, .direction, .text])
        XCTAssertEqual(set.questions[2].form.kind, .choice)
        XCTAssertEqual(set.questions[4].form.choices, ["Yes", "No"])
    }

    func testRejectsUnknownVersionAndFormat() throws {
        var raw = try String(contentsOf: questionsURL, encoding: .utf8)
        raw = raw.replacingOccurrences(of: "\"0.2-draft\"", with: "\"0.9\"")
        XCTAssertThrowsError(try SiteQuestionsFormat.readQuestions(Data(raw.utf8))) {
            XCTAssertEqual($0 as? SiteQuestionsFormat.ReadError, .unsupportedVersion("0.9"))
        }
        XCTAssertThrowsError(try SiteQuestionsFormat.readQuestions(Data("{\"format\":\"x\"}".utf8)))
    }

    func testUnknownTypeBecomesPlainTextNeverDropped() throws {
        var raw = try String(contentsOf: questionsURL, encoding: .utf8)
        raw = raw.replacingOccurrences(of: "\"answer_type\": \"choice\"", with: "\"answer_type\": \"sketch\"")
        let set = try SiteQuestionsFormat.readQuestions(Data(raw.utf8))
        XCTAssertEqual(set.siteVisitQuestions.count, 5)
        XCTAssertEqual(set.questions[2].form.kind, .plainText)
        XCTAssertEqual(set.questions[2].form.unknownType, "sketch")
    }

    func testOnlySiteVisitQuestionsGoToEngineer() throws {
        var raw = try String(contentsOf: questionsURL, encoding: .utf8)
        if let r = raw.range(of: "\"who_can_answer\": \"site visit\"") {
            raw.replaceSubrange(r, with: "\"who_can_answer\": \"The owner\"")
        }
        let set = try SiteQuestionsFormat.readQuestions(Data(raw.utf8))
        XCTAssertEqual(set.siteVisitQuestions.count, 4)
    }

    func testAnswerRules() throws {
        let set = try SiteQuestionsFormat.readQuestions(Data(contentsOf: questionsURL))
        let answers = try SiteQuestionsFormat.readAnswers(Data(contentsOf: samplePackage.appendingPathComponent("site_answers.json")))
        for q in set.siteVisitQuestions {
            let a = try XCTUnwrap(answers.answers.first { $0.key == q.key })
            XCTAssertEqual(a.problems(for: q), [], q.key)
        }
        var a = answers.answers[0]
        a.question = "Joist size?"
        XCTAssertTrue(a.problems(for: set.questions[0]).contains("question text must be returned exactly"))
        a = answers.answers[0]
        a.photos = []
        XCTAssertTrue(a.problems(for: set.questions[0]).contains("a photo is required, or say why there is none"))
        a.photoNullReason = "Joists covered by ceiling; no access hole"
        XCTAssertFalse(a.problems(for: set.questions[0]).contains("a photo is required, or say why there is none"))
        a = answers.answers[1]
        a.nullReason = nil
        XCTAssertEqual(a.problems(for: set.questions[1]), ["a null answer needs a reason"])
        // An answer equal to the assumption is allowed (the form never pre-fills it).
        a = answers.answers[4]
        a.answer = ["value": .string("No")]
        XCTAssertEqual(a.problems(for: set.questions[4]), [])
    }

    func testAssumptionComparison() throws {
        let set = try SiteQuestionsFormat.readQuestions(Data(contentsOf: questionsURL))
        let answers = try SiteQuestionsFormat.readAnswers(Data(contentsOf: samplePackage.appendingPathComponent("site_answers.json")))
        // Q5 assumed "No, asphalt shingles", answered "No": same.
        XCTAssertEqual(answers.answers[4].differsFromAssumption(set.questions[4]), false)
        // Q1 assumed "2x8 at 16 in" and answered 1.5 x 7.25 at 16: the same size, no re-check.
        XCTAssertEqual(answers.answers[0].differsFromAssumption(set.questions[0]), false)
        // A 2x10 answer differs.
        var bigger = answers.answers[0]
        bigger.answer?["depth_in"] = .number(9.25)
        XCTAssertEqual(bigger.differsFromAssumption(set.questions[0]), true)
        // Q3 has no assumption.
        XCTAssertNil(answers.answers[2].differsFromAssumption(set.questions[2]))
    }
}

final class ContractTests: XCTestCase {
    func testErrorCodesMatchContract() throws {
        guard case .object(let o) = try json(repoRoot.appendingPathComponent("contracts/errors.json")),
              case .object(let codes)? = o["codes"] else { return XCTFail() }
        XCTAssertEqual(Set(codes.keys), Set(ErrorCode.allCases.map(\.rawValue)))
        XCTAssertEqual(ErrorCode.authSessionExpired.retry, .user)
    }

    func testLogEventsMatchContract() throws {
        guard case .object(let o) = try json(repoRoot.appendingPathComponent("contracts/log-events.json")),
              case .array(let ev)? = o["events"] else { return XCTFail() }
        XCTAssertEqual(Set(ev.compactMap(\.stringValue)), Set(LogEvent.allCases.map(\.rawValue)))
        XCTAssertTrue(LogPolicy.neverLogFields.contains("transcript"))
        XCTAssertTrue(LogPolicy.neverLogFields.contains("gps"))
    }

    func testStandInsListed() {
        XCTAssertTrue(StandIn.allCases.contains(.questionSource))
        XCTAssertFalse(StandIn.questionSource.provider.isEmpty)
    }
}
