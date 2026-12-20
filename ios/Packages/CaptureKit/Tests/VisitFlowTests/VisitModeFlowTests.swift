import CaptureCore
import CaptureModels
import Checklist
import Foundation
import XCTest
@testable import VisitFlow

// Visit modes through the visit flow: the step list, progress, review and counts follow the mode; a structure-only
// visit with no room scan can be finished, sealed and packaged, and the Python validator accepts the package.

/// The app's real checklist source (ios/App/AppShell/AppWiring.swift, `AgentEChecklists`).
struct BundledChecklists: ChecklistProviding {
    func checklist(for jobType: JobType, questions: SiteQuestionSet?) throws -> (version: String, items: [ChecklistEntry]) {
        let std = try StandardChecklists.list(for: jobType)
        return (std.version, ChecklistMerge.merge(standard: std.items, questions: questions, fable: []))
    }
}

/// The app's real review gate (`AgentEReviewGate` in AppWiring.swift).
struct RealReviewGate: ReviewGating {
    func evaluate(_ draft: VisitDraft) -> ReviewOutcome {
        let r = ReviewGate.evaluate(draft)
        var targets: [String: ReviewTarget] = [:]
        for i in r.blocking where targets[i.message] == nil {
            targets[i.message] = ReviewTarget(itemID: i.itemID, elementID: i.elementID)
        }
        return ReviewOutcome(canSeal: r.canSeal, blocking: r.blocking.map(\.message), warnings: r.warnings.map(\.message),
                             targets: targets)
    }
}

/// Visits on disk, as in the app (journaled, crash-safe), without the upload queue.
final class DiskRepository: VisitRepository {
    let store: VisitStore
    init(_ store: VisitStore) { self.store = store }
    func create(_ draft: VisitDraft) throws -> VisitWriter { try store.create(draft) }
    func open(visitID: String) throws -> VisitWriter { try store.open(visitID: visitID) }
}

private let modeRepo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
private let modeSamplePhoto = modeRepo.appendingPathComponent("samples/packages/0000000001/V20261218-K7Q2M9XA/photos/IMG_001.jpg")
private let modeQuestions = modeRepo.appendingPathComponent("samples/site_questions_SAMPLE_v2.json")

func modeValidator(_ dir: URL) throws -> (Int32, String) {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/env")
    p.arguments = ["python3", modeRepo.appendingPathComponent("tools/validator/validate_package.py").path, dir.path,
                   "--questions", modeQuestions.path]
    let pipe = Pipe(); p.standardOutput = pipe; p.standardError = pipe
    try p.run()
    let out = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    p.waitUntilExit()
    XCTAssertTrue(out.contains("VALID"), out)
    return (p.terminationStatus, out)
}

/// A fresh visit from the app's real bundled list, in a mode.
func modeDraft(_ mode: VisitMode, jobType: JobType = .addition, questions: SiteQuestionSet? = nil) throws -> VisitDraft {
    let c = try BundledChecklists().checklist(for: jobType, questions: questions)
    var d = VisitDraft(visitID: "V20261218-K7Q2M9XA",
                       project: ProjectRef(projectNumber: "0000000001", address: "100 Example Street (made up)",
                                           jobType: jobType),
                       engineer: testEngineer, startedAt: "2026-12-18T17:00:00Z", device: testDevice,
                       standinsActive: [], checklist: c.items, standardListVersion: c.version,
                       fable: .init(status: .standin, schemaVersion: nil), questions: questions)
    d.floorplan.buildings = [BuildingSetup.starter(engineerID: testEngineer.engineerID, now: TestClock().now)]
    try VisitChange.setVisitMode(mode).apply(to: &d)
    return d
}

final class VisitModeStepTests: XCTestCase {
    func testStepsForEachMode() {
        let full = VisitSteps.steps(for: .full)
        XCTAssertEqual(full.required, VisitStep.allCases.filter { $0 != .drawings && $0 != .scans3D },
                       "a full visit is exactly today's list (3D scans and video only with the v2 setting on)")
        XCTAssertEqual(full.optional, [])

        let s = VisitSteps.steps(for: .structureOnly)
        XCTAssertEqual(s.required, [.arrive, .building, .structure, .site, .questions, .review])
        XCTAssertEqual(s.optional, [.rooms, .wallTypes, .utilities, .measurements])

        let v = VisitSteps.steps(for: .verifyDrawings)
        XCTAssertEqual(v.required, [.arrive, .building, .drawings, .structure, .site, .utilities, .questions, .review],
                       "Part C: Check drawings comes before the steps its pins can close")
        XCTAssertEqual(v.optional, [.rooms, .wallTypes, .measurements])

        for mode in VisitMode.allCases {
            let p = VisitSteps.steps(for: mode)
            XCTAssertEqual(p.required.last, .review, "Review is always the last step to work through")
            XCTAssertEqual(Set(p.all).count, p.all.count, "each step once")
            // "Check drawings" exists only in a check-existing-drawings visit.
            XCTAssertEqual(Set(p.all), Set(VisitStep.allCases.filter { ($0 != .drawings || mode == .verifyDrawings) && $0 != .scans3D }),
                           "no step disappears: optional ones are still reachable")
        }
    }

    /// The hook Part C uses: a step that exists in one mode only is in that mode's list, in its place in the order,
    /// and in no other mode's list.
    func testAStepCanExistInOneModeOnly() {
        let table: [VisitStep: Set<VisitMode>] = [.utilities: [.verifyDrawings], .drawings: [.verifyDrawings]]
        let v = VisitSteps.plan(.verifyDrawings, onlyInModes: table, optional: VisitSteps.optionalSteps(.verifyDrawings))
        XCTAssertEqual(v.required.filter { $0 != .scans3D },
                       [.arrive, .building, .drawings, .structure, .site, .utilities, .questions, .review])
        for mode in [VisitMode.full, .structureOnly] {
            let p = VisitSteps.plan(mode, onlyInModes: table, optional: VisitSteps.optionalSteps(mode))
            XCTAssertFalse(p.all.contains(.utilities), "\(mode)")
            XCTAssertEqual(p.required.last, .review)
        }
        XCTAssertEqual(VisitSteps.onlyInModes, [.drawings: [.verifyDrawings]], "Part C's step is the only one so far")
    }

