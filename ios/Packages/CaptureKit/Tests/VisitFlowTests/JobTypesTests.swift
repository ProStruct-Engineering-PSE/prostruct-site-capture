import CaptureCore
import CaptureModels
import Checklist
import Foundation
import XCTest
@testable import VisitFlow

private let jobTypesRepo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

// Job types decided by Talha on 2026-12-20 (docs/DECISIONS.md D-JT-1..7, docs/JOB_TYPES.md). Made-up data only.
final class JobTypesTests: XCTestCase {
    /// D-JT-1: the picker shows Hub's exact wording, Hub's types first, then Garage Conversion. One row per type.
    func testPickerShowsHubWording() {
        XCTAssertEqual(JobType.allCases.map(\.label), [
            "ADU", "Addition", "Remodel", "Addition/Remodel", "Load-Bearing Wall Removal(LBWR)", "Deck/Patio/Porch",
            "Retaining Wall", "Legalization", "Garage Conversion",
        ])
        XCTAssertEqual(Set(JobType.allCases.map(\.label)).count, JobType.allCases.count, "one clear choice per row")
        // D-JT-2: the first four keys are unchanged, so old packages and old visits read as before.
        for k in ["adu", "garage_conversion", "addition", "remodel"] { XCTAssertNotNil(JobType(rawValue: k), k) }
        XCTAssertEqual(JobType.allCases.map(\.rawValue).sorted(), [
            "addition", "addition_remodel", "adu", "deck_patio_porch", "garage_conversion", "lbwr", "legalization",
            "remodel", "retaining_wall",
        ])
    }

