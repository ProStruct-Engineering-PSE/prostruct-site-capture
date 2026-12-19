import Foundation

/// Units. The package stores decimal feet (`_ft`) and decimal inches (`_in`); the engineer sees and types feet-inches.
/// Terms: 12' 1 1/4" means 12 feet, 1 and 1/4 inches = 12.104 ft.
public enum Units {
    /// Fractions of an inch the app rounds to when showing a length.
    public static let displayDenominator = 16

    public static func feet(fromInches inches: Double) -> Double { inches / 12 }
    public static func inches(fromFeet feet: Double) -> Double { feet * 12 }

    /// Round for storage: feet to 0.01 ft (about 1/8 in), inches to 0.01 in.
    public static func storeFeet(_ v: Double) -> Double { (v * 100).rounded() / 100 }
    public static func storeInches(_ v: Double) -> Double { (v * 100).rounded() / 100 }

    /// "12' 1 1/4\"" for 12.104 ft. Negative values get a leading minus.
    public static func feetInches(_ feet: Double) -> String {
        let sign = feet < 0 ? "-" : ""
        let totalSixteenths = Int((abs(feet) * 12 * Double(displayDenominator)).rounded())
        let wholeFeet = totalSixteenths / (12 * displayDenominator)
        let rest = totalSixteenths % (12 * displayDenominator)
        let wholeInches = rest / displayDenominator
        let frac = rest % displayDenominator
        var inchText = "\(wholeInches)"
        if frac != 0 {
            let g = gcd(frac, displayDenominator)
            let f = "\(frac / g)/\(displayDenominator / g)"
            // 18' 0 9/16", never 18' 9/16": that is too easy to read as 18' 9".
            inchText = wholeInches == 0 && wholeFeet == 0 ? f : "\(wholeInches) \(f)"
        }
        return "\(sign)\(wholeFeet)' \(inchText)\""
    }

    /// "7 1/4\"" for 7.25 in.
    public static func inchesText(_ inches: Double) -> String {
        let s = Int((abs(inches) * Double(displayDenominator)).rounded())
        let whole = s / displayDenominator, frac = s % displayDenominator
        let sign = inches < 0 ? "-" : ""
        guard frac != 0 else { return "\(sign)\(whole)\"" }
        let g = gcd(frac, displayDenominator)
        let f = "\(frac / g)/\(displayDenominator / g)"
        return whole == 0 ? "\(sign)\(f)\"" : "\(sign)\(whole) \(f)\""
    }

    /// Parse what an engineer types into feet. Accepts `12' 1 1/4"`, `12'1.25"`, `12 1 1/4` (feet inches fraction),
    /// `12.1` (decimal feet), `145.25"` (inches only), `12'`. Returns nil for anything else.
    public static func parseFeet(_ text: String) -> Double? {
        let t = text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "”", with: "\"")
            .replacingOccurrences(of: "’", with: "'").replacingOccurrences(of: "-", with: " ")
        guard !t.isEmpty else { return nil }
        if t.hasSuffix("\"") && !t.contains("'") {
            return parseInchesPart(String(t.dropLast())).map { $0 / 12 }
        }
        if let q = t.firstIndex(of: "'") {
            guard let ft = Double(t[..<q].trimmingCharacters(in: .whitespaces)) else { return nil }
            var rest = t[t.index(after: q)...].trimmingCharacters(in: .whitespaces)
            if rest.hasSuffix("\"") { rest.removeLast() }
            if rest.isEmpty { return ft }
            guard let inch = parseInchesPart(rest), inch < 12 else { return nil }
            return ft + inch / 12
        }
        let parts = t.split(separator: " ").map(String.init)
        if parts.count == 1 { return Double(parts[0]) }
        guard let ft = Double(parts[0]), let inch = parseInchesPart(parts.dropFirst().joined(separator: " ")),
              inch < 12 else { return nil }
        return ft + inch / 12
    }

    /// Parse inches: `7.25`, `7 1/4`, `1/2`, `7 1/4"`.
    public static func parseInches(_ text: String) -> Double? {
        var t = text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "”", with: "\"")
        if t.hasSuffix("\"") { t.removeLast() }
        return parseInchesPart(t)
    }

    static func parseInchesPart(_ text: String) -> Double? {
        let parts = text.trimmingCharacters(in: .whitespaces).split(separator: " ").map(String.init)
        guard !parts.isEmpty, parts.count <= 2 else { return nil }
        var total = 0.0
        for (i, p) in parts.enumerated() {
            if p.contains("/") {
                let nd = p.split(separator: "/")
                guard nd.count == 2, let n = Double(nd[0]), let d = Double(nd[1]), d > 0 else { return nil }
                total += n / d
            } else {
                guard i == 0, let v = Double(p) else { return nil }
                total += v
            }
        }
        return total >= 0 ? total : nil
    }

    /// Lumber: nominal size to the usual actual dressed size in inches ("2x8" → 1.5 x 7.25). A hint for the form only;
    /// the package stores what was measured.
    public static func actualLumberSize(nominal: String) -> (width: Double, depth: Double)? {
        let p = nominal.lowercased().split(separator: "x")
        guard p.count == 2, let w = Int(p[0]), let d = Int(p[1]) else { return nil }
        func actual(_ n: Int) -> Double? {
            switch n {
            case 1: return 0.75
            case 2: return 1.5
            case 3: return 2.5
            case 4: return 3.5
            case 6: return 5.5
            case 8: return 7.25
            case 10: return 9.25
            case 12: return 11.25
            case 14: return 13.25
            default: return nil
            }
        }
        guard let aw = actual(w), let ad = actual(d) else { return nil }
        return (aw, ad)
    }

    private static func gcd(_ a: Int, _ b: Int) -> Int { b == 0 ? a : gcd(b, a % b) }
}
