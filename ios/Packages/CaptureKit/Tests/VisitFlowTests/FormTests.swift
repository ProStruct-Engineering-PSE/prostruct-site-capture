import CaptureModels
import Foundation
import XCTest
@testable import VisitFlow

let stamp = Stamp(by: "ENG-0007", at: "2026-12-18T17:20:00Z")

/// A visit with one building, a floor, four scanned walls, a door and a room.
func sampleDraft(questions: SiteQuestionSet? = nil) -> VisitDraft {
    var d = VisitDraft(visitID: "V20261218-K7Q2M9XA",
                       project: ProjectRef(projectNumber: "0000000001", address: "100 Example Street (made up)",
                                           jobType: .remodel),
                       engineer: testEngineer, startedAt: "2026-12-18T17:00:00Z", device: testDevice,
                       standinsActive: [], checklist: DemoServerAPI.standardEntries(for: .remodel),
                       standardListVersion: "demo", fable: .init(status: .standin, schemaVersion: nil),
                       questions: questions)
    d.checklist = ChecklistConversion.addMissingQuestionItems(d.checklist, questions: questions)
    let ev = Evidence(method: .scan, recordedBy: "ENG-0007", recordedAt: "2026-12-18T17:10:00Z",
                      nullReasons: ["wall_type_id": "Not assigned yet", "thickness_in": "Not assigned yet",
                                    "bearing": "Not confirmed on site"])
    let pts = [(0.0, 0.0), (20.0, 0.0), (20.0, 15.0), (0.0, 15.0)]
    for i in 0..<4 {
        let a = pts[i], b = pts[(i + 1) % 4]
        d.floorplan.walls.append(Record(id: "W-\(i + 1)", values: WallValues(
            buildingID: "B-1", floorID: .first, start: PlanPoint(xFt: a.0, yFt: a.1), end: PlanPoint(xFt: b.0, yFt: b.1),
            wallTypeID: nil, thicknessIn: nil, heightFt: 8.1, side: .exterior), evidence: ev))
    }
    var b = BuildingForm()
    b.fillOriginForTest()
    b.northAngleDeg.value = 90
    d.floorplan.buildings.append(try! b.build(id: "B-1", stamp: stamp))
    return d
}

extension BuildingForm {
    /// The ready-made words a test engineer would pick (a new form starts empty: nothing is guessed).
    mutating func fillOriginForTest() {
        origin = OriginPresets.corners[0]; xAxis = OriginPresets.xAxes[0]; yAxis = OriginPresets.yAxes[0]
        exteriorWallFinish.value = .stucco
    }
}

func problems(_ f: () throws -> Void) -> [String] {
    do { try f(); return [] } catch let e as FormErrors { return e.messages } catch { return ["\(error)"] }
}

final class FieldInputTests: XCTestCase {
    func testValueOrReasonAndMethodByFieldOnlyDiffering() throws {
        var a = RecordAssembler()
        var span = FieldInput(12.1, method: .scan)
        _ = a.take("span_ft", "Span", span)
        var depth = FieldInput(7.25, method: .measured)
        _ = a.take("depth_in", "Depth", depth)
        let grade = FieldInput<String>.cantCheck("No grade stamp visible")
        XCTAssertNil(a.take("species_grade", "Grade", grade))
        let e = a.evidence(EvidenceInput(method: .measured), recordedBy: "ENG-0007", recordedAt: "2026-12-18T17:00:00Z")
        XCTAssertEqual(e.methodByField, ["span_ft": .scan], "an override equal to the main method is not written")
        XCTAssertEqual(e.nullReasons, ["species_grade": "No grade stamp visible"])
        XCTAssertEqual(e.method, .measured)
        span.value = nil
        depth.cantCheck = true; depth.reason = " x "
        var b = RecordAssembler()
        _ = b.take("span_ft", "Span", span)
        _ = b.take("depth_in", "Depth", depth)
        XCTAssertEqual(b.problems.map(\.field), ["span_ft", "depth_in"])
    }

