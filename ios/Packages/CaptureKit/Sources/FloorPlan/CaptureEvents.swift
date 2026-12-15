import CaptureModels
import Foundation

/// Where capture code sends log events. Only fixed `LogEvent` names; fields carry IDs and numbers, never names,
/// addresses, GPS or transcripts (contracts/log-events.json, docs/OBSERVABILITY.md).
///
/// FloorPlan cannot see CaptureCore's app log, so the app plugs its logger in here (`CaptureEvents.sink = ...`).
/// Until a logger is plugged in, events go nowhere. Requested: a shared logging protocol in CaptureModels.
public protocol CaptureEventSink: AnyObject, Sendable {
    func record(_ event: LogEvent, fields: [String: String])
}

public enum CaptureEvents {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var _sink: CaptureEventSink?

    /// The app's logger. Set once at launch.
    public static var sink: CaptureEventSink? {
        get { lock.lock(); defer { lock.unlock() }; return _sink }
        set { lock.lock(); _sink = newValue; lock.unlock() }
    }

    /// Fields that must never be sent, whatever the caller passes (LogPolicy.neverLogFields).
    public static func record(_ event: LogEvent, _ fields: [String: String] = [:], to sink: CaptureEventSink? = nil) {
        let clean = fields.filter { !LogPolicy.neverLogFields.contains($0.key) }
        (sink ?? self.sink)?.record(event, fields: clean)
    }
}

/// Collects events in memory. For tests and previews.
public final class MemoryEventSink: CaptureEventSink, @unchecked Sendable {
    private let lock = NSLock()
    private var _events: [(LogEvent, [String: String])] = []
    public init() {}
    public func record(_ event: LogEvent, fields: [String: String]) {
        lock.lock(); _events.append((event, fields)); lock.unlock()
    }
    public var events: [(event: LogEvent, fields: [String: String])] {
        lock.lock(); defer { lock.unlock() }; return _events.map { (event: $0.0, fields: $0.1) }
    }
}
