import CaptureModels
import Checklist
import Foundation
import XCTest
@testable import VisitFlow

/// Round 3: the nine checklist additions. Every new value is a value, or "can't check" with a reason; nothing is
/// guessed; items complete only from real values.
final class Round3FormTests: XCTestCase {
    private func saver(_ w: MemoryVisitWriter) -> FormSaver { FormSaver(writer: w, engineerID: "ENG-0007") }
    private func status(_ w: MemoryVisitWriter, _ id: String) -> ChecklistFile.Status { w.draft.progress[id]?.status ?? .notDone }
    private func card(_ d: VisitDraft, _ step: VisitStep, _ id: String) -> StepTask? {
        StepTasks.groups(step, in: d).flatMap(\.tasks).first { $0.id == id }
    }

    /// The sample visit (one building, four walls) with the real bundled checklist for a job type. The other
    /// VisitFlow tests use the demo server's short stand-in list, which has none of the job-type items.
    private func draft(_ jobType: JobType = .remodel) -> VisitDraft {
        var d = sampleDraft()
        d.project.jobType = jobType
        d.checklist = try! StandardChecklists.list(for: jobType).items
        return d
    }

    /// A foundation form with every pre-round-3 size closed, so a test only deals with the new fields.
    private func foundation(_ type: FoundationType = .crawlspace) -> FoundationForm {
        var f = FoundationForm(location: "Under the north wall")
        f.setType(type)
        for k in [\FoundationForm.footingWidthIn, \.footingDepthIn, \.stemWallHeightIn, \.stemWallThicknessIn,
                  \.crawlSpaceHeightIn, \.slabThicknessIn, \.sillPlateWidthIn, \.sillPlateDepthIn,
                  \.anchorBoltDiameterIn, \.anchorBoltSpacingIn, \.anchorBoltEdgeDistanceIn] where f[keyPath: k].value == nil {
            f[keyPath: k] = .cantCheck(FoundationForm.belowGrade)
        }
        return f
    }

    // MARK: 1. exterior wall finish (BLD-4)

    func testExteriorFinishIsAValueOrAReason() throws {
        let w = MemoryVisitWriter(draft())
        var b = BuildingForm(editing: w.draft.floorplan.buildings[0])
        b.exteriorWallFinish = FieldInput()
        XCTAssertEqual(problems { _ = try b.build(id: "B-1", stamp: stamp) },
                       ["Outside wall finish: enter a value, or tap \"Can't check\" and say why."])
        b.exteriorWallFinish = .cantCheck(BuildingForm.finishReasons[0])
        try saver(w).save(b, itemIDs: ["BLD-1"])
        XCTAssertNil(w.draft.floorplan.buildings[0].values.exteriorWallFinish)
        XCTAssertEqual(w.draft.floorplan.buildings[0].evidence.nullReasons["exterior_wall_finish"], BuildingForm.finishReasons[0])
        XCTAssertEqual(status(w, "BLD-4"), .notDone, "a reason on the field is not a value: the item stays open")
        XCTAssertEqual(card(w.draft, .building, "building-B-1")?.status, .done, "nothing more to enter on the card")
        b = BuildingForm(editing: w.draft.floorplan.buildings[0])
        XCTAssertTrue(b.exteriorWallFinish.cantCheck, "the reason loads back into the form")
        b.exteriorWallFinish = FieldInput(.brittleOther, method: .seen)
        try saver(w).save(b, itemIDs: ["BLD-1"])
        XCTAssertEqual(w.draft.floorplan.buildings[0].values.exteriorWallFinish, .brittleOther)
        XCTAssertEqual(status(w, "BLD-4"), .done)
        XCTAssertEqual(w.draft.floorplan.buildings[0].evidenceProblems(), [])
    }

    func testBuildingCardAsksForTheFinishOnARecordFromBeforeRound3() throws {
        var d = draft()
        d.floorplan.buildings[0].values.exteriorWallFinish = nil
        XCTAssertEqual(card(d, .building, "building-B-1")?.status, .partly("Still needed: outside wall finish"))
        XCTAssertTrue(VisitSteps.progress(of: .building, in: d).missing.contains("Exterior wall finish per building"))
        // A visit started before round 3 has no BLD-4 on its checklist: its card is not reopened.
        d.checklist.removeAll { $0.id == "BLD-4" }
        XCTAssertEqual(card(d, .building, "building-B-1")?.status, .done)
        // Closed with a reason: nothing more to do.
        var closed = draft()
        closed.floorplan.buildings[0].values.exteriorWallFinish = nil
        let w = MemoryVisitWriter(closed)
        try ReviewModel.close("BLD-4", reason: "Scaffold wrap on every side", writer: w)
        XCTAssertEqual(card(w.draft, .building, "building-B-1")?.status, .done)
    }