    /// D-JT-7: a job type this build does not know never breaks the project list: it reads as "the engineer picks".
    func testUnknownJobTypeFromServerIsNil() throws {
        let json = #"""
        [{"project_number":"0000000001","address":"100 Example Street (made up)","job_type":"swimming_pool",
          "job_type_source":"hub_field","scope_summary":"Made up"},
         {"project_number":"0000000002","address":"200 Example Street (made up)","job_type":"deck_patio_porch",
          "job_type_source":"mapped_from_service_type","scope_summary":"Made up","hub_project_type":"Deck/Patio/Porch",
          "site_capture_support":"set_up"},
         {"project_number":"0000000003","address":"300 Example Street (made up)","job_type":null,
          "job_type_source":"unknown","scope_summary":""}]
        """#
        let list = try JSONDecoder().decode([ProjectSummary].self, from: Data(json.utf8))
        XCTAssertEqual(list.map(\.jobType), [nil, .deckPatioPorch, nil])
        let detail = #"{"project_number":"0000000001","address":"x","job_type":"boat","job_type_source":"hub_field","scope_summary":"","files":[]}"#
        XCTAssertNil(try JSONDecoder().decode(ProjectDetail.self, from: Data(detail.utf8)).jobType)
        // Written and read back unchanged.
        let again = try JSONDecoder().decode([ProjectSummary].self, from: JSONEncoder().encode(list))
        XCTAssertEqual(again, list)
    }

    /// D-JT-2, D-JT-4, D-JT-5: the extras of each job type, from the bundled list.
    func testExtrasPerJobType() throws {
        let f = try StandardChecklists.bundledFile()
        func extras(_ j: JobType) -> [String] { f.extras(for: j).map(\.id) }
        XCTAssertEqual(extras(.additionRemodel), ["ADD-1", "ADD-2", "REM-1", "REM-2", "REM-3", "REM-4"])
        XCTAssertEqual(extras(.lbwr), ["REM-1", "REM-2", "REM-3", "REM-4"])
        XCTAssertEqual(extras(.deckPatioPorch), (1...7).map { "DCK-\($0)" })
        XCTAssertEqual(extras(.retainingWall), (1...6).map { "RW-\($0)" })
        XCTAssertEqual(extras(.legalization), ["LEG-1"])
        XCTAssertEqual(extras(.garageConversion), (1...7).map { "GC-\($0)" }, "Garage Conversion unchanged")
        for j in JobType.allCases {
            let ids = try StandardChecklists.list(for: j).items.map(\.id)
            XCTAssertEqual(Set(ids).count, ids.count, "\(j): no item twice")
            // Every extra is on a step, so the engineer can find it.
            for i in f.extras(for: j) { XCTAssertNotNil(VisitStep.step(for: i.entry), "\(i.id) has a step") }
        }
        // A list that names an unknown job type, or a chain, is refused.
        let raw = try Data(contentsOf: jobTypesRepo.appendingPathComponent("shared/checklists/standard-v0.1.json"))
        var obj = try JSONSerialization.jsonObject(with: raw) as! [String: Any]
        obj["extras_from"] = ["lbwr": ["boat"]]
        XCTAssertThrowsError(try StandardChecklists.decode(JSONSerialization.data(withJSONObject: obj)))
        obj["extras_from"] = ["lbwr": ["addition_remodel"], "addition_remodel": ["remodel"]]
        XCTAssertThrowsError(try StandardChecklists.decode(JSONSerialization.data(withJSONObject: obj)))
    }

    /// D-JT-6: a deck visit makes the house's rooms, walls, floors, framing, foundation, roof, utilities and tape checks
    /// optional, in every mode, marked `optional_for_job_type`. Its own items stay required.
    func testDeckVisitScopesTheHouseItems() throws {
        for mode in VisitMode.allCases {
            let d = try modeDraft(mode, jobType: .deckPatioPorch)
            let byJob = Set(d.checklist.filter { $0.modeScope == .optionalForJobType }.map(\.id))
            for id in ["BLD-3", "WT-1", "RM-1", "RM-2", "RM-3", "FL-1", "FL-2", "FR-1", "FR-2", "FR-3", "FN-1", "FN-2",
                       "FN-3", "RF-1", "RF-2", "RF-3", "UT-1", "UT-2", "UT-3"] {
                XCTAssertTrue(byJob.contains(id), "\(mode) \(id)")
            }
            for id in ["ARR-1", "ARR-2", "ARR-3", "BLD-1", "BLD-4", "WA-1", "DCK-1", "DCK-2", "DCK-3", "DCK-4", "DCK-5",
                       "DCK-6", "DCK-7"] {
                let i = try XCTUnwrap(d.checklist.first { $0.id == id })
                XCTAssertTrue(i.required, "\(mode) \(id) stays required")
                XCTAssertNil(i.modeScope, "\(mode) \(id)")
            }
            XCTAssertTrue(d.checklist.filter { $0.modeScope != nil }.allSatisfy { !$0.required })
            let plan = VisitSteps.plan(d)
            XCTAssertTrue(Set(plan.optional).isSuperset(of: [.rooms, .wallTypes, .utilities, .measurements]), "\(mode)")
            XCTAssertTrue(plan.required.contains(.structure), "the deck items are on the Structure step")
        }
        // Site items: optional only for the visit mode, never for the job type (the deck's setbacks matter).
        let s = try modeDraft(.structureOnly, jobType: .deckPatioPorch)
        XCTAssertEqual(s.checklist.first { $0.id == "ST-1" }?.modeScope, .optionalForMode)
        XCTAssertNil(try modeDraft(.full, jobType: .deckPatioPorch).checklist.first { $0.id == "ST-1" }?.modeScope)
    }

    func testRetainingWallAlsoDropsTheWallFinishAndKeepsItsOwnItems() throws {
        let d = try modeDraft(.full, jobType: .retainingWall)
        XCTAssertEqual(d.checklist.first { $0.id == "BLD-4" }?.modeScope, .optionalForJobType)
        XCTAssertEqual(d.checklist.first { $0.id == "BLD-4" }?.required, false)
        for n in 1...6 { XCTAssertEqual(d.checklist.first { $0.id == "RW-\(n)" }?.required, true) }
        XCTAssertEqual(VisitStep.step(for: d.checklist.first { $0.id == "RW-3" }!), .site)
        // The ground and the property line are on the Site step, which stays required in a full visit.
        XCTAssertTrue(VisitSteps.plan(d).required.contains(.site))
    }

    /// Job types that work on the house itself make nothing optional by themselves.
    func testHouseJobTypesHaveNoJobScope() throws {
        for j in [JobType.adu, .addition, .remodel, .additionRemodel, .lbwr, .legalization, .garageConversion] {
            XCTAssertNil(JobTypeRules.scope(j))
            XCTAssertTrue(try modeDraft(.full, jobType: j).checklist.allSatisfy { $0.modeScope == nil }, "\(j)")
        }
    }

    func testSuggestedVisitMode() {
        XCTAssertEqual(VisitMode.suggested(for: .deckPatioPorch), .structureOnly)
        XCTAssertEqual(VisitMode.suggested(for: .retainingWall), .structureOnly)
        for j in [JobType.additionRemodel, .lbwr, .legalization, .remodel, .garageConversion] {
            XCTAssertEqual(VisitMode.suggested(for: j), .full, "\(j)")
        }
    }

    /// Changing the visit mode never loses the job type's marker, and the package names the job type in its reason.
    func testModeChangeKeepsJobScopeAndPackageSaysWhy() throws {
        var d = try modeDraft(.structureOnly, jobType: .deckPatioPorch)
        try VisitChange.setVisitMode(.full).apply(to: &d)
        XCTAssertEqual(d.checklist.first { $0.id == "FR-1" }?.modeScope, .optionalForJobType)
        XCTAssertNil(d.checklist.first { $0.id == "ST-1" }?.modeScope)
        XCTAssertEqual(d.notNeededReason(forItem: "RM-1"), "Not needed for a deck/patio/porch visit")
        XCTAssertNil(d.notNeededReason(forItem: "DCK-1"))
        let file = PackageAssembler.checklistFile(d)
        let rm1 = try XCTUnwrap(file.items.first { $0.id == "RM-1" })
        XCTAssertEqual(rm1.status, .closedWithReason)
        XCTAssertEqual(rm1.reason, "Not needed for a deck/patio/porch visit")
        XCTAssertEqual(rm1.modeScope, .optionalForJobType)
        XCTAssertEqual(file.items.first { $0.id == "DCK-1" }?.status, .notDone, "never closed for the engineer")
        // The on-device check accepts the marker for a deck, and refuses it for a remodel.
        XCTAssertFalse(PackageChecker.check(draft: d, fileExists: { _ in true }).contains { $0.contains("optional_for_job_type") })
        var other = d
        other.project.jobType = .remodel
        XCTAssertTrue(PackageChecker.check(draft: other, fileExists: { _ in true }).contains {
            $0 == "checklist RM-1: mode_scope optional_for_job_type on an item this job type does not make optional"
        })
    }
}
