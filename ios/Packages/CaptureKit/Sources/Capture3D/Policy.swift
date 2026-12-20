import CaptureModels
import Foundation

// Capture policy for video and mesh scans (docs/V2_ARCHITECTURE.md §6.2): pure decisions on a snapshot of the device's
// conditions. The iOS monitor (CaptureConditionsMonitor) only reports numbers; every decision is here, tested on Linux.
// ALL THRESHOLDS ARE INITIAL PICKS, NEEDS DEVICE TEST.

/// What the device reports, every 5 s and on every change.
public struct CaptureConditions: Equatable, Sendable {
    public var freeBytes: Int64
    public var thermal: ThermalLevel
    /// 0...1; nil = unknown (battery rules then never fire).
    public var batteryLevel: Double?
    public var charging: Bool
    public var appActive: Bool
    public var sessionInterrupted: Bool
    /// Time and bytes of the current video segment (0 for a mesh scan).
    public var segmentElapsedS: Double
    public var segmentBytes: Int64

    public init(freeBytes: Int64, thermal: ThermalLevel = .nominal, batteryLevel: Double? = nil, charging: Bool = false,
                appActive: Bool = true, sessionInterrupted: Bool = false, segmentElapsedS: Double = 0,
                segmentBytes: Int64 = 0) {
        self.freeBytes = freeBytes; self.thermal = thermal; self.batteryLevel = batteryLevel; self.charging = charging
        self.appActive = appActive; self.sessionInterrupted = sessionInterrupted
        self.segmentElapsedS = segmentElapsedS; self.segmentBytes = segmentBytes
    }

    /// Battery level when it counts: unplugged and known.
    var unpluggedBattery: Double? { charging ? nil : batteryLevel }
}

/// Defaults are for the highest bit rate the recorder writes (4K, 40 Mbit/s = 5 MB/s, 300 MB per minute), so a policy
/// built without its format is never optimistic. `forFormat` sets the recorder's real bit rate for the chosen format
/// (docs/V2_ARCHITECTURE.md §6.2). Initial picks, NEEDS DEVICE TEST (the real bit rate on site is unknown).
public struct VideoPolicyThresholds: Equatable, Sendable {
    /// Never start with less than this (whatever the bit rate).
    public static let startFloorBytes: Int64 = 2_500_000_000
    /// Stop line + 5 minutes at 40 Mbit/s (1.5 GB) = 3.0 GB.
    public var startMinFreeBytes: Int64 = 3_000_000_000
    public var stopBelowFreeBytes: Int64 = 1_500_000_000
    public var warnMinutesLeft: Double = 5
    public var assumedBitrateBps: Double = 40_000_000
    public var segmentMaxS: Double = 600
    public var segmentMaxBytes: Int64 = 2_147_483_648
    public var batteryWarn = 0.20
    public var batteryNoStart = 0.10
    public var batteryStop = 0.05
    public init() {}

    /// For the format the recorder really writes: its bit rate (`VideoFormatChooser.bitrateBps`), and a start line
    /// that leaves at least `warnMinutesLeft` of recording above the stop line (never below `startFloorBytes`), so the
    /// engineer is not warned the moment recording starts. 1920 x 1440 (16 Mbit/s): 2.5 GB; 4K (40 Mbit/s): 3.0 GB.
    public static func forFormat(_ o: VideoFormatOption) -> VideoPolicyThresholds {
        var t = VideoPolicyThresholds()
        t.assumedBitrateBps = Double(VideoFormatChooser.bitrateBps(for: o))
        let warnBytes = Int64((t.warnMinutesLeft * 60 * t.assumedBitrateBps / 8).rounded(.up))
        t.startMinFreeBytes = max(startFloorBytes, t.stopBelowFreeBytes + warnBytes)
        return t
    }
}

public struct MeshPolicyThresholds: Equatable, Sendable {
    public var startMinFreeBytes: Int64 = 1_500_000_000
    public var stopBelowFreeBytes: Int64 = 1_200_000_000
    public var batteryWarn = 0.20
    public var batteryNoStart = 0.10
    public var batteryStop = 0.05
    public init() {}
}

public enum CaptureWarning: Equatable, Sendable {
    /// "iPad is getting hot" (thermal serious).
    case hot
    case batteryLow(percent: Int)
    /// Video only: under the warning minutes of recording left.
    case spaceLow(minutesLeft: Int)
}

