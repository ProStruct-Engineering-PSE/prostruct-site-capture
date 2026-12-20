import CaptureModels
import Foundation

// Small shared pieces for the screen logic. VisitFlow depends only on CaptureModels types; other modules
// (CaptureCore, Checklist) are reached through the small protocols defined in this module, which the app wires up.

/// Where screen logic writes log events. The app wires this to CaptureCore's app log buffer (Agent A).
/// Fields must never hold addresses, GPS, emails, tokens or transcripts (CLAUDE.md rule 6).
public protocol FlowLog: AnyObject {
    func log(_ event: LogEvent, _ fields: [String: String])
}

/// Keeps log events in memory. For tests and previews.
public final class MemoryFlowLog: FlowLog {
    public private(set) var events: [(event: LogEvent, fields: [String: String])] = []
    public init() {}
    public func log(_ event: LogEvent, _ fields: [String: String]) {
        events.append((event, fields))
    }
    public var names: [LogEvent] { events.map(\.event) }
    /// Field names that should never be logged but were (tests assert this is empty). `code` is allowed: it is
    /// the error code in log context, never a sign-in code.
    public var forbiddenFieldsLogged: [String] {
        events.flatMap { $0.fields.keys }.filter { LogPolicy.neverLogFields.contains($0) && $0 != "code" }
    }
}

/// A log that drops everything.
public final class NoFlowLog: FlowLog {
    public init() {}
    public func log(_ event: LogEvent, _ fields: [String: String]) {}
}

/// Text rules shared by every "can't check + reason" box.
public enum ReasonText {
    /// Same minimum as the package schema (`null_reasons` values: at least 3 characters).
    public static let minimumLength = 3
    public static func isValid(_ s: String?) -> Bool {
        (s ?? "").trimmingCharacters(in: .whitespacesAndNewlines).count >= minimumLength
    }
    public static func clean(_ s: String) -> String { s.trimmingCharacters(in: .whitespacesAndNewlines) }
}

/// A problem a form or step shows to the engineer, next to the field it is about.
public struct FormProblem: Equatable, Sendable, CustomStringConvertible {
    /// JSON field name, or "" for the whole record.
    public var field: String
    public var message: String
    public init(field: String, message: String) { self.field = field; self.message = message }
    public var description: String { field.isEmpty ? message : "\(field): \(message)" }
}

/// Thrown by a form when it can't build a valid record yet.
public struct FormErrors: Error, Equatable, Sendable {
    public var problems: [FormProblem]
    public init(_ problems: [FormProblem]) { self.problems = problems }
    public var messages: [String] { problems.map(\.message) }
}

extension String {
    /// Trimmed, or nil when empty.
    var nonEmpty: String? {
        let t = trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? nil : t
    }
}

extension CaptureModels.Method {
    /// Plain-English label for pickers.
    public var label: String {
        switch self {
        case .measured: return "Measured (tape or by hand)"
        case .scan: return "From the LiDAR scan"
        case .seen: return "Seen, not measured"
        case .estimated: return "Estimated"
        }
    }
}

extension JobType {
    public var label: String {
        switch self {
        // Hub's exact wording (D-JT-1), so the engineer sees the same name as in Design Hub.
        case .adu: return "ADU"
        case .addition: return "Addition"
        case .remodel: return "Remodel"
        case .additionRemodel: return "Addition/Remodel"
        case .lbwr: return "Load-Bearing Wall Removal(LBWR)"
        case .deckPatioPorch: return "Deck/Patio/Porch"
        case .retainingWall: return "Retaining Wall"
        case .legalization: return "Legalization"
        case .garageConversion: return "Garage Conversion"
        }
    }
}

extension FloorID {
    public var label: String {
        switch self {
        case .basement: return "Basement"
        case .first: return "First floor"
        case .second: return "Second floor"
        case .third: return "Third floor"
        case .attic: return "Attic"
        }
    }
}
