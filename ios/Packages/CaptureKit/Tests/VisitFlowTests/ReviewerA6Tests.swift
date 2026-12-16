import CaptureModels
import Foundation
import XCTest
@testable import VisitFlow

// Independent review of A6 ("no item done from an empty record"). Each test is a scenario that a real engineer can
// reach through the forms as the screens build them (ios/App/Screens/RecordForms.swift). Failing = bug.
final class ReviewerA6Tests: XCTestCase {
    func saver(_ w: MemoryVisitWriter) -> FormSaver { FormSaver(writer: w, engineerID: "ENG-0007") }
    let hidden = "Covered by insulation"

    // MemberForm starts with plies = 1 (StructureForms.swift:79). An engineer who can't see the joist marks every
    // field they see on screen as "can't check" and leaves Plies at its pre-filled 1. FR-1 is then done from a record
    // with no measured value at all.
    func testPreFilledPliesAloneCompletesFR1() throws {
        let w = MemoryVisitWriter(sampleDraft())
        var m = MemberForm(type: .joist, floorID: .first)
        m.location = "Under the living room"
        m.nominal = .cantCheck(hidden); m.widthIn = .cantCheck(hidden); m.depthIn = .cantCheck(hidden)
        m.spacingIn = .cantCheck(hidden); m.spanFt = .cantCheck(hidden); m.direction = .cantCheck(hidden)
        m.speciesGrade = .cantCheck(hidden); m.condition = .cantCheck(hidden)
        // plies left at the form's default (1)
        try saver(w).save(m, itemIDs: ["FR-1"])
        XCTAssertNotEqual(w.draft.progress["FR-1"]?.status, .done,
                          "a joist record whose only value is the pre-filled 'plies = 1' must not complete FR-1")
    }

    // RoofingForm starts with layers = 1 (StructureForms.swift:389). Material and sheathing "can't check" -> RF-1 done.
    func testPreFilledLayersAloneCompletesRF1() throws {
        let w = MemoryVisitWriter(sampleDraft())
        var r = RoofingForm(buildingID: "B-1")
        r.material = .cantCheck("Roof not visible from the ground"); r.roofSheathing = .cantCheck("No attic access")
        try saver(w).save(r, itemIDs: ["RF-1"])
        XCTAssertNotEqual(w.draft.progress["RF-1"]?.status, .done,
                          "a roofing record whose only value is the pre-filled 'layers = 1' must not complete RF-1")
    }

    // OpeningForm for a door starts with sill height 0 (FloorplanForms.swift:310). Offset, width and height "can't
    // check" -> RM-3 ("Doors and windows: width, height, sill height") done.
    func testPreFilledDoorSillAloneCompletesRM3() throws {
        let w = MemoryVisitWriter(sampleDraft())
        var o = OpeningForm(kind: .door, wallID: "W-1")
        o.offsetFt = .cantCheck("Blocked by a wardrobe"); o.widthFt = .cantCheck("Blocked by a wardrobe")
        o.heightFt = .cantCheck("Blocked by a wardrobe")
        try saver(w).save(o, itemIDs: ["RM-3"])
        XCTAssertNotEqual(w.draft.progress["RM-3"]?.status, .done,
                          "a door whose only value is the pre-filled sill height 0 must not complete RM-3")
    }

    // The other direction: the scan put a door with real width/height on the plan. The engineer opens it in the
    // opening form (RecordForms.swift:247, itemIDs ["RM-3"]) and taps Save without changing anything. FormSaver.save
    // returns .unchanged BEFORE markDone (Saving.swift:34), so RM-3 is never linked; "Mark done" is then refused
    // ("nothing recorded with a value yet"). RM-3 can only be completed by editing a value or closed with a reason.
    func testScannedDoorConfirmedUnchangedCanNeverCompleteRM3() throws {
        let w = MemoryVisitWriter(sampleDraft())
        let door = Record(id: "O-1", values: OpeningValues(kind: .door, wallID: "W-1", offsetFt: 3, widthFt: 3,
                                                          heightFt: 6.8, sillHeightFt: 0),
                          evidence: Evidence(method: .scan, recordedBy: "ENG-0007", recordedAt: "2026-12-18T17:10:00Z"))
        try w.apply(.upsertOpening(door))
        try saver(w).save(OpeningForm(editing: w.draft.floorplan.openings[0]), itemIDs: ["RM-3"])
        XCTAssertNoThrow(try ReviewModel.markDone("RM-3", writer: w),
                         "a scanned door with real values must be able to complete RM-3")
    }

    // Job-type extras (REM-1..3, ADU-1..6, GC-1..5, ADD-1..2: all required) are "value items". No screen passes them
    // in itemIDs (grep RecordForms.swift), so their captures stay empty; "Mark done" is refused because nothing is
    // linked. A remodel visit with the beam fully measured still cannot complete REM-3 except by a reason.
    func testRequiredJobTypeExtraCanOnlyBeClosedWithAReason() throws {
        var d = sampleDraft()
        d.checklist.append(ChecklistEntry(id: "REM-3", source: .standard, section: "Remodel",
                                          title: "Headers over openings to be widened", how: .form, required: true))
        let w = MemoryVisitWriter(d)
        var beam = MemberForm(type: .header, floorID: .first)
        beam.location = "Over the kitchen door to be widened"
        beam.nominal = FieldInput("4x8"); beam.widthIn = FieldInput(3.5); beam.depthIn = FieldInput(7.25)
        beam.spanFt = FieldInput(6.0); beam.direction = .cantCheck("Single header"); beam.condition = FieldInput(.good)
        // What the Structure screen does for a header (MemberFormView.itemID -> FR-3).
        try saver(w).save(beam, itemIDs: ["FR-3"])
        XCTAssertEqual(w.draft.progress["FR-3"]?.status, .done)
        XCTAssertNoThrow(try ReviewModel.markDone("REM-3", writer: w),
                         "a measured header is on record; REM-3 must be completable (by a link or by hand)")
    }

    // ADU-3 is a photo item (standard, not in ItemEvidence.ruled). A photo tagged ADU-3 (TakePhotoButton in the
    // checklist row) is never linked into progress.captures, so AutoProgress skips it and "Mark done" is refused.
    func testPhotoTaggedForAPhotoExtraNeverCompletesIt() throws {
        var d = sampleDraft()
        d.checklist.append(ChecklistEntry(id: "ADU-3", source: .standard, section: "ADU",
                                          title: "Utility routes from the main house to the ADU pad (photo)",
                                          how: .photo, required: true))
        let w = MemoryVisitWriter(d)
        try w.apply(.addPhoto(photo("IMG_020", items: ["ADU-3"])))
        try AutoProgress.apply(w)
        if w.draft.progress["ADU-3"]?.status != .done {
            XCTAssertNoThrow(try ReviewModel.markDone("ADU-3", writer: w),
                             "a photo tagged ADU-3 exists; the photo item must be done or at least markable")
        }
    }
}
