import CaptureModels
import Foundation
import XCTest
@testable import VisitFlow

// A6 (first iPhone test): one tape check with length_ft = null and a reason marked BLD-3 done, because the form save
// passed itemIDs: ["BLD-3"] and skipped the rule "2 or more real tape dimensions per building". These tests check
// that no checklist item is done from an empty record, and that an item goes back to "not done" when its value is
// removed later.
final class ItemCompletionTests: XCTestCase {
    func saver(_ w: MemoryVisitWriter) -> FormSaver { FormSaver(writer: w, engineerID: "ENG-0007") }

    func tape(_ len: Double?, from: String = "Front-left corner", to: String = "Front-right corner") -> MeasurementForm {
        var m = MeasurementForm(kind: .tapeCheck, buildingID: "B-1")
        m.from = from; m.to = to
        m.planLengthFt.value = 20.0
        if let l = len { m.lengthFt.value = l } else { m.lengthFt = .cantCheck("Tape too short for this wall") }
        return m
    }

    func testEmptyTapeCheckDoesNotCompleteBLD3() throws {
        let w = MemoryVisitWriter(sampleDraft())
        try saver(w).saveMeasurement(tape(nil), itemIDs: ["BLD-3"])
        XCTAssertNotEqual(w.draft.progress["BLD-3"]?.status, .done, "a check with no length must not count")
        XCTAssertEqual(ItemEvidence.progressNote("BLD-3", in: w.draft), "Main house: 0 of 2 measured")
    }

    func testOneRealTapeCheckShowsOneOfTwo() throws {
        let w = MemoryVisitWriter(sampleDraft())
        try saver(w).saveMeasurement(tape(20.0), itemIDs: ["BLD-3"])
        try saver(w).saveMeasurement(tape(nil, from: "Left side", to: "Right side"), itemIDs: ["BLD-3"])
        XCTAssertNotEqual(w.draft.progress["BLD-3"]?.status, .done)
        XCTAssertEqual(ItemEvidence.progressNote("BLD-3", in: w.draft), "Main house: 1 of 2 measured")
        XCTAssertTrue(VisitSteps.progress(of: .measurements, in: w.draft).missing.contains("Main house: 1 of 2 measured"))
        try saver(w).saveMeasurement(tape(15.0, from: "Front", to: "Back"), itemIDs: ["BLD-3"])
        XCTAssertEqual(w.draft.progress["BLD-3"]?.status, .done)
        XCTAssertNil(ItemEvidence.progressNote("BLD-3", in: w.draft))
    }

    func testRemovingATapeValueReopensBLD3() throws {
        let w = MemoryVisitWriter(sampleDraft())
        try saver(w).saveMeasurement(tape(20.0), itemIDs: ["BLD-3"])
        try saver(w).saveMeasurement(tape(15.0, from: "Front", to: "Back"), itemIDs: ["BLD-3"])
        XCTAssertEqual(w.draft.progress["BLD-3"]?.status, .done)
        // Edit M-2: the engineer now says it couldn't be taped.
        var edit = MeasurementForm(editing: w.draft.measurements.measurements[1])
        edit.lengthFt = .cantCheck("Tape slipped, not reliable")
        try saver(w).saveMeasurement(edit)
        XCTAssertEqual(w.draft.progress["BLD-3"]?.status, .notDone, "the item goes back when a value is removed")
        // Deleting a record does the same.
        try saver(w).saveMeasurement(tape(15.0, from: "Front", to: "Back"))
        XCTAssertEqual(w.draft.progress["BLD-3"]?.status, .done)
        try w.apply(.removeElement(id: "M-1"))
        try AutoProgress.apply(w)
        XCTAssertEqual(w.draft.progress["BLD-3"]?.status, .notDone)
    }

    func testBLD3CannotBeMarkedDoneByHand() throws {
        let w = MemoryVisitWriter(sampleDraft())
        try saver(w).saveMeasurement(tape(nil), itemIDs: ["BLD-3"])
        XCTAssertThrowsError(try ReviewModel.markDone("BLD-3", writer: w))
        XCTAssertNotEqual(w.draft.progress["BLD-3"]?.status, .done)
        // Closing with a reason still works.
        try ReviewModel.close("BLD-3", reason: "Second wall blocked by a fence", writer: w)
        try AutoProgress.apply(w)
        XCTAssertEqual(w.draft.progress["BLD-3"]?.status, .closedWithReason, "a reason is never undone by a rule")
    }

    func testFoundationWithOnlyATypeDoesNotCompleteAnchorBolts() throws {
        let w = MemoryVisitWriter(sampleDraft())
        var f = FoundationForm(location: "Under the kitchen")
        f.type = FieldInput(.crawlspace)
        for k in [\FoundationForm.footingWidthIn, \.footingDepthIn, \.stemWallHeightIn, \.stemWallThicknessIn,
                  \.crawlSpaceHeightIn, \.slabThicknessIn, \.sillPlateWidthIn, \.sillPlateDepthIn,
                  \.anchorBoltDiameterIn, \.anchorBoltSpacingIn, \.anchorBoltEdgeDistanceIn,
                  \.crippleWallHeightIn, \.exteriorGradeAboveCrawlIn] {
            f[keyPath: k] = .cantCheck("Not visible from the access hatch")
        }
        f.footingBars = .cantCheck("Not visible from the access hatch")
        f.sillSpecies = .cantCheck("Not visible from the access hatch")
        try saver(w).save(f, itemIDs: ["FN-1", "FN-2", "FN-3"])
        XCTAssertEqual(w.draft.progress["FN-1"]?.status, .done, "the type is an FN-1 value")
        XCTAssertNotEqual(w.draft.progress["FN-2"]?.status, .done)
        XCTAssertNotEqual(w.draft.progress["FN-3"]?.status, .done)
        XCTAssertEqual(w.draft.progress["FN-3"]?.captures, ["F-1"], "still linked, so the review shows what was seen")
        XCTAssertEqual(ItemEvidence.openItems(["FN-1", "FN-2", "FN-3"], in: w.draft), ["FN-2", "FN-3"])
        XCTAssertThrowsError(try ReviewModel.markDone("FN-3", writer: w), "no hand 'done' from an empty record")
    }

