import CaptureModels
import Foundation

// C-05 The building blocks every structured form uses.
//
// Every value field is either a value, or "can't check" with a reason (required). One method (measured, scan,
// seen, estimated) covers the whole record; a field can override it, and only overrides that differ from the main
// method are written (`method_by_field`). Photos and voice notes are linked to the record.

/// One value field on a form.
public struct FieldInput<T: Equatable & Sendable>: Equatable, Sendable {
    public var value: T?
    /// The engineer could not check this value. Then `reason` is required and the value is written as null.
    public var cantCheck: Bool
    public var reason: String
    /// Method for this field only, when it differs from the record's method (e.g. span from the scan).
    public var method: CaptureModels.Method?

    public init(_ value: T? = nil, method: CaptureModels.Method? = nil) {
        self.value = value; cantCheck = false; reason = ""; self.method = method
    }

    public static func cantCheck(_ reason: String) -> FieldInput {
        var f = FieldInput(); f.cantCheck = true; f.reason = reason; return f
    }

    /// Load a field from a saved record: its value, or its null reason.
    public static func from(_ value: T?, field: String, evidence: Evidence) -> FieldInput {
        var f = FieldInput(value, method: evidence.methodByField[field])
        if value == nil, let r = evidence.nullReasons[field] { f.cantCheck = true; f.reason = r }
        return f
    }

    /// Filled in: a value, or can't check with a reason.
    public var isComplete: Bool { cantCheck ? ReasonText.isValid(reason) : value != nil }
}

/// The evidence part of a form: main method, photos, voice notes, free note.
public struct EvidenceInput: Equatable, Sendable {
    public var method: CaptureModels.Method?
    public var photos: [String]
    public var notes: [String]
    public var note: String

    public init(method: CaptureModels.Method? = .measured, photos: [String] = [], notes: [String] = [], note: String = "") {
        self.method = method; self.photos = photos; self.notes = notes; self.note = note
    }

    public init(_ e: Evidence) {
        self.init(method: e.method ?? .measured, photos: e.photos, notes: e.notes, note: e.note ?? "")
    }

    public mutating func link(photo id: String) { if !photos.contains(id) { photos.append(id) } }
    public mutating func link(note id: String) { if !notes.contains(id) { notes.append(id) } }
}

/// Collects values, null reasons, per-field methods and problems while a form builds its record.
public struct RecordAssembler {
    public private(set) var problems: [FormProblem] = []
    var nullReasons: [String: String] = [:]
    var overrides: [String: CaptureModels.Method] = [:]
    var valuesGiven = 0

    public init() {}

    /// A value field. Returns the value, or nil (can't check, with its reason noted).
    public mutating func take<T>(_ field: String, _ label: String, _ f: FieldInput<T>,
                                 check: ((T) -> String?)? = nil) -> T? {
        if f.cantCheck {
            if ReasonText.isValid(f.reason) {
                nullReasons[field] = ReasonText.clean(f.reason)
            } else {
                problem(field, "\(label): say why it can't be checked.")
            }
            return nil
        }
        guard let v = f.value else {
            problem(field, "\(label): enter a value, or tap \"Can't check\" and say why.")
            return nil
        }
        if let check, let msg = check(v) {
            problem(field, "\(label): \(msg)")
            return nil
        }
        valuesGiven += 1
        if let m = f.method { overrides[field] = m }
        return v
    }

    /// A value field that only some jobs ask for (e.g. the slab moisture barrier, for garage conversions). When the
    /// job doesn't ask and the engineer left it untouched, nothing is recorded: the field is left out of the record.
    /// Otherwise it is a normal value field: a value, or can't check with a reason.
    public mutating func takeIfAsked<T>(_ asked: Bool, _ field: String, _ label: String, _ f: FieldInput<T>,
                                        check: ((T) -> String?)? = nil) -> T? {
        if !asked && f.value == nil && !f.cantCheck { return nil }
        return take(field, label, f, check: check)
    }

    /// A required plain field (not a value field): text that must be filled in.
    public mutating func require(_ field: String, _ label: String, _ text: String, minLength: Int = 1) -> String {
        let t = ReasonText.clean(text)
        if t.count < minLength {
            problem(field, minLength > 1 ? "\(label): at least \(minLength) characters." : "\(label): fill this in.")
        }
        return t
    }

    public mutating func problem(_ field: String, _ message: String) {
        problems.append(FormProblem(field: field, message: message))
    }

    /// The evidence for the record. The method is null only when every value is null.
    public mutating func evidence(_ e: EvidenceInput, recordedBy: String, recordedAt: String) -> Evidence {
        let method: CaptureModels.Method? = valuesGiven > 0 ? e.method : nil
        if valuesGiven > 0 && e.method == nil { problem("method", "Pick how these values were found.") }
        let byField = overrides.filter { $0.value != method }
        return Evidence(method: method, methodByField: byField, photos: e.photos, notes: e.notes,
                        recordedBy: recordedBy, recordedAt: recordedAt, nullReasons: nullReasons,
                        note: e.note.nonEmpty)
    }

    /// Finish: the record if there are no problems, checked with the same rules as the validator.
    public func finish<V: RecordValues>(_ record: Record<V>) throws -> Record<V> {
        guard problems.isEmpty else { throw FormErrors(problems) }
        // Same rules as the validator. Only reached when the form itself found nothing, so these never repeat a
        // form problem; any hit here is a bug in a form model, shown rather than saved.
        let rule = record.evidenceProblems()
        guard rule.isEmpty else { throw FormErrors(rule.map { FormProblem(field: "", message: $0) }) }
        return record
    }
}

/// Common checks for numbers.
public enum Checks {
    public static func positive(_ v: Double) -> String? { v > 0 ? nil : "must be more than zero." }
    public static func notNegative(_ v: Double) -> String? { v >= 0 ? nil : "can't be negative." }
    public static func angle(_ v: Double) -> String? { v >= 0 && v < 360 ? nil : "use 0 to 359 degrees." }
    public static func atLeastOne(_ v: Int) -> String? { v >= 1 ? nil : "must be 1 or more." }
    public static func text(_ v: String) -> String? { v.nonEmpty == nil ? "fill this in." : nil }
}

/// Who and when, for a record being saved.
public struct Stamp: Equatable, Sendable {
    public var by: String
    public var at: String
    public init(by: String, at: String) { self.by = by; self.at = at }
    public init(by: String, date: Date) { self.by = by; self.at = Timestamps.string(date) }
}

/// A structured form: loads from a saved record (edit) or starts blank (new), and builds a checked record.
public protocol RecordForm {
    associatedtype Values: RecordValues
    /// The record being edited, or nil for a new one.
    var original: Record<Values>? { get }
    /// The ID a new record gets (e.g. the next free `W-n`).
    func newID(in draft: VisitDraft) -> String
    func build(id: String, stamp: Stamp) throws -> Record<Values>
    /// The change that writes the record.
    static func change(_ r: Record<Values>) -> VisitChange
}