    // MARK: 4. stud spacing (WT-1)

    func testStudSpacing() throws {
        var f = WallTypeForm(); f.thicknessIn.value = 4.75; f.measuredAtWallID = "W-1"; f.fillStuds(nominal: "2x4")
        XCTAssertEqual(problems { _ = try f.build(id: "WT-1", stamp: stamp) },
                       ["Stud spacing: enter a value, or tap \"Can't check\" and say why."])
        f.setSpacing(WallTypeForm.usualSpacings[1])
        XCTAssertEqual(try f.build(id: "WT-1", stamp: stamp).values.studSpacingIn, 24)
        f.studSpacingIn.value = 19.2
        XCTAssertEqual(try f.build(id: "WT-1", stamp: stamp).values.studSpacingIn, 19.2, "any other spacing can be typed")
        f.studSpacingIn = FieldInput()
        XCTAssertEqual(f.cantCheckTheRest("Covered by finishes, can't see"), 1)
        let r = try f.build(id: "WT-1", stamp: stamp)
        XCTAssertNil(r.values.studSpacingIn)
        XCTAssertEqual(r.evidence.nullReasons, ["stud_spacing_in": "Covered by finishes, can't see"])
        XCTAssertEqual(WallTypeForm(editing: r).studSpacingIn.reason, "Covered by finishes, can't see")
    }

    // MARK: 9 and 8. plate height (FL-2), attic clear height (GC-7)

    func testPlateHeightIsSeparateFromCeilingHeight() throws {
        let w = MemoryVisitWriter(draft())
        var f = FloorForm(floor: .first, buildingID: "B-1")
        f.ceilingHeightFt.value = 8.0; f.floorDepthIn = .cantCheck("Slab on grade"); f.roofSlopeInPerFt.value = 4
        XCTAssertEqual(problems { try saver(w).save(f, itemIDs: ["FL-1"]) },
                       ["Plate height: enter a value, or tap \"Can't check\" and say why."])
        f.plateHeightFt.value = 9.08
        try saver(w).save(f, itemIDs: ["FL-1"])
        let rec = try XCTUnwrap(w.draft.floorplan.floors.first)
        XCTAssertEqual(rec.values.plateHeightFt, 9.08)
        XCTAssertEqual(rec.values.ceilingHeightFt, 8.0)
        XCTAssertEqual(status(w, "FL-2"), .done)
        XCTAssertNil(rec.values.atticClearHeightFt)
        XCTAssertNil(rec.evidence.nullReasons["attic_clear_height_ft"], "a remodel doesn't ask for the attic clear height")
        XCTAssertNil(try PackageJSON.tree(rec).objectValue?["attic_clear_height_ft"], "so it is not in the package")
    }

    func testPlateHeightReasonOnEveryFloorLeavesTheItemOpenAndTheCardFlagsAnOldRecord() throws {
        let w = MemoryVisitWriter(draft())
        var f = FloorForm(floor: .first, buildingID: "B-1")
        f.ceilingHeightFt.value = 8.0; f.floorDepthIn.value = 9.25; f.roofSlopeInPerFt.value = 4
        f.plateHeightFt = .cantCheck(FloorForm.plateReasons[0])
        try saver(w).save(f, itemIDs: ["FL-1"])
        XCTAssertEqual(status(w, "FL-1"), .done)
        XCTAssertEqual(status(w, "FL-2"), .notDone, "no floor has a plate height: close FL-2 with a reason instead")
        XCTAssertEqual(card(w.draft, .building, "floor-B-1-first")?.status, .done)
        // A floor saved before round 3 has neither a value nor a reason: its card says what is still needed.
        var old = w.draft.floorplan.floors[0]
        old.evidence.nullReasons["plate_height_ft"] = nil
        try w.apply(.upsertFloor(old))
        XCTAssertEqual(card(w.draft, .building, "floor-B-1-first")?.status, .partly("Still needed: plate height"))
        XCTAssertEqual(old.evidenceProblems(), [], "the old record itself is still valid")
    }

