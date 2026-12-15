import CaptureModels
import Foundation
import XCTest
@testable import VisitFlow

final class SettingsTests: XCTestCase {
    final class Diag: DiagnosticsSource {
        var bufferedLogLines = 12
        var droppedLogLines = 0
        var lastCrashReportAt: String? = nil
    }

    func testSettingsRowsAndStandins() {
        let s = SettingsInfo(appVersion: "0.1.0", appBuild: "1", signedIn: signedInTest, isDebugBuild: true,
                             diagnostics: Diag())
        XCTAssertEqual(s.rows.map(\.label), ["App version", "Engineer", "Signed in", "Server",
                                             "Log lines waiting to send", "Last crash report"])
        XCTAssertTrue(s.standins.contains { $0.name == "demo_server" })
        XCTAssertTrue(s.standins.contains { $0.name == "hub_auth" })
        let release = SettingsInfo(appVersion: "0.1.0", appBuild: "1", signedIn: signedInTest, isDebugBuild: false,
                                   diagnostics: nil)
        XCTAssertFalse(release.rows.contains { $0.label == "Server" }, "server URL only in Debug builds")
        XCTAssertEqual(StandInBannerText.text(s.standins, demoServer: true)?.hasPrefix("STAND-IN: demo server"), true)
        XCTAssertNil(StandInBannerText.text([], demoServer: false))
    }
}