    func testAllNullMeansNoMethod() {
        var a = RecordAssembler()
        _ = a.take("x", "X", FieldInput<Double>.cantCheck("Not reachable"))
        let e = a.evidence(EvidenceInput(method: .measured), recordedBy: "ENG-0007", recordedAt: "2026-12-18T17:00:00Z")
        XCTAssertNil(e.method)
        XCTAssertTrue(a.problems.isEmpty)
    }

    func testLoadFromSavedRecordKeepsReasonsAndOverrides() throws {
        var f = MemberForm(type: .joist, floorID: .second)
        f.location = "Over the kitchen"; f.setNominal("2x8"); f.spacingIn.value = 16
        f.spanFt = FieldInput(12.1, method: .scan); f.direction.value = .x; f.condition.value = .good
        let r = try f.build(id: "J-1", stamp: stamp)
        let again = try MemberForm(editing: r).build(id: "J-1", stamp: stamp)
        XCTAssertEqual(r, again)
        XCTAssertEqual(r.evidence.methodByField, ["span_ft": .scan])
        XCTAssertEqual(r.evidence.nullReasons, ["species_grade": MemberForm.noStamp])
    }
}

final class FloorplanFormTests: XCTestCase {
    func testBuilding() throws {
        var f = BuildingForm()
        XCTAssertEqual(f.origin, "", "a new building's origin is never guessed")
        XCTAssertEqual(problems { _ = try f.build(id: "B-1", stamp: stamp) }.count, 5, "origin, x, y, north, finish")
        f.fillOriginForTest()
        f.northAngleDeg = .cantCheck(OriginPresets.northReasons[0])
        f.exteriorWallFinish = .cantCheck(BuildingForm.finishReasons[0])
        let r = try f.build(id: "B-1", stamp: stamp)
        XCTAssertEqual(r.evidenceProblems(), [])
        XCTAssertNil(r.evidence.method, "the only value is null")
        f.origin = "abc"; f.northAngleDeg = FieldInput(400)
        XCTAssertEqual(problems { _ = try f.build(id: "B-1", stamp: stamp) }.count, 2)
        f.origin = OriginPresets.corners[1]; f.northAngleDeg = FieldInput(90)
        XCTAssertEqual(try f.build(id: "B-1", stamp: stamp).values.northAngleDeg, 90)
        XCTAssertEqual(f.newID(in: sampleDraft()), "B-2")
    }

    func testFloor() throws {
        var f = FloorForm(floor: .first, buildingID: "B-1")
        XCTAssertEqual(f.levelFt.value, 0)
        XCTAssertFalse(problems { _ = try f.build(id: "first", stamp: stamp) }.isEmpty)
        f.ceilingHeightFt.value = 8.1; f.floorDepthIn = .cantCheck("No access to floor framing")
        f.roofSlopeInPerFt = .cantCheck(FloorForm.noRoofAbove); f.plateHeightFt.value = 8.08
        let r = try f.build(id: f.newID(in: sampleDraft()), stamp: stamp)
        XCTAssertEqual(r.id, "first")
        XCTAssertEqual(r.evidenceProblems(), [])
        XCTAssertEqual(FloorForm(editing: r).floor, .first)
    }

    func testWallTypeNeedsWallAndFillsStuds() throws {
        var f = WallTypeForm()
        f.thicknessIn.value = 4.75
        f.fillStuds(nominal: "2x4")
        f.studSpacingIn.value = 16
        XCTAssertEqual(f.studWidthIn.value, 1.5)
        XCTAssertEqual(f.studDepthIn.value, 3.5)
        XCTAssertEqual(problems { _ = try f.build(id: "WT-1", stamp: stamp) },
                       ["Pick the wall where you measured (scan that room first)."])
        f.measuredAtWallID = "W-1"
        let r = try f.build(id: f.newID(in: sampleDraft()), stamp: stamp)
        XCTAssertEqual(r.id, "WT-1")
        XCTAssertEqual(r.values.includesFinishes, true)
        XCTAssertEqual(r.evidenceProblems(), [])
    }