    /// The step table follows the one rule: a step is optional exactly when the mode leaves nothing required in it,
    /// for every job type's real list (so Part A's new items, and any later ones, can't silently break it).
    func testOptionalStepsAgreeWithTheItemRuleForEveryJobType() throws {
        for jobType in JobType.allCases {
            for mode in VisitMode.allCases {
                let d = try modeDraft(mode, jobType: jobType)
                let plan = VisitSteps.plan(d)
                for step in VisitStep.allCases where step != .review && step != .questions && step != .drawings && step != .scans3D {
                    let items = d.checklist.filter { VisitStep.step(for: $0) == step }
                    XCTAssertFalse(items.isEmpty, "\(step) has items")
                    let anyRequired = items.contains(where: \.required)
                    XCTAssertEqual(plan.optional.contains(step), !anyRequired,
                                   "\(jobType) \(mode) \(step): required \(items.filter(\.required).map(\.id))")
                }
            }
        }
    }

    func testJobTypeExtrasPlanGenAndStructureStayRequiredInEveryMode() throws {
        let qs = try SiteQuestionsFormat.readQuestions(Data(contentsOf: modeQuestions))
        // A deck or retaining-wall visit has its own optional items in every mode (D-JT-6): JobTypesTests.
        for jobType in JobType.allCases where JobTypeRules.scope(jobType) == nil {
            let full = try modeDraft(.full, jobType: jobType, questions: qs)
            for mode in [VisitMode.structureOnly, .verifyDrawings] {
                let d = try modeDraft(mode, jobType: jobType, questions: qs)
                for (a, b) in zip(full.checklist, d.checklist) {
                    let keep = ["Arrive", "Framing", "Foundation", "Lateral", "Roof", "Damage", "Work area"].contains(a.section)
                        || ["ADU-", "GC-", "ADD-", "REM-"].contains(where: a.id.hasPrefix) || a.source != .standard
                    if keep { XCTAssertEqual(b, a, "\(jobType) \(mode) \(a.id) is untouched") }
                }
                XCTAssertEqual(d.checklist.filter { $0.source == .planGen }.count, 5)
                XCTAssertTrue(d.checklist.filter { $0.source == .planGen }.allSatisfy(\.required))
            }
            let s = try modeDraft(.structureOnly, jobType: jobType)
            XCTAssertEqual(s.checklist.filter { $0.modeScope != nil }.map(\.id),
                           ["BLD-3", "WT-1", "RM-1", "RM-2", "RM-3", "FL-1", "ST-1", "ST-2", "ST-3", "ST-4", "UT-1", "UT-2", "UT-3"])
            let v = try modeDraft(.verifyDrawings, jobType: jobType)
            XCTAssertEqual(v.checklist.filter { $0.modeScope != nil }.map(\.id), ["BLD-3", "WT-1", "RM-1", "RM-2", "RM-3"])
        }
    }

    func testNextAndPositionFollowTheMode() {
        XCTAssertEqual(VisitStep.building.next(in: .full), .rooms)
        XCTAssertEqual(VisitStep.building.next(in: .structureOnly), .structure, "optional steps are never in the way")
        XCTAssertEqual(VisitStep.site.next(in: .structureOnly), .questions)
        XCTAssertEqual(VisitStep.site.next(in: .verifyDrawings), .utilities)
        XCTAssertNil(VisitStep.review.next(in: .structureOnly))
        XCTAssertEqual(VisitStep.rooms.next(in: .structureOnly), .wallTypes, "an optional step leads to the next optional one")
        XCTAssertEqual(VisitStep.measurements.next(in: .structureOnly), .review, "and the last one back to Review")
        XCTAssertEqual(VisitStep.building.nextButtonTitle(in: .structureOnly), "Next: Structure →")
        for s in VisitStep.allCases { XCTAssertEqual(s.next(in: .full), s.next, "\(s): full is today's order") }

        XCTAssertEqual(VisitSteps.positionTitle(of: .structure, in: .full), "Step 5 of 10")
        XCTAssertEqual(VisitSteps.positionTitle(of: .structure, in: .structureOnly), "Step 3 of 6")
        XCTAssertEqual(VisitSteps.positionTitle(of: .rooms, in: .structureOnly), "Optional step")
        XCTAssertNil(VisitSteps.position(of: .rooms, in: .verifyDrawings))
    }

    func testProgressAndHeadlineCountOnlyWhatTheModeNeeds() throws {
        let full = try modeDraft(.full)
        XCTAssertEqual(VisitSteps.progress(full).map(\.step), VisitStep.allCases.filter { $0 != .drawings && $0 != .scans3D })
        XCTAssertTrue(VisitSteps.progress(full).allSatisfy { !$0.optionalForMode })
        // (The questions step has no questions in this draft, so it counts as done in every mode.)
        XCTAssertEqual(VisitSteps.headline(VisitSteps.progress(full)), "1 of 10 steps done")
        XCTAssertEqual(VisitSteps.progress(of: .rooms, in: full).missing.first, "Scan at least one room")
        XCTAssertEqual(VisitSteps.progress(of: .measurements, in: full).missing.last, "Main house: 0 of 2 measured")
        XCTAssertTrue(VisitSteps.progress(of: .building, in: full).missing.contains("Main house: first floor details"))

        let d = try modeDraft(.structureOnly)
        let p = VisitSteps.progress(d)
        XCTAssertEqual(p.map(\.step), [.arrive, .building, .structure, .site, .questions, .review, .rooms, .wallTypes,
                                       .utilities, .measurements])
        XCTAssertEqual(p.filter(\.optionalForMode).map(\.step), [.rooms, .wallTypes, .utilities, .measurements])
        for s in p where s.optionalForMode {
            XCTAssertEqual(s.missing, [], "\(s.step): nothing is demanded")
            XCTAssertEqual(s.state, .notStarted, "\(s.step): untouched, so not ticked as done either")
        }
        XCTAssertEqual(VisitSteps.headline(p), "1 of 6 steps done")
        // Plate height (FL-2) is still needed, so each floor is still asked for.
        XCTAssertTrue(VisitSteps.progress(of: .building, in: d).missing.contains("Main house: first floor details"))
        XCTAssertEqual(StepTasks.openCount(.rooms, in: d), 0)
        XCTAssertEqual(StepTasks.openCount(.wallTypes, in: d), 0)
        XCTAssertEqual(StepTasks.openCount(.utilities, in: d), 0)
        XCTAssertEqual(StepTasks.openCount(.measurements, in: d), 0)

        let v = try modeDraft(.verifyDrawings)
        XCTAssertEqual(VisitSteps.headline(VisitSteps.progress(v)), "1 of 8 steps done")
        XCTAssertEqual(VisitSteps.progress(of: .utilities, in: v).optionalForMode, false)
        XCTAssertTrue(VisitSteps.progress(of: .building, in: v).missing.contains("Main house: first floor details"))
    }

