import CaptureModels
import Checklist
import FloorPlan
import XCTest
@testable import VisitFlow

/// The step screens as cards: everything required has exactly one card, so nothing is listed twice or missing.
final class StepTasksTests: XCTestCase {
    private func cards(_ d: VisitDraft) -> [(VisitStep, StepTask)] {
        VisitStep.allCases.flatMap { s in StepTasks.groups(s, in: d).flatMap(\.tasks).map { (s, $0) } }
    }

    /// Every bundled item (standard and all job-type extras) as a draft's checklist.
    private func fullChecklist() throws -> VisitDraft {
        var d = emptyDraft()
        let f = try StandardChecklists.bundledFile()
        let have = Set(d.checklist.map(\.id))
        for i in f.items + f.extras.values.flatMap({ $0 }) where !have.contains(i.id) {
            d.checklist.append(ChecklistEntry(id: i.id, source: .standard, section: i.section, title: i.title, how: i.how,
                                              values: i.values, required: i.required,
                                              requiredIfPresent: i.requiredIfPresent))
        }
        return d
    }

    func testEveryItemHasExactlyOneCard() throws {
        for (name, base) in [("empty", try fullChecklist()), ("with data", sampleDraft())] {
            let all = cards(base)
            for i in base.checklist where VisitStep.step(for: i) != nil {
                let n = all.filter { $0.1.itemIDs.contains(i.id) }.count
                XCTAssertEqual(n, 1, "\(name): \(i.id) is on \(n) cards")
            }
            for s in VisitStep.allCases {
                let ids = StepTasks.groups(s, in: base).flatMap(\.tasks).map(\.id)
                XCTAssertEqual(Set(ids).count, ids.count, "\(name): two cards with one ID on \(s)")
            }
        }
    }

    /// A step that still has something required missing always shows an open required card.
    func testAStepWithWorkLeftShowsAnOpenCard() throws {
        for d in [try fullChecklist(), emptyDraft(), sampleDraft()] {
            for p in VisitSteps.progress(d) where p.step != .review && !p.missing.isEmpty {
                XCTAssertGreaterThan(StepTasks.openCount(p.step, in: d), 0, "\(p.step): \(p.missing)")
            }
        }
    }

    func testCardsFollowTheData() throws {
        let w = MemoryVisitWriter(emptyDraft())
        func card(_ s: VisitStep, _ id: String) -> StepTask? { StepTasks.groups(s, in: w.draft).flatMap(\.tasks).first { $0.id == id } }
        XCTAssertEqual(card(.structure, "foundation")?.status, .todo)
        try ReviewModel.close("FN-2", reason: "No crawl space access", writer: w)
        XCTAssertEqual(card(.structure, "foundation")?.status, .partly("Still needed: foundation and footing, anchor bolts"))
        for i in ["FN-1", "FN-3"] { try ReviewModel.close(i, reason: "No crawl space access", writer: w) }
        XCTAssertEqual(card(.structure, "foundation")?.status, .skipped("No crawl space access"))
        XCTAssertNotNil(card(.wallTypes, "walltypes")?.blocked, "no walls to measure at before a scan")
        XCTAssertEqual(card(.wallTypes, "walltypes")?.blockedStep, .rooms)
        XCTAssertTrue(StepTasks.groups(.review, in: w.draft).isEmpty)
    }

    func testReviewHasOneRowPerStep() throws {
        let d = emptyDraft()
        let left = ReviewModel(draft: d, gate: BasicReviewGate()).leftByStep(in: d)
        XCTAssertEqual(Set(left.steps.map(\.step)).count, left.steps.count)
        XCTAssertTrue(left.steps.first { $0.step == .arrive }?.left.contains("House front") ?? false)
        for r in left.steps { XCTAssertEqual(r.left.count, StepTasks.openCount(r.step, in: d), "\(r.step)") }
    }

    /// Nothing that blocks finishing may be missing from Review: its step has a row, or it is listed on its own.
    func testReviewHidesNoBlocker() throws {
        for d in [emptyDraft(), sampleDraft(), try fullChecklist()] {
            let model = ReviewModel(draft: d, gate: BasicReviewGate())
            let left = model.leftByStep(in: d)
            for t in model.todo(in: d) {
                XCTAssertTrue(left.steps.contains { $0.step == t.step } || left.other.contains(t), t.message)
            }
        }
    }

    func testArrivalKeepsItsTime() throws {
        let w = MemoryVisitWriter(emptyDraft())
        try Arrive.record(w, fix: GPSFix(lat: 37, lon: -122, accuracyM: 5), now: Timestamps.date("2026-12-18T17:05:00Z")!)
        XCTAssertEqual(w.draft.arrivalAt, "2026-12-18T17:05:00Z")
        // A draft saved by an older build has no arrival time and must still open.
        var o = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(w.draft)) as? [String: Any])
        o.removeValue(forKey: "arrivalAt")
        let old = try JSONDecoder().decode(VisitDraft.self, from: JSONSerialization.data(withJSONObject: o))
        XCTAssertNil(old.arrivalAt)
        XCTAssertEqual(old.arrivalGPS, w.draft.arrivalGPS)
    }

    func testShortCorner() {
        XCTAssertEqual(DisplayNames.shortCorner(OriginPresets.corners[0]), "Front-left corner")
        XCTAssertEqual(DisplayNames.shortCorner("by the gate"), "by the gate")
    }
}