    func testWallTypeAssignmentRemovalAndBearing() throws {
        let d = sampleDraft()
        var wt = WallTypeForm(); wt.thicknessIn.value = 4.75; wt.measuredAtWallID = "W-1"
        wt.studWidthIn = .cantCheck(WallTypeForm.studNotVisible); wt.studDepthIn = .cantCheck(WallTypeForm.studNotVisible)
        wt.studSpacingIn = .cantCheck(WallTypeForm.studNotVisible)
        let type = try wt.build(id: "WT-1", stamp: stamp)
        var f = WallForm(editing: d.floorplan.walls[0], wallTypes: [type])
        XCTAssertEqual(f.bearing, .notConfirmed(reason: "Not confirmed on site"))
        f.wallTypeID = FieldInput("WT-1", method: .seen)
        let r = try f.build(id: "W-1", stamp: stamp)
        XCTAssertEqual(r.values.thicknessIn, 4.75, "thickness comes from the wall type")
        XCTAssertEqual(r.evidence.methodByField, ["thickness_in": .measured, "wall_type_id": .seen])
        XCTAssertNil(r.values.bearing)
        XCTAssertEqual(r.evidenceProblems(), [])

        f.toBeRemoved = true
        XCTAssertEqual(problems { _ = try f.build(id: "W-1", stamp: stamp) },
                       ["Name the scope text or plan sheet that says this wall is removed."])
        f.removalKind = .planSheet; f.removalRef = "A2.1 demolition plan, keynote 3"
        f.bearing = .confirmedBearing
        let removed = try f.build(id: "W-1", stamp: stamp)
        XCTAssertEqual(removed.values.status, .toBeRemoved)
        XCTAssertEqual(removed.values.removalSource, RemovalSource(kind: .planSheet, ref: "A2.1 demolition plan, keynote 3"))
        XCTAssertEqual(removed.values.bearing, true)

        f.wallTypeID = .cantCheck("Not sure: plaster on both sides")
        f.bearing = .notConfirmed(reason: "")
        XCTAssertEqual(problems { _ = try f.build(id: "W-1", stamp: stamp) }, ["Bearing: say why it can't be checked."])
        f.bearing = .notConfirmed(reason: WallForm.notConfirmedReason)
        let unsure = try f.build(id: "W-1", stamp: stamp)
        XCTAssertNil(unsure.values.thicknessIn)
        XCTAssertEqual(unsure.evidence.nullReasons["thickness_in"], "Wall type not known")
    }

    func testOpeningAndRoom() throws {
        var o = OpeningForm(kind: .window, wallID: nil)
        XCTAssertNil(o.sillHeightFt.value)
        o.offsetFt.value = 3; o.widthFt.value = 4; o.heightFt.value = 4; o.sillHeightFt.value = 3
        XCTAssertEqual(problems { _ = try o.build(id: "O-1", stamp: stamp) }, ["Pick the wall this opening is in."])
        o.wallID = "W-2"
        XCTAssertEqual(try o.build(id: o.newID(in: sampleDraft()), stamp: stamp).evidenceProblems(), [])
        XCTAssertEqual(OpeningForm(kind: .door, wallID: "W-1").sillHeightFt.value, 0)
        XCTAssertEqual(OpeningForm.help["sill_height_ft"], "Sill height: floor to the bottom of the window (0 for a door).")

        var room = RoomForm(name: "K", floorID: .first)
        room.ceilingHeightFt.value = 8.1
        XCTAssertEqual(problems { _ = try room.build(id: "R-1", stamp: stamp) }, ["Room name: at least 2 characters."])
        room.name = RoomNames.pickList[0]
        let r = try room.build(id: "R-1", stamp: stamp)
        XCTAssertEqual(r.evidence.method, .scan)
        XCTAssertEqual(RoomForm(editing: r).name, "Kitchen")
    }
}

final class StructureFormTests: XCTestCase {
    func testMemberAutoFillsActualSizeButKeepsWhatWasMeasured() throws {
        var f = MemberForm(type: .joist, floorID: .second)
        f.setNominal("2 x 8")
        XCTAssertEqual(f.nominal.value, "2x8")
        XCTAssertEqual(f.widthIn.value, 1.5)
        XCTAssertEqual(f.depthIn.value, 7.25)
        f.depthIn.value = 7.5 // older, full-size lumber measured on site
        f.location = "Over the kitchen"; f.spacingIn.value = 16; f.spanFt.value = 12.1
        f.direction.value = .degrees(30); f.condition.value = .fair
        let r = try f.build(id: f.newID(in: sampleDraft()), stamp: stamp)
        XCTAssertEqual(r.id, "J-1")
        XCTAssertEqual(r.values.depthIn, 7.5)
        XCTAssertNil(r.values.speciesGrade)
        XCTAssertEqual(r.evidenceProblems(), [])
        let json = String(data: try PackageJSON.encode(r), encoding: .utf8)!
        XCTAssertTrue(json.contains("\"direction\" : 30"))
    }