public enum PolicyAction: Equatable, Sendable {
    case carryOn
    case warn([CaptureWarning])
    /// Stop and save this file with this end reason; show the code's message when there is one.
    case finish(CaptureEndReason, ErrorCode?)
    /// Segment limit: close this file and start the next segment at once (`segment_limit`, `continues_video_id`).
    case finishAndContinue
}

/// Rules shared by video and mesh.
enum PolicyRules {
    static func canStart(_ c: CaptureConditions, minFree: Int64, batteryNoStart: Double) -> ErrorCode? {
        if c.freeBytes < minFree { return .storageLow }
        if c.thermal >= .serious { return .captureTooHot }
        if let b = c.unpluggedBattery, b < batteryNoStart { return .captureBatteryStop }
        return nil
    }

    /// The "stop and save now" rules, most urgent first; nil = keep recording.
    static func mustFinish(_ c: CaptureConditions, stopBelow: Int64, batteryStop: Double) -> PolicyAction? {
        if c.thermal == .critical { return .finish(.thermal, .captureTooHot) }
        if c.freeBytes < stopBelow { return .finish(.storageLow, .captureSpaceStop) }
        if let b = c.unpluggedBattery, b < batteryStop { return .finish(.batteryLow, .captureBatteryStop) }
        if !c.appActive { return .finish(.appBackgrounded, nil) }
        if c.sessionInterrupted { return .finish(.interrupted, .captureInterrupted) }
        return nil
    }

    static func warnings(_ c: CaptureConditions, batteryWarn: Double) -> [CaptureWarning] {
        var w: [CaptureWarning] = []
        if c.thermal == .serious { w.append(.hot) }
        if let b = c.unpluggedBattery, b < batteryWarn { w.append(.batteryLow(percent: Int((b * 100).rounded()))) }
        return w
    }
}

public struct VideoPolicy: Sendable {
    public let thresholds: VideoPolicyThresholds
    public init(thresholds: VideoPolicyThresholds = .init()) { self.thresholds = thresholds }
    /// The policy for the format the recorder writes (its real bit rate; review C).
    public init(format: VideoFormatOption) { self.thresholds = .forFormat(format) }

    /// nil = OK to start; else STORAGE_LOW / CAPTURE_TOO_HOT / CAPTURE_BATTERY_STOP.
    public func canStart(_ c: CaptureConditions) -> ErrorCode? {
        PolicyRules.canStart(c, minFree: thresholds.startMinFreeBytes, batteryNoStart: thresholds.batteryNoStart)
    }

    public func evaluate(_ c: CaptureConditions) -> PolicyAction {
        if let stop = PolicyRules.mustFinish(c, stopBelow: thresholds.stopBelowFreeBytes,
                                             batteryStop: thresholds.batteryStop) { return stop }
        if c.segmentElapsedS >= thresholds.segmentMaxS || c.segmentBytes >= thresholds.segmentMaxBytes {
            return .finishAndContinue
        }
        var w = PolicyRules.warnings(c, batteryWarn: thresholds.batteryWarn)
        let left = minutesLeft(freeBytes: c.freeBytes)
        if left < thresholds.warnMinutesLeft { w.append(.spaceLow(minutesLeft: Int(left.rounded(.down)))) }
        return w.isEmpty ? .carryOn : .warn(w)
    }

    /// Minutes of video left before the stop line at the assumed bit rate: (free - stop line) / bit rate.
    public func minutesLeft(freeBytes: Int64) -> Double {
        let spare = Double(max(0, freeBytes - thresholds.stopBelowFreeBytes))
        guard thresholds.assumedBitrateBps > 0 else { return 0 }
        return spare * 8 / thresholds.assumedBitrateBps / 60
    }
}

public struct MeshPolicy: Sendable {
    public let thresholds: MeshPolicyThresholds
    public init(thresholds: MeshPolicyThresholds = .init()) { self.thresholds = thresholds }

    public func canStart(_ c: CaptureConditions) -> ErrorCode? {
        PolicyRules.canStart(c, minFree: thresholds.startMinFreeBytes, batteryNoStart: thresholds.batteryNoStart)
    }

    /// Never `finishAndContinue` (a mesh scan has no segments).
    public func evaluate(_ c: CaptureConditions) -> PolicyAction {
        if let stop = PolicyRules.mustFinish(c, stopBelow: thresholds.stopBelowFreeBytes,
                                             batteryStop: thresholds.batteryStop) { return stop }
        let w = PolicyRules.warnings(c, batteryWarn: thresholds.batteryWarn)
        return w.isEmpty ? .carryOn : .warn(w)
    }
}
