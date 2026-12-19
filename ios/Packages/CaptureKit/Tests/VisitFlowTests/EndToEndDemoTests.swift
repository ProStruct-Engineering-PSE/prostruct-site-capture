import CaptureModels
import Foundation
import XCTest
@testable import VisitFlow

/// The whole flow Talha will run on his phone, with the demo server and in-memory visit store: sign in, download
/// project 0000000001, go offline, start a visit, fill every step, answer the 5 sample questions, seal.
final class EndToEndDemoTests: XCTestCase {
    func testWholeVisitOnTheDemoServer() async throws {
        let dir = tempDir()
        let clock = TestClock()
        let log = MemoryFlowLog()
        let api = FakeServerAPI(dir: dir.appendingPathComponent("server"))
        let keeper = SessionKeeper(tokens: MemoryTokenStore(), records: MemoryEngineerRecordStore(), log: log,
                                   now: { clock.now })

        // Sign in.
        let signIn = SignInModel(api: api, server: .demo, keeper: keeper, deviceID: "install-1", log: log)
        await signIn.sendCode(email: "demo@example.com")
        await signIn.verify(code: "123456")
        let who = try XCTUnwrap(keeper.signedIn)

        // Download, then lose the network.
        let cache = ProjectCache(root: dir.appendingPathComponent("Projects"))
        try await ProjectDownloader(api: api, cache: cache, fetcher: LocalFileFetcher(), log: log)
            .download(projectNumber: "0000000001", jobType: .remodel)
        api.failProjects = Offline(); api.failChecklist = Offline(); api.failRefresh = Offline()

        // Start (offline).
        let repo = MemoryVisitRepository()
        let starter = VisitStarter(cache: cache, checklists: DemoChecklistProvider(), device: testDevice,
                                   standins: who.serverStandins, log: log)
        let w = try starter.start(origin: .project(projectNumber: "0000000001"), jobType: .remodel, signedIn: who,
                                  repository: repo, now: clock.now)
        let saver = FormSaver(writer: w, engineerID: who.engineer.engineerID, log: log, now: { clock.now })

        // Arrive.
        try Arrive.record(w, fix: GPSFix(lat: 37, lon: -122, accuracyM: 6), now: clock.now)
        try w.apply(.addPhoto(photo("IMG_001", items: ["ARR-1"])))
        try w.apply(.addPhoto(photo("IMG_002", items: ["ARR-2"])))

        // Building + floor.
        // The visit starts with "Main house" (UX-S5): the engineer fills in its origin and north.
        XCTAssertEqual(w.draft.floorplan.buildings.map(\.values.name), ["Main house"])
        var b = BuildingForm(editing: w.draft.floorplan.buildings[0]); b.fillOriginForTest(); b.northAngleDeg.value = 90
        try saver.save(b)
        var f = FloorForm(floor: .first, buildingID: "B-1")
        f.ceilingHeightFt.value = 8.1; f.floorDepthIn = .cantCheck("Slab on grade"); f.roofSlopeInPerFt.value = 4
        f.plateHeightFt.value = 8.08
        try saver.save(f)

        // Rooms: the scan merge (Agent B) writes walls and a room; here they come from the sample.
        for wall in sampleDraft().floorplan.walls { try w.apply(.upsertWall(wall)) }
        var room = RoomForm(name: "Kitchen"); room.ceilingHeightFt.value = 8.1
        try saver.save(room)
        try w.apply(.addRoomScan(roomID: "R-1"))

        // Wall type, then assign every wall.
        var wt = WallTypeForm(); wt.thicknessIn.value = 4.75; wt.measuredAtWallID = "W-1"
        wt.studWidthIn = .cantCheck(WallTypeForm.studNotVisible); wt.studDepthIn = .cantCheck(WallTypeForm.studNotVisible)
        wt.studSpacingIn = .cantCheck(WallTypeForm.studNotVisible)
        try saver.save(wt)
        for wall in w.draft.floorplan.walls {
            var wf = WallForm(editing: wall, wallTypes: w.draft.floorplan.wallTypes)
            wf.wallTypeID = FieldInput("WT-1")
            if wall.id == "W-2" { wf.toBeRemoved = true; wf.removalKind = .scopeText; wf.removalRef = "Remove the wall between kitchen and living room" }
            try saver.save(wf)
        }
        var door = OpeningForm(kind: .door, wallID: "W-1")
        door.offsetFt.value = 2; door.widthFt.value = 3; door.heightFt.value = 6.67
        try saver.save(door, itemIDs: ["RM-3"])

        // Structure.
        var j = MemberForm(type: .joist, floorID: .second)
        j.location = "Over the kitchen"; j.setNominal("2x8"); j.spacingIn.value = 16; j.spanFt.value = 12.1
        j.direction.value = .x; j.condition.value = .good
        try saver.save(j, itemIDs: ["FR-1"])
        var fn = FoundationForm(location: "Under the north wall", wallIDs: ["W-1"])
        fn.setType(.slabOnGrade)
        for k in [\FoundationForm.footingWidthIn, \.footingDepthIn, \.stemWallHeightIn, \.stemWallThicknessIn,
                  \.slabThicknessIn, \.sillPlateWidthIn, \.sillPlateDepthIn, \.anchorBoltDiameterIn,
                  \.anchorBoltSpacingIn, \.anchorBoltEdgeDistanceIn] { fn[keyPath: k] = .cantCheck(FoundationForm.belowGrade) }
        fn.footingBars = .cantCheck(FoundationForm.barsNotVisible); fn.sillSpecies = .cantCheck(FoundationForm.noSillStamp)
        try saver.save(fn, itemIDs: ["FN-1", "FN-2", "FN-3"])
        var rf = RoofingForm(buildingID: "B-1"); rf.material.value = .asphaltShingle; rf.roofSheathing.value = .plywood
        try saver.save(rf, itemIDs: ["RF-1", "RF-2"])
        try ReviewModel.close("RF-3", reason: "Not present", writer: w)

        // Site and utilities.
        var gs = GroundSlopeForm(buildingID: "B-1", nearWallID: "W-3")
        gs.direction.value = .y; gs.dropFt.value = 0.5; gs.overDistanceFt.value = 10
        try saver.save(gs)
        var pl = PropertyLineForm(side: .left, fromWallID: "W-4"); pl.distanceFt.value = 5; pl.identifiedBy = .fence
        try saver.save(pl)
        try ReviewModel.close("ST-3", reason: "Not present", writer: w)
        var yard = YardForm(); yard.photos = ["IMG_003"]
        try w.apply(.addPhoto(photo("IMG_003", items: ["ST-4"])))
        try saver.saveYard(yard)
        for (i, k) in UtilityKind.allCases.enumerated() {
            let pid = Identifiers.photoID(10 + i)
            try w.apply(.addPhoto(photo(pid, items: [k.checklistItemID])))
            var u = UtilityForm(kind: k); u.wallID = FieldInput("W-\(i + 1)"); u.evidence.link(photo: pid)
            try saver.save(u, itemIDs: [k.checklistItemID])
        }
        try w.apply(.addPhoto(photo("IMG_020", items: ["WA-1"])))

        // Tape checks.
        for wall in w.draft.floorplan.walls.prefix(2) {
            var m = MeasurementForm(kind: .tapeCheck, buildingID: "B-1")
            m.from = "start of \(wall.id)"; m.to = "end of \(wall.id)"; m.usePlanLength(of: wall)
            m.lengthFt.value = wall.values.lengthFt + 0.02
            try saver.saveMeasurement(m)
        }

        // Plan gen questions: answer some, close the others with a reason.
        let qs = try XCTUnwrap(w.draft.questions).siteVisitQuestions
        for q in qs {
            var m = QuestionFormModel(question: q)
            switch q.key {
            case "stage1:Q1":
                m.elementIDs = ["J-1"]
                m.prefill(from: ElementLookup.json("J-1", in: w.draft)!)
                m.fields[5].cantCheck = true; m.fields[5].reason = MemberForm.noStamp
                m.photos = ["IMG_001"]
            case "stage1:Q3":
                m.choice = "Parallel to the wall"; m.photos = ["IMG_001"]
            case "stage1:Q5":
                m.choice = "No"; m.photos = ["IMG_001"]
            default:
                m.wholeNull = true; m.wholeNullReason = "Below grade, not dug out"; m.photoNullReason = "Nothing visible"
            }
            try QuestionSaver(writer: w, recorder: AnswerOnlyRecorder(), engineerID: who.engineer.engineerID, log: log,
                              now: { clock.now }).save(&m)
        }

        // Anything left is closed with a reason, as an engineer would at review.
        try AutoProgress.apply(w)
        let review = ReviewModel(draft: w.draft, gate: BasicReviewGate())
        // FN-2/FN-3: every value was "can't check" (A6: an empty record no longer completes an item). RF-2 is done by
        // its rule from the floor's roof slope.
        XCTAssertEqual(review.missingRequired.map(\.id), ["FR-2", "FR-3", "FN-2", "FN-3", "RMV-1", "REM-4"],
                       "not captured in this test")
        for r in review.missingRequired { try ReviewModel.close(r.id, reason: "Not in the work area", writer: w) }

        let steps = VisitSteps.progress(w.draft)
        for s in steps where s.step != .review { XCTAssertEqual(s.state, .done, "\(s.step): \(s.missing)") }

        clock.advance(2700)
        try ReviewModel.seal(w, gate: BasicReviewGate(), now: clock.now, log: log)
        XCTAssertEqual(w.draft.state, .sealed)
        XCTAssertEqual(VisitList.row(w.draft, source: MemoryUploadStatus()).phase, .savedOnDevice)
        XCTAssertEqual(BasicReviewGate.recordProblems(w.draft), [])
        XCTAssertEqual(w.draft.answers.count, 5)
        XCTAssertEqual(w.draft.answers.first { $0.key == "stage1:Q1" }?.answer?["depth_in"], .number(7.25))
        XCTAssertEqual(log.forbiddenFieldsLogged, [])
        XCTAssertTrue(log.names.contains(.visitSealed))
        // The draft round-trips through JSON (what the store journals).
        let data = try JSONEncoder().encode(w.draft)
        XCTAssertEqual(try JSONDecoder().decode(VisitDraft.self, from: data), w.draft)
    }
}