    func testMemberSingleAndMissingValues() throws {
        var beam = MemberForm(type: .beam, floorID: .first)
        XCTAssertTrue(beam.spacingIn.cantCheck)
        XCTAssertEqual(beam.newID(in: sampleDraft()), "BM-1")
        let msgs = problems { _ = try beam.build(id: "BM-1", stamp: stamp) }
        XCTAssertTrue(msgs.contains("Location: fill this in."))
        XCTAssertTrue(msgs.contains("Span: enter a value, or tap \"Can't check\" and say why."))
        beam.plies.value = 0
        XCTAssertTrue(problems { _ = try beam.build(id: "BM-1", stamp: stamp) }.contains("Plies: must be 1 or more."))
    }

    func testMemberRemembersLastUsed() throws {
        let store = MemoryLastUsedStore()
        let w = MemoryVisitWriter(sampleDraft())
        let saver = FormSaver(writer: w, engineerID: "ENG-0007", now: { TestClock().now })
        var f = MemberForm(type: .rafter, floorID: .attic)
        f.location = "Main roof"; f.setNominal("2x6"); f.spacingIn.value = 24; f.spanFt = .cantCheck("Ridge not reachable")
        f.direction.value = .y; f.condition.value = .good; f.evidence.method = .seen
        try saver.save(f, itemIDs: ["FR-2"], lastUsed: store)
        let next = MemberForm(type: .rafter, floorID: .attic, lastUsed: store.load())
        XCTAssertEqual(next.nominal.value, "2x6")
        XCTAssertEqual(next.depthIn.value, 5.5)
        XCTAssertEqual(next.spacingIn.value, 24)
        XCTAssertEqual(next.evidence.method, .seen)
        XCTAssertNil(MemberForm(type: .joist, floorID: .first, lastUsed: store.load()).nominal.value, "per member type")
        XCTAssertEqual(w.draft.progress["FR-2"]?.status, .done)
        XCTAssertEqual(w.draft.progress["FR-2"]?.captures, ["RF-1"])
    }

    func testFoundationTypeDefaults() throws {
        var f = FoundationForm(location: "North wall", wallIDs: ["W-1"])
        f.setType(.slabOnGrade)
        XCTAssertTrue(f.crawlSpaceHeightIn.cantCheck)
        for k in [\FoundationForm.footingWidthIn, \.footingDepthIn, \.stemWallHeightIn, \.stemWallThicknessIn,
                  \.slabThicknessIn, \.sillPlateWidthIn, \.sillPlateDepthIn, \.anchorBoltDiameterIn,
                  \.anchorBoltSpacingIn, \.anchorBoltEdgeDistanceIn] {
            f[keyPath: k] = .cantCheck(FoundationForm.belowGrade)
        }
        f.anchorBoltSpacingIn = FieldInput(48)
        f.footingBars = .cantCheck(FoundationForm.barsNotVisible); f.sillSpecies = .cantCheck(FoundationForm.noSillStamp)
        let r = try f.build(id: "F-1", stamp: stamp)
        XCTAssertEqual(r.evidenceProblems(), [])
        XCTAssertEqual(r.values.type, .slabOnGrade)
        // 10 as before, plus bars, sill species, concrete strength (no record), cripple wall and outside ground.
        XCTAssertEqual(r.evidence.nullReasons.count, 15)
        var crawl = FoundationForm(); crawl.setType(.crawlspace)
        XCTAssertTrue(crawl.slabThicknessIn.cantCheck)
    }