    func testCardsTheModeDroppedSitUnderOneHeader() throws {
        let d = try modeDraft(.structureOnly, jobType: .adu)
        // Site: work-area photos and the ADU extras are needed; the site-plan cards are optional for this visit.
        let site = StepTasks.groups(.site, in: d)
        let optional = try XCTUnwrap(site.first { $0.title == VisitMode.optionalHeader })
        XCTAssertEqual(optional.tasks.map(\.id), ["slope", "lines", "nearby", "yard"])
        XCTAssertTrue(optional.tasks.allSatisfy { $0.optionalForMode && !$0.required })
        let needed = site.filter { $0.title != VisitMode.optionalHeader }.flatMap(\.tasks)
        XCTAssertEqual(needed.map(\.id), ["WA-1", "ADU-1", "ADU-2", "ADU-3", "ADU-4"])
        XCTAssertTrue(needed.allSatisfy { $0.required && !$0.optionalForMode })
        XCTAssertEqual(StepTasks.openCount(.site, in: d), 5)
        XCTAssertEqual(site.filter { $0.title == VisitMode.optionalHeader }.count, 1, "one header, not one per group")

        // Building: the origin is needed, and so is the floor card (plate height, FL-2), although the floor's level
        // details (FL-1) are optional.
        let building = StepTasks.groups(.building, in: d)
        XCTAssertEqual(building.map(\.title), [nil])
        XCTAssertEqual(building[0].tasks.map(\.id), ["building-B-1", "floor-B-1-first"])
        XCTAssertEqual(building[0].tasks.map(\.required), [true, true])
        XCTAssertFalse(d.isRequired("FL-1")); XCTAssertTrue(d.isRequired("FL-2")); XCTAssertTrue(d.isRequired("BLD-4"))

        // A wholly optional step: every card under the header.
        for step in [VisitStep.rooms, .wallTypes, .utilities, .measurements] {
            let g = StepTasks.groups(step, in: d)
            XCTAssertEqual(g.map(\.title), [VisitMode.optionalHeader], "\(step)")
        }
        // Structure is untouched: its own "Only if you can see it" group is not the mode's doing.
        let structure = StepTasks.groups(.structure, in: d)
        XCTAssertFalse(structure.contains { $0.title == VisitMode.optionalHeader })
        XCTAssertEqual(structure.map(\.title), try StepTasks.groups(.structure, in: modeDraft(.full, jobType: .adu)).map(\.title))

        // A full visit has no such header anywhere, and every card is as before.
        let full = try modeDraft(.full, jobType: .adu)
        for step in VisitStep.allCases {
            XCTAssertFalse(StepTasks.groups(step, in: full).contains { $0.title == VisitMode.optionalHeader })
            XCTAssertTrue(StepTasks.groups(step, in: full).flatMap(\.tasks).allSatisfy { !$0.optionalForMode })
        }
        XCTAssertEqual(StepTasks.groups(.building, in: full).flatMap(\.tasks).map(\.required), [true, true])
        XCTAssertEqual(StepTasks.groups(.measurements, in: full).flatMap(\.tasks).map(\.required), [true])
    }

    func testReviewCountsAndTheNotNeededLine() throws {
        let full = ReviewModel(draft: try modeDraft(.full), gate: RealReviewGate())
        XCTAssertNil(full.notNeededLine)
        XCTAssertEqual(full.notNeeded.count, 0)

        let d = try modeDraft(.structureOnly)
        let m = ReviewModel(draft: d, gate: RealReviewGate())
        XCTAssertEqual(m.notNeededLine, "Not needed for this visit: 13 items")
        XCTAssertEqual(m.missingRequired.count, full.missingRequired.count - 13)
        XCTAssertEqual(m.requiredProgress.total, full.requiredProgress.total - 13)
        XCTAssertEqual(m.requiredProgress.closed, 0)
        // Nothing is listed twice: the mode's items are in the one line, not among "worth doing if you can".
        XCTAssertEqual(Set(m.optionalOpen.map(\.id)).intersection(m.notNeeded.map(\.id)), [])
        XCTAssertEqual(m.optionalOpen.map(\.id), full.optionalOpen.map(\.id))
        // "Still to do" names no optional step and no optional card.
        let left = m.leftByStep(in: d)
        XCTAssertEqual(left.steps.map(\.step), [.arrive, .building, .structure, .site])
        XCTAssertFalse(left.steps.flatMap(\.left).contains { $0.contains("Ground slope") || $0.contains("Scan") })
        XCTAssertFalse(m.outcome.blocking.contains { $0.contains("tape") }, "\(m.outcome.blocking)")
        XCTAssertTrue(full.outcome.blocking.contains { $0.contains("tape at least 2 overall dimensions") })

        // Doing one of them anyway takes it out of the count.
        let w = MemoryVisitWriter(d)
        try w.apply(.addPhoto(photo("IMG_003", items: ["ST-4"])))
        var yard = YardForm(); yard.photos = ["IMG_003"]
        try FormSaver(writer: w, engineerID: "ENG-0007").saveYard(yard)
        XCTAssertEqual(ReviewModel(draft: w.draft, gate: RealReviewGate()).notNeededLine, "Not needed for this visit: 12 items")
        try ReviewModel.close("UT-1", reason: "No access", writer: w)
        XCTAssertEqual(ReviewModel(draft: w.draft, gate: RealReviewGate()).notNeededLine, "Not needed for this visit: 11 items")
        let one = try modeDraft(.verifyDrawings)
        XCTAssertEqual(ReviewModel(draft: one, gate: RealReviewGate()).notNeededLine, "Not needed for this visit: 5 items")
    }

    /// The on-device package check has the same mode rules as the Python validator.
    func testPackageCheckerMirrorsTheValidatorsModeRules() throws {
        func problems(_ d: VisitDraft) -> [String] { PackageChecker.check(draft: d, fileExists: { _ in true }) }
        let tape = "building B-1: needs at least 2 overall tape checks (has 0)"
        XCTAssertTrue(problems(try modeDraft(.full)).contains(tape))
        let ok = try modeDraft(.structureOnly)
        XCTAssertFalse(problems(ok).contains(tape), "BLD-3 is out of scope")
        XCTAssertFalse(problems(ok).contains { $0.contains("mode_scope") || $0.contains("out of scope") })

        var noMode = ok
        noMode.visitMode = nil          // a scoped list in a visit that says nothing about its mode (= full)
        XCTAssertTrue(problems(noMode).contains("checklist RM-1: mode_scope on an item of a full visit"))
        var required = ok
        required.checklist[required.checklist.firstIndex { $0.id == "RM-1" }!].required = true
        XCTAssertTrue(problems(required).contains("checklist RM-1: mode_scope on a required item"))
        // The assembler never leaves a scoped item as a silent gap, even when the stored reason is blank.
        var blank = ok
        blank.progress["RM-1"] = ItemProgress(status: .closedWithReason, reason: "  ")
        let item = PackageAssembler.checklistFile(blank).items.first { $0.id == "RM-1" }
        XCTAssertEqual(item?.status, .closedWithReason)
        XCTAssertEqual(item?.reason, "Not needed for a structure-only visit")
    }