    func testAtticClearHeightIsAskedOnlyOnAGarageConversion() throws {
        let w = MemoryVisitWriter(draft(.garageConversion))
        XCTAssertTrue(w.draft.checklist.contains { $0.id == "GC-7" })
        let attic = try XCTUnwrap(card(w.draft, .structure, "attic"))
        XCTAssertEqual(attic.itemIDs, ["GC-7"])
        XCTAssertEqual(attic.action, .floor(.first, buildingID: "B-1"))
        XCTAssertEqual(attic.status, .todo)
        var f = FloorForm(floor: .first, buildingID: "B-1")
        f.askForJob(w.draft)
        XCTAssertTrue(f.asksAtticClearHeight)
        f.ceilingHeightFt.value = 8.0; f.floorDepthIn = .cantCheck("Slab on grade"); f.roofSlopeInPerFt.value = 4
        f.plateHeightFt.value = 8.08
        XCTAssertEqual(problems { try saver(w).save(f, itemIDs: ["FL-1"]) },
                       ["Attic clear height: enter a value, or tap \"Can't check\" and say why."])
        f.atticClearHeightFt.value = 3.5
        try saver(w).save(f, itemIDs: ["FL-1"])
        XCTAssertEqual(status(w, "GC-7"), .done)
        XCTAssertEqual(card(w.draft, .structure, "attic")?.status, .done)
        XCTAssertEqual(card(w.draft, .structure, "attic")?.detail, "3' 6\"")
        // "Can't check the rest" closes it only where it is asked.
        var again = FloorForm(floor: .second, buildingID: "B-1")
        XCTAssertEqual(again.cantCheckTheRest("No access"), 5)
        again = FloorForm(floor: .second, buildingID: "B-1"); again.askForJob(w.draft)
        XCTAssertEqual(again.cantCheckTheRest("No access"), 6)
        XCTAssertNil(card(draft(), .structure, "attic"), "no attic card on a remodel")
    }

    // MARK: FN-1 and 3, 5. footing bars, concrete strength, sill species, cripple wall, outside ground

    func testFoundationAdditions() throws {
        var f = foundation()
        XCTAssertEqual(Set(problems { _ = try f.build(id: "F-1", stamp: stamp) }), [
            "Footing bars: enter a value, or tap \"Can't check\" and say why.",
            "Sill plate species: enter a value, or tap \"Can't check\" and say why.",
            "Cripple wall height: enter a value, or tap \"Can't check\" and say why.",
            "Outside ground above the crawl space: enter a value, or tap \"Can't check\" and say why.",
        ], "concrete strength starts as 'no record'; the moisture barrier is not asked on a remodel")
        f.footingBars.value = .twoNo4TopAndBottom
        f.sillSpecies = .cantCheck(FoundationForm.noSillStamp)
        f.crippleWallHeightIn.value = 0
        f.exteriorGradeAboveCrawlIn.value = 0
        let r = try f.build(id: "F-1", stamp: stamp)
        XCTAssertEqual(r.values.footingBars, .twoNo4TopAndBottom)
        XCTAssertEqual(r.values.crippleWallHeightIn, 0, "0 means there is no cripple wall")
        XCTAssertEqual(r.values.exteriorGradeAboveCrawlIn, 0, "level with the crawl-space ground")
        XCTAssertNil(r.values.sillSpecies)
        XCTAssertEqual(r.evidence.nullReasons["sill_species"], "No grade stamp visible")
        XCTAssertEqual(r.evidence.nullReasons["concrete_strength_psi"], FoundationForm.noConcreteRecord)
        XCTAssertNil(r.values.concreteStrengthSource)
        XCTAssertNil(r.evidence.nullReasons["slab_moisture_barrier_visible"])
        XCTAssertEqual(r.evidenceProblems(), [])
        f.crippleWallHeightIn.value = -1
        XCTAssertEqual(problems { _ = try f.build(id: "F-1", stamp: stamp) }, ["Cripple wall height: can't be negative."])
    }

