import CaptureModels
import Foundation
import XCTest
@testable import FloorPlan

/// Framing on the plan: the geometry. Every number the screen shows or stores comes from these functions.
final class FramingPlanTests: XCTestCase {
    static let packages = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("samples/packages/0000000001")

    /// The first sample's plan, members and (optionally) its framing.
    func draft(framing: Bool = true, visit: String = "V20261218-K7Q2M9XA") throws -> VisitDraft {
        func load<T: Decodable>(_ t: T.Type, _ name: String) throws -> T {
            try JSONDecoder().decode(t, from: Data(contentsOf: Self.packages.appendingPathComponent("\(visit)/\(name)")))
        }
        var d = makeDraft()
        d.floorplan = try load(FloorplanFile.self, "floorplan.json")
        d.structure = try load(StructureFile.self, "structure.json")
        if framing {
            let f = try load(FramingPlanFile.self, "framing_plan.json")
            d.framingRuns = f.runs; d.sketchRooms = f.sketchRooms
        }
        return d
    }

    func pt(_ x: Double, _ y: Double) -> PlanPoint { PlanPoint(xFt: x, yFt: y) }

    // MARK: view <-> plan

    func testPlanYRunsUpAndScreenYRunsDown() {
        let v = PlanViewport(minX: 0, minY: 0, maxX: 40, maxY: 30, width: 448, height: 348, pad: 24)
        XCTAssertEqual(v.scale, 10)
        // The plan's origin (bottom-left of the house) is at the BOTTOM-left of the view.
        XCTAssertEqual(v.toView(pt(0, 0)).x, 24); XCTAssertEqual(v.toView(pt(0, 0)).y, 324)
        // The far corner (x = 40, y = 30) is at the TOP-right.
        XCTAssertEqual(v.toView(pt(40, 30)).x, 424); XCTAssertEqual(v.toView(pt(40, 30)).y, 24)
        // A touch higher on the screen (smaller screen y) is a larger plan y.
        XCTAssertGreaterThan(v.toPlan(x: 100, y: 50).yFt, v.toPlan(x: 100, y: 200).yFt)
        XCTAssertEqual(v.toPlan(x: 149, y: 174), pt(12.5, 15))
    }

    func testTapLandsWhereTouchedAtEveryZoom() {
        for zoom in [1.0, 1.5, 2.0, 3.0] {
            for size in [(390.0, 300.0), (1024.0, 700.0)] {
                let v = PlanViewport(fitting: [pt(-3, 2), pt(40, 30.5)], width: size.0 * zoom, height: size.1 * zoom)
                for p in [pt(0, 0), pt(12.5, 15), pt(39.99, 30.5), pt(-3, 2)] {
                    let s = v.toView(p)
                    let back = v.toPlan(x: s.x, y: s.y)
                    XCTAssertEqual(back.xFt, p.xFt, accuracy: 1e-9); XCTAssertEqual(back.yFt, p.yFt, accuracy: 1e-9)
                }
                // And the other way: a touch maps to a plan point that draws under the same touch.
                let q = v.toView(v.toPlan(x: 123.4 * zoom, y: 77.7 * zoom))
                XCTAssertEqual(q.x, 123.4 * zoom, accuracy: 1e-9); XCTAssertEqual(q.y, 77.7 * zoom, accuracy: 1e-9)
            }
        }
    }

    func testViewportNeverStretchesAndSurvivesAnEmptyPlan() {
        let wide = PlanViewport(minX: 0, minY: 0, maxX: 100, maxY: 10, width: 548, height: 548, pad: 24)
        XCTAssertEqual(wide.scale, 5, "one scale for both axes")
        let empty = PlanViewport(fitting: [], width: 300, height: 200)
        XCTAssertGreaterThan(empty.scale, 0)
        XCTAssertEqual(empty.toPlan(x: empty.toView(pt(0, 0)).x, y: empty.toView(pt(0, 0)).y), pt(0, 0))
    }

    func testStoredPointIsOnlyRounded() {
        XCTAssertEqual(FramingGeometry.stored(pt(12.4949, 15.006)), pt(12.49, 15.01))
        XCTAssertEqual(FramingGeometry.stored(pt(-0.001, 3)), pt(0, 3), "no minus zero")
    }