    func testPickerChoices() {
        let c = VisitModes.choices(for: .adu)
        XCTAssertEqual(c.map(\.title), ["Everything", "Structure only", "Check existing drawings"])
        XCTAssertEqual(c.filter(\.suggested).map(\.mode), [.structureOnly])
        XCTAssertEqual(VisitModes.choices(for: .remodel).filter(\.suggested).map(\.mode), [.full])
        XCTAssertEqual(VisitModes.choices(for: nil).filter(\.suggested).count, 0, "no job type yet: nothing suggested")
        XCTAssertEqual(Set(c.map(\.help)).count, 3)
    }
}

final class VisitModeFlowTests: XCTestCase {
    var dir: URL!
    override func setUp() { dir = tempDir() }
    override func tearDown() { try? FileManager.default.removeItem(at: dir) }

    /// Download project 0000000001 (5 office questions), start a visit of `jobType` (not .adu) in `mode` on disk.
    func start(_ mode: VisitMode, jobType: JobType = .addition, log: MemoryFlowLog = MemoryFlowLog(),
               clock: TestClock = TestClock()) async throws -> (VisitWriter, VisitStore) {
        let api = FakeServerAPI(dir: dir.appendingPathComponent("server"))
        let cache = ProjectCache(root: dir.appendingPathComponent("Projects"))
        try await ProjectDownloader(api: api, cache: cache, fetcher: LocalFileFetcher(), log: log)
            .download(projectNumber: "0000000001", jobType: .adu)   // another job type: the visit uses the bundled list
        let store = VisitStore(root: dir.appendingPathComponent("Visits"))
        let starter = VisitStarter(cache: cache, checklists: BundledChecklists(), device: testDevice, standins: [], log: log)
        let w = try starter.start(origin: .project(projectNumber: "0000000001"), jobType: jobType, signedIn: signedInTest,
                                  repository: DiskRepository(store), now: clock.now, mode: mode)
        return (w, store)
    }

    func addPhoto(_ w: VisitWriter, _ id: String, items: [String]) throws {
        try w.importFile(from: modeSamplePhoto, to: PackageFormat.photoImage(id))
        try w.apply(.addPhoto(photo(id, items: items)))
    }

    /// What an engineer does on a structure visit with no scanner in hand: arrive, origin, framing, foundation, roof,
    /// work-area photos, the office questions.
    func captureStructure(_ w: VisitWriter, clock: TestClock) throws {
        let saver = FormSaver(writer: w, engineerID: "ENG-0007", now: { clock.now })
        try Arrive.record(w, fix: GPSFix(lat: 37, lon: -122, accuracyM: 6), now: clock.now)
        try addPhoto(w, "IMG_001", items: ["ARR-1"])
        try addPhoto(w, "IMG_002", items: ["ARR-2"])
        var b = BuildingForm(editing: w.draft.floorplan.buildings[0]); b.fillOriginForTest(); b.northAngleDeg.value = 90
        try saver.save(b)
        var j = MemberForm(type: .joist, floorID: .first)
        j.location = "Under the addition's tie-in wall"; j.setNominal("2x8"); j.spacingIn.value = 16; j.spanFt.value = 12.1
        j.direction.value = .x; j.condition.value = .good
        try saver.save(j, itemIDs: ["FR-1"])
        var fn = FoundationForm(location: "Under the north wall")
        fn.setType(.slabOnGrade)
        for k in [\FoundationForm.footingWidthIn, \.footingDepthIn, \.stemWallHeightIn, \.stemWallThicknessIn,
                  \.slabThicknessIn, \.sillPlateWidthIn, \.sillPlateDepthIn, \.anchorBoltDiameterIn,
                  \.anchorBoltSpacingIn, \.anchorBoltEdgeDistanceIn] { fn[keyPath: k] = .cantCheck(FoundationForm.belowGrade) }
        fn.footingBars = .cantCheck(FoundationForm.barsNotVisible); fn.sillSpecies = .cantCheck(FoundationForm.noSillStamp)
        try saver.save(fn, itemIDs: ["FN-1", "FN-2", "FN-3"])
        var rf = RoofingForm(buildingID: "B-1"); rf.material.value = .asphaltShingle; rf.roofSheathing.value = .plywood
        try saver.save(rf, itemIDs: ["RF-1"])
        try addPhoto(w, "IMG_020", items: ["WA-1"])
        for q in try XCTUnwrap(w.draft.questions).siteVisitQuestions {
            var m = QuestionFormModel(question: q)
            m.wholeNull = true; m.wholeNullReason = "Below grade, not dug out"; m.photoNullReason = "Nothing visible"
            try QuestionSaver(writer: w, recorder: AnswerOnlyRecorder(), engineerID: "ENG-0007", now: { clock.now }).save(&m)
        }
        try AutoProgress.apply(w)
    }

    func testStartStoresTheModeAndScopesTheChecklist() async throws {
        let log = MemoryFlowLog()
        let (w, store) = try await start(.structureOnly, log: log)
        XCTAssertEqual(w.draft.visitMode, .structureOnly)
        XCTAssertEqual(w.draft.checklist.filter { $0.modeScope != nil }.count, 13)
        XCTAssertEqual(log.events.last { $0.event == .visitStarted }?.fields["visit_mode"], "structure_only")
        XCTAssertEqual(log.forbiddenFieldsLogged, [])
        // Journaled: a fresh store (after a crash) reads the same mode and the same scoped list.
        let again = try VisitStore(root: store.root).open(visitID: w.draft.visitID)
        XCTAssertEqual(again.draft.mode, .structureOnly)
        XCTAssertEqual(again.draft.checklist, w.draft.checklist)
    }

    func testStartDefaultsToFullAndSuggestsFromTheJobType() async throws {
        let cache = ProjectCache(root: dir.appendingPathComponent("Projects"))
        let starter = VisitStarter(cache: cache, checklists: BundledChecklists(), device: testDevice, standins: [])
        XCTAssertEqual(starter.suggestedMode(for: .adu), .structureOnly)
        XCTAssertEqual(starter.suggestedMode(for: .garageConversion), .full)
        let d = try starter.makeDraft(origin: .address("100 Example Street (made up)"), jobType: .adu, engineer: testEngineer,
                                      visitID: "V20261218-K7Q2M9XA", now: TestClock().now)
        XCTAssertEqual(d.visitMode, .full, "the suggestion is the screen's default; the starter stores what it is given")
        XCTAssertTrue(d.checklist.allSatisfy { $0.modeScope == nil })
    }

