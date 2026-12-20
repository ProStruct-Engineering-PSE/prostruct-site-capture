import CaptureModels
import Foundation
import XCTest
@testable import Capture3D

let GB: Int64 = 1_000_000_000

/// One test per row of docs/V2_ARCHITECTURE.md §6.2 (video column).
final class VideoPolicyTests: XCTestCase {
    /// The usual format on an iPad without 4K tracking: 1920 x 1440 at 16 Mbit/s.
    let p = VideoPolicy(format: VideoFormatOption(widthPx: 1920, heightPx: 1440, fps: 30))
    func c(free: Int64 = 20 * GB, thermal: ThermalLevel = .nominal, battery: Double? = 0.8, charging: Bool = false,
           active: Bool = true, interrupted: Bool = false, elapsed: Double = 0, bytes: Int64 = 0) -> CaptureConditions {
        CaptureConditions(freeBytes: free, thermal: thermal, batteryLevel: battery, charging: charging, appActive: active,
                          sessionInterrupted: interrupted, segmentElapsedS: elapsed, segmentBytes: bytes)
    }

    func testStart() {
        XCTAssertNil(p.canStart(c()))
        XCTAssertNil(p.canStart(c(free: 2_500_000_000)))
        XCTAssertEqual(p.canStart(c(free: 2_499_999_999)), .storageLow)
        XCTAssertNil(p.canStart(c(thermal: .fair)))
        XCTAssertEqual(p.canStart(c(thermal: .serious)), .captureTooHot)
        XCTAssertEqual(p.canStart(c(thermal: .critical)), .captureTooHot)
        XCTAssertEqual(p.canStart(c(battery: 0.09)), .captureBatteryStop)
        XCTAssertNil(p.canStart(c(battery: 0.09, charging: true)), "plugged in: battery rules do not apply")
        XCTAssertNil(p.canStart(c(battery: nil)), "unknown battery level never blocks")
        XCTAssertNil(p.canStart(c(battery: 0.10)))
    }

    func testCarryOnAndWarnings() {
        XCTAssertEqual(p.evaluate(c()), .carryOn)
        XCTAssertEqual(p.evaluate(c(thermal: .fair)), .carryOn)
        XCTAssertEqual(p.evaluate(c(thermal: .serious)), .warn([.hot]))
        XCTAssertEqual(p.evaluate(c(battery: 0.19)), .warn([.batteryLow(percent: 19)]))
        XCTAssertEqual(p.evaluate(c(battery: 0.19, charging: true)), .carryOn)
        // 2 GB free: (2 - 1.5) GB at 16 Mbit/s = 250 s ≈ 4.2 min < 5 → warn.
        XCTAssertEqual(p.evaluate(c(free: 2 * GB)), .warn([.spaceLow(minutesLeft: 4)]))
        XCTAssertEqual(p.evaluate(c(free: 2 * GB, thermal: .serious, battery: 0.15)),
                       .warn([.hot, .batteryLow(percent: 15), .spaceLow(minutesLeft: 4)]))
    }

    func testStops() {
        XCTAssertEqual(p.evaluate(c(thermal: .critical)), .finish(.thermal, .captureTooHot))
        XCTAssertEqual(p.evaluate(c(free: 1_499_999_999)), .finish(.storageLow, .captureSpaceStop))
        XCTAssertEqual(p.evaluate(c(free: 1_500_000_000)), .warn([.spaceLow(minutesLeft: 0)]))
        XCTAssertEqual(p.evaluate(c(battery: 0.04)), .finish(.batteryLow, .captureBatteryStop))
        XCTAssertEqual(p.evaluate(c(battery: 0.04, charging: true)), .carryOn)
        // Critical heat wins over everything else.
        XCTAssertEqual(p.evaluate(c(free: GB, thermal: .critical, battery: 0.01, active: false)), .finish(.thermal, .captureTooHot))
    }

    func testInterruptionAndBackground() {
        XCTAssertEqual(p.evaluate(c(interrupted: true)), .finish(.interrupted, .captureInterrupted))
        XCTAssertEqual(p.evaluate(c(active: false)), .finish(.appBackgrounded, nil))
        XCTAssertEqual(p.evaluate(c(active: false, interrupted: true)), .finish(.appBackgrounded, nil))
    }

    func testSegmentLimit() {
        XCTAssertEqual(p.evaluate(c(elapsed: 599.9)), .carryOn)
        XCTAssertEqual(p.evaluate(c(elapsed: 600)), .finishAndContinue)
        XCTAssertEqual(p.evaluate(c(bytes: 2_147_483_648)), .finishAndContinue)
        XCTAssertEqual(p.evaluate(c(bytes: 2_147_483_647)), .carryOn)
        // A stop beats the segment limit.
        XCTAssertEqual(p.evaluate(c(interrupted: true, elapsed: 700)), .finish(.interrupted, .captureInterrupted))
    }

    func testMinutesLeft() {
        assertClose(p.minutesLeft(freeBytes: 1_500_000_000), 0)
        assertClose(p.minutesLeft(freeBytes: GB), 0, 1e-12)
        // 1 GB above the stop line at 16 Mbit/s: 1e9 * 8 / 16e6 = 500 s.
        assertClose(p.minutesLeft(freeBytes: 2_500_000_000), 500.0 / 60)
        var t = VideoPolicyThresholds()
        t.assumedBitrateBps = 40_000_000
        assertClose(VideoPolicy(thresholds: t).minutesLeft(freeBytes: 2_500_000_000), 200.0 / 60)
    }

    /// Review C: 4K is written at 40 Mbit/s, so minutes left and the start line follow that bit rate.
    func testFourKUsesItsBitRate() {
        let fourK = VideoPolicy(format: VideoFormatOption(widthPx: 3840, heightPx: 2160, fps: 30))
        XCTAssertEqual(fourK.thresholds.assumedBitrateBps, 40_000_000)
        // 1 GB above the stop line at 40 Mbit/s = 200 s.
        assertClose(fourK.minutesLeft(freeBytes: 2_500_000_000), 200.0 / 60)
        // Start needs the stop line + 5 minutes at 40 Mbit/s (1.5 GB) = 3.0 GB, so no space warning right at the start.
        XCTAssertEqual(fourK.canStart(c(free: 2_999_999_999)), .storageLow)
        XCTAssertNil(fourK.canStart(c(free: 3 * GB)))
        XCTAssertEqual(fourK.evaluate(c(free: 3 * GB)), .carryOn)
        XCTAssertEqual(fourK.evaluate(c(free: 2_900_000_000)), .warn([.spaceLow(minutesLeft: 4)]))
        // 1920 x 1440: the 2.5 GB floor (1.5 GB + 5 min at 16 Mbit/s = 2.1 GB is below it).
        XCTAssertEqual(p.thresholds.startMinFreeBytes, 2_500_000_000)
        // Without a format the policy assumes the highest bit rate (never optimistic).
        XCTAssertEqual(VideoPolicy().thresholds, fourK.thresholds)
    }
}
