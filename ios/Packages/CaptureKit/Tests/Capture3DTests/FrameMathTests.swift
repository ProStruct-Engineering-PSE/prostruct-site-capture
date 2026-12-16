import CaptureModels
import FloorPlan
import Foundation
import XCTest
@testable import Capture3D

final class FrameMathTests: XCTestCase {
    let theta = 30.0 * .pi / 180

    func testTieMatrixMatchesFormula() {
        // docs/V2_ARCHITECTURE.md §4.3: x = cosθ·X + sinθ·Z + tx, y = sinθ·X − cosθ·Z + ty, z = Y + tz.
        let m = FrameMath.tieMatrix(plan: Transform2D(rotation: theta, translation: Vec2(2, 3)), verticalShiftM: 0.5)
        let (X, Y, Z) = (1.0, 2.0, 3.0)
        let p = FrameMath.apply(m, to: Vec3(X, Y, Z))
        assertClose(p.x, cos(theta) * X + sin(theta) * Z + 2)
        assertClose(p.y, sin(theta) * X - cos(theta) * Z + 3)
        assertClose(p.z, Y + 0.5)
        XCTAssertTrue(FrameMath.isRigid(m, level: true))
        // Same as v1's plan view: Transform2D applied to (X, -Z).
        let flat = Transform2D(rotation: theta, translation: Vec2(2, 3)).apply(WorldTransform.planPoint(x: X, z: Z))
        assertClose(p.x, flat.x); assertClose(p.y, flat.y)
    }

    func testInverse() throws {
        let m = FrameMath.tieMatrix(plan: Transform2D(rotation: -2.0, translation: Vec2(-4.5, 7)), verticalShiftM: -1.25)
        let back = try XCTUnwrap(FrameMath.planTransform(ofTie: m))
        assertClose(back.plan.rotation, -2.0)
        assertClose(back.plan.translation.x, -4.5); assertClose(back.plan.translation.y, 7)
        assertClose(back.verticalShiftM, -1.25)
        assertMatrix(FrameMath.tieMatrix(plan: back.plan, verticalShiftM: back.verticalShiftM), m)
    }

    func testRefusesTiltScaleAndMirror() {
        let m = FrameMath.tieMatrix(plan: Transform2D(rotation: theta, translation: Vec2(1, 1)), verticalShiftM: 0)
        var scaled = m
        for k in 0..<3 { scaled[k] *= 1.1 }
        XCTAssertFalse(FrameMath.isRigid(scaled))
        XCTAssertNil(FrameMath.planTransform(ofTie: scaled))
        // A turn about x (tilt): rigid but not level.
        let a = 10.0 * .pi / 180
        let tilt: [Double] = [1, 0, 0, 0, 0, cos(a), sin(a), 0, 0, -sin(a), cos(a), 0, 0, 0, 0, 1]
        XCTAssertTrue(FrameMath.isRigid(tilt))
        XCTAssertFalse(FrameMath.isRigid(tilt, level: true))
        XCTAssertNil(FrameMath.planTransform(ofTie: tilt))
        // A mirror (determinant -1).
        var mirror = FrameMath.identity
        mirror[0] = -1
        XCTAssertFalse(FrameMath.isRigid(mirror))
        // Bottom row must be 0 0 0 1; 16 numbers needed.
        var bottom = m
        bottom[3] = 0.5
        XCTAssertFalse(FrameMath.isRigid(bottom))
        XCTAssertFalse(FrameMath.isRigid([1, 0, 0]))
        // The identity is not level: its y axis stays y (ARKit up must become building z).
        XCTAssertFalse(FrameMath.isRigid(FrameMath.identity, level: true))
    }

    func testMultiplyThenApply() {
        let tie = FrameMath.tieMatrix(plan: Transform2D(rotation: 1.1, translation: Vec2(3, -2)), verticalShiftM: 0.4)
        let pose: [Double] = [0, 0, -1, 0, 0, 1, 0, 0, 1, 0, 0, 0, 0.5, 1.4, -2, 1]
        let both = FrameMath.multiply(tie, pose)
        let p = Vec3(0.1, 0.2, 0.3)
        let a = FrameMath.apply(both, to: p), b = FrameMath.apply(tie, to: FrameMath.apply(pose, to: p))
        assertClose(a.x, b.x); assertClose(a.y, b.y); assertClose(a.z, b.z)
        assertMatrix(FrameMath.multiply(FrameMath.identity, pose), pose)
    }