    func testConcreteStrengthOnlyWithTheRecordItCameFrom() throws {
        var f = foundation()
        f.footingBars = .cantCheck(FoundationForm.barsNotVisible); f.sillSpecies.value = .dfL
        f.crippleWallHeightIn.value = 14; f.exteriorGradeAboveCrawlIn.value = 6
        f.concreteStrengthPsi = FieldInput(2500)
        XCTAssertEqual(problems { _ = try f.build(id: "F-1", stamp: stamp) },
                       ["Record the strength came from: at least 3 characters."])
        f.concreteStrengthSource = "1988 permit drawings, sheet S1 (made up)"
        let r = try f.build(id: "F-1", stamp: stamp)
        XCTAssertEqual(r.values.concreteStrengthPsi, 2500)
        XCTAssertEqual(r.values.concreteStrengthSource, "1988 permit drawings, sheet S1 (made up)")
        let back = FoundationForm(editing: r)
        XCTAssertEqual(back.concreteStrengthSource, "1988 permit drawings, sheet S1 (made up)")
        XCTAssertEqual(back.sillSpecies.value, .dfL)
        // Back to "no record": the words are not written without a strength.
        f.concreteStrengthPsi = .cantCheck(FoundationForm.noConcreteRecord)
        XCTAssertNil(try f.build(id: "F-1", stamp: stamp).values.concreteStrengthSource)
    }

    func testSlabOnGradeClosesTheCrawlSpaceFields() throws {
        var f = FoundationForm(location: "Garage slab")
        f.setType(.slabOnGrade)
        XCTAssertEqual(f.crippleWallHeightIn.reason, "Slab on grade: no crawl space")
        XCTAssertEqual(f.exteriorGradeAboveCrawlIn.reason, "Slab on grade: no crawl space")
        var g = FoundationForm(location: "North wall"); g.crippleWallHeightIn.value = 12
        g.setType(.basement)
        XCTAssertEqual(g.crippleWallHeightIn.value, 12, "a value already entered is kept")
    }

    func testEditingAFoundationFromBeforeRound3() throws {
        var old = try foundation().build(id: "F-1", stamp: stamp, lenient: true)
        for f in FoundationValues.optionalValueFields { old.evidence.nullReasons[f] = nil }
        XCTAssertEqual(old.evidenceProblems(), [])
        let f = FoundationForm(editing: old)
        XCTAssertFalse(f.footingBars.cantCheck)
        XCTAssertNil(f.footingBars.value)
        XCTAssertEqual(f.concreteStrengthPsi.reason, FoundationForm.noConcreteRecord, "starts the way a new form does")
        XCTAssertEqual(problems { _ = try f.build(id: "F-1", stamp: stamp) }.count, 4, "the new values are asked for on edit")
        var g = f
        XCTAssertEqual(g.cantCheckTheRest("No access"), 4)
        XCTAssertEqual(try g.build(id: "F-1", stamp: stamp).evidenceProblems(), [])
    }

    // MARK: 8. slab moisture barrier (GC-6)

    func testMoistureBarrierOnAGarageConversion() throws {
        let w = MemoryVisitWriter(draft(.garageConversion))
        XCTAssertEqual(FoundationForm.itemIDs(in: w.draft), ["FN-1", "FN-2", "FN-3", "GC-6"])
        XCTAssertEqual(FoundationForm.itemIDs(in: draft()), ["FN-1", "FN-2", "FN-3"])
        XCTAssertEqual(card(w.draft, .structure, "foundation")?.itemIDs, ["FN-1", "FN-2", "FN-3", "GC-6"])
        var f = foundation(.slabOnGrade)
        f.askForJob(w.draft)
        f.footingBars = .cantCheck(FoundationForm.barsNotVisible); f.sillSpecies = .cantCheck(FoundationForm.noSillStamp)
        XCTAssertEqual(problems { _ = try f.build(id: "F-1", stamp: stamp) },
                       ["Slab moisture barrier: enter a value, or tap \"Can't check\" and say why."])
        f.slabMoistureBarrierVisible = .cantCheck(FoundationForm.cantTellBarrier)
        let id = try saver(w).save(f, itemIDs: FoundationForm.itemIDs(in: w.draft)).id
        XCTAssertEqual(status(w, "FN-1"), .done)
        XCTAssertEqual(status(w, "GC-6"), .notDone, "\"can't tell\" is a reason, not an answer")
        var again = FoundationForm(editing: try XCTUnwrap(w.draft.structure.foundations.first { $0.id == id }))
        again.askForJob(w.draft)
        again.slabMoistureBarrierVisible = FieldInput(false)
        try saver(w).save(again, itemIDs: FoundationForm.itemIDs(in: w.draft))
        XCTAssertEqual(w.draft.structure.foundations[0].values.slabMoistureBarrierVisible, false)
        XCTAssertEqual(status(w, "GC-6"), .done, "\"no, there is none\" is a real answer")
        // A crawl space has no slab: the field is closed for the engineer.
        var crawl = FoundationForm(location: "House"); crawl.askForJob(w.draft); crawl.setType(.crawlspace)
        XCTAssertEqual(crawl.slabMoistureBarrierVisible.reason, "No slab: crawl space")
    }

