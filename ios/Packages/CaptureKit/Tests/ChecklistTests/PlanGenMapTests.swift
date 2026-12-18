import Foundation
import XCTest
import CaptureModels
@testable import Checklist

/// Round 3: plan generator field paths kept with the checklist items (`plangen_map`). Stored for the export; never
/// shown to the engineer.
final class PlanGenMapTests: XCTestCase {
    private let schemaDir = repoRoot.appendingPathComponent("contracts/package-schema/v0.1")

    /// The properties of "<file>.<list>" in the package schema.
    private func fields(of record: String) throws -> [String: JSONValue] {
        let parts = record.split(separator: ".").map(String.init)
        let schema = try readJSON(JSONValue.self, schemaDir.appendingPathComponent("\(parts[0]).schema.json"))
        let list = schema.objectValue?["properties"]?.objectValue?[parts[1]]
        return list?.objectValue?["items"]?.objectValue?["properties"]?.objectValue ?? [:]
    }

    func testEveryEntryPointsAtARealFieldOfARecordTheItemLists() throws {
        let file = try StandardChecklists.bundledFile()
        let all = file.items + file.extras.values.flatMap { $0 }
        XCTAssertFalse(file.planGenMap.isEmpty)
        for item in all {
            for m in item.plangenMap ?? [] {
                XCTAssertTrue(item.records.contains(m.record), "\(item.id): \(m.record) is not one of its records")
                XCTAssertTrue(item.values.contains(m.field), "\(item.id): \(m.field) is not one of its values")
                XCTAssertNotNil(try fields(of: m.record)[m.field], "\(item.id): \(m.record).\(m.field) is not in the schema")
            }
        }
    }

    func testOnlyKnownPathsAreUsedAndUnknownOnesAreWordsOnly() throws {
        let map = try StandardChecklists.bundledFile().planGenMap
        for (item, m) in map {
            if let p = m.path {
                XCTAssertTrue(PlanGenMapEntry.isKnownPath(p), "\(item): \(p)")
            } else {
                XCTAssertFalse((m.hint ?? "").isEmpty, "\(item): no path needs a hint in words")
            }
        }
        func path(_ item: String, _ field: String) -> String?? { map.first { $0.itemID == item && $0.entry.field == field }?.entry.path }
        XCTAssertEqual(path("BLD-4", "exterior_wall_finish"), "finishes.exterior_wall")
        XCTAssertEqual(path("FN-2", "sill_species"), "materials.sill_species")
        XCTAssertEqual(path("FN-1", "footing_width_in"), "existing_footings.width_in")
        XCTAssertEqual(path("FN-1", "footing_depth_in"), "existing_footings.depth_in")
        XCTAssertEqual(path("FN-1", "footing_bars"), "existing_footings.bars")
        XCTAssertEqual(path("FN-1", "concrete_strength_psi"), "materials.concrete_fc_existing_psi")
        XCTAssertEqual(path("RF-3", "reinforced"), "chimneys[].reinforced")
        // The roof panel type has no known path yet: words only.
        let roof = try XCTUnwrap(map.first { $0.itemID == "RF-1" }?.entry)
        XCTAssertNil(roof.path)
        XCTAssertEqual(roof.hint, "roof panel type")
        XCTAssertEqual(Set(map.compactMap(\.entry.path).filter { !$0.hasPrefix("chimneys[].") }),
                       PlanGenMapEntry.knownPaths, "every known path is fed by exactly the fields the owner listed")
    }

    func testInventedPathsAndStrayFieldsAreRefused() throws {
        XCTAssertFalse(PlanGenMapEntry.isKnownPath("materials.sill_grade"))
        XCTAssertFalse(PlanGenMapEntry.isKnownPath("chimneys[]."))
        XCTAssertFalse(PlanGenMapEntry.isKnownPath("chimneys[0].material"))
        XCTAssertTrue(PlanGenMapEntry.isKnownPath("chimneys[].material"))
        let good = try Data(contentsOf: repoRoot.appendingPathComponent("shared/checklists/standard-v0.1.json"))
        func broken(_ change: (inout [String: Any]) -> Void) throws -> Data {
            var doc = try XCTUnwrap(JSONSerialization.jsonObject(with: good) as? [String: Any])
            var items = try XCTUnwrap(doc["items"] as? [[String: Any]])
            let i = try XCTUnwrap(items.firstIndex { $0["id"] as? String == "BLD-4" })
            change(&items[i])
            doc["items"] = items
            return try JSONSerialization.data(withJSONObject: doc)
        }
        XCTAssertNoThrow(try StandardChecklists.decode(good))
        XCTAssertThrowsError(try StandardChecklists.decode(broken {
            $0["plangen_map"] = [["record": "floorplan.buildings", "field": "exterior_wall_finish", "path": "finishes.made_up"]]
        }))
        XCTAssertThrowsError(try StandardChecklists.decode(broken {
            $0["plangen_map"] = [["record": "floorplan.buildings", "field": "north_angle_deg", "path": "finishes.exterior_wall"]]
        }))
        XCTAssertThrowsError(try StandardChecklists.decode(broken {
            $0["plangen_map"] = [["record": "floorplan.buildings", "field": "exterior_wall_finish"]]
        }), "no path and no hint")
    }

    /// The engineer's checklist (what the app shows and what goes into checklist.json) never carries the mapping.
    func testTheMappingIsNotInTheEngineersChecklist() throws {
        for jt in JobType.allCases {
            let entries = try StandardChecklists.list(for: jt).items
            let text = String(decoding: try JSONEncoder().encode(entries), as: UTF8.self)
            XCTAssertFalse(text.contains("plangen"), jt.rawValue)
            XCTAssertFalse(text.contains("existing_footings"), jt.rawValue)
        }
    }

    func testNewItemsHaveHelpInPlainWords() throws {
        let file = try StandardChecklists.bundledFile()
        let all = Dictionary(uniqueKeysWithValues: (file.items + file.extras.values.flatMap { $0 }).map { ($0.id, $0) })
        for id in ["BLD-4", "FL-2", "GC-6", "GC-7", "REM-4"] {
            let i = try XCTUnwrap(all[id], id)
            XCTAssertTrue(i.required, id)
            XCTAssertGreaterThan(i.help.count, 60, "\(id): help says how to do it")
            XCTAssertGreaterThan(i.why.count, 30, id)
            XCTAssertTrue(i.help.contains("Can't check") || i.help.contains("not present"), "\(id): says what to do when it can't be checked")
        }
        XCTAssertTrue(try XCTUnwrap(all["REM-4"]).requiredIfPresent, "closed as 'not present' when no bearing wall is removed")
        // Changed items ask for the new fields.
        XCTAssertTrue(try XCTUnwrap(all["WT-1"]).values.contains("stud_spacing_in"))
        XCTAssertTrue(try XCTUnwrap(all["FN-1"]).values.contains("footing_bars"))
        XCTAssertTrue(try XCTUnwrap(all["FN-2"]).values.contains("cripple_wall_height_in"))
        XCTAssertTrue(try XCTUnwrap(all["RF-3"]).values.contains("affected_by_work"))
    }
}