    /// The lead's test: structure_only, zero room scans, can be finished and sealed; the assembled package passes the
    /// Python validator; optional items done anyway stay done; the rest say "not needed", not nothing.
    func testStructureOnlyVisitWithNoScansFinishesSealsAndValidates() async throws {
        let clock = TestClock()
        let (w, store) = try await start(.structureOnly, clock: clock)
        try captureStructure(w, clock: clock)
        XCTAssertFalse(w.draft.hasRoomScan)
        XCTAssertEqual(w.draft.floorplan.walls.count, 0)

        let saver = FormSaver(writer: w, engineerID: "ENG-0007", now: { clock.now })
        // The floor card: plate height and roof slope (structure facts); the level details are left empty.
        var floor = FloorForm(floor: .first, buildingID: "B-1").askingForJob(w.draft)
        floor.levelFt = FieldInput(); floor.plateHeightFt.value = 8.08; floor.roofSlopeInPerFt.value = 4
        try saver.save(floor)
        // Done although the mode does not need them: yard photos, and one tape measurement (BLD-3 needs two).
        try addPhoto(w, "IMG_003", items: ["ST-4"])
        var yard = YardForm(); yard.photos = ["IMG_003"]
        try saver.saveYard(yard)
        var tape = MeasurementForm(kind: .tapeCheck, buildingID: "B-1")
        tape.from = "Front-left outside corner"; tape.to = "Front-right outside corner"; tape.lengthFt.value = 40
        tape.planLengthFt = .cantCheck(MeasurementForm.noPlan)
        try saver.saveMeasurement(tape, itemIDs: ["BLD-3"])

        // What is left is only what the mode needs. The engineer closes it with reasons, as at any review.
        let gate = RealReviewGate()
        let review = ReviewModel(draft: w.draft, gate: gate)
        XCTAssertEqual(review.missingRequired.map(\.id), ["FR-2", "FR-3", "FN-2", "FN-3", "RF-3", "ADD-1", "ADD-2"])
        XCTAssertEqual(w.draft.progress["FL-2"]?.status, .done)
        XCTAssertEqual(review.notNeededLine, "Not needed for this visit: 12 items")
        for r in review.missingRequired { try ReviewModel.close(r.id, reason: "Not in the work area", writer: w) }
        let ready = ReviewModel(draft: w.draft, gate: gate)
        XCTAssertEqual(ready.outcome.blocking, [])
        for s in VisitSteps.progress(w.draft, review: ready.outcome) where !s.optionalForMode && s.step != .review {
            XCTAssertEqual(s.state, .done, "\(s.step): \(s.missing)")
        }
        XCTAssertEqual(VisitSteps.headline(VisitSteps.progress(w.draft, review: ready.outcome)), "5 of 6 steps done")

        clock.advance(2700)
        try ReviewModel.seal(w, gate: gate, now: clock.now)
        XCTAssertEqual(w.draft.state, .sealed)

        // The package.
        let session = try store.open(visitID: w.draft.visitID)
        XCTAssertEqual(PackageChecker.check(draft: session.draft, fileExists: { session.hasFile($0) }), [])
        let pkg = try PackageAssembler.assemble(session: session, timeZone: TimeZone(identifier: "UTC")!)
        let (code, out) = try modeValidator(pkg.directory)
        XCTAssertEqual(code, 0, out)
        XCTAssertEqual(pkg.manifest.visitMode, .structureOnly)
        let manifestText = String(decoding: try Data(contentsOf: pkg.manifestURL), as: UTF8.self)
        XCTAssertTrue(manifestText.contains("\"visit_mode\""), "written to manifest.json")
        XCTAssertTrue(manifestText.contains("structure_only"))
        XCTAssertFalse(pkg.manifest.files.contains { $0.path.hasPrefix("scans/") })

        let cl = try JSONDecoder().decode(ChecklistFile.self, from: Data(contentsOf: pkg.fileURL(PackageFormat.checklist)))
        let scoped = cl.items.filter { $0.modeScope != nil }
        XCTAssertEqual(scoped.count, 13)
        XCTAssertTrue(scoped.allSatisfy { !$0.required })
        XCTAssertEqual(scoped.filter { $0.status == .done }.map(\.id), ["ST-4"], "done anyway stays done")
        let notNeeded = scoped.filter { $0.status == .closedWithReason }
        XCTAssertEqual(notNeeded.count, 12)
        XCTAssertEqual(Set(notNeeded.compactMap(\.reason)), ["Not needed for a structure-only visit"])
        XCTAssertEqual(cl.items.first { $0.id == "BLD-3" }?.captures, ["M-1"], "the one tape measurement is still linked")
        XCTAssertFalse(cl.items.contains { $0.status == .notDone && $0.required })
        XCTAssertEqual(pkg.manifest.checklistSummary, Manifest.ChecklistSummary(items: cl.items))
        XCTAssertEqual(pkg.manifest.checklistSummary.requiredTotal + pkg.manifest.checklistSummary.optionalTotal, cl.items.count)
        // Missed and not needed are told apart: the engineer's own reasons are kept as written.
        XCTAssertEqual(cl.items.first { $0.id == "ADD-1" }?.reason, "Not in the work area")
        XCTAssertNil(cl.items.first { $0.id == "ADD-1" }?.modeScope)

        // The floor is in the package: plate height and roof slope measured, the level details "not needed".
        let fp = try JSONDecoder().decode(FloorplanFile.self, from: Data(contentsOf: pkg.fileURL(PackageFormat.floorplan)))
        XCTAssertEqual(fp.floors.map(\.id), ["first"])
        XCTAssertNil(fp.floors[0].values.levelFt)
        XCTAssertEqual(fp.floors[0].values.plateHeightFt, 8.08)
        XCTAssertEqual(fp.floors[0].values.roofSlopeInPerFt, 4)
        XCTAssertEqual(Set(fp.floors[0].evidence.nullReasons.values), ["Not needed for a structure-only visit"])
        XCTAssertEqual(Set(fp.floors[0].evidence.nullReasons.keys), ["level_ft", "ceiling_height_ft", "floor_depth_in"])
        XCTAssertEqual(fp.buildings[0].values.tapeCheckIDs, ["M-1"])
        XCTAssertEqual(fp.rooms.count + fp.walls.count + fp.wallTypes.count, 0)
    }