    // MARK: direction from two taps

    func testDirectionFromTwoTaps() throws {
        func dir(_ a: PlanPoint, _ b: PlanPoint) -> TappedDirection? { FramingGeometry.direction(from: a, to: b) }
        XCTAssertEqual(dir(pt(0, 0), pt(10, 0)), TappedDirection(exactDegrees: 0, direction: .x, snapped: false))
        XCTAssertEqual(dir(pt(0, 0), pt(0, 10))?.direction, .y)
        XCTAssertEqual(dir(pt(0, 0), pt(0, 10))?.snapped, false)
        // Degrees are counter-clockwise from plan x: up-and-right on the page is 45, up-and-left is 135.
        XCTAssertEqual(dir(pt(0, 0), pt(10, 10))?.direction, .degrees(45))
        XCTAssertEqual(dir(pt(0, 0), pt(-10, 10))?.direction, .degrees(135))
        // A run has no "forward": the same line tapped the other way round is the same direction.
        XCTAssertEqual(dir(pt(10, 10), pt(0, 0))?.direction, .degrees(45))
        XCTAssertEqual(dir(pt(10, 0), pt(0, 0))?.direction, .x)
        XCTAssertEqual(dir(pt(0, 10), pt(0, 0))?.direction, .y)
        // Whole degrees.
        XCTAssertEqual(dir(pt(0, 0), pt(10, 5.77))?.direction, .degrees(30))
        // Too close to tell.
        XCTAssertNil(dir(pt(1, 1), pt(1.2, 1.2)))
    }

    func testAxisSnapIsFiveDegreesAndIsSaidOutLoud() throws {
        func at(_ deg: Double) -> TappedDirection {
            FramingGeometry.direction(from: pt(0, 0), to: pt(20 * cos(deg * .pi / 180), 20 * sin(deg * .pi / 180)))!
        }
        XCTAssertEqual(FramingGeometry.axisSnapDegrees, 5)
        XCTAssertEqual(at(3).direction, .x); XCTAssertTrue(at(3).snapped)
        XCTAssertEqual(at(177).direction, .x); XCTAssertTrue(at(177).snapped)
        XCTAssertEqual(at(86).direction, .y); XCTAssertTrue(at(86).snapped)
        XCTAssertEqual(at(94.5).direction, .y)
        // Outside the tolerance nothing is snapped, ever.
        XCTAssertEqual(at(6).direction, .degrees(6)); XCTAssertFalse(at(6).snapped)
        XCTAssertEqual(at(84).direction, .degrees(84))
        XCTAssertEqual(at(174).direction, .degrees(174))
        // The screen says what happened, and the exact angle can be kept instead.
        XCTAssertEqual(at(3).text, "Left to right on the plan (you drew 3° off; within 5° counts as left to right)")
        XCTAssertEqual(at(86).text, "Up and down on the plan (you drew 4° off; within 5° counts as up and down)")
        XCTAssertEqual(at(3).exactDirection, .degrees(3))
        XCTAssertEqual(at(0).text, "Left to right on the plan")
        XCTAssertEqual(at(30).text, "At an angle: 30° up from left to right")
        // Round 3 review: no "x", "y" or "from x toward y" on the plan screen.
        for t in [at(0).text, at(3).text, at(86).text, at(30).text, PlanDirectionWords.footer,
                  PlanDirectionWords.leftRightButton, PlanDirectionWords.upDownButton] {
            XCTAssertFalse(t.contains(" x") || t.contains(" y") || t.hasPrefix("x") || t.contains("toward y"), t)
        }
        // The arrows are drawn as text, never as emoji (the up-down one showed as an emoji box).
        XCTAssertEqual(PlanDirectionWords.upDownButton.unicodeScalars.last, "\u{FE0E}")
    }

    // MARK: shapes

    func testRectangleFromADrag() {
        XCTAssertEqual(FramingGeometry.rectangle(pt(12, 30), pt(0, 0)), [pt(0, 0), pt(12, 0), pt(12, 30), pt(0, 30)])
        XCTAssertNil(FramingGeometry.rectangle(pt(0, 0), pt(10, 0.2)), "a drag along a line is not an area")
    }

