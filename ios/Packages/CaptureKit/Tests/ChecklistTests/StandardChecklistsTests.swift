import Foundation
import XCTest
import CaptureModels
@testable import Checklist

final class StandardChecklistsTests: XCTestCase {
    func testBundledListLoadsAndIsMarkedDraft() throws {
        let file = try StandardChecklists.bundledFile()
        XCTAssertEqual(file.version, "0.1-draft")
        XCTAssertFalse(file.approved, "lists stay DRAFT until Aakash and a US engineer approve them")
        let raw = try readJSON(JSONValue.self, repoRoot.appendingPathComponent("shared/checklists/standard-v0.1.json"))
        XCTAssertTrue(raw.objectValue?["_status"]?.stringValue?.contains("DRAFT") == true)
    }

    func testBundledCopyMatchesSharedSource() throws {
        let shared = try Data(contentsOf: repoRoot.appendingPathComponent("shared/checklists/standard-v0.1.json"))
        let bundled = try Data(contentsOf: Bundle.module.url(forResource: "standard-v0.1", withExtension: "json",
                                                              subdirectory: "Resources")!)
        XCTAssertEqual(shared, bundled, "run python3 tools/checklists/sync_checklists.py")
    }

    /// Every item in docs/CHECKLIST.md §1, with the same required / optional / "R if present" marking.
    func testEveryDocItemIsInTheList() throws {
        let doc = try String(contentsOf: repoRoot.appendingPathComponent("docs/CHECKLIST.md"), encoding: .utf8)
        let section1 = doc.components(separatedBy: "## 1.")[1].components(separatedBy: "## 2.")[0]
        var docItems: [String: String] = [:]
        for line in section1.split(separator: "\n") where line.hasPrefix("| ") {
            let cols = line.split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces) }
            guard cols.count == 5, cols[0].contains("-"), cols[0] != "ID" else { continue }
            docItems[cols[0]] = cols[4]
        }
        XCTAssertEqual(docItems.count, 34)
        let items = try StandardChecklists.bundledFile().items
        XCTAssertEqual(Set(items.map(\.id)), Set(docItems.keys))
        for item in items {
            switch docItems[item.id] {
            case "R": XCTAssertTrue(item.required && !item.requiredIfPresent, item.id)
            case "O": XCTAssertFalse(item.required, item.id)
            case "R if present": XCTAssertTrue(item.required && item.requiredIfPresent, item.id)
            default: XCTFail("\(item.id): unknown marking \(docItems[item.id] ?? "nil")")
            }
            XCTAssertFalse(item.why.isEmpty, item.id); XCTAssertFalse(item.help.isEmpty, item.id)
        }
    }

    func testListPerJobTypeIsStandardThenExtras() throws {
        let file = try StandardChecklists.bundledFile()
        let expectedExtras: [JobType: [String]] = [
            .adu: ["ADU-1", "ADU-2", "ADU-3", "ADU-4", "ADU-5", "ADU-6"],
            .garageConversion: ["GC-1", "GC-2", "GC-3", "GC-4", "GC-5", "GC-6", "GC-7"],
            .addition: ["ADD-1", "ADD-2"],
            .remodel: ["REM-1", "REM-2", "REM-3", "REM-4"],
            // D-JT-2: combined lists reuse the same items (extras_from); D-JT-4: the DRAFT new lists.
            .additionRemodel: ["ADD-1", "ADD-2", "REM-1", "REM-2", "REM-3", "REM-4"],
            .lbwr: ["REM-1", "REM-2", "REM-3", "REM-4"],
            .deckPatioPorch: ["DCK-1", "DCK-2", "DCK-3", "DCK-4", "DCK-5", "DCK-6", "DCK-7"],
            .retainingWall: ["RW-1", "RW-2", "RW-3", "RW-4", "RW-5", "RW-6"],
            .legalization: ["LEG-1"],
        ]
        for jt in JobType.allCases {
            let list = try StandardChecklists.list(for: jt)
            XCTAssertEqual(list.version, "0.1-draft")
            XCTAssertEqual(list.items.map(\.id), file.items.map(\.id) + expectedExtras[jt]!, jt.rawValue)
            XCTAssertTrue(list.items.allSatisfy { $0.source == .standard && $0.questionKey == nil })
            XCTAssertEqual(Set(list.items.map(\.id)).count, list.items.count)
        }
        // The made-up sample package's checklist was built from this list (remodel) + Utsav's sample questions.
        let sample = try readJSON(ChecklistFile.self, samplePackage.appendingPathComponent("checklist.json"))
        let merged = ChecklistMerge.merge(standard: try StandardChecklists.list(for: .remodel).items,
                                          questions: try sampleQuestions(), fable: [])
        XCTAssertEqual(merged.map(\.id), sample.items.map(\.id))
        XCTAssertEqual(merged.map(\.required), sample.items.map(\.required))
    }

    /// Every value field plan gen gets (CaptureModels' RecordValues.valueFields = the schema's x-value fields) is
    /// asked for by at least one standard item that writes that record. The server test checks the same against
    /// contracts/package-schema directly.
    func testEveryPackageValueFieldIsAskedFor() throws {
        let file = try StandardChecklists.bundledFile()
        let all = file.items + file.extras.values.flatMap { $0 }
        let records: [(String, [String])] = [
            ("floorplan.buildings", BuildingValues.valueFields), ("floorplan.floors", FloorValues.valueFields),
            ("floorplan.wall_types", WallTypeValues.valueFields), ("floorplan.walls", WallValues.valueFields),
            ("floorplan.openings", OpeningValues.valueFields), ("floorplan.rooms", RoomValues.valueFields),
            ("structure.members", MemberValues.valueFields), ("structure.foundations", FoundationValues.valueFields),
            ("structure.sheathing", SheathingValues.valueFields), ("structure.hardware", HardwareValues.valueFields),
            ("structure.chimneys", ChimneyValues.valueFields), ("structure.roofing", RoofingValues.valueFields),
            ("structure.post_supports", PostSupportValues.valueFields),
            ("site.ground_slopes", GroundSlopeValues.valueFields), ("site.property_lines", PropertyLineValues.valueFields),
            ("site.nearby_structures", NearbyStructureValues.valueFields), ("site.utilities", UtilityValues.valueFields),
            ("measurements.measurements", MeasurementValues.valueFields), ("manifest", ["gps"]),
        ]
        var missing: [String] = []
        for (record, fields) in records {
            for f in fields where !all.contains(where: { $0.records.contains(record) && $0.values.contains(f) }) {
                missing.append("\(record).\(f)")
            }
        }
        XCTAssertEqual(missing, [], "no standard item asks for these package values")
        let known = Set(records.map(\.0) + ["site.yard"])
        for item in all { for r in item.records { XCTAssertTrue(known.contains(r), "\(item.id): unknown record \(r)") } }
    }

    func testDecodeRejectsBrokenFiles() {
        let dup = #"{"format":"standard-checklist","version":"x","approved":false,"job_types":["adu","garage_conversion","addition","remodel"],"items":[{"id":"A-1","section":"s","title":"t","how":"photo","required":true,"required_if_present":false,"values":[],"records":[],"why":"w","help":"h"}],"extras":{"adu":[{"id":"A-1","section":"s","title":"t","how":"photo","required":true,"required_if_present":false,"values":[],"records":[],"why":"w","help":"h"}]}}"#
        XCTAssertThrowsError(try StandardChecklists.decode(Data(dup.utf8)))
        let badHow = dup.replacingOccurrences(of: #""how":"photo""#, with: #""how":"video""#)
        XCTAssertThrowsError(try StandardChecklists.decode(Data(badHow.utf8)))
        XCTAssertThrowsError(try StandardChecklists.bundledFile("no-such-list")) {
            XCTAssertEqual($0 as? StandardChecklists.LoadError, .missingResource("no-such-list"))
        }
    }
}