    // MARK: 6. chimney extras (RF-3)

    func testChimneyExtras() throws {
        var ch = ChimneyForm(wallID: "W-2")
        ch.material.value = .concrete; ch.planWidthFt.value = 2; ch.planDepthFt.value = 2
        ch.heightAboveRoofFt.value = 3; ch.condition.value = .fair
        XCTAssertEqual(problems { _ = try ch.build(id: "CH-1", stamp: stamp) }.count, 9, "nine new values")
        ch.reinforced = .cantCheck(ChimneyForm.reinforcingHidden)
        ch.anchored.value = false; ch.position.value = .interior; ch.stories.value = 2
        ch.serves.value = "Furnace flue"; ch.affectedByWork.value = true
        XCTAssertEqual(ch.cantCheckTheRest(ChimneyForm.footingHidden), 3, "only the three footing sizes are left")
        let r = try ch.build(id: "CH-1", stamp: stamp)
        XCTAssertEqual(r.evidenceProblems(), [])
        XCTAssertEqual(r.values.material, .concrete)
        XCTAssertNil(r.values.reinforced)
        XCTAssertEqual(r.values.anchored, false)
        XCTAssertEqual(r.values.position, .interior)
        XCTAssertEqual(r.values.stories, 2)
        XCTAssertEqual(r.values.serves, "Furnace flue")
        XCTAssertEqual(r.values.affectedByWork, true)
        XCTAssertEqual(Set(r.evidence.nullReasons.keys),
                       ["reinforced", "footing_width_in", "footing_length_in", "footing_depth_in"])
        let back = ChimneyForm(editing: r)
        XCTAssertEqual(back.reinforced.reason, ChimneyForm.reinforcingHidden)
        XCTAssertEqual(back.affectedByWork.value, true)
        ch.stories.value = 0
        XCTAssertEqual(problems { _ = try ch.build(id: "CH-1", stamp: stamp) }, ["Storeys: must be 1 or more."])
    }

    // MARK: 7. under each new post (REM-4)

    func testPostSupportForm() throws {
        var f = PostSupportForm(wallID: "W-2")
        XCTAssertEqual(problems { _ = try f.build(id: "PS-1", stamp: stamp) }.count, 5, "where, what, and three sizes")
        f.location = "North end of the kitchen wall"
        f.setKind(.girder)
        XCTAssertEqual(f.footingWidthIn.reason, "Not a footing: girder")
        let girder = try f.build(id: "PS-1", stamp: stamp)
        XCTAssertEqual(girder.values.supportKind, .girder)
        XCTAssertEqual(girder.values.wallID, "W-2")
        XCTAssertEqual(girder.evidence.nullReasons.count, 3)
        XCTAssertEqual(girder.evidenceProblems(), [])
        // Changing to a footing opens the sizes again; a size typed in is never thrown away.
        f.setKind(.footing)
        XCTAssertFalse(f.footingWidthIn.cantCheck)
        f.footingWidthIn.value = 16; f.footingLengthIn.value = 16
        f.footingDepthIn = .cantCheck(PostSupportForm.footingHidden)
        f.setKind(.slab)
        XCTAssertEqual(f.footingWidthIn.value, 16)
        XCTAssertEqual(f.footingDepthIn.reason, PostSupportForm.footingHidden)
        f.setKind(.footing)
        let footing = try f.build(id: "PS-1", stamp: stamp)
        XCTAssertEqual(footing.values.footingWidthIn, 16)
        XCTAssertEqual(footing.evidence.nullReasons, ["footing_depth_in": PostSupportForm.footingHidden])
        XCTAssertEqual(PostSupportForm(editing: footing).supportKind.value, .footing)
        // "Can't check" on what is there also closes the three sizes (their rows are not on screen then).
        var hidden = PostSupportForm(); hidden.location = "South end of the kitchen wall"
        hidden.supportKind = .cantCheck(PostSupportForm.cantSee)
        let h = try hidden.build(id: "PS-2", stamp: stamp)
        XCTAssertEqual(h.evidence.nullReasons.count, 4)
        XCTAssertEqual(h.evidence.nullReasons["footing_depth_in"], PostSupportForm.cantSee)
        XCTAssertEqual(h.evidenceProblems(), [])
    }

