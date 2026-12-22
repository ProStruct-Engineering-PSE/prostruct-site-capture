import Foundation
import XCTest
import CaptureModels
@testable import Checklist

func fableItem(_ id: String, title: String = "Attic over the kitchen: ceiling joists", required: Bool = true,
               source: ChecklistFile.Source = .fable) -> ChecklistResponse.Item {
    try! JSONDecoder().decode(ChecklistResponse.Item.self, from: Data("""
    {"id": "\(id)", "source": "\(source.rawValue)", "section": "Fable", "title": "\(title)", "where": "Attic, above kitchen",
     "how": "photo", "values": ["width_in", "depth_in"], "why": "Needed for the new beam's load path", "required": \(required)}
    """.utf8))
}

final class ChecklistMergeTests: XCTestCase {
    func testOrderIsStandardThenQuestionsThenFable() throws {
        let std = try StandardChecklists.list(for: .remodel).items
        let merged = ChecklistMerge.merge(standard: std, questions: try sampleQuestions(),
                                          fable: [fableItem("FB-1"), fableItem("FB-2", required: false)])
        XCTAssertEqual(merged.map(\.id), std.map(\.id) + (1...5).map { "PG-stage1:Q\($0)" } + ["FB-1", "FB-2"])
        XCTAssertEqual(merged.last?.required, false, "Fable marks required or optional")
        XCTAssertEqual(merged.last?.source, .fable)
        XCTAssertEqual(merged.last?.where, "Attic, above kitchen")
    }

    func testStandardItemsAreNeverRemovedOrChanged() throws {
        let std = try StandardChecklists.list(for: .adu).items
        // Fable repeats FR-2 (marked optional), repeats itself, and repeats a plan gen item.
        let fable = [fableItem("FR-2", title: "Something else", required: false), fableItem("FB-1"),
                     fableItem("FB-1"), fableItem("PG-stage1:Q1")]
        let merged = ChecklistMerge.merge(standard: std, questions: try sampleQuestions(), fable: fable)
        XCTAssertEqual(merged.count, std.count + 5 + 1)
        for (m, s) in zip(merged, std) {
            var withoutMark = m
            withoutMark.alsoAskedBy = []
            XCTAssertEqual(withoutMark, s, "standard item \(s.id) unchanged")
        }
        let fr2 = merged.first { $0.id == "FR-2" }!
        XCTAssertEqual(fr2.alsoAskedBy, [.fable])
        XCTAssertTrue(fr2.required, "Fable can't make a standard item optional")
        XCTAssertEqual(fr2.title, std.first { $0.id == "FR-2" }!.title)
        XCTAssertEqual(merged.first { $0.id == "PG-stage1:Q1" }!.alsoAskedBy, [.fable])
        XCTAssertEqual(merged.filter { $0.id == "FB-1" }.count, 1)
    }

    func testNoQuestionsAndNoFable() throws {
        let std = try StandardChecklists.list(for: .garageConversion).items
        XCTAssertEqual(ChecklistMerge.merge(standard: std, questions: nil, fable: []), std)
    }

    /// The server folds Fable's repeats into standard items (`also_asked_by`); the app gets the same marks back.
    func testFableItemsFromServerResponse() throws {
        var fr2 = fableItem("FR-2", source: .standard)
        fr2.alsoAskedBy = [.fable]
        let plain = fableItem("FR-1", source: .standard)
        // ChecklistResponse has no public memberwise init: build it as the server sends it.
        let items = String(decoding: try JSONEncoder().encode([plain, fr2, fableItem("FB-1")]), as: UTF8.self)
        let response = try JSONDecoder().decode(ChecklistResponse.self, from: Data("""
        {"project_number": "0000000001", "job_type": "remodel", "standard_list_version": "0.1-draft", "items": \(items),
         "questions": null, "question_set_id": null, "fable": {"status": "ok", "schema_version": "1", "error_code": null}}
        """.utf8))
        let f = ChecklistMerge.fableItems(from: response)
        XCTAssertEqual(f.map(\.id), ["FR-2", "FB-1"])
        XCTAssertTrue(f.allSatisfy { $0.source == .fable })
        let merged = ChecklistMerge.merge(standard: try StandardChecklists.list(for: .remodel).items, questions: nil, fable: f)
        XCTAssertEqual(merged.first { $0.id == "FR-2" }?.alsoAskedBy, [.fable])
        XCTAssertEqual(merged.first { $0.id == "FR-1" }?.alsoAskedBy, [])
        XCTAssertEqual(merged.last?.id, "FB-1")
    }

    func testFableItemWithoutSectionGetsOne() throws {
        var f = fableItem("FB-9")
        f.section = ""
        let merged = ChecklistMerge.merge(standard: [], questions: nil, fable: [f])
        XCTAssertEqual(merged.first?.section, "Fable")
    }

    /// Same fixture as the server's checklist-provider.test.ts: both merges give the same IDs and marks.
    func testSharedFixture() throws {
        let fx = try readJSON(JSONValue.self, repoRoot.appendingPathComponent("shared/checklists/fixtures/merge-cases.json"))
        guard case .array(let cases)? = fx.objectValue?["cases"] else { return XCTFail("no cases") }
        XCTAssertEqual(cases.count, 6)
        for c in cases.compactMap(\.objectValue) {
            let name = c["name"]?.stringValue ?? "?"
            let jobType = try XCTUnwrap(JobType(rawValue: c["job_type"]?.stringValue ?? ""))
            var questions: SiteQuestionSet?
            switch c["questions"] {
            case .string(let path)?:
                questions = try SiteQuestionsFormat.readQuestions(Data(contentsOf: repoRoot.appendingPathComponent(path)))
            case .object(let o)?:
                questions = try SiteQuestionsFormat.readQuestions(JSONEncoder().encode(JSONValue.object(o)))
            default: questions = nil
            }
            let fable = try JSONDecoder().decode([ChecklistResponse.Item].self, from: JSONEncoder().encode(c["fable"]!))
            let std = try StandardChecklists.list(for: jobType).items
            let merged = ChecklistMerge.merge(standard: std, questions: questions, fable: fable)
            guard case .array(let tail)? = c["expected_ids_after_standard"] else { return XCTFail(name) }
            XCTAssertEqual(merged.map(\.id), std.map(\.id) + tail.compactMap(\.stringValue), name)
            var marks: [String: [String]] = [:]
            for e in merged where !e.alsoAskedBy.isEmpty { marks[e.id] = e.alsoAskedBy.map(\.rawValue) }
            let expected = (c["expected_also_asked_by"]?.objectValue ?? [:]).mapValues {
                ($0.arrayValue ?? []).compactMap(\.stringValue)
            }
            XCTAssertEqual(marks, expected, name)
        }
    }
}

private extension JSONValue {
    var arrayValue: [JSONValue]? { if case .array(let a) = self { return a } else { return nil } }
}
