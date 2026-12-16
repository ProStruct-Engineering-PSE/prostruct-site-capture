import CaptureModels
import Foundation
import XCTest
@testable import Capture3D

/// Independent review C (v2): failing tests for real problems in the capture policy.
final class ReviewCAttackTests3D: XCTestCase {
    /// The recorder writes 4K at `VideoFormatChooser.bitrateBps` = 40 Mbit/s, but the app builds `VideoPolicy()` with
    /// the default assumed 16 Mbit/s (VideoRecorderScreen.swift:251, :356), so "About N min of video left" and the
    /// 5-minute space warning are 2.5x too optimistic while recording 4K. With 2.5 GB free the screen says about 8 min
    /// when about 3.3 min are left before the 1.5 GB stop line.
    func testREVIEWC_minutesLeftMatchesTheBitRateTheRecorderUses() {
        let fourK = VideoFormatOption(widthPx: 3840, heightPx: 2160, fps: 30)
        let written = Double(VideoFormatChooser.bitrateBps(for: fourK))
        let shown = VideoPolicy().minutesLeft(freeBytes: 2_500_000_000)
        let real = Double(2_500_000_000 - 1_500_000_000) * 8 / written / 60
        XCTAssertEqual(shown, real, accuracy: 0.5, "shown \(shown) min, real \(real) min at \(written) bit/s")
    }
}