    func testPostSupportsCompleteREM4OnlyFromARealAnswer() throws {
        let w = MemoryVisitWriter(draft())
        let task = try XCTUnwrap(card(w.draft, .structure, "postsupports"))
        XCTAssertEqual(task.itemIDs, ["REM-4"])
        XCTAssertEqual(task.action, .postSupport)
        XCTAssertEqual(task.status, .todo)
        XCTAssertTrue(task.required)
        var f = PostSupportForm()
        f.location = "South end of the kitchen wall"
        XCTAssertEqual(f.cantCheckTheRest(PostSupportForm.cantSee), 4)
        let id = try saver(w).save(f, itemIDs: [PostSupportForm.itemID]).id
        XCTAssertEqual(id, "PS-1")
        XCTAssertEqual(status(w, "REM-4"), .notDone, "nothing seen: the item is closed with a reason, not marked done")
        XCTAssertNil(w.draft.structure.postSupports[0].evidence.method)
        XCTAssertNotNil(ItemEvidence.handDoneRefusal("REM-4", in: w.draft))
        var g = PostSupportForm(editing: w.draft.structure.postSupports[0])
        g.setKind(.slab)
        try saver(w).save(g, itemIDs: [PostSupportForm.itemID])
        XCTAssertEqual(status(w, "REM-4"), .done)
        XCTAssertEqual(card(w.draft, .structure, "postsupports")?.records.map(\.detail), ["Floor slab"])
        XCTAssertEqual(DisplayNames.element("PS-1", in: w.draft), "Under a new post, South end of the kitchen wall")
        // Round 3 review: the card and the form use the same words.
        let rem4 = try XCTUnwrap(w.draft.checklist.first { $0.id == "REM-4" })
        XCTAssertEqual(StepTasks.shortTitle(rem4), "Under a new post")
        XCTAssertEqual(VisitStep.step(forElement: "PS-1", in: w.draft), .structure)
        // Deleting the record reopens the item.
        try w.apply(.removeElement(id: "PS-1"))
        try AutoProgress.apply(w)
        XCTAssertEqual(status(w, "REM-4"), .notDone)
        // No bearing wall removed: closed as "not present".
        try ReviewModel.close("REM-4", reason: "Not present", writer: w)
        XCTAssertEqual(card(w.draft, .structure, "postsupports")?.status, .skipped("Not present"))
        XCTAssertNil(card(draft(.adu), .structure, "postsupports"), "only on a remodel")
    }

    // MARK: 2. roof sheathing panel (RF-1) and words on screen

    func testRoofSheathingChoicesAndLabels() {
        XCTAssertEqual(RoofSheathing.formChoices, [.plywood, .osb, .boards, .skipBoards])
        XCTAssertFalse(RoofSheathing.formChoices.contains(.unknown), "can't see = Can't check with a reason")
        XCTAssertEqual(ExteriorWallFinish.allCases.map(\.label),
                       ["Stucco", "Other brittle (brick veneer, stone)", "Flexible (siding, panel)"])
        XCTAssertEqual(FootingBars.allCases.map(\.label), ["None", "1 #4 top and bottom", "2 #4 top and bottom"])
        XCTAssertEqual(SillSpecies.allCases.map(\.label), ["DF-L", "Hem-Fir", "Other"])
        XCTAssertEqual(ChimneyMaterial.concrete.label, "Concrete")
        XCTAssertEqual(PostSupportKind.allCases.map(\.label), ["Floor slab", "Footing", "Girder"])
        XCTAssertEqual(DisplayNames.field("concrete_strength_psi"), "Concrete strength")
        XCTAssertEqual(DisplayNames.field("exterior_grade_above_crawl_in"), "Outside ground above the crawl space")
        XCTAssertEqual(DisplayNames.clean("B-1: 'exterior_wall_finish' is null without a reason", in: draft()),
                       "Main house: Outside wall finish has no value and no reason: enter it, or tap \"Can't check\" and say why")
        for id in ["BLD-4", "FL-2", "GC-6", "GC-7", "REM-4"] { XCTAssertNotNil(StepTasks.shortTitles[id], id) }
    }