    func testSheathingHardwareChimneyRoofing() throws {
        var sh = SheathingForm()
        sh.material.value = .diagonalBoards; sh.thicknessIn.value = 0.75; sh.seenAt = "Garage, unfinished wall"
        XCTAssertEqual(problems { _ = try sh.build(id: "SH-1", stamp: stamp) }, ["Pick the walls this sheathing is on."])
        sh.wallIDs = ["W-3"]
        XCTAssertEqual(try sh.build(id: "SH-1", stamp: stamp).evidenceProblems(), [])

        var hw = HardwareForm(kind: .holddown, wallID: "W-1")
        hw.location = "Garage, left corner"; hw.label = .cantCheck(HardwareForm.noStamp)
        let h = try hw.build(id: "HW-1", stamp: stamp)
        XCTAssertNil(h.evidence.method)

        var ch = ChimneyForm(wallID: "W-2")
        ch.material.value = .brick; ch.planWidthFt.value = 2.5; ch.planDepthFt.value = 1.5
        ch.heightAboveRoofFt.value = 3; ch.condition.value = .poor
        ch.reinforced = .cantCheck(ChimneyForm.reinforcingHidden); ch.anchored.value = false
        ch.position.value = .exteriorWall; ch.stories.value = 1; ch.serves.value = ChimneyForm.servesChoices[0]
        ch.affectedByWork.value = true
        for k in [\ChimneyForm.footingWidthIn, \.footingLengthIn, \.footingDepthIn] {
            ch[keyPath: k] = .cantCheck(ChimneyForm.footingHidden)
        }
        let c = try ch.build(id: "CH-1", stamp: stamp)
        XCTAssertEqual(c.evidence.methodByField, ["height_above_roof_ft": .estimated])

        var rf = RoofingForm(buildingID: "B-1")
        rf.material.value = .tileConcrete; rf.roofSheathing = .cantCheck("No attic access")
        XCTAssertEqual(try rf.build(id: "RC-1", stamp: stamp).values.layers, 1)
        XCTAssertEqual(problems { _ = try RoofingForm(buildingID: "").build(id: "RC-1", stamp: stamp) }.count, 3)
    }
}

final class SiteFormTests: XCTestCase {
    func testGroundSlopePropertyLineNearby() throws {
        var gs = GroundSlopeForm(buildingID: "B-1")
        gs.direction.value = .y; gs.dropFt.value = 1.5; gs.overDistanceFt.value = 20
        XCTAssertEqual(problems { _ = try gs.build(id: "GS-1", stamp: stamp) }, ["Pick the wall the slope is next to."])
        gs.nearWallID = "W-3"
        XCTAssertEqual(try gs.build(id: "GS-1", stamp: stamp).evidenceProblems(), [])

        var pl = PropertyLineForm(side: .left, fromWallID: "W-4")
        pl.distanceFt.value = 5.25
        XCTAssertEqual(problems { _ = try pl.build(id: "PL-1", stamp: stamp) }, ["Say how the line was identified."])
        pl.identifiedBy = .fence
        XCTAssertEqual(try pl.build(id: "PL-1", stamp: stamp).values.identifiedBy, .fence)
        pl.identifiedBy = .other
        XCTAssertEqual(problems { _ = try pl.build(id: "PL-1", stamp: stamp) }, ["Say how the line was identified."])

        var ns = NearbyStructureForm(kind: "Shed", fromWallID: "W-3")
        ns.distanceFt.value = 6
        XCTAssertEqual(try ns.build(id: ns.newID(in: sampleDraft()), stamp: stamp).id, "NS-1")
    }

    func testUtilityNeedsPhotoAndWall() throws {
        let w = MemoryVisitWriter(sampleDraft())
        let saver = FormSaver(writer: w, engineerID: "ENG-0007")
        var u = UtilityForm(kind: .electricalPanel)
        let msgs = problems { try saver.save(u, itemIDs: [UtilityKind.electricalPanel.checklistItemID]) }
        XCTAssertEqual(msgs, ["Take a photo of the electrical panel.",
                              "Wall it's on: enter a value, or tap \"Can't check\" and say why."])
        u.evidence.link(photo: "IMG_003"); u.evidence.link(photo: "IMG_003")
        u.wallID = FieldInput("W-2")
        XCTAssertEqual(try saver.save(u, itemIDs: ["UT-1"]), .saved(id: "U-1"))
        XCTAssertEqual(w.draft.site.utilities.first?.evidence.photos, ["IMG_003"])
        XCTAssertEqual(w.draft.progress["UT-1"]?.status, .done)
    }