    func testPositionAndHeading() throws {
        // Frame = building turned 90°: session -Z is building +x... use a plain made-up tie.
        let tie = FrameTie(buildingID: "B-1", method: .twoPoint,
                           transformM: FrameMath.tieMatrix(plan: Transform2D(rotation: 0, translation: Vec2(1, 2)), verticalShiftM: 0.3),
                           verticalTied: true, residualIn: 0.5, referencePointCount: 2, viaFrameID: nil)
        // Camera at session (0.3048, 1.2, -0.6096), looking along session -Z (= building +y with θ = 0).
        let pose: [Double] = [1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0.3048, 1.2, -0.6096, 1]
        let (p, reasons) = FrameMath.position(tie: tie, pose: pose)
        XCTAssertEqual(p.buildingID, "B-1")
        assertClose(p.xFt, Units.storeFeet((0.3048 + 1) / 0.3048))
        assertClose(p.yFt, Units.storeFeet((0.6096 + 2) / 0.3048))
        assertClose(try XCTUnwrap(p.zFt), Units.storeFeet(1.5 / 0.3048))
        assertClose(try XCTUnwrap(p.headingDeg), 90)
        XCTAssertEqual(reasons, [:])
    }

    func testHeadingNullLookingStraightDownAndZNullWithoutHeightTie() {
        let tie = FrameTie(buildingID: "B-1", method: .twoPoint,
                           transformM: FrameMath.tieMatrix(plan: Transform2D(rotation: 0.3, translation: Vec2(0, 0)), verticalShiftM: 0),
                           verticalTied: false, residualIn: 1, referencePointCount: 2, viaFrameID: nil)
        // Pitched -90°: the camera's -z axis points down (session -Y).
        let down: [Double] = [1, 0, 0, 0, 0, 0, -1, 0, 0, 1, 0, 0, 1, 1.2, -1.5, 1]
        let (p, reasons) = FrameMath.position(tie: tie, pose: down)
        XCTAssertNil(p.headingDeg)
        XCTAssertNil(p.zFt)
        XCTAssertEqual(reasons["position.heading_deg"], "The iPad was pointing straight down")
        XCTAssertEqual(reasons["position.z_ft"], FrameMath.noHeightTieReason)
        // Looking up gives the "up" reason.
        let up: [Double] = [1, 0, 0, 0, 0, 0, 1, 0, 0, -1, 0, 0, 0, 0, 0, 1]
        XCTAssertEqual(FrameMath.position(tie: tie, pose: up).nullReasons["position.heading_deg"], FrameMath.lookingUpReason)
    }

    /// Every photo and note in the made-up v2 sample: same position and heading as the validator computed.
    func testMatchesValidatorOnSample() throws {
        let frames = try loadJSON(ScanFramesFile.self, v2Sample.appendingPathComponent("scan_frames.json"))
        let ties = Dictionary(uniqueKeysWithValues: frames.frames.map { ($0.id, $0.toBuilding) })
        var checked = 0
        var records: [(String, V2Position?, [String: String])] = []
        for dir in ["photos", "notes"] {
            for name in try FileManager.default.contentsOfDirectory(atPath: v2Sample.appendingPathComponent(dir).path).sorted()
            where name.hasSuffix(".json") {
                let url = v2Sample.appendingPathComponent("\(dir)/\(name)")
                if dir == "photos" {
                    let p = try loadJSON(PhotoMeta.self, url); records.append((p.id, p.v2Position, p.nullReasons))
                } else {
                    let n = try loadJSON(NoteMeta.self, url); records.append((n.id, n.v2Position, n.nullReasons))
                }
            }
        }
        for (id, v2, reasons) in records {
            let v = try XCTUnwrap(v2, "\(id) has scan_pose/position in the v2 sample")
            guard let pose = v.scanPose, let stored = v.position, let tieOpt = ties[pose.frameID], let tie = tieOpt else { continue }
            let (p, r) = FrameMath.position(tie: tie, pose: pose.transformM)
            assertClose(p.xFt, stored.xFt, 0.011, id); assertClose(p.yFt, stored.yFt, 0.011, id)
            XCTAssertEqual(p.zFt == nil, stored.zFt == nil, id)
            if let a = p.zFt, let b = stored.zFt { assertClose(a, b, 0.011, id) }
            XCTAssertEqual(p.headingDeg == nil, stored.headingDeg == nil, id)
            if let a = p.headingDeg, let b = stored.headingDeg { assertClose(a, b, 0.11, id) }
            for (k, text) in r { XCTAssertEqual(reasons[k], text, "\(id) \(k)") }
            checked += 1
        }
        XCTAssertGreaterThanOrEqual(checked, 5)
    }
}
