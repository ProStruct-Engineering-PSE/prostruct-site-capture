import Foundation
import XCTest
import CaptureModels
@testable import Checklist

/// Repo root, found from this file's path (ios/Packages/CaptureKit/Tests/ChecklistTests/...).
let repoRoot: URL = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
let samplePackage = repoRoot.appendingPathComponent("samples/packages/0000000001/V20261218-K7Q2M9XA")
let sampleQuestionsURL = repoRoot.appendingPathComponent("samples/site_questions_SAMPLE_v2.json")

func readJSON<T: Decodable>(_ type: T.Type, _ url: URL) throws -> T {
    try JSONDecoder().decode(T.self, from: Data(contentsOf: url))
}

func sampleQuestions() throws -> SiteQuestionSet {
    try SiteQuestionsFormat.readQuestions(Data(contentsOf: sampleQuestionsURL))
}

func emptyDraft(jobType: JobType = .remodel, questions: SiteQuestionSet? = nil,
                fable: [ChecklistResponse.Item] = []) throws -> VisitDraft {
    let std = try StandardChecklists.list(for: jobType)
    return VisitDraft(visitID: "V20261218-K7Q2M9XA",
                      project: ProjectRef(projectNumber: "0000000001", address: "100 Example Street", jobType: jobType),
                      engineer: EngineerRef(engineerID: "ENG-0007", name: "Sample Engineer (fictional)"),
                      startedAt: "2026-12-18T17:02:00Z",
                      device: Manifest.Device(model: "iPad", osVersion: "18.0", appVersion: "0.1.0", appBuild: "1"),
                      standinsActive: ["question_source", "fable_checklist"],
                      checklist: ChecklistMerge.merge(standard: std.items, questions: questions, fable: fable),
                      standardListVersion: std.version, fable: .init(status: .standin, schemaVersion: nil),
                      questions: questions)
}

/// The made-up sample package (samples/packages/0000000001/V20261218-K7Q2M9XA) as a draft: complete and sealable.
func sampleDraft() throws -> VisitDraft {
    var d = try emptyDraft(questions: try sampleQuestions())
    d.floorplan = try readJSON(FloorplanFile.self, samplePackage.appendingPathComponent("floorplan.json"))
    d.structure = try readJSON(StructureFile.self, samplePackage.appendingPathComponent("structure.json"))
    d.site = try readJSON(SiteFile.self, samplePackage.appendingPathComponent("site.json"))
    d.measurements = try readJSON(MeasurementsFile.self, samplePackage.appendingPathComponent("measurements.json"))
    d.answers = try readJSON(SiteAnswersFile.self, samplePackage.appendingPathComponent("site_answers.json")).answers
    let cl = try readJSON(ChecklistFile.self, samplePackage.appendingPathComponent("checklist.json"))
    for item in cl.items {
        d.progress[item.id] = ItemProgress(status: item.status, reason: item.reason, captures: item.captures)
    }
    return d
}

/// Every element of the draft as a JSON object, by ID (like the validator's all_elements).
func elementTrees(_ d: VisitDraft) throws -> [String: [String: JSONValue]] {
    var out: [String: [String: JSONValue]] = [:]
    for file in [try PackageJSON.tree(d.floorplan), try PackageJSON.tree(d.structure), try PackageJSON.tree(d.site),
                 try PackageJSON.tree(d.measurements)] {
        for (_, v) in file.objectValue ?? [:] {
            guard case .array(let list) = v else { continue }
            for e in list { if let o = e.objectValue, let id = o["id"]?.stringValue { out[id] = o } }
        }
    }
    return out
}

/// "Same value, two places": the validator's rule, checked here on the draft. Returns the differences.
func answerElementMismatches(_ d: VisitDraft) throws -> [String] {
    let els = try elementTrees(d)
    var out: [String] = []
    for a in d.answers {
        guard let ans = a.answer else { continue }
        for id in a.elementIDs {
            guard let el = els[id] else { out.append("\(a.key): \(id) missing"); continue }
            for (f, v) in ans where el[f] != nil && el[f] != v { out.append("\(a.key): \(id).\(f) \(el[f]!) != \(v)") }
        }
    }
    return out
}

func apply(_ changes: [VisitChange], to d: inout VisitDraft) throws {
    for c in changes {
        // Each change must survive the journal (encode, decode) like the store does.
        let back = try JSONDecoder().decode(VisitChange.self, from: JSONEncoder().encode(c))
        XCTAssertEqual(back, c)
        try back.apply(to: &d)
    }
}