    /// The same visit with nothing scanned is NOT finishable as a full visit: the mode is what makes the difference.
    func testTheSameVisitInFullModeIsBlocked() async throws {
        let clock = TestClock()
        let (w, _) = try await start(.full, clock: clock)
        try captureStructure(w, clock: clock)
        let review = ReviewModel(draft: w.draft, gate: RealReviewGate())
        XCTAssertTrue(review.missingRequired.map(\.id).contains("RM-1"))
        for r in review.missingRequired { try ReviewModel.close(r.id, reason: "Not in the work area", writer: w) }
        XCTAssertThrowsError(try ReviewModel.seal(w, gate: RealReviewGate(), now: clock.now)) { e in
            XCTAssertTrue(((e as? ReviewModel.Blocked)?.blocking ?? []).contains { $0.contains("tape at least 2 overall dimensions") })
        }
    }

    /// verify_drawings end to end (Part B: the mode exists; Part C adds the drawing pins): room scans optional,
    /// site, utilities and floors still needed.
    func testVerifyDrawingsVisitWithNoScansFinishesSealsAndValidates() async throws {
        let clock = TestClock()
        let (w, store) = try await start(.verifyDrawings, jobType: .remodel, clock: clock)
        try captureStructure(w, clock: clock)
        let saver = FormSaver(writer: w, engineerID: "ENG-0007", now: { clock.now })
        var f = FloorForm(floor: .first, buildingID: "B-1")
        f.levelFt.value = 0; f.ceilingHeightFt.value = 8.1; f.floorDepthIn = .cantCheck("Slab on grade"); f.roofSlopeInPerFt.value = 4
        f.plateHeightFt.value = 8.08
        try saver.save(f)
        let review = ReviewModel(draft: w.draft, gate: RealReviewGate())
        XCTAssertEqual(review.notNeededLine, "Not needed for this visit: 5 items")
        let missing = review.missingRequired.map(\.id)
        XCTAssertTrue(missing.contains("ST-1") && missing.contains("UT-1"), "still needed in this mode: \(missing)")
        XCTAssertFalse(missing.contains("RM-1") || missing.contains("WT-1") || missing.contains("BLD-3") || missing.contains("FL-1"))
        for r in review.missingRequired { try ReviewModel.close(r.id, reason: "Shown on the existing drawings", writer: w) }
        clock.advance(1800)
        try ReviewModel.seal(w, gate: RealReviewGate(), now: clock.now)
        let pkg = try PackageAssembler.assemble(session: try store.open(visitID: w.draft.visitID),
                                                timeZone: TimeZone(identifier: "UTC")!)
        let (code, out) = try modeValidator(pkg.directory)
        XCTAssertEqual(code, 0, out)
        XCTAssertEqual(pkg.manifest.visitMode, .verifyDrawings)
        let cl = try JSONDecoder().decode(ChecklistFile.self, from: Data(contentsOf: pkg.fileURL(PackageFormat.checklist)))
        XCTAssertEqual(cl.items.filter { $0.modeScope != nil }.map(\.id), ["BLD-3", "WT-1", "RM-1", "RM-2", "RM-3"])
        XCTAssertEqual(Set(cl.items.filter { $0.modeScope != nil }.compactMap(\.reason)),
                       ["Not needed for a check-existing-drawings visit"])
    }

    func testFullVisitPackageSaysFullAndHasNoScopes() async throws {
        let (w, _) = try await start(.full)
        XCTAssertEqual(w.draft.visitMode, .full)
        let cl = PackageAssembler.checklistFile(w.draft)
        XCTAssertTrue(cl.items.allSatisfy { $0.modeScope == nil })
        XCTAssertEqual(cl.items.filter { $0.status == .closedWithReason }.count, 0, "nothing is closed for the engineer")
    }

    func testChangingTheModeDuringAVisitKeepsEverythingCaptured() async throws {
        let clock = TestClock()
        let log = MemoryFlowLog()
        let (w, store) = try await start(.full, log: log, clock: clock)
        try captureStructure(w, clock: clock)
        try ReviewModel.close("UT-2", reason: "Locked garage", writer: w)
        let before = w.draft
        XCTAssertEqual(VisitModes.changeSummary(before, to: .structureOnly),
                       "13 items become optional. Nothing you recorded is deleted.")
        XCTAssertEqual(VisitModes.changeSummary(before, to: .full), "Nothing changes in what is needed. Nothing you recorded is deleted.")

        try VisitModes.change(w, to: .structureOnly, log: log)
        var after = w.draft
        XCTAssertEqual(after.mode, .structureOnly)
        XCTAssertEqual(log.events.last?.event, .visitModeChanged)
        XCTAssertEqual(log.events.last?.fields["from"], "full")
        XCTAssertEqual(log.events.last?.fields["to"], "structure_only")
        XCTAssertEqual(log.forbiddenFieldsLogged, [])
        XCTAssertEqual(after.progress, before.progress, "what was recorded against each item stays")
        XCTAssertEqual(after.progress["UT-2"]?.reason, "Locked garage")
        // Only the mode and the required/optional split differ.
        after.visitMode = before.visitMode; after.checklist = before.checklist
        XCTAssertEqual(after, before, "no captured data was touched")

        // Survives a crash: the change was journaled.
        let reopened = try VisitStore(root: store.root).open(visitID: w.draft.visitID)
        XCTAssertEqual(reopened.draft.mode, .structureOnly)

        // And back: the items are required again; the reason the engineer gave is still there.
        XCTAssertEqual(VisitModes.changeSummary(w.draft, to: .full), "13 more items needed. Nothing you recorded is deleted.")
        try VisitModes.change(w, to: .full, log: log)
        XCTAssertEqual(w.draft.checklist, before.checklist)
        XCTAssertEqual(w.draft.progress["UT-2"]?.status, .closedWithReason)
        let n = log.names.filter { $0 == .visitModeChanged }.count
        try VisitModes.change(w, to: .full, log: log)
        XCTAssertEqual(log.names.filter { $0 == .visitModeChanged }.count, n, "same mode again: nothing written or logged")
    }

    func testModeCannotChangeAfterTheVisitIsFinished() async throws {
        let clock = TestClock()
        let (w, _) = try await start(.structureOnly, clock: clock)
        try captureStructure(w, clock: clock)
        for r in ReviewModel(draft: w.draft, gate: RealReviewGate()).missingRequired {
            try ReviewModel.close(r.id, reason: "Not in the work area", writer: w)
        }
        try ReviewModel.seal(w, gate: RealReviewGate(), now: clock.now.addingTimeInterval(60))
        XCTAssertThrowsError(try VisitModes.change(w, to: .full))
        XCTAssertEqual(w.draft.mode, .structureOnly)
        // No floor card was filled in (plate height closed with a reason): finishing wrote the floor as "not needed".
        XCTAssertEqual(w.draft.floorplan.floors.map(\.id), ["first"])
        XCTAssertEqual(w.draft.floorplan.floors[0].evidence.nullReasons.count, 4)
        XCTAssertEqual(PackageChecker.check(draft: w.draft, fileExists: { _ in true }).filter { $0.contains("floor") }, [])
    }

