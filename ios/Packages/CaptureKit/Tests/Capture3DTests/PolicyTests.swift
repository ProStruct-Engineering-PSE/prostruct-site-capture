import CaptureModels
import Foundation
import XCTest
@testable import Capture3D

let GB: Int64 = 1_000_000_000

/// One test per row of docs/V2_ARCHITECTURE.md §6.2 (video column).
final class VideoPolicyTests: XCTestCase {
    let p = VideoPolicy()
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
}

final class MeshPolicyTests: XCTestCase {
    let p = MeshPolicy()
    func c(free: Int64 = 20 * GB, thermal: ThermalLevel = .nominal, battery: Double? = 0.8, charging: Bool = false,
           active: Bool = true, interrupted: Bool = false) -> CaptureConditions {
        CaptureConditions(freeBytes: free, thermal: thermal, batteryLevel: battery, charging: charging, appActive: active,
                          sessionInterrupted: interrupted, segmentElapsedS: 5000, segmentBytes: 5 * GB)
    }

    func testStart() {
        XCTAssertNil(p.canStart(c(free: 1_500_000_000)))
        XCTAssertEqual(p.canStart(c(free: 1_499_999_999)), .storageLow)
        XCTAssertEqual(p.canStart(c(thermal: .serious)), .captureTooHot)
        XCTAssertEqual(p.canStart(c(battery: 0.099)), .captureBatteryStop)
        XCTAssertNil(p.canStart(c(battery: 0.099, charging: true)))
    }

    func testStopsAndWarnings() {
        XCTAssertEqual(p.evaluate(c()), .carryOn, "no segments: elapsed time and bytes never stop a mesh scan")
        XCTAssertEqual(p.evaluate(c(free: 1_300_000_000)), .carryOn)
        XCTAssertEqual(p.evaluate(c(free: 1_199_999_999)), .finish(.storageLow, .captureSpaceStop))
        XCTAssertEqual(p.evaluate(c(thermal: .serious)), .warn([.hot]))
        XCTAssertEqual(p.evaluate(c(thermal: .critical)), .finish(.thermal, .captureTooHot))
        XCTAssertEqual(p.evaluate(c(battery: 0.18)), .warn([.batteryLow(percent: 18)]))
        XCTAssertEqual(p.evaluate(c(battery: 0.049)), .finish(.batteryLow, .captureBatteryStop))
        XCTAssertEqual(p.evaluate(c(interrupted: true)), .finish(.interrupted, .captureInterrupted))
        XCTAssertEqual(p.evaluate(c(active: false)), .finish(.appBackgrounded, nil))
    }
}

final class VideoFormatChooserTests: XCTestCase {
    let fourK = VideoFormatOption(widthPx: 3840, heightPx: 2160, fps: 30)
    let big = VideoFormatOption(widthPx: 1920, heightPx: 1440, fps: 30)
    let wide60 = VideoFormatOption(widthPx: 1920, heightPx: 1440, fps: 60)
    let small = VideoFormatOption(widthPx: 1280, heightPx: 720, fps: 30)

    func testPrefers4KAt30WhenOffered() {
        XCTAssertEqual(VideoFormatChooser.choose([big, small, fourK], recommended4K: fourK), fourK)
        // A "4K" recommendation at 60 fps only, or narrower than 3840, is not taken.
        XCTAssertEqual(VideoFormatChooser.choose([big, small], recommended4K: VideoFormatOption(widthPx: 3840, heightPx: 2160, fps: 60)), big)
        XCTAssertEqual(VideoFormatChooser.choose([big, small], recommended4K: VideoFormatOption(widthPx: 2560, heightPx: 1440, fps: 30)), big)
    }

    func testElseLargestAt30ElseLargest() {
        XCTAssertEqual(VideoFormatChooser.choose([small, wide60, big], recommended4K: nil), big)
        XCTAssertEqual(VideoFormatChooser.choose([VideoFormatOption(widthPx: 640, heightPx: 480, fps: 60), wide60],
                                                 recommended4K: nil), wide60)
        XCTAssertNil(VideoFormatChooser.choose([], recommended4K: nil))
        XCTAssertEqual(VideoFormatChooser.requested, VideoFormat(widthPx: 3840, heightPx: 2160, fps: 30))
    }

    func testDescribeNeverClaims4KBelow3840() {
        XCTAssertEqual(VideoFormatChooser.describe(big), "1920 x 1440, 30 fps")
        XCTAssertFalse(VideoFormatChooser.describe(VideoFormatOption(widthPx: 3839, heightPx: 2160, fps: 29.97)).contains("4K"))
        XCTAssertEqual(VideoFormatChooser.describe(VideoFormatOption(widthPx: 1920, heightPx: 1080, fps: 29.97)),
                       "1920 x 1080, 30.0 fps")
        XCTAssertTrue(VideoFormatChooser.describe(fourK).contains("4K"))
    }

    func testBitrate() {
        XCTAssertEqual(VideoFormatChooser.bitrateBps(for: big), 16_000_000)
        XCTAssertEqual(VideoFormatChooser.bitrateBps(for: small), 16_000_000)
        XCTAssertEqual(VideoFormatChooser.bitrateBps(for: fourK), 40_000_000)
    }
}
