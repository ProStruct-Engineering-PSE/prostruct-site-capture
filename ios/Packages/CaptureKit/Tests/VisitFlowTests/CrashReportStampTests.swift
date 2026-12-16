import CaptureModels
import Foundation
import XCTest
@testable import VisitFlow

final class CrashReportStampTests: XCTestCase {
    func testRecordsTheNewestCrashAndSurvivesRelaunch() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("crash-\(UUID().uuidString)/last.txt")
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        XCTAssertNil(CrashReportStamp(url: url).lastAt)
        let t1 = Timestamps.date("2026-12-18T17:00:00Z")!, t0 = Timestamps.date("2026-12-18T16:00:00Z")!
        CrashReportStamp(url: url).record(t1)
        CrashReportStamp(url: url).record(t0)
        XCTAssertEqual(CrashReportStamp(url: url).lastAt, "2026-12-18T17:00:00Z", "an older report never replaces a newer one")
        try Data("not a date".utf8).write(to: url)
        XCTAssertNil(CrashReportStamp(url: url).lastAt)
    }
}
