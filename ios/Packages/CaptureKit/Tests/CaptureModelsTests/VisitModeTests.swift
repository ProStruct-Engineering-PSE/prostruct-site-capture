import Foundation
import XCTest
@testable import CaptureModels

/// Visit modes: the one rule that says what a mode makes optional, and how the mode is stored.
final class VisitModeTests: XCTestCase {
    func entry(_ id: String, _ section: String, required: Bool = true, source: ChecklistFile.Source = .standard,
               alsoAskedBy: [ChecklistFile.Source] = []) -> ChecklistEntry {
        ChecklistEntry(id: id, source: source, section: section, title: id, how: .form, required: required,
                       alsoAskedBy: alsoAskedBy)
    }

    var list: [ChecklistEntry] {
        [entry("ARR-1", "Arrive"), entry("BLD-1", "Building"), entry("BLD-2", "Building", required: false),
         entry("BLD-3", "Building"), entry("WT-1", "Wall types"), entry("RM-1", "Rooms"), entry("FL-1", "Floors"), entry("FL-2", "Floors"),
         entry("FR-1", "Framing"), entry("FN-1", "Foundation"), entry("LT-1", "Lateral", required: false),
         entry("RF-1", "Roof"), entry("ST-2", "Site"), entry("UT-1", "Utilities"),
         entry("DM-1", "Damage", required: false), entry("WA-1", "Work area"), entry("ADU-2", "ADU"),
         entry("PG-stage1:Q1", "Plan gen questions", source: .planGen), entry("FBL-1", "Site", source: .fable),
         entry("ST-1", "Site", alsoAskedBy: [.fable])]
    }

    func requiredIDs(_ mode: VisitMode) -> [String] {
        VisitModeRules.apply(mode, to: list).filter(\.required).map(\.id)
    }

    func scopedIDs(_ mode: VisitMode) -> [String] {
        VisitModeRules.apply(mode, to: list).filter { $0.modeScope != nil }.map(\.id)
    }

    func testNamesAreTheContractValues() {
        XCTAssertEqual(VisitMode.allCases.map(\.rawValue), ["full", "structure_only", "verify_drawings"])
        XCTAssertEqual(ModeScope.optionalForMode.rawValue, "optional_for_mode")
        XCTAssertEqual(VisitMode.allCases.map(\.label), ["Everything", "Structure only", "Check existing drawings"])
        for m in VisitMode.allCases {
            XCTAssertFalse(m.help.isEmpty)
            XCTAssertLessThanOrEqual(m.help.count, 90, "one short line: \(m.help)")
            XCTAssertTrue(NullReason.isValid(m.notNeededReason))
        }
        XCTAssertTrue(VisitMode.structureOnly.notNeededReason.contains("structure-only"), "the reason names the mode")
        XCTAssertTrue(VisitMode.verifyDrawings.notNeededReason.contains("drawings"))
    }

    func testSuggestionFromTheJobType() {
        XCTAssertEqual(VisitMode.suggested(for: .adu), .structureOnly)
        XCTAssertEqual(VisitMode.suggested(for: .addition), .structureOnly)
        XCTAssertEqual(VisitMode.suggested(for: .remodel), .full)
        XCTAssertEqual(VisitMode.suggested(for: .garageConversion), .full)
    }

    func testFullChangesNothing() {
        XCTAssertEqual(VisitModeRules.apply(.full, to: list), list)
        XCTAssertEqual(scopedIDs(.full), [])
    }

    func testStructureOnlyKeepsStructureAndDropsRoomsSiteUtilitiesFloors() {
        XCTAssertEqual(scopedIDs(.structureOnly), ["BLD-3", "WT-1", "RM-1", "FL-1", "ST-2", "UT-1"])
        XCTAssertEqual(requiredIDs(.structureOnly),
                       ["ARR-1", "BLD-1", "FL-2", "FR-1", "FN-1", "RF-1", "WA-1", "ADU-2", "PG-stage1:Q1", "FBL-1", "ST-1"])
        // FL-2 (plate height) sits in "Floors" but is a structure fact: it stays needed.
        XCTAssertFalse(VisitModeRules.isOptional(entry("FL-2", "Floors"), in: .structureOnly))
    }

