import CaptureModels
import Foundation

/// Why a typed value was not accepted. `message` is what the engineer sees next to the field.
public enum EntryProblem: Error, Equatable, Sendable {
    case empty
    case unreadable
    case negative
    case zero
    case notFinite
    /// Over the longest length the app accepts for a feet value.
    case tooLong(maxFt: Double)
    /// Over the largest inches value the field accepts.
    case tooLarge(maxIn: Double)
    /// e.g. 12' 13": the inch part must be under 12.
    case inchPartTooLarge
    /// The wall the measurement is tied to is not in the visit.
    case unknownWall(String)

    public var message: String {
        switch self {
        case .empty: return "Type a value."
        case .unreadable: return "Couldn't read that. Type feet and inches like 12' 6 1/4\" or inches like 7 1/4."
        case .negative: return "A length can't be negative."
        case .zero: return "A length can't be zero."
        case .notFinite: return "That isn't a number."
        case .tooLong(let m): return "Longer than \(Int(m)) ft. Check the value."
        case .tooLarge(let m): return "More than \(Units.inchesText(m)). Check the value, or type feet and inches."
        case .inchPartTooLarge: return "The inch part must be less than 12. Carry whole feet into the feet part."
        case .unknownWall(let id): return "Wall \(id) isn't in this visit."
        }
    }
}

/// Typed tape measurements (B-08). The engineer types feet-inches; the package stores decimal feet (`_ft`) or decimal
/// inches (`_in`), rounded with `Units.storeFeet` / `Units.storeInches`.
public enum MeasurementEntry {
    /// Longest feet value accepted (a whole building side is well under this).
    public static let maxFeet = 500.0
    /// Default largest inches value (member, footing, slab and spacing sizes).
    public static let defaultMaxInches = 240.0

    /// Parse a feet value: `12' 6 1/4"`, `12'-6"`, `12 6`, `12.5`, `150"`. Rounded for storage.
    public static func feet(_ text: String) -> Result<Double, EntryProblem> {
        let t = clean(text)
        if t.isEmpty { return .failure(.empty) }
        if let p = earlyProblem(t) { return .failure(p) }
        guard let v = Units.parseFeet(t) else {
            return .failure(inchPartTooLarge(t) ? .inchPartTooLarge : .unreadable)
        }
        guard v.isFinite else { return .failure(.notFinite) }
        if v < 0 { return .failure(.negative) }
        if v == 0 { return .failure(.zero) }
        if v > maxFeet { return .failure(.tooLong(maxFt: maxFeet)) }
        return .success(Units.storeFeet(v))
    }

    /// Parse an inches value: `7 1/4`, `7.25`, `1/2`, `7 1/4"`. Rounded for storage.
    public static func inches(_ text: String, maxInches: Double = defaultMaxInches,
                              allowZero: Bool = false) -> Result<Double, EntryProblem> {
        let t = clean(text)
        if t.isEmpty { return .failure(.empty) }
        if let p = earlyProblem(t) { return .failure(p) }
        guard let v = Units.parseInches(t) else { return .failure(.unreadable) }
        guard v.isFinite else { return .failure(.notFinite) }
        if v < 0 { return .failure(.negative) }
        if v == 0 && !allowZero { return .failure(.zero) }
        if v > maxInches { return .failure(.tooLarge(maxIn: maxInches)) }
        return .success(Units.storeInches(v))
    }

    /// A typed measurement record tied to a wall (kind span, height, opening or other). The new ID is the next `M-n`
    /// in the visit; a given `wallID` must be a wall of the visit. For tape checks of the plan scale use `ScaleCheck`.
    public static func measurement(text: String, kind: MeasurementKind, from: String, to: String, wallID: String?,
                                   buildingID: String?, usedFor: [String], engineerID: String, recordedAt: String,
                                   photos: [String] = [], notes: [String] = [], note: String? = nil,
                                   in draft: VisitDraft) throws -> Record<MeasurementValues> {
        let length = try feet(text).get()
        if let w = wallID, !draft.floorplan.walls.contains(where: { $0.id == w }) { throw EntryProblem.unknownWall(w) }
        let id = Identifiers.next(prefix: .measurement, existing: draft.measurements.measurements.map(\.id))
        var r = Record(id: id,
                       values: MeasurementValues(kind: kind, lengthFt: length, from: from, to: to, wallID: wallID,
                                                 buildingID: buildingID, usedFor: usedFor, planLengthFt: nil,
                                                 differenceIn: nil),
                       evidence: Evidence(method: .measured, photos: photos, notes: notes, recordedBy: engineerID,
                                          recordedAt: recordedAt, note: note))
        EvidenceRules.reconcile(&r, defaults: ["plan_length_ft": kind == .tapeCheck
                                                ? "Plan length not computed" : "Not a tape check"])
        return r
    }

    // MARK: helpers

    static func clean(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "\u{2212}", with: "-")   // minus sign
            .replacingOccurrences(of: "\u{2032}", with: "'")   // prime
            .replacingOccurrences(of: "\u{2033}", with: "\"")  // double prime
            .replacingOccurrences(of: "\u{201C}", with: "\"")
            .replacingOccurrences(of: "\u{201D}", with: "\"")
            .replacingOccurrences(of: "\u{2019}", with: "'")
    }

    /// Units.parseFeet treats "-" as a feet/inches separator (12-6), so a leading minus is caught here.
    static func earlyProblem(_ t: String) -> EntryProblem? {
        if t.hasPrefix("-") { return .negative }
        let lower = t.lowercased()
        if lower.contains("nan") || lower.contains("inf") { return .notFinite }
        return nil
    }

    /// True for text like `12' 13"`, `12'-14 1/2"` or `12 13`, where only the inch part is wrong.
    static func inchPartTooLarge(_ t: String) -> Bool {
        let patterns = [#"^\s*\d+(?:\.\d+)?\s*'\s*-?\s*(\d+(?:\.\d+)?)"#,
                        #"^\s*\d+(?:\.\d+)?\s+(\d+(?:\.\d+)?)(?:\s+\d+/\d+)?\s*"?\s*$"#]
        for p in patterns {
            guard let re = try? NSRegularExpression(pattern: p),
                  let m = re.firstMatch(in: t, range: NSRange(t.startIndex..., in: t)),
                  let r = Range(m.range(at: 1), in: t), let inch = Double(t[r]) else { continue }
            if inch >= 12 { return true }
        }
        return false
    }
}