    func testPointInPolygon() {
        let l = [pt(0, 0), pt(10, 0), pt(10, 4), pt(4, 4), pt(4, 10), pt(0, 10)]   // an L-shaped room
        XCTAssertTrue(FramingGeometry.contains(l, pt(2, 8)))
        XCTAssertTrue(FramingGeometry.contains(l, pt(8, 2)))
        XCTAssertFalse(FramingGeometry.contains(l, pt(8, 8)), "the notch of the L is outside")
        XCTAssertFalse(FramingGeometry.contains(l, pt(-1, 1)))
        XCTAssertEqual(FramingGeometry.area(l), 64)
        XCTAssertFalse(FramingGeometry.contains([pt(0, 0), pt(1, 1)], pt(0.5, 0.5)))
    }

    func testRoomOutlineCutsLongSharedWalls() throws {
        let d = try draft()
        // The kitchen's south and north walls run the whole 40 ft of the house; the kitchen is only 12.5 ft of it.
        let kitchen = try XCTUnwrap(FramingGeometry.outline(ofRoom: "R-1", in: d.floorplan))
        XCTAssertTrue(FramingGeometry.sameOutline(kitchen, [pt(0, 0), pt(12.5, 0), pt(12.5, 30), pt(0, 30)]), "\(kitchen)")
        let living = try XCTUnwrap(FramingGeometry.outline(ofRoom: "R-2", in: d.floorplan))
        XCTAssertTrue(FramingGeometry.sameOutline(living, [pt(12.5, 0), pt(40, 0), pt(40, 30), pt(12.5, 30)]), "\(living)")
        XCTAssertEqual(FramingGeometry.area(kitchen), 375)
    }

    func testRoomWithAGapHasNoOutline() throws {
        var d = try draft()
        d.floorplan.rooms[0].values.wallIDs = ["W-1", "W-3", "W-4"]     // the wall to the living room was not scanned
        XCTAssertNil(FramingGeometry.outline(ofRoom: "R-1", in: d.floorplan), "never a guessed outline")
        XCTAssertNil(FramingGeometry.outline(ofRoom: "R-9", in: d.floorplan))
    }

    func testCornersThatAlmostMeetStillClose() {
        func wall(_ a: PlanPoint, _ b: PlanPoint) -> WallValues {
            WallValues(buildingID: "B-1", floorID: .first, start: a, end: b, wallTypeID: nil, thicknessIn: nil, heightFt: nil, side: .interior)
        }
        // Scanned corners are a few inches apart (inside the 0.5 ft tolerance): the outline uses where the lines cross.
        let o = FramingGeometry.outline(ofWalls: [wall(pt(0.2, 0), pt(10, 0)), wall(pt(10, 0.3), pt(10, 8)),
                                                  wall(pt(9.8, 8), pt(0, 8)), wall(pt(0, 7.7), pt(0, 0.1))])
        XCTAssertTrue(FramingGeometry.sameOutline(o ?? [], [pt(0, 0), pt(10, 0), pt(10, 8), pt(0, 8)]), "\(String(describing: o))")
    }

    func testTapFindsTheRoomAndTheWall() throws {
        let fp = try draft().floorplan
        XCTAssertEqual(FramingGeometry.room(at: pt(5, 10), floor: .first, in: fp), "R-1")
        XCTAssertEqual(FramingGeometry.room(at: pt(20, 10), floor: .first, in: fp), "R-2")
        XCTAssertEqual(FramingGeometry.room(at: pt(20, 10), floor: .second, in: fp), "R-3")
        XCTAssertNil(FramingGeometry.room(at: pt(50, 10), floor: .first, in: fp))
        XCTAssertEqual(FramingGeometry.wall(near: pt(12.9, 10), buildingID: "B-1", floor: .first, in: fp, within: 1.5), "W-5")
        XCTAssertNil(FramingGeometry.wall(near: pt(20, 15), buildingID: "B-1", floor: .first, in: fp, within: 1.5))
        XCTAssertNil(FramingGeometry.wall(near: pt(12.9, 10), buildingID: "B-1", floor: .second, in: fp, within: 1.5))
    }

    // MARK: what is drawn

