import CaptureModels
import FloorPlan
import Foundation
import XCTest
@testable import Capture3D

final class SharedFrameTests: XCTestCase {
    // A made-up true tie: 40° turn, shift (5, -2), 1.2 m up.
    let truth = FrameMath.tieMatrix(plan: Transform2D(rotation: 40 * .pi / 180, translation: Vec2(5, -2)), verticalShiftM: 1.2)

    func pairs(_ session: [Vec3], nudge: (Int, Vec3)? = nil) -> [ReferencePair3D] {
        session.enumerated().map { k, s in
            var b = FrameMath.apply(truth, to: s)
            if let (i, d) = nudge, i == k { b = Vec3(b.x + d.x, b.y + d.y, b.z + d.z) }
            return ReferencePair3D(label: "corner \(k + 1)", building: b, session: s)
        }
    }

    let corners = [Vec3(0, 0, 0), Vec3(6, 0.1, -1), Vec3(2, -0.2, -7)]

    func testExactOnMadeUpPoints() throws {
        let tie = try SharedFrame.solveTwoPoint(pairs(corners), buildingID: "B-1")
        XCTAssertEqual(tie.method, .twoPoint)
        XCTAssertEqual(tie.referencePointCount, 3)
        XCTAssertTrue(tie.verticalTied)
        XCTAssertNil(tie.viaFrameID)
        assertMatrix(tie.transformM, truth, 1e-9)
        XCTAssertEqual(tie.residualIn, 0)
        XCTAssertTrue(FrameMath.isRigid(tie.transformM, level: true))
    }

    func testTwoPointsAreEnough() throws {
        let tie = try SharedFrame.solveTwoPoint(Array(pairs(corners).prefix(2)), buildingID: "B-1")
        assertMatrix(tie.transformM, truth, 1e-9)
    }

    func testRefusesFewCloseOrMisfittingPoints() {
        XCTAssertThrowsError(try SharedFrame.solveTwoPoint(Array(pairs(corners).prefix(1)), buildingID: "B-1")) {
            XCTAssertEqual($0 as? AlignmentError, .needTwoPoints)
        }
        XCTAssertThrowsError(try SharedFrame.solveTwoPoint(pairs([Vec3(0, 0, 0), Vec3(2, 0, -1)]), buildingID: "B-1")) {
            guard case .pointsTooClose? = $0 as? AlignmentError else { return XCTFail("\($0)") }
        }
        // 6 in off in plan.
        XCTAssertThrowsError(try SharedFrame.solveTwoPoint(pairs(corners, nudge: (1, Vec3(0.15, 0, 0))), buildingID: "B-1")) {
            guard case .residualTooLarge? = $0 as? AlignmentError else { return XCTFail("\($0)") }
        }
        // Plan exact, but one point 10 cm off in height: the vertical misfit counts.
        XCTAssertThrowsError(try SharedFrame.solveTwoPoint(pairs(corners, nudge: (2, Vec3(0, 0, 0.1))), buildingID: "B-1")) {
            guard case .residualTooLarge? = $0 as? AlignmentError else { return XCTFail("\($0)") }
        }
        // Without a height reference the same points tie in plan only.
        let flat = try? SharedFrame.solveTwoPoint(pairs(corners, nudge: (2, Vec3(0, 0, 0.1))), buildingID: "B-1",
                                                  verticalTied: false)
        XCTAssertEqual(flat?.verticalTied, false)
        XCTAssertEqual(flat?.transformM[14], 0)
    }

    func testSmallMisfitIsStoredInInches() throws {
        // 1 in off in height on one of three points: mean shift moves by 1/3 in; worst misfit 2/3 in.
        let tie = try SharedFrame.solveTwoPoint(pairs(corners, nudge: (0, Vec3(0, 0, 0.0254))), buildingID: "B-1")
        assertClose(try XCTUnwrap(tie.residualIn), 0.67, 0.011)
    }

    func testReferenceTieFromV1Origin() {
        let origin = Transform2D.placing(origin: Vec2(1, 2), xToward: Vec2(5, 2))
        let tie = SharedFrame.referenceTie(buildingID: "B-1", origin: origin, floorYM: -1.1)
        XCTAssertEqual(tie.method, .referenceFrame)
        XCTAssertTrue(tie.verticalTied)
        XCTAssertNil(tie.referencePointCount); XCTAssertNil(tie.viaFrameID); XCTAssertNil(tie.residualIn)
        // The origin corner (plan (1, 2) = session X 1, Z -2) lands on (0, 0); the floor on z = 0.
        let p = FrameMath.apply(tie.transformM, to: Vec3(1, -1.1, -2))
        assertClose(p.x, 0, 1e-12); assertClose(p.y, 0, 1e-12); assertClose(p.z, 0, 1e-12)
        let noFloor = SharedFrame.referenceTie(buildingID: "B-1", origin: origin, floorYM: nil)
        XCTAssertFalse(noFloor.verticalTied)
    }

    func testWorldMapTieCopiesItsSource() {
        let src = SharedFrame.referenceTie(buildingID: "B-2", origin: .identity, floorYM: 0)
        let tie = SharedFrame.worldMapTie(copying: src, viaFrameID: "SF-1")
        XCTAssertEqual(tie.method, .worldMap)
        XCTAssertEqual(tie.viaFrameID, "SF-1")
        XCTAssertEqual(tie.transformM, src.transformM)
        XCTAssertEqual(tie.verticalTied, src.verticalTied)
        XCTAssertEqual(tie.buildingID, "B-2")
    }
}