    func testVerifyDrawingsDropsOnlyWhatNeedsAScan() {
        XCTAssertEqual(scopedIDs(.verifyDrawings), ["BLD-3", "WT-1", "RM-1"])
        XCTAssertEqual(requiredIDs(.verifyDrawings),
                       ["ARR-1", "BLD-1", "FL-1", "FL-2", "FR-1", "FN-1", "RF-1", "ST-2", "UT-1", "WA-1", "ADU-2",
                        "PG-stage1:Q1", "FBL-1", "ST-1"])
    }

    /// CHECKLIST.md §3: office questions and Fable items are never dropped, in any mode, whatever their section.
    func testOfficeQuestionsAndFableItemsStayRequiredInEveryMode() {
        for mode in VisitMode.allCases {
            let out = VisitModeRules.apply(mode, to: list)
            for id in ["PG-stage1:Q1", "FBL-1", "ST-1", "ADU-2"] {
                let i = out.first { $0.id == id }!
                XCTAssertTrue(i.required, "\(id) in \(mode)")
                XCTAssertNil(i.modeScope, "\(id) in \(mode)")
            }
        }
    }

    func testOptionalItemsAreNotMarked() {
        // BLD-2, LT-1 and DM-1 are optional in every visit: the mode did not make them so.
        for mode in VisitMode.allCases {
            for i in VisitModeRules.apply(mode, to: list) where ["BLD-2", "LT-1", "DM-1"].contains(i.id) {
                XCTAssertFalse(i.required); XCTAssertNil(i.modeScope)
            }
        }
        // A scoped item always has required == false.
        for mode in VisitMode.allCases {
            for i in VisitModeRules.apply(mode, to: list) where i.modeScope != nil { XCTAssertFalse(i.required, i.id) }
        }
    }

    func testChangingModeMovesItemsBackAndForthWithoutLoss() {
        let structure = VisitModeRules.apply(.structureOnly, to: list)
        XCTAssertEqual(VisitModeRules.apply(.structureOnly, to: structure), structure, "applying twice changes nothing")
        XCTAssertEqual(VisitModeRules.apply(.full, to: structure), list, "back to full: exactly the original list")
        XCTAssertEqual(VisitModeRules.apply(.verifyDrawings, to: structure), VisitModeRules.apply(.verifyDrawings, to: list))
    }

    // MARK: stored on the visit

    func testSetVisitModeIsJournaledAndNeverDeletesData() throws {
        var d = makeDraft()
        d.checklist = list
        XCTAssertNil(d.visitMode)
        XCTAssertEqual(d.mode, .full)
        try VisitChange.addRoomScan(roomID: "R-1").apply(to: &d)
        try VisitChange.setItemProgress(itemID: "RM-1", progress: .init(status: .done, captures: ["R-1"])).apply(to: &d)
        try VisitChange.setItemProgress(itemID: "ST-2", progress: .init(status: .closedWithReason, reason: "Locked gate"))
            .apply(to: &d)

        let change = VisitChange.setVisitMode(.structureOnly)
        let back = try JSONDecoder().decode(VisitChange.self, from: JSONEncoder().encode(change))
        XCTAssertEqual(back, change, "survives the journal")
        try back.apply(to: &d)
        XCTAssertEqual(d.mode, .structureOnly)
        XCTAssertFalse(d.isRequired("RM-1"))
        XCTAssertTrue(d.isRequired("FR-1"))
        XCTAssertTrue(d.isRequired("NOPE-1"), "an item the list doesn't have: the caller's fallback")
        XCTAssertFalse(d.isRequired("NOPE-1", else: false))
        XCTAssertEqual(d.scannedRooms, ["R-1"])
        XCTAssertTrue(d.hasRoomScan)
        XCTAssertEqual(d.progress["RM-1"], ItemProgress(status: .done, captures: ["R-1"]))
        XCTAssertEqual(d.progress["ST-2"]?.reason, "Locked gate", "the engineer's own reason stays")
        XCTAssertEqual(d.notNeededItemIDs, ["BLD-3", "WT-1", "FL-1", "UT-1"], "scoped and untouched")

        // The whole draft survives a save and a reload (crash recovery reads the snapshot).
        let reloaded = try JSONDecoder().decode(VisitDraft.self, from: JSONEncoder().encode(d))
        XCTAssertEqual(reloaded, d)
        XCTAssertEqual(reloaded.mode, .structureOnly)

        try VisitChange.setVisitMode(.full).apply(to: &d)
        XCTAssertEqual(d.checklist, list)
        XCTAssertEqual(d.progress["RM-1"]?.status, .done)

        try VisitChange.seal(endedAt: "2026-12-18T18:00:00Z").apply(to: &d)
        XCTAssertThrowsError(try VisitChange.setVisitMode(.structureOnly).apply(to: &d), "a finished visit is locked")
    }