    func testCorrectionCarriesTheModeOfTheOriginalAndCanChangeIt() async throws {
        let clock = TestClock()
        let (w, store) = try await start(.structureOnly, clock: clock)
        try captureStructure(w, clock: clock)
        for r in ReviewModel(draft: w.draft, gate: RealReviewGate()).missingRequired {
            try ReviewModel.close(r.id, reason: "Not in the work area", writer: w)
        }
        try ReviewModel.seal(w, gate: RealReviewGate(), now: clock.now.addingTimeInterval(60))
        let old = try store.open(visitID: w.draft.visitID)
        let c = try startCorrection(from: old, newVisitID: "V20261222-P3R8T2WC", in: store, startedAt: "2026-12-22T16:02:00Z")
        XCTAssertEqual(c.draft.replaces, w.draft.visitID)
        XCTAssertEqual(c.draft.visitMode, .structureOnly)
        XCTAssertEqual(c.draft.checklist, w.draft.checklist)
        try VisitModes.change(c, to: .full)
        XCTAssertEqual(c.draft.mode, .full)
        XCTAssertTrue(c.draft.isRequired("RM-1"))
        XCTAssertEqual(old.draft.mode, .structureOnly, "the original is untouched")
    }

    func testPlaceholderFloorsOnlyWhenTheModeDroppedFloorDetails() throws {
        let now = TestClock().now
        XCTAssertEqual(VisitModes.placeholderFloors(try modeDraft(.full), now: now), [])
        XCTAssertEqual(VisitModes.placeholderFloors(try modeDraft(.verifyDrawings), now: now), [], "floors are needed there")
        var d = try modeDraft(.structureOnly)
        d.floorplan.buildings[0].values.floorIDs = [.first, .second]
        XCTAssertEqual(VisitModes.placeholderFloors(d, now: now).count, 2)
        // A floor the engineer did record is left alone.
        let w = MemoryVisitWriter(d)
        var f = FloorForm(floor: .second, buildingID: "B-1")
        f.levelFt.value = 9; f.ceilingHeightFt.value = 8; f.floorDepthIn.value = 10; f.roofSlopeInPerFt.value = 4
        f.plateHeightFt.value = 8.08
        try FormSaver(writer: w, engineerID: "ENG-0007").save(f)
        let changes = VisitModes.placeholderFloors(w.draft, now: now)
        XCTAssertEqual(changes.count, 1)
        guard case .upsertFloor(let r) = changes[0] else { return XCTFail() }
        XCTAssertEqual(r.id, "first")
        XCTAssertEqual(r.evidenceProblems(), [])
        XCTAssertNil(r.values.plateHeightFt)
        XCTAssertNil(r.evidence.nullReasons["plate_height_ft"], "plate height is simply not recorded: no made-up reason")
        XCTAssertFalse(String(decoding: try PackageJSON.encode(r), as: UTF8.self).contains("plate_height_ft"))
    }

    /// Structure only: the floor form asks for the plate height and roof slope, not for the level details.
    func testFloorFormInAStructureOnlyVisitAsksOnlyForStructureFacts() throws {
        let d = try modeDraft(.structureOnly)
        var f = FloorForm(floor: .second, buildingID: "B-1").askingForJob(d)
        XCTAssertEqual(f.levelsNotNeededReason, "Not needed for a structure-only visit")
        XCTAssertEqual(problems { _ = try f.build(id: "second", stamp: Stamp(by: "ENG-0007", date: TestClock().now)) }.count, 2,
                       "plate height and roof slope are still asked")
        f.plateHeightFt.value = 8.08; f.roofSlopeInPerFt.value = 4
        let r = try f.build(id: "second", stamp: Stamp(by: "ENG-0007", date: TestClock().now))
        XCTAssertEqual(r.values.plateHeightFt, 8.08)
        XCTAssertNil(r.values.levelFt)
        XCTAssertEqual(r.evidence.nullReasons, ["level_ft": "Not needed for a structure-only visit",
                                                "ceiling_height_ft": "Not needed for a structure-only visit",
                                                "floor_depth_in": "Not needed for a structure-only visit"])
        XCTAssertEqual(r.evidenceProblems(), [])
        // A level the engineer does enter is kept.
        f.ceilingHeightFt.value = 8
        XCTAssertEqual(try f.build(id: "second", stamp: Stamp(by: "ENG-0007", date: TestClock().now)).values.ceilingHeightFt, 8)
        // A full visit (and "check existing drawings") still asks for everything.
        for mode in [VisitMode.full, .verifyDrawings] {
            let strict = FloorForm(floor: .second, buildingID: "B-1").askingForJob(try modeDraft(mode))
            XCTAssertNil(strict.levelsNotNeededReason)
            XCTAssertEqual(problems { _ = try strict.build(id: "second", stamp: Stamp(by: "ENG-0007", date: TestClock().now)) }.count, 5)
        }
    }