    func testTapeCheckLinksToBuildingAndWarnsOnScale() throws {
        let w = MemoryVisitWriter(sampleDraft())
        let log = MemoryFlowLog()
        let saver = FormSaver(writer: w, engineerID: "ENG-0007", log: log)
        var m = MeasurementForm(kind: .tapeCheck, buildingID: "B-1")
        m.from = "Front-left outside corner"; m.to = "Front-right outside corner"
        m.usePlanLength(of: w.draft.floorplan.walls[0])
        m.lengthFt.value = 20.05
        XCTAssertEqual(m.differenceIn, 0.6)
        XCTAssertNil(m.scaleWarning)
        try saver.saveMeasurement(m, itemIDs: ["BLD-3"])
        m.lengthFt.value = 20.5
        XCTAssertNotNil(m.scaleWarning)
        try saver.saveMeasurement(m, itemIDs: ["BLD-3"])
        XCTAssertEqual(w.draft.floorplan.buildings[0].values.tapeCheckIDs, ["M-1", "M-2"])
        XCTAssertEqual(w.draft.measurements.measurements[1].values.differenceIn, 6)
        XCTAssertTrue(log.names.contains(.captureScaleWarning))
        XCTAssertEqual(log.forbiddenFieldsLogged, [])

        var span = MeasurementForm(kind: .span)
        span.from = "a"; span.to = "b"; span.lengthFt.value = 10
        let r = try span.build(id: "M-3", stamp: stamp)
        XCTAssertEqual(r.evidence.nullReasons["plan_length_ft"], "Not a tape check")
    }

    func testYard() throws {
        let w = MemoryVisitWriter(sampleDraft())
        var y = YardForm()
        XCTAssertThrowsError(try y.build())
        y.photos = ["IMG_009"]; y.note = "Flat back yard"
        try FormSaver(writer: w, engineerID: "ENG-0007").saveYard(y)
        XCTAssertEqual(w.draft.site.yard, Yard(photos: ["IMG_009"], note: "Flat back yard"))
        XCTAssertEqual(w.draft.progress["ST-4"]?.status, .done)
    }
}

final class FormSaverTests: XCTestCase {
    func testUnchangedCarriedValueKeepsWhoAndWhen() throws {
        var d = sampleDraft()
        var f = RoofingForm(buildingID: "B-1")
        f.material.value = .asphaltShingle; f.roofSheathing.value = .plywood
        var carried = try f.build(id: "RC-1", stamp: Stamp(by: "ENG-0001", at: "2026-11-01T10:00:00Z"))
        carried.evidence.carriedFromVisit = "V20261101-AAAAAAAA"
        d.structure.roofing = [carried]
        let w = MemoryVisitWriter(d)
        let saver = FormSaver(writer: w, engineerID: "ENG-0007")
        XCTAssertEqual(try saver.save(RoofingForm(editing: carried)), .unchanged(id: "RC-1"))
        XCTAssertEqual(w.applied, [])
        XCTAssertEqual(w.draft.structure.roofing[0].evidence.recordedBy, "ENG-0001")

        var edit = RoofingForm(editing: carried)
        edit.layers.value = 2
        XCTAssertEqual(try saver.save(edit), .saved(id: "RC-1"))
        let r = w.draft.structure.roofing[0]
        XCTAssertEqual(r.evidence.recordedBy, "ENG-0007")
        XCTAssertNil(r.evidence.carriedFromVisit, "an edited value is new")
        XCTAssertEqual(r.values.layers, 2)
    }

    func testSaveFailsOnSealedVisitAndBadForm() throws {
        var d = sampleDraft()
        d.state = .sealed
        let w = MemoryVisitWriter(d)
        var f = RoofingForm(buildingID: "B-1")
        f.material.value = .metal; f.roofSheathing.value = .osb
        XCTAssertThrowsError(try FormSaver(writer: w, engineerID: "ENG-0007").save(f)) {
            XCTAssertEqual($0 as? VisitChangeError, .visitSealed)
        }
    }
}
