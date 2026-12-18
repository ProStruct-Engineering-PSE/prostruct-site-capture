import Foundation

/// IDs used in the package (docs/PACKAGE_SCHEMA.md §5).
public enum Identifiers {
    /// Crockford base32 (no I, L, O, U).
    static let crockford = Array("0123456789ABCDEFGHJKMNPQRSTVWXYZ")

    /// A new visit ID: `V<yyyymmdd>-<8 random Crockford base32>`, e.g. `V20261218-K7Q2M9XA`. Made on the iPad,
    /// offline. 40 random bits per day is plenty for one firm's visits.
    public static func newVisitID<G: RandomNumberGenerator>(date: Date, timeZone: TimeZone = .current,
                                                            using rng: inout G) -> String {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timeZone
        let c = cal.dateComponents([.year, .month, .day], from: date)
        let day = String(format: "%04d%02d%02d", c.year!, c.month!, c.day!)
        let suffix = String((0..<8).map { _ in crockford[Int.random(in: 0..<32, using: &rng)] })
        return "V\(day)-\(suffix)"
    }

    public static func newVisitID(date: Date = Date()) -> String {
        var g = SystemRandomNumberGenerator()
        return newVisitID(date: date, using: &g)
    }

    /// True when the pattern matches the whole string. A regular-expression `$` also matches just before a final
    /// newline, so "0000000001\n" would pass `^[0-9]{10}$`; the match must also end at the very end of the string.
    static func wholeMatch(_ s: String, _ pattern: String) -> Bool {
        guard let r = s.range(of: pattern, options: .regularExpression) else { return false }
        return r.lowerBound == s.startIndex && r.upperBound == s.endIndex
    }

    public static func isVisitID(_ s: String) -> Bool {
        wholeMatch(s, #"^V[0-9]{8}-[0-9A-HJKMNP-TV-Z]{8}$"#)
    }

    /// Hub's ten-digit project number.
    public static func isProjectNumber(_ s: String) -> Bool {
        wholeMatch(s, #"^[0-9]{10}$"#)
    }

    public static func isEngineerID(_ s: String) -> Bool {
        wholeMatch(s, #"^ENG-[0-9A-Z]{4,}$"#)
    }

    /// `IMG_001`, `IMG_002`... (at least 3 digits).
    public static func photoID(_ n: Int) -> String { String(format: "IMG_%03d", n) }
    public static func noteID(_ n: Int) -> String { String(format: "NOTE_%03d", n) }

    /// The number in an ID like `IMG_014` or `W-3`, or nil.
    public static func number(in id: String) -> Int? {
        guard let r = id.range(of: #"[0-9]+$"#, options: .regularExpression) else { return nil }
        return Int(id[r])
    }

    /// Next ID for a prefix given existing IDs: `next(prefix: "W", existing: ["W-1","W-4"])` → `W-5`.
    public static func next(prefix: ElementPrefix, existing: [String]) -> String {
        let n = existing.filter { $0.hasPrefix(prefix.rawValue + "-") }.compactMap(number(in:)).max() ?? 0
        return "\(prefix.rawValue)-\(n + 1)"
    }
}

/// Element ID prefixes. The prefix says what kind of thing an ID names.
public enum ElementPrefix: String, CaseIterable, Sendable {
    case building = "B", wallType = "WT", wall = "W", opening = "O", room = "R"
    case joist = "J", ceilingJoist = "CJ", rafter = "RF", beam = "BM", header = "H", girder = "G", post = "P"
    case stud = "ST"
    case foundation = "F", sheathing = "SH", hardware = "HW", chimney = "CH", roofing = "RC"
    case postSupport = "PS"
    case groundSlope = "GS", propertyLine = "PL", nearbyStructure = "NS", utility = "U", measurement = "M"

    public static func forMember(_ type: MemberType) -> ElementPrefix {
        switch type {
        case .joist: return .joist
        case .ceilingJoist: return .ceilingJoist
        case .rafter: return .rafter
        case .beam: return .beam
        case .header: return .header
        case .girder: return .girder
        case .post: return .post
        case .stud: return .stud
        }
    }
}

/// Timestamps in the package: ISO 8601 UTC, whole seconds, `Z`.
public enum Timestamps {
    public static func string(_ date: Date) -> String {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        f.timeZone = TimeZone(identifier: "UTC")
        return f.string(from: date)
    }

    public static func date(_ s: String) -> Date? {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        if let d = f.date(from: s) { return d }
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f.date(from: s)
    }

    /// Local calendar date of the visit, `yyyy-mm-dd`.
    public static func localDay(_ date: Date, timeZone: TimeZone = .current) -> String {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timeZone
        let c = cal.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!)
    }
}