    /// ADU, structure only, nothing scanned: the ADU's distances (ADU-1, ADU-2) are taped and saved without a wall,
    /// with the reason, and the items can then be completed. With a scan, a wall must still be picked.
    func testSiteDistancesCanBeRecordedWithNoScannedWall() throws {
        let w = MemoryVisitWriter(try modeDraft(.structureOnly, jobType: .adu))
        let saver = FormSaver(writer: w, engineerID: "ENG-0007")
        XCTAssertEqual(SiteWall.reasonIfNoWalls(w.draft), "No room scan in this visit")

        // Without `forVisit` (no reason given) the form still asks for a wall.
        var bare = PropertyLineForm(side: .rear); bare.distanceFt.value = 12; bare.identifiedBy = .fence
        XCTAssertEqual(problems { try saver.save(bare) }, ["Pick the wall you taped from."])

        var line = PropertyLineForm(side: .rear).forVisit(w.draft); line.distanceFt.value = 12; line.identifiedBy = .fence
        try saver.save(line, itemIDs: ["ADU-2"])
        var near = NearbyStructureForm(kind: "Other").forVisit(w.draft); near.description = "Main house"; near.distanceFt.value = 14
        try saver.save(near, itemIDs: ["ADU-1"])
        var slope = GroundSlopeForm(buildingID: "B-1").forVisit(w.draft)
        slope.direction.value = .y; slope.dropFt.value = 0.5; slope.overDistanceFt.value = 10
        try saver.save(slope)

        let pl = try XCTUnwrap(w.draft.site.propertyLines.first)
        XCTAssertNil(pl.values.fromWallID)
        XCTAssertEqual(pl.evidence.nullReasons["from_wall_id"], "No room scan in this visit")
        XCTAssertEqual(pl.evidenceProblems(), [])
        XCTAssertEqual(w.draft.site.nearbyStructures[0].evidenceProblems(), [])
        XCTAssertEqual(w.draft.site.groundSlopes[0].evidence.nullReasons["near_wall_id"], "No room scan in this visit")
        XCTAssertTrue(String(decoding: try PackageJSON.encode(pl), as: UTF8.self).contains("\"from_wall_id\" : null"))
        XCTAssertEqual(PackageChecker.check(draft: w.draft, fileExists: { _ in true }).filter { $0.contains("wall") }, [])
        XCTAssertEqual(w.draft.progress["ADU-1"]?.status, .done)
        XCTAssertEqual(w.draft.progress["ADU-2"]?.status, .done)
        XCTAssertEqual(w.draft.progress["ST-2"]?.status, .done, "the optional site item is done anyway by the same record")

        // Null without a reason is a problem, like any missing value.
        var bad = pl; bad.evidence.nullReasons["from_wall_id"] = nil
        XCTAssertEqual(bad.evidenceProblems(), ["PL-1: 'from_wall_id' is null without a reason"])
        // Opening the record again keeps it saveable; nothing changes, so nothing is written.
        XCTAssertEqual(try saver.save(PropertyLineForm(editing: pl).forVisit(w.draft)), .unchanged(id: "PL-1"))

        // Once a room is scanned there are walls: a new record must name one.
        for wall in sampleDraft().floorplan.walls.prefix(1) { try w.apply(.upsertWall(wall)) }
        XCTAssertNil(SiteWall.reasonIfNoWalls(w.draft))
        var later = PropertyLineForm(side: .left).forVisit(w.draft); later.distanceFt.value = 5; later.identifiedBy = .fence
        XCTAssertEqual(problems { try saver.save(later) }, ["Pick the wall you taped from."])
    }

    /// D-R3-4: an optional step with nothing done says "Optional" (grey), never "Done".
    func testFixR3_EmptyOptionalStepSaysOptionalNotDone() throws {
        let d = try modeDraft(.structureOnly, jobType: .adu)
        XCTAssertEqual(VisitSteps.headerBadge(.rooms, in: d), .optional)
        XCTAssertEqual(StepHeaderBadge.optional.text, "Optional")
        XCTAssertEqual(VisitSteps.headerBadge(.drawings, in: d), nil)
        XCTAssertEqual(VisitSteps.headerBadge(.review, in: d), nil)
        if case .left(let n)? = VisitSteps.headerBadge(.structure, in: d) { XCTAssertGreaterThan(n, 0) } else { XCTFail("Structure has work left") }
        let full = try modeDraft(.full, jobType: .remodel)
        if case .left? = VisitSteps.headerBadge(.rooms, in: full) {} else { XCTFail("a required step counts what is left") }
    }

    /// The picker's help line says what each type really makes optional (round 3 review: it said "Rooms, site and
    /// utilities" while the Site step is still needed, and left out wall types and tape checks).
    func testFixR3_HelpTextMatchesWhatTheModeMakesOptional() throws {
        let c = Dictionary(uniqueKeysWithValues: VisitModes.choices(for: .adu).map { ($0.mode, $0.help.lowercased()) })
        let so = try XCTUnwrap(c[.structureOnly]), vd = try XCTUnwrap(c[.verifyDrawings])
        for words in ["room scans", "wall types", "floor levels", "site plan", "utilities", "tape checks"] {
            XCTAssertTrue(so.contains(words), "structure only: \(words) missing from \(so)")
        }
        XCTAssertFalse(so.contains("rooms, site"), "the Site step is still needed (work-area photos, ADU extras)")
        for words in ["room scans", "wall types", "tape checks"] { XCTAssertTrue(vd.contains(words), "check drawings: \(words)") }
        XCTAssertFalse(vd.contains("utilities")); XCTAssertFalse(vd.contains("site plan"))
        // Each optional step of a mode is named by its help line.
        let named: [VisitStep: String] = [.rooms: "room scans", .wallTypes: "wall types", .utilities: "utilities",
                                          .measurements: "tape checks"]
        for mode in [VisitMode.structureOnly, .verifyDrawings] {
            for step in VisitSteps.steps(for: mode).optional {
                XCTAssertTrue(c[mode]!.contains(named[step] ?? "?"), "\(mode): optional step \(step) not in the help")
            }
        }
    }

    /// D-R3-1: changing the visit type asks first, with what it would do. Picking the type it already is asks nothing.
    func testFixR3_ChangingTheVisitTypeAsksFirst() throws {
        let d = try modeDraft(.structureOnly, jobType: .adu)
        let q = try XCTUnwrap(VisitModes.confirmation(d, to: .full))
        XCTAssertEqual(q.title, "Change to Everything?")
        XCTAssertEqual(q.message, VisitModes.changeSummary(d, to: .full))
        XCTAssertTrue(q.message.hasSuffix("Nothing you recorded is deleted."))
        XCTAssertTrue(q.message.contains("more items needed"), q.message)
        XCTAssertEqual(VisitModes.confirmButton, "Change")
        XCTAssertNil(VisitModes.confirmation(d, to: .structureOnly), "same type: nothing to ask")
    }

    /// Demo server: the ADU extras are filed under "ADU" with the real list's titles, so a structure-only demo visit
    /// does not show them as optional site or utilities items (round 3 review).
    func testFixR3_DemoADUItemsMatchTheRealChecklist() throws {
        let real = try StandardChecklists.bundledFile().extras.values.flatMap { $0 }
        let demo = DemoServerAPI.standardEntries(for: .adu).filter { $0.id.hasPrefix("ADU-") }
        XCTAssertFalse(demo.isEmpty)
        for e in demo {
            let r = try XCTUnwrap(real.first { $0.id == e.id }, e.id)
            XCTAssertEqual(e.section, r.section, e.id); XCTAssertEqual(e.title, r.title, e.id); XCTAssertEqual(e.how, r.how, e.id)
        }
        let d = VisitModeRules.apply(.structureOnly, to: DemoServerAPI.standardEntries(for: .adu))
        XCTAssertTrue(d.filter { $0.id.hasPrefix("ADU-") }.allSatisfy { $0.required && $0.modeScope == nil })
    }
}
