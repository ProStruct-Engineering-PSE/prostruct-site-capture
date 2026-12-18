import Foundation

/// How a value was obtained (docs/PACKAGE_SCHEMA.md §3).
public enum Method: String, Codable, CaseIterable, Sendable {
    /// Tape or hand measurement.
    case measured
    /// LiDAR scan.
    case scan
    /// Looked at, not measured.
    case seen
    /// Estimated. Allowed, but never a silent guess: the engineer chooses it.
    case estimated
}

/// The evidence fields on every record that holds measured values.
public struct Evidence: Codable, Equatable, Sendable {
    @Nullable public var method: Method?
    /// Only fields whose method differs from `method`.
    public var methodByField: [String: Method]
    public var photos: [String]
    public var notes: [String]
    public var recordedBy: String
    /// ISO 8601 UTC.
    public var recordedAt: String
    /// For every value that is null: why. Never a guess.
    public var nullReasons: [String: String]
    @Nullable public var note: String?
    /// Only in a correction: the visit the value was carried from (who/when are kept as they were).
    public var carriedFromVisit: String?

    public init(method: Method?, methodByField: [String: Method] = [:], photos: [String] = [], notes: [String] = [],
                recordedBy: String, recordedAt: String, nullReasons: [String: String] = [:], note: String? = nil,
                carriedFromVisit: String? = nil) {
        self.method = method
        self.methodByField = methodByField
        self.photos = photos
        self.notes = notes
        self.recordedBy = recordedBy
        self.recordedAt = recordedAt
        self.nullReasons = nullReasons
        self.note = note
        self.carriedFromVisit = carriedFromVisit
    }

    enum CodingKeys: String, CodingKey {
        case method, photos, notes, note
        case methodByField = "method_by_field", recordedBy = "recorded_by", recordedAt = "recorded_at"
        case nullReasons = "null_reasons", carriedFromVisit = "carried_from_visit"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        _method = try c.decode(Nullable<Method>.self, forKey: .method)
        methodByField = try c.decodeIfPresent([String: Method].self, forKey: .methodByField) ?? [:]
        photos = try c.decodeIfPresent([String].self, forKey: .photos) ?? []
        notes = try c.decodeIfPresent([String].self, forKey: .notes) ?? []
        recordedBy = try c.decode(String.self, forKey: .recordedBy)
        recordedAt = try c.decode(String.self, forKey: .recordedAt)
        nullReasons = try c.decodeIfPresent([String: String].self, forKey: .nullReasons) ?? [:]
        _note = try c.decode(Nullable<String>.self, forKey: .note)
        carriedFromVisit = try c.decodeIfPresent(String.self, forKey: .carriedFromVisit)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(_method, forKey: .method)
        try c.encode(methodByField, forKey: .methodByField)
        try c.encode(photos, forKey: .photos)
        try c.encode(notes, forKey: .notes)
        try c.encode(recordedBy, forKey: .recordedBy)
        try c.encode(recordedAt, forKey: .recordedAt)
        try c.encode(nullReasons, forKey: .nullReasons)
        try c.encode(_note, forKey: .note)
        // Written only in corrections, as in the samples.
        if let v = carriedFromVisit { try c.encode(v, forKey: .carriedFromVisit) }
    }
}

/// A null reason the package accepts: at least 3 characters after trimming (schema `minLength: 3`). Used by every
/// check on the iPad so nothing seals that the validator would reject.
public enum NullReason {
    public static let minLength = 3
    public static func isValid(_ r: String?) -> Bool {
        (r ?? "").trimmingCharacters(in: .whitespacesAndNewlines).count >= minLength
    }
}

/// The values part of a record. `valueFields` are the JSON names that need a null reason when null
/// (the same fields marked `x-value` in contracts/package-schema/v0.1).
public protocol RecordValues: Codable, Equatable, Sendable {
    static var valueFields: [String] { get }
    /// The value fields added after format 0.1 first shipped (round 3): optional in the schema, so they may be
    /// left out of a record altogether. Present and null still needs a reason. A subset of `valueFields`.
    static var optionalValueFields: [String] { get }
    /// Links to another element (not values) that may be null, and then need a reason like a value does: the wall a
    /// distance was taped from, when the visit has no room scan (`x-null-reason` in the schema). A link never counts
    /// as "has a value", so it never asks for a method.
    static var reasonedLinkFields: [String] { get }
}

extension RecordValues {
    public static var optionalValueFields: [String] { [] }
    public static var reasonedLinkFields: [String] { [] }
}

/// A package record: an ID, its values and its evidence, written as ONE flat JSON object.
public struct Record<V: RecordValues>: Codable, Equatable, Sendable {
    public var id: String
    public var values: V
    public var evidence: Evidence

    public init(id: String, values: V, evidence: Evidence) {
        self.id = id
        self.values = values
        self.evidence = evidence
    }

