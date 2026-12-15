import CaptureModels
import XCTest
@testable import FloorPlan

final class FloorAlignmentTests: XCTestCase {
    func testRecoversRotationAndTranslation() throws {
        let truth = Transform2D(rotation: 37 * .pi / 180, translation: Vec2(-2.5, 7.25))
        let ref = [p(0, 0), p(40, 0), p(40, 30)]
        let pairs = ref.enumerated().map { i, r in
            ReferencePair(label: "corner \(i)", reference: r, other: truth.inverse.apply(r))
        }
        let fit = try FloorAlignment.solve(Array(pairs.prefix(2)))
        XCTAssertEqual(fit.rotationDeg, 37, accuracy: 1e-9)
        XCTAssertEqual(fit.maxResidualM, 0, accuracy: 1e-9)
        for r in ref {
            let back = fit.transform.apply(truth.inverse.apply(r))
            XCTAssertEqual(back.x, r.x, accuracy: 1e-9); XCTAssertEqual(back.y, r.y, accuracy: 1e-9)
        }
        let three = try FloorAlignment.solve(pairs)
        XCTAssertEqual(three.rmsResidualM, 0, accuracy: 1e-9)
    }

    func testReportsResidualWithinTolerance() throws {
        // Second floor's corners are 1 inch further apart than the first floor's (40 ft side): rigid fit splits it.
        let pairs = [ReferencePair(label: "SW", reference: p(0, 0), other: p(0, 0)),
                     ReferencePair(label: "SE", reference: p(40, 0), other: p(40 + 1.0 / 12, 0))]
        let fit = try FloorAlignment.solve(pairs)
        XCTAssertEqual(fit.maxResidualIn, 0.5, accuracy: 0.01)
        XCTAssertEqual(fit.rotationDeg, 0, accuracy: 1e-9)
    }

    func testRefusesWhenPointsDontMatch() {
        let pairs = [ReferencePair(label: "SW", reference: p(0, 0), other: p(0, 0)),
                     ReferencePair(label: "SE", reference: p(40, 0), other: p(40.5, 0))]
        XCTAssertThrowsError(try FloorAlignment.solve(pairs)) { e in
            guard case AlignmentError.residualTooLarge(let r, _)? = e as? AlignmentError else {
                return XCTFail("\(e)")
            }
            XCTAssertEqual(r / ft * 12, 3, accuracy: 0.01)
            XCTAssertTrue((e as! AlignmentError).message.contains("same corner"))
        }
    }

    func testRefusesTooFewOrTooClosePoints() {
        XCTAssertThrowsError(try FloorAlignment.solve([ReferencePair(label: "a", reference: .zero, other: .zero)])) {
            XCTAssertEqual($0 as? AlignmentError, .needTwoPoints)
        }
        let close = [ReferencePair(label: "a", reference: p(0, 0), other: p(0, 0)),
                     ReferencePair(label: "b", reference: p(2, 0), other: p(2, 0))]
        XCTAssertThrowsError(try FloorAlignment.solve(close)) { e in
            guard case AlignmentError.pointsTooClose? = e as? AlignmentError else { return XCTFail("\(e)") }
        }
    }

    func testPointAtWallEndWithTapedOffsets() {
        let w = scanWall("w", p(0, 0), p(10, 0))
        let q = FloorAlignment.point(atWallEnd: w, end: .start, alongM: 1, outM: -0.5)
        XCTAssertEqual(q.x, 1, accuracy: 1e-9); XCTAssertEqual(q.y, -0.5, accuracy: 1e-9)
        let e = FloorAlignment.point(atWallEnd: w, end: .end, alongM: 1)
        XCTAssertEqual(e.x, 10 * ft - 1, accuracy: 1e-9)
    }

    func testTransformAlgebra() {
        let a = Transform2D(rotation: 0.3, translation: Vec2(1, 2))
        let b = Transform2D(rotation: -1.1, translation: Vec2(-4, 0.5))
        let pt = Vec2(3, -7)
        let viaThen = a.then(b).apply(pt), stepwise = b.apply(a.apply(pt))
        XCTAssertEqual(viaThen.x, stepwise.x, accuracy: 1e-12); XCTAssertEqual(viaThen.y, stepwise.y, accuracy: 1e-12)
        let round = a.inverse.apply(a.apply(pt))
        XCTAssertEqual(round.x, pt.x, accuracy: 1e-12); XCTAssertEqual(round.y, pt.y, accuracy: 1e-12)
        let placed = Transform2D.placing(origin: Vec2(1, 1), xToward: Vec2(1, 5))
        XCTAssertEqual(placed.apply(Vec2(1, 1)).length, 0, accuracy: 1e-12)
        XCTAssertEqual(placed.apply(Vec2(1, 3)).x, 2, accuracy: 1e-12)
        XCTAssertEqual(placed.apply(Vec2(0, 1)).y, 1, accuracy: 1e-12, "left of +x is +y (counter-clockwise)")
    }
}