    /// Every new item is on a step and on exactly one card, for every job type.
    func testNewItemsHaveOneCardEach() throws {
        for jt in JobType.allCases {
            let d = emptyDraft(jobType: jt)
            let cards = VisitStep.allCases.flatMap { StepTasks.groups($0, in: d).flatMap(\.tasks) }
            for id in ["BLD-4", "FL-2", "GC-6", "GC-7", "REM-4"] where d.checklist.contains(where: { $0.id == id }) {
                XCTAssertEqual(cards.filter { $0.itemIDs.contains(id) }.count, 1, "\(jt.rawValue) \(id)")
                XCTAssertNotNil(VisitStep.step(for: try XCTUnwrap(d.checklist.first { $0.id == id })), id)
            }
        }
    }
}

private extension FoundationForm {
    /// Build with every still-empty new field closed (for tests that then strip them to make an old record).
    func build(id: String, stamp: Stamp, lenient: Bool) throws -> Record<FoundationValues> {
        var f = self
        _ = f.cantCheckTheRest("Not recorded")
        return try f.build(id: id, stamp: stamp)
    }
}

final class Round3ScreenHelperTests: XCTestCase {
    func testRoofSheathingOffersCantTellOnlyWhenAnOlderRecordHoldsIt() throws {
        var f = RoofingForm(buildingID: "B-1")
        XCTAssertEqual(f.sheathingChoices, RoofSheathing.formChoices)
        f.material.value = .asphaltShingle; f.roofSheathing.value = .unknown
        let old = try f.build(id: "RC-1", stamp: stamp)
        XCTAssertEqual(RoofingForm(editing: old).sheathingChoices.last, .unknown, "the saved value can still be shown")
        f.roofSheathing = .cantCheck(RoofingForm.sheathingReasons[1])
        XCTAssertNil(try f.build(id: "RC-1", stamp: stamp).values.roofSheathing)
    }

    func testRowsForJobOnlyFieldsShowWhenAskedOrAlreadyRecorded() {
        var floor = FloorForm(floor: .first, buildingID: "B-1")
        XCTAssertFalse(floor.showsAtticClearHeight)
        floor.atticClearHeightFt.value = 4
        XCTAssertTrue(floor.showsAtticClearHeight, "a value already recorded is never hidden")
        var gc = sampleDraft()
        gc.checklist = try! StandardChecklists.list(for: .garageConversion).items
        XCTAssertTrue(FloorForm(floor: .first, buildingID: "B-1").askingForJob(gc).showsAtticClearHeight)
        XCTAssertTrue(FoundationForm().askingForJob(gc).showsMoistureBarrier)
        XCTAssertFalse(FoundationForm().askingForJob(sampleDraft()).showsMoistureBarrier)
        var ch = ChimneyForm(); ch.setServes(.appliance)
        XCTAssertEqual(ch.serves.value, "appliance", "D-PG-9: the pick-list word")
    }
}

final class Round3DownloadedChecklistTests: XCTestCase {
    /// The server's checklist has no "required if present" field yet, so REM-4 is known by its ID: closing it as
    /// "Not present" (no bearing wall removed) is offered first.
    func testREM4IsRequiredIfPresentWhenDownloaded() throws {
        XCTAssertTrue(ChecklistConversion.requiredIfPresentIDs.contains(PostSupportForm.itemID))
        let bundled = try StandardChecklists.bundledFile()
        XCTAssertEqual(bundled.extras["remodel"]?.first { $0.id == "REM-4" }?.requiredIfPresent, true)
    }
}