    enum IDKey: String, CodingKey { case id }

    public init(from decoder: Decoder) throws {
        id = try decoder.container(keyedBy: IDKey.self).decode(String.self, forKey: .id)
        values = try V(from: decoder)
        evidence = try Evidence(from: decoder)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: IDKey.self)
        try c.encode(id, forKey: .id)
        // An optional field with a reason is "null with a reason": written as an explicit null. The values are
        // written after, so a field that does have a value keeps it (the checks then report the stray reason).
        if !V.optionalValueFields.isEmpty {
            var extra = encoder.container(keyedBy: FieldKey.self)
            for f in V.optionalValueFields where evidence.nullReasons[f] != nil { try extra.encodeNil(forKey: FieldKey(f)) }
        }
        try values.encode(to: encoder)
        try evidence.encode(to: encoder)
    }

    /// Value fields that are null, by JSON name. An optional field (`optionalValueFields`) counts only when the
    /// record gives a reason for it; without one it is simply not recorded and is left out of the package.
    public func nullValueFields() -> [String] {
        guard case .object(let o)? = try? PackageJSON.tree(values) else { return [] }
        let optional = Set(V.optionalValueFields)
        return V.valueFields.filter { f in
            guard o[f]?.isNull ?? true else { return false }
            return !optional.contains(f) || evidence.nullReasons[f] != nil
        } + V.reasonedLinkFields.filter { o[$0]?.isNull ?? true }
    }

    /// True when at least one value field holds a value.
    public func hasAnyValue() -> Bool {
        guard case .object(let o)? = try? PackageJSON.tree(values) else { return false }
        return V.valueFields.contains { !(o[$0]?.isNull ?? true) }
    }

    /// Rule problems in this record (same rules as the validator). Empty = fine.
    public func evidenceProblems() -> [String] {
        var out: [String] = []
        let nulls = Set(nullValueFields())
        for f in nulls.sorted() where !NullReason.isValid(evidence.nullReasons[f]) {
            out.append(evidence.nullReasons[f] == nil ? "\(id): '\(f)' is null without a reason"
                                                      : "\(id): the reason for '\(f)' is too short (at least 3 characters)")
        }
        for f in evidence.nullReasons.keys.sorted() where !nulls.contains(f) {
            out.append("\(id): reason given for '\(f)', which has a value or is not a value field")
        }
        if hasAnyValue() && evidence.method == nil { out.append("\(id): has values but no method") }
        for (f, m) in evidence.methodByField.sorted(by: { $0.key < $1.key }) {
            if m == evidence.method { out.append("\(id): method_by_field '\(f)' repeats the main method") }
            if nulls.contains(f) { out.append("\(id): method_by_field '\(f)' given for a null value") }
            if !V.valueFields.contains(f) { out.append("\(id): method_by_field '\(f)' is not a value field") }
        }
        return out
    }
}

/// Which way a member runs, or the downhill way of a slope: "x", "y", or degrees counter-clockwise from x.
public enum Direction: Codable, Equatable, Sendable {
    case x, y
    case degrees(Double)

    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if let s = try? c.decode(String.self) {
            switch s {
            case "x": self = .x
            case "y": self = .y
            default: throw DecodingError.dataCorruptedError(in: c, debugDescription: "direction must be x, y or degrees")
            }
        } else {
            let d = try c.decode(Double.self)
            guard d >= 0, d < 360 else {
                throw DecodingError.dataCorruptedError(in: c, debugDescription: "degrees must be 0..<360")
            }
            self = .degrees(d)
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .x: try c.encode("x")
        case .y: try c.encode("y")
        case .degrees(let d): try c.encode(d)
        }
    }

    /// Normalise: 0 and 180 are "x", 90 and 270 are "y".
    public static func fromDegrees(_ d: Double) -> Direction {
        var a = d.truncatingRemainder(dividingBy: 360)
        if a < 0 { a += 360 }
        if a == 0 || a == 180 { return .x }
        if a == 90 || a == 270 { return .y }
        return .degrees(a)
    }
}

public struct PlanPoint: Codable, Equatable, Sendable {
    public var xFt: Double
    public var yFt: Double
    public init(xFt: Double, yFt: Double) { self.xFt = xFt; self.yFt = yFt }
    enum CodingKeys: String, CodingKey { case xFt = "x_ft", yFt = "y_ft" }
}

public struct GPSFix: Codable, Equatable, Sendable {
    public var lat: Double
    public var lon: Double
    public var accuracyM: Double
    public init(lat: Double, lon: Double, accuracyM: Double) { self.lat = lat; self.lon = lon; self.accuracyM = accuracyM }
    enum CodingKeys: String, CodingKey { case lat, lon, accuracyM = "accuracy_m" }
}