    func testLabelsNeverGuessASize() {
        var m = MemberValues(type: .joist, floorID: .first, location: "Over the kitchen", nominal: "2x8", spacingIn: 16)
        XCTAssertEqual(FramingDrawing.label(m), "2x8 @ 16\"")
        m.nominal = nil
        XCTAssertEqual(FramingDrawing.label(m), "size ? @ 16\"")
        m.spacingIn = nil
        XCTAssertEqual(FramingDrawing.label(m), "size ? @ ?")
        m.widthIn = 1.5; m.depthIn = 7.25
        XCTAssertEqual(FramingDrawing.label(m), "1 1/2\" x 7 1/4\" @ ?", "measured, not guessed")
        XCTAssertEqual(FramingDrawing.label(MemberValues(type: .beam, floorID: .first, location: "x", nominal: "2x10", plies: 2)),
                       "(2) 2x10 beam")
        XCTAssertEqual(FramingDrawing.label(MemberValues(type: .post, floorID: .first, location: "x")), "size ? post")
        XCTAssertEqual(FramingDrawing.label(MemberValues(type: .header, floorID: .first, location: "x", nominal: "4x10")), "4x10 header")
        XCTAssertEqual(FramingDrawing.label(MemberValues(type: .girder, floorID: .first, location: "x", nominal: "4x6")), "4x6 girder")
    }

    func testMarksForTheFirstFloor() throws {
        let d = try draft()
        let marks = FramingDrawing.marks(buildingID: "B-1", floor: .first, in: d)
        XCTAssertEqual(marks.map(\.id), ["FP-1", "FP-3", "FP-4", "FP-5"], "the second floor's runs and the unplaced rafters are not here")
        let joists = marks[0]
        XCTAssertEqual(joists.label, "2x8 @ 16\"")
        XCTAssertEqual(joists.labelAt, pt(6.25, 15))
        // J-1 runs along x: a level arrow through the middle of the kitchen, 70% of its 12.5 ft width.
        XCTAssertEqual(joists.arrow?.map(\.yFt), [15, 15])
        XCTAssertEqual(joists.arrow?.map(\.xFt) ?? [], [6.25 - 4.375, 6.25 + 4.375])
        XCTAssertEqual(marks[1].label, "4x10 header"); XCTAssertEqual(marks[1].shape, .line(pt(25, 0), pt(30, 0)))
        XCTAssertEqual(marks[2].label, "4x4 post"); XCTAssertEqual(marks[2].shape, .point(pt(12.5, 15)))
        // The bearing wall has no points of its own: it is drawn along its wall as the plan has it now.
        XCTAssertEqual(marks[3].label, "Bearing wall"); XCTAssertEqual(marks[3].shape, .line(pt(12.5, 0), pt(12.5, 30)))
        XCTAssertNil(marks[1].arrow); XCTAssertNil(marks[2].arrow); XCTAssertNil(marks[3].arrow)
        XCTAssertFalse(marks.contains(where: \.check))
    }

    func testArrowFollowsTheMembersDirection() throws {
        var d = try draft()
        let i = d.structure.members.firstIndex { $0.id == "J-1" }!
        d.structure.members[i].values.direction = .y
        var a = try XCTUnwrap(FramingDrawing.marks(buildingID: "B-1", floor: .first, in: d).first?.arrow)
        XCTAssertEqual(a.map(\.xFt)[0], 6.25, accuracy: 1e-9); XCTAssertEqual(a.map(\.yFt), [15 - 10.5, 15 + 10.5])
        // 90 degrees is "up the page" in plan coordinates: on screen the arrow's far end is ABOVE its near end.
        let v = PlanViewport(minX: 0, minY: 0, maxX: 40, maxY: 30, width: 448, height: 348)
        XCTAssertLessThan(v.toView(a[1]).y, v.toView(a[0]).y)
        d.structure.members[i].values.direction = .degrees(45)
        a = try XCTUnwrap(FramingDrawing.marks(buildingID: "B-1", floor: .first, in: d).first?.arrow)
        XCTAssertEqual(a[1].xFt - a[0].xFt, a[1].yFt - a[0].yFt, accuracy: 1e-9)
        XCTAssertGreaterThan(a[1].yFt, a[0].yFt)
        // No direction on record: no arrow, and the label says so. Never a default.
        d.structure.members[i].values.direction = nil
        let m = FramingDrawing.marks(buildingID: "B-1", floor: .first, in: d)[0]
        XCTAssertNil(m.arrow); XCTAssertEqual(m.label, "2x8 @ 16\", direction ?")
    }

