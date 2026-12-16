import CaptureModels
import Foundation
import XCTest
@testable import Capture3D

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
