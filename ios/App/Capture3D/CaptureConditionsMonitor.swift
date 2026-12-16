#if os(iOS)
import Capture3D
import CaptureCore
import CaptureModels
import FloorPlan
import Foundation
import UIKit

// V-B5 (Agent B): the device readings the capture policy needs (docs/V2_ARCHITECTURE.md §6.2). NEEDS DEVICE TEST:
// thermal notifications, battery level/state, free space, app going to the background, AR interruptions. Only compiled
// on the macOS CI runner.
//
// This class only reads the device. `VideoPolicy` / `MeshPolicy` (CaptureKit, tested on Linux) decide what to do with
// the snapshot. A snapshot is taken every 5 s and on every change the device reports; `onChange` gets each one.

@MainActor
final class CaptureConditionsMonitor: ObservableObject {
    static let intervalS: TimeInterval = 5

    @Published private(set) var conditions: CaptureConditions
    /// The hottest the iPad got since `start()` (for `thermal_state_max`).
    @Published private(set) var thermalMax: ThermalLevel = .nominal
    var onChange: ((CaptureConditions) -> Void)?

    private let freeSpace: FreeSpaceSource
    private var timer: Timer?
    private var observers: [NSObjectProtocol] = []
    private var warnedBatteryLow = false
    private var sessionInterrupted = false
    private var segmentElapsedS: Double = 0
    private var segmentBytes: Int64 = 0
    private var appActive = true

    init(freeSpace: FreeSpaceSource = DeviceFreeSpace()) {
        self.freeSpace = freeSpace
        conditions = CaptureConditions(freeBytes: 0, thermal: .nominal, batteryLevel: nil, charging: false,
                                       appActive: true, sessionInterrupted: false, segmentElapsedS: 0, segmentBytes: 0)
    }

    func start() {
        guard timer == nil else { return }
        UIDevice.current.isBatteryMonitoringEnabled = true
        appActive = UIApplication.shared.applicationState != .background
        thermalMax = Self.level(ProcessInfo.processInfo.thermalState)
        let center = NotificationCenter.default
        let names: [Notification.Name] = [
            ProcessInfo.thermalStateDidChangeNotification,
            UIDevice.batteryLevelDidChangeNotification,
            UIDevice.batteryStateDidChangeNotification,
        ]
        for name in names {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refresh() }
            })
        }
        observers.append(center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil,
                                            queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.setAppActive(false) }
        })
        observers.append(center.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil,
                                            queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.setAppActive(true) }
        })
        timer = Timer.scheduledTimer(withTimeInterval: Self.intervalS, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        refresh()
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        observers.forEach { NotificationCenter.default.removeObserver($0) }
        observers = []
    }

    /// The AR session was interrupted (true) or came back (false).
    func setSessionInterrupted(_ value: Bool) {
        guard value != sessionInterrupted else { return }
        sessionInterrupted = value
        refresh()
    }

    /// The video segment being written: seconds and bytes so far (0 when not recording).
    func setSegment(elapsedS: Double, bytes: Int64) {
        segmentElapsedS = elapsedS
        segmentBytes = bytes
    }

    func setAppActive(_ value: Bool) {
        guard value != appActive else { return }
        appActive = value
        refresh()
    }

    /// Take a new snapshot now and pass it on.
    func refresh() {
        let device = UIDevice.current
        let level = device.batteryLevel
        let battery: Double? = level < 0 ? nil : Double(level)
        let charging = device.batteryState == .charging || device.batteryState == .full
        let thermal = Self.level(ProcessInfo.processInfo.thermalState)
        let free = (try? freeSpace.availableBytes()) ?? conditions.freeBytes
        let next = CaptureConditions(freeBytes: free, thermal: thermal, batteryLevel: battery, charging: charging,
                                     appActive: appActive, sessionInterrupted: sessionInterrupted,
                                     segmentElapsedS: segmentElapsedS, segmentBytes: segmentBytes)
        if next.thermal != conditions.thermal {
            CaptureEvents.record(.captureThermalChanged, ["thermal_state": thermal.rawValue])
        }
        if thermal > thermalMax { thermalMax = thermal }
        if let battery, !charging, battery < 0.20 {
            if !warnedBatteryLow {
                warnedBatteryLow = true
                CaptureEvents.record(.captureBatteryLow, ["battery_percent": CaptureText.batteryForLog(battery)])
            }
        } else {
            warnedBatteryLow = false
        }
        conditions = next
        onChange?(next)
    }

    /// Start the hottest-so-far reading again (a new capture).
    func resetThermalMax() { thermalMax = conditions.thermal }

    static func level(_ s: ProcessInfo.ThermalState) -> ThermalLevel {
        switch s {
        case .nominal: return .nominal
        case .fair: return .fair
        case .serious: return .serious
        case .critical: return .critical
        @unknown default: return .serious
        }
    }
}
#endif
