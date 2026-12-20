import CaptureCore
import CaptureModels
import Foundation
import XCTest
@testable import Capture3D

final class PoseLogTests: XCTestCase {
    func row(_ i: Int, _ x: Double = 0) -> PoseRow {
        PoseRow(i: i, tS: Double(i) / 30, tracking: .normal, transformM: [1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, x, 0, 0, 1])
    }

    func lines(_ url: URL) throws -> [String] {
        String(decoding: try Data(contentsOf: url), as: UTF8.self).split(separator: "\n").map(String.init)
    }

    func testEncodeLine() throws {
        let normal = String(decoding: PoseLog.encodeLine(row(0)), as: UTF8.self)
        XCTAssertTrue(normal.hasSuffix("}\n"))
        XCTAssertFalse(normal.dropLast().contains("\n"))
        let o = try JSONSerialization.jsonObject(with: Data(normal.utf8)) as! [String: Any]
        XCTAssertEqual(Set(o.keys), ["i", "t_s", "tracking", "transform_m"])
        let lost = PoseRow(i: 8, tS: 0.2667, tracking: .notAvailable, transformM: nil, nullReason: "Tracking lost (camera covered)")
        let l = try JSONSerialization.jsonObject(with: PoseLog.encodeLine(lost)) as! [String: Any]
        XCTAssertEqual(Set(l.keys), ["i", "t_s", "tracking", "transform_m", "tracking_reason", "null_reason"])
        XCTAssertTrue(l["transform_m"] is NSNull)
        XCTAssertTrue(l["tracking_reason"] is NSNull)
        let limited = PoseRow(i: 5, tS: 0.1667, tracking: .limited, trackingReason: .excessiveMotion,
                              transformM: FrameMath.identity)
        let m = try JSONSerialization.jsonObject(with: PoseLog.encodeLine(limited)) as! [String: Any]
        XCTAssertEqual(m["tracking_reason"] as? String, "excessive_motion")
        XCTAssertNil(m["null_reason"])
        // Round trip.
        XCTAssertEqual(try JSONDecoder().decode(PoseRow.self, from: PoseLog.encodeLine(lost)), lost)
        XCTAssertEqual(try JSONDecoder().decode(PoseRow.self, from: PoseLog.encodeLine(limited)), limited)
    }

    func testWriterRefusesGapsAndTimeNotRisingAndFlushesEvery30Rows() throws {
        let url = tempDir().appendingPathComponent("video/VID-1.poses.jsonl")
        let w = try PoseLogWriter(url: url, fileSystem: RealFileSystem())
        XCTAssertThrowsError(try w.append(row(1))) { XCTAssertEqual($0 as? PoseLogError, .indexGap(expected: 0, got: 1)) }
        for i in 0..<29 { try w.append(row(i)) }
        XCTAssertEqual(try lines(url).count, 0, "not flushed before 30 rows")
        try w.append(row(29))
        XCTAssertEqual(try lines(url).count, 30)
        XCTAssertThrowsError(try w.append(PoseRow(i: 30, tS: 29.0 / 30, tracking: .normal, transformM: FrameMath.identity))) {
            XCTAssertEqual($0 as? PoseLogError, .timeNotRising(30))
        }
        XCTAssertThrowsError(try w.append(PoseRow(i: 30, tS: 2, tracking: .notAvailable, transformM: nil, nullReason: nil))) {
            XCTAssertEqual($0 as? PoseLogError, .badRow(30))
        }
        try w.append(PoseRow(i: 30, tS: 2, tracking: .notAvailable, transformM: nil, nullReason: "Tracking lost"))
        XCTAssertEqual(w.rowsWritten, 31)
        try w.close()
        XCTAssertEqual(try lines(url).count, 31)
        XCTAssertThrowsError(try w.append(row(31))) { XCTAssertEqual($0 as? PoseLogError, .closed) }
        let back = try PoseLog.read(url: url, fileSystem: RealFileSystem())
        XCTAssertFalse(back.tornTail)
        XCTAssertEqual(back.rows.count, 31)
        XCTAssertEqual(back.rows[3], row(3))
    }

    func testTornTail() throws {
        let url = tempDir().appendingPathComponent("video/VID-2.poses.jsonl")
        var data = Data()
        for i in 0..<3 { data.append(PoseLog.encodeLine(row(i))) }
        data.append(Data(#"{"i":3,"t_s":0.1,"tracki"#.utf8))
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url)
        let r = try PoseLog.read(url: url, fileSystem: RealFileSystem())
        XCTAssertEqual(r.rows.count, 3)
        XCTAssertTrue(r.tornTail)
        // Re-opening the writer cuts the torn line and carries on at i = 3.
        let w = try PoseLogWriter(url: url, fileSystem: RealFileSystem())
        XCTAssertEqual(w.rowsWritten, 3)
        try w.append(row(3))
        try w.close()
        let again = try PoseLog.read(url: url, fileSystem: RealFileSystem())
        XCTAssertFalse(again.tornTail)
        XCTAssertEqual(again.rows.map(\.i), [0, 1, 2, 3])
    }

    func testReconcile() {
        let rows = (0..<5).map { row($0) }
        XCTAssertEqual(PoseLog.reconcile(rows, frameCount: 3, fps: 30), Array(rows.prefix(3)))
        let more = PoseLog.reconcile(rows, frameCount: 8, fps: 30)
        XCTAssertEqual(more.count, 8)
        XCTAssertEqual(Array(more.prefix(5)), rows)
        for (k, r) in more.enumerated() { XCTAssertEqual(r.i, k) }
        for r in more.suffix(3) {
            XCTAssertEqual(r.tracking, .notAvailable)
            XCTAssertNil(r.transformM)
            XCTAssertEqual(r.nullReason, "Pose not saved before the app stopped")
        }
        for (a, b) in zip(more, more.dropFirst()) { XCTAssertGreaterThan(b.tS, a.tS) }
        assertClose(more[5].tS, 5.0 / 30, 0.0001)
        XCTAssertEqual(PoseLog.reconcile([], frameCount: 2, fps: 30).map(\.tS), [0, 0.0333])
        XCTAssertEqual(PoseLog.reconcile(rows, frameCount: 0, fps: 30), [])
    }

    func testToleranceMatchesValidator() throws {
        let counts = [0, 1, 2, 99, 100, 199, 200, 201, 250, 1000, 1001, 18_000]
        let py = try python("print(' '.join(str(max(2, -(-fc // 100))) for fc in \(counts)))")
        XCTAssertEqual(counts.map { String(PoseLog.countTolerance(frameCount: $0)) }.joined(separator: " "), py)
    }

    func testReplaceAtomically() throws {
        let dir = tempDir()
        let url = dir.appendingPathComponent("files/video/VID-3.poses.jsonl")
        try PoseLog.write(PoseLog.reconcile([row(0)], frameCount: 3, fps: 30), to: url, fileSystem: RealFileSystem())
        XCTAssertEqual(try PoseLog.read(url: url, fileSystem: RealFileSystem()).rows.count, 3)
    }
}