    func testPickingARunUnderATap() throws {
        let marks = FramingDrawing.marks(buildingID: "B-1", floor: .first, in: try draft())
        XCTAssertEqual(FramingDrawing.runs(at: pt(12.2, 15.3), marks: marks), ["FP-4", "FP-5", "FP-1"], "post and wall first, then the area")
        XCTAssertEqual(FramingDrawing.runs(at: pt(27, 0.5), marks: marks), ["FP-3"])
        XCTAssertEqual(FramingDrawing.runs(at: pt(30, 20), marks: marks), [])
    }

    // MARK: the plan changed after placing

    func testRescanThatMovesAWallFlagsTheRunAndMovesNothing() throws {
        var d = try draft()
        XCTAssertEqual(FramingPlanChecks.toCheck(d), [])
        // The kitchen/living wall is found 6 inches further east on a rescan.
        let i = d.floorplan.walls.firstIndex { $0.id == "W-5" }!
        d.floorplan.walls[i].values.start = pt(13, 0); d.floorplan.walls[i].values.end = pt(13, 30)
        XCTAssertEqual(FramingPlanChecks.toCheck(d), [.init(runID: "FP-1", why: FramingPlanChecks.roomChanged)])
        XCTAssertEqual(d.runs[0].values.points, [pt(0, 0), pt(12.5, 0), pt(12.5, 30), pt(0, 30)], "stored points stay as placed")
        XCTAssertEqual(d.runs[0].values.roomID, "R-1")
        XCTAssertTrue(FramingDrawing.marks(buildingID: "B-1", floor: .first, in: d)[0].check)
        // A wall that moved less than the storage step is not a change.
        d.floorplan.walls[i].values.start = pt(12.52, 0); d.floorplan.walls[i].values.end = pt(12.52, 30)
        XCTAssertEqual(FramingPlanChecks.toCheck(d), [])
    }

    func testRoomWhoseWallsNoLongerCloseIsFlagged() throws {
        var d = try draft()
        d.floorplan.rooms[0].values.wallIDs = ["W-1", "W-3", "W-4"]
        XCTAssertEqual(FramingPlanChecks.toCheck(d).map(\.runID), ["FP-1"])
    }

    func testRunWhoseRoomWasRemovedIsFlagged() throws {
        var d = try draft()
        try VisitChange.removeElement(id: "R-3").apply(to: &d)
        XCTAssertEqual(FramingPlanChecks.toCheck(d), [.init(runID: "FP-2", why: FramingPlanChecks.roomGone)])
    }

    func testNotPlacedListsMembersWithoutARun() throws {
        var d = try draft(framing: false)
        XCTAssertEqual(FramingPlanChecks.notPlaced(d).map(\.id), ["J-1", "CJ-1", "RF-1", "H-1", "P-1"])
        d = try draft()
        XCTAssertEqual(FramingPlanChecks.notPlaced(d), [], "a run that says 'position unknown' counts as dealt with")
        d.structure.members.append(Record(id: "ST-1", values: MemberValues(type: .stud, floorID: .first, location: "Garage wall"),
                                          evidence: Evidence(method: nil, recordedBy: engineer, recordedAt: at)))
        XCTAssertEqual(FramingPlanChecks.notPlaced(d), [], "studs are not placed")
    }

    func testSketchMarks() throws {
        let d = try draft(visit: "V20261229-S5N4H8ZD")
        let marks = FramingDrawing.marks(buildingID: "B-1", floor: .first, in: d)
        XCTAssertEqual(marks.map(\.kind), [.joists, .header, .post, .bearingWall])
        XCTAssertEqual(marks[3].shape, .line(pt(12, 0), pt(12, 30)), "a sketched bearing wall is its own line")
        XCTAssertEqual(FramingPlanChecks.toCheck(d), [])
    }
}