    /// A draft saved by a build from before modes has no `visitMode` and no `modeScope`: it opens as a full visit.
    func testOldDraftWithoutAModeDecodesAsFull() throws {
        var d = makeDraft()
        d.checklist = list
        var obj = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(d)) as? [String: Any])
        XCTAssertNil(obj["visitMode"], "nil is left out when saved")
        obj.removeValue(forKey: "visitMode")
        let old = try JSONDecoder().decode(VisitDraft.self, from: JSONSerialization.data(withJSONObject: obj))
        XCTAssertEqual(old.mode, .full)
        XCTAssertEqual(old.checklist, list)
        XCTAssertFalse(old.hasRoomScan)
    }

    // MARK: in the package

    func testManifestAndChecklistFieldsAreOptionalInThePackage() throws {
        // Both older samples: no visit_mode, no mode_scope; read as full; written back without the fields.
        let m = try JSONDecoder().decode(Manifest.self, from: Data(contentsOf: samplePackage.appendingPathComponent("manifest.json")))
        XCTAssertNil(m.visitMode)
        XCTAssertEqual(m.mode, .full)
        let text = String(decoding: try PackageJSON.encode(m), as: UTF8.self)
        XCTAssertFalse(text.contains("visit_mode"))
        let cl = try JSONDecoder().decode(ChecklistFile.self, from: Data(contentsOf: samplePackage.appendingPathComponent("checklist.json")))
        XCTAssertTrue(cl.items.allSatisfy { $0.modeScope == nil })
        XCTAssertFalse(String(decoding: try PackageJSON.encode(cl), as: UTF8.self).contains("mode_scope"))
    }

    func testStructureOnlySampleRoundTrips() throws {
        let dir = repoRoot.appendingPathComponent("samples/packages/0000000001/V20261229-S5N4H8ZD")
        try assertRoundTrip(Manifest.self, dir.appendingPathComponent("manifest.json"))
        try assertRoundTrip(ChecklistFile.self, dir.appendingPathComponent("checklist.json"))
        try assertRoundTrip(FloorplanFile.self, dir.appendingPathComponent("floorplan.json"))
        try assertRoundTrip(StructureFile.self, dir.appendingPathComponent("structure.json"))
        try assertRoundTrip(SiteFile.self, dir.appendingPathComponent("site.json"))
        let m = try JSONDecoder().decode(Manifest.self, from: Data(contentsOf: dir.appendingPathComponent("manifest.json")))
        XCTAssertEqual(m.mode, .structureOnly)
        let cl = try JSONDecoder().decode(ChecklistFile.self, from: Data(contentsOf: dir.appendingPathComponent("checklist.json")))
        let scoped = cl.items.filter { $0.modeScope == .optionalForMode }
        XCTAssertEqual(scoped.count, 13)
        XCTAssertFalse(scoped.contains { $0.id == "FL-2" || $0.id == "BLD-4" }, "structure facts stay needed")
        XCTAssertTrue(scoped.allSatisfy { !$0.required && $0.status != .notDone })
        XCTAssertEqual(Set(scoped.filter { $0.status == .closedWithReason }.compactMap(\.reason)),
                       [VisitMode.structureOnly.notNeededReason], "the sample uses the app's own reason text")
        XCTAssertEqual(Manifest.ChecklistSummary(items: cl.items), m.checklistSummary)
    }

    func testUnknownModeInAManifestIsRefused() throws {
        var obj = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: samplePackage.appendingPathComponent("manifest.json"))) as? [String: Any])
        obj["visit_mode"] = "quick_look"
        XCTAssertThrowsError(try JSONDecoder().decode(Manifest.self, from: JSONSerialization.data(withJSONObject: obj)))
    }
}
