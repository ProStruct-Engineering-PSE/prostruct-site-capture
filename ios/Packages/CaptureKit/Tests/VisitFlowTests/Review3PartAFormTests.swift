import CaptureModels
import Checklist
import Foundation
import XCTest
@testable import VisitFlow

/// Round 3 review, Part A: values that are no longer on screen must not reach the package.
final class Review3PartAFormTests: XCTestCase {
    /// The footing size rows are on screen only for "Footing". A size typed there and then hidden by picking "Floor
    /// slab" (or "Can't check") must not be saved: the record would say "slab" with a footing size nobody can see.
    func testReview3_SlabOrGirderNeverCarriesAHiddenFootingSize() throws {
        var f = PostSupportForm(wallID: "W-2")
        f.location = "North end of the kitchen wall"
        f.setKind(.footing)
        f.footingWidthIn.value = 16; f.footingLengthIn.value = 16
        f.footingDepthIn = .cantCheck(PostSupportForm.footingHidden)
        f.setKind(.slab)
        let slab = try f.build(id: "PS-1", stamp: stamp)
        XCTAssertEqual(slab.values.supportKind, .slab)
        XCTAssertNil(slab.values.footingWidthIn)
        XCTAssertNil(slab.values.footingLengthIn)
        XCTAssertEqual(slab.evidence.nullReasons["footing_width_in"], "Not a footing: floor slab")
        XCTAssertEqual(slab.evidence.nullReasons["footing_depth_in"], PostSupportForm.footingHidden, "own reason kept")
        XCTAssertEqual(slab.evidenceProblems(), [])
        // The form keeps what was typed, so going back to "Footing" shows it again.
        XCTAssertEqual(f.footingWidthIn.value, 16)
        // "Can't check" on what is there: the sizes typed before are not saved either.
        // (The screen's "Can't check" keeps the picked word in the form and sets the flag, like this.)
        f.setKind(.footing)
        XCTAssertTrue(f.showsFootingSize)
        f.supportKind.cantCheck = true; f.supportKind.reason = PostSupportForm.cantSee
        XCTAssertFalse(f.showsFootingSize, "the size rows leave the screen")
        let hidden = try f.build(id: "PS-1", stamp: stamp)
        XCTAssertNil(hidden.values.footingWidthIn)
        XCTAssertEqual(hidden.evidence.nullReasons["footing_width_in"], PostSupportForm.cantSee)
        XCTAssertEqual(hidden.evidenceProblems(), [])
        XCTAssertFalse(hidden.hasAnyValue(), "so REM-4 is not marked done by it")
    }

    /// Picking a foundation type closes the fields that type doesn't have. Picking another type afterwards must
    /// take those reasons back: a slab on grade must not say "No slab: crawl space" for its moisture barrier.
    func testReview3_ChangingTheFoundationTypeTakesBackTheOldTypesReasons() throws {
        var f = FoundationForm(location: "Garage")
        f.asksMoistureBarrier = true
        f.setType(.crawlspace)
        XCTAssertEqual(f.slabMoistureBarrierVisible.reason, "No slab: crawl space")
        f.setType(.slabOnGrade)
        XCTAssertFalse(f.slabMoistureBarrierVisible.cantCheck, "a slab on grade is asked about its moisture barrier")
        XCTAssertFalse(f.slabThicknessIn.cantCheck)
        XCTAssertEqual(f.crippleWallHeightIn.reason, "Slab on grade: no crawl space")
        f.setType(.crawlspace)
        XCTAssertFalse(f.crippleWallHeightIn.cantCheck, "a crawl space is asked about its cripple wall")
        XCTAssertFalse(f.exteriorGradeAboveCrawlIn.cantCheck)
        XCTAssertFalse(f.crawlSpaceHeightIn.cantCheck)
        XCTAssertEqual(f.slabMoistureBarrierVisible.reason, "No slab: crawl space")
        f.setType(.basement)
        XCTAssertEqual(f.crippleWallHeightIn.reason, "Basement: no crawl space")
        XCTAssertFalse(f.slabThicknessIn.cantCheck)
        f.setType(.other)
        XCTAssertFalse(f.crippleWallHeightIn.cantCheck)
        // A reason the engineer chose from the list stays.
        var g = FoundationForm(location: "Garage"); g.asksMoistureBarrier = true
        g.setType(.slabOnGrade)
        g.slabMoistureBarrierVisible = .cantCheck(FoundationForm.cantTellBarrier)
        g.setType(.other)
        XCTAssertEqual(g.slabMoistureBarrierVisible.reason, FoundationForm.cantTellBarrier)
    }

    /// A foundation from before round 3 has no `sill_species` key. It is still the kind of record an office question
    /// about the sill species is about, so the element picker suggests it.
    func testReview3_ElementPickerSuggestsARecordThatHasNotRecordedTheOptionalValueYet() throws {
        var d = sampleDraft()
        let old = Record(id: "F-1", values: FoundationValues(type: .crawlspace, location: "Under the north wall", wallIDs: []),
                         evidence: Evidence(method: .seen, methodByField: [:], photos: [], recordedBy: "ENG-0007",
                                            recordedAt: "2026-12-18T17:20:00Z", nullReasons: [:]))
        d.structure.foundations = [old]
        XCTAssertNil(try PackageJSON.tree(old).objectValue?["sill_species"])
        var q = try XCTUnwrap(sampleQuestions.questions.first)
        q.answerFields = ["sill_species"]
        let options = ElementLookup.options(for: q, in: d)
        XCTAssertEqual(Set(options.filter(\.suggested).map(\.id)), ["F-1"])
    }
}