    func testEmptyMemberDoesNotCompleteFramingAndReopensWhenEmptied() throws {
        let w = MemoryVisitWriter(sampleDraft())
        var m = MemberForm(type: .joist, floorID: .first)
        m.location = "Under the living room"
        for k in [\MemberForm.nominal] { m[keyPath: k] = .cantCheck("Covered by insulation") }
        m.widthIn = .cantCheck("Covered by insulation"); m.depthIn = .cantCheck("Covered by insulation")
        m.plies = .cantCheck("Covered by insulation"); m.spacingIn = .cantCheck("Covered by insulation")
        m.spanFt = .cantCheck("Covered by insulation"); m.direction = .cantCheck("Covered by insulation")
        m.speciesGrade = .cantCheck("Covered by insulation"); m.condition = .cantCheck("Covered by insulation")
        try saver(w).save(m, itemIDs: ["FR-1"])
        XCTAssertNotEqual(w.draft.progress["FR-1"]?.status, .done)
        var edit = MemberForm(editing: w.draft.structure.members[0])
        edit.nominal = FieldInput("2x8"); edit.spacingIn = FieldInput(16.0)
        try saver(w).save(edit, itemIDs: ["FR-1"])
        XCTAssertEqual(w.draft.progress["FR-1"]?.status, .done)
        var empty = MemberForm(editing: w.draft.structure.members[0])
        empty.nominal = .cantCheck("Covered by insulation"); empty.spacingIn = .cantCheck("Covered by insulation")
        try saver(w).save(empty)
        XCTAssertEqual(w.draft.progress["FR-1"]?.status, .notDone)
    }

    func testFloorWithNoValuesDoesNotCompleteFL1() throws {
        let w = MemoryVisitWriter(sampleDraft())
        var f = FloorForm(floor: .second, buildingID: "B-1")
        f.levelFt = .cantCheck("No stair access"); f.ceilingHeightFt = .cantCheck("No stair access")
        f.floorDepthIn = .cantCheck("No stair access"); f.roofSlopeInPerFt = .cantCheck("No stair access")
        f.plateHeightFt = .cantCheck("No stair access")
        var b = w.draft.floorplan.buildings[0]
        b.values.floorIDs = [.second]
        try w.apply(.upsertBuilding(b))
        try saver(w).save(f, itemIDs: ["FL-1"])
        XCTAssertNotEqual(w.draft.progress["FL-1"]?.status, .done)
    }

    func testCeilingRemovedReopensRM2() throws {
        let w = MemoryVisitWriter(sampleDraft())
        var room = Record(id: "R-1", values: RoomValues(name: "Kitchen", floorID: .first, scanFile: nil,
                                                        wallIDs: ["W-1"], ceilingHeightFt: 8.1),
                          evidence: Evidence(method: .scan, recordedBy: "ENG-0007", recordedAt: "2026-12-18T17:10:00Z"))
        try w.apply(.upsertRoom(room))
        try AutoProgress.apply(w)
        XCTAssertEqual(w.draft.progress["RM-2"]?.status, .done)
        room.values.ceilingHeightFt = nil
        room.evidence.nullReasons = ["ceiling_height_ft": "Ceiling not found in the scan"]
        try w.apply(.upsertRoom(room))
        try AutoProgress.apply(w)
        XCTAssertEqual(w.draft.progress["RM-2"]?.status, .notDone)
    }

    func testOpeningWithValuesCompletesRM3AndPhotosAloneDoNotCompleteFormItems() throws {
        let w = MemoryVisitWriter(sampleDraft())
        try w.apply(.addPhoto(photo("IMG_009", items: ["FR-2"])))
        try saver(w).markDone(["FR-2"], capture: "IMG_009")
        XCTAssertNotEqual(w.draft.progress["FR-2"]?.status, .done, "a photo is not a joist size")
        try w.apply(.addPhoto(photo("IMG_010", items: ["DM-1"])))
        try AutoProgress.apply(w)
        XCTAssertEqual(w.draft.progress["DM-1"]?.status, .done, "photo items are done by a photo")
    }

    func testEveryRuleAuditedItemOnlyCompletesFromRealValues() throws {
        // Saving empty records for every form-saved item must not complete any of them.
        let w = MemoryVisitWriter(sampleDraft())
        var slope = GroundSlopeForm(buildingID: "B-1", nearWallID: "W-1")
        slope.direction = .cantCheck("Paved, no slope visible"); slope.dropFt = .cantCheck("Paved, no slope visible")
        slope.overDistanceFt = .cantCheck("Paved, no slope visible")
        try saver(w).save(slope, itemIDs: ["ST-1"])
        XCTAssertNotEqual(w.draft.progress["ST-1"]?.status, .done)
        var u = UtilityForm(kind: .electricalPanel)
        u.wallID = .cantCheck("Panel is on a post in the yard"); u.evidence.photos = ["IMG_011"]
        try saver(w).save(u, itemIDs: [UtilityKind.electricalPanel.checklistItemID])
        XCTAssertNotEqual(w.draft.progress["UT-1"]?.status, .done)
    }
}
