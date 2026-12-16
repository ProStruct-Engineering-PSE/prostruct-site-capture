import CaptureModels
import Foundation

// App log (docs/OBSERVABILITY.md §2-3): structured entries with fixed event names, scrubbed BEFORE they touch the
// disk, kept in an on-disk ring buffer (max 5 MB, oldest dropped first, drops counted), sent to POST /logs in
// batches and deleted only after the server accepts them.

public enum LogLevel: String, Codable, Comparable, Sendable, CaseIterable {
    case debug, info, warn, error
    private var rank: Int { switch self { case .debug: 0; case .info: 1; case .warn: 2; case .error: 3 } }
    public static func < (a: LogLevel, b: LogLevel) -> Bool { a.rank < b.rank }
}

/// One log line, as sent to POST /logs (contracts/api/openapi.yaml `LogEntry`).
public struct LogEntry: Codable, Equatable, Sendable {
    public var ts: String
    public var level: LogLevel
    public var event: LogEvent
    public var visitID: String?
    public var projectNumber: String?
    public var code: ErrorCode?
    public var fields: [String: JSONValue]
    public init(ts: String, level: LogLevel, event: LogEvent, visitID: String?, projectNumber: String?,
                code: ErrorCode?, fields: [String: JSONValue]) {
        self.ts = ts; self.level = level; self.event = event; self.visitID = visitID
        self.projectNumber = projectNumber; self.code = code; self.fields = fields
    }
    enum CodingKeys: String, CodingKey {
        case ts, level, event, visitID = "visit_id", projectNumber = "project_number", code, fields
    }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(ts, forKey: .ts); try c.encode(level, forKey: .level); try c.encode(event, forKey: .event)
        try c.encode(visitID, forKey: .visitID); try c.encode(projectNumber, forKey: .projectNumber)
        try c.encode(code, forKey: .code); try c.encode(fields, forKey: .fields)
    }
}

/// Removes what must never be logged (CLAUDE.md rule 6): denied field names at any depth, and email, phone, street
/// address, GPS-coordinate and token patterns inside any text. Same rules as the server's scrubber
/// (server/src/log.ts); both run the cases in shared/logging/scrub-cases.json, so change the two together.
public enum LogScrubber {
    /// Name parts that mark a field as sensitive wherever they appear ("home_address", "gps_fix", "id_token").
    static let deniedParts: Set<String> = ["address", "gps", "lat", "lon", "lng", "latitude", "longitude",
                                           "transcript", "token", "otp", "email", "phone", "password", "secret",
                                           "authorization", "client", "cookie", "credential", "credentials",
                                           "street", "location", "coordinates", "coords",
                                           // Signed URLs and client file names (B6 app review, AS-1).
                                           "url", "uri", "href", "signature", "sig", "filename", "label"]
    /// Substrings that mark a field as sensitive even inside a longer word ("accesstoken", "emailaddress").
    static let deniedSubstrings = ["address", "token", "transcript", "email", "phone", "password", "secret",
                                   "latitude", "longitude", "apikey", "api_key", "filename", "file_name",
                                   "original_name", "signedurl", "signed_url"]
    /// Safe counters that only the "token" substring would hit (Fable cost fields). Exact names only.
    static let safeFields: Set<String> = ["input_tokens", "output_tokens", "cache_read_tokens", "max_tokens"]
    public static let maxStringLength = 4000

    private static let camelLower = try! NSRegularExpression(pattern: "([a-z0-9])([A-Z])")
    private static let camelAcronym = try! NSRegularExpression(pattern: "([A-Z]+)([A-Z][a-z])")

    /// Name parts: "deviceLat" -> device, lat; "fileURL" -> file, url; "URLString" -> url, string;
    /// "home_address" -> home, address. Same split as the server's nameParts.
    static func nameParts(_ key: String) -> [String] {
        var s = key
        for re in [camelLower, camelAcronym] {
            s = re.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: "$1_$2")
        }
        return s.lowercased()
            .split(whereSeparator: { $0 == "_" || $0 == "-" || $0 == "." || $0 == " " })
            .map(String.init)
    }

    private static let patterns: [(NSRegularExpression, String)] = {
        func re(_ p: String) -> NSRegularExpression { try! NSRegularExpression(pattern: p, options: [.caseInsensitive]) }
        return [
            // Any web address first (AS-1): signed upload and download URLs carry their signature in the query, and
            // the path names the bucket. "[url]" is enough to debug with the event name and error code.
            (re(#"\b(?:https?|gs|file)://[^\s"'<>]+"#), "[url]"),
            // Secrets written as key=value outside a URL ("refresh_token=...", "sig=...").
            (re(#"\b([A-Za-z_-]*(?:token|sig|signature|secret|password|credential|apikey|api_key)[A-Za-z_-]*)=[^\s&,;"']+"#),
             "$1=[secret]"),
            // File names of documents and images, which for Hub drawings often carry a client name or address
            // ("Smith_Residence_Permit_Set.pdf"). Our own package names (IMG_001, NOTE_001) and folder paths stay.
            (re(#"(?<![\w/.-])(?!(?:IMG|NOTE)_\d+\.)[^\s/\\]+\.(?:pdf|dwg|dxf|rvt|skp|docx?|xlsx?|zip|tiff?|png|jpe?g|heic)\b"#),
             "[file]"),
            // Bearer tokens and JWTs, so their dots are not read as numbers.
            (re(#"bearer\s+[A-Za-z0-9._~+/=-]+"#), "[token]"),
            (re(#"eyJ[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+(\.[A-Za-z0-9_-]+)?"#), "[token]"),
            (re(#"[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}"#), "[email]"),
            // Coordinate pairs like "37.0001, -122.0001".
            (re(#"-?\d{1,3}\.\d{3,}(?:\s*,\s*|\s+)-?\d{1,3}\.\d{3,}"#), "[gps]"),
            // Same phone pattern as the package validator.
            (re(#"(?<![\w.])(\+?1[\s.-]?)?\(?\d{3}\)?[\s.-]\d{3}[\s.-]\d{4}(?!\w|\.\d)"#), "[phone]"),
            // Street addresses: a house number, words, a street word.
            (re(#"\b\d{1,6}\s+(?:[A-Za-z0-9.'-]+\s+){0,5}(?:street|st|avenue|ave|road|rd|boulevard|blvd|lane|ln|drive|dr|way|court|ct|place|pl|terrace|ter|circle|cir|highway|hwy|parkway|pkwy)\b\.?"#),
             "[address]"),
        ]
    }()

    public static func isDenied(_ key: String) -> Bool {
        let k = key.lowercased()
        if LogPolicy.neverLogFields.contains(k) { return true }
        let parts = nameParts(key)
        if parts.contains(where: deniedParts.contains) { return true }
        if safeFields.contains(k) { return false }
        let snake = parts.joined(separator: "_") // "originalName" -> "original_name"
        return deniedSubstrings.contains { k.contains($0) || snake.contains($0) }
    }

    public static func scrub(_ text: String) -> String {
        var s = text
        for (re, mask) in patterns {
            s = re.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: mask)
        }
        if s.count > maxStringLength { s = String(s.prefix(maxStringLength)) + "...[cut]" }
        return s
    }

    public static func scrub(_ value: JSONValue) -> JSONValue {
        switch value {
        case .string(let s): return .string(scrub(s))
        case .array(let a): return .array(a.map(scrub))
        case .object(let o): return .object(scrub(fields: o))
        default: return value
        }
    }

    public static func scrub(fields: [String: JSONValue]) -> [String: JSONValue] {
        var out: [String: JSONValue] = [:]
        for (k, v) in fields where !isDenied(k) {
            // A field named `code` may only hold a contract error code; anything else (e.g. a sign-in code) is dropped.
            if k.lowercased() == "code" {
                if let s = v.stringValue, ErrorCode(rawValue: s) != nil { out[k] = v }
                continue
            }
            out[k] = scrub(v)
        }
        return out
    }
}

/// Sends a batch to POST /logs. Implemented by `HTTPServerAPI`.
public protocol LogSender: Sendable {
    func postLogs(_ entries: [LogEntry]) async throws
}

/// On-disk ring buffer of scrubbed log entries. Thread-safe.
public final class AppLog: @unchecked Sendable {
    private struct Stored: Codable { var seq: Int64; var entry: LogEntry }
    private struct State: Codable { var ackedThrough: Int64; var dropped: Int64 }

    public let directory: URL
    private let fs: FileSystem
    private let clock: ClockSource
    public let maxBytes: Int64
    private let segmentBytes: Int64
    public var minimumLevel: LogLevel
    private let lock = NSLock()
    private var nextSeq: Int64 = 1
    private var state = State(ackedThrough: 0, dropped: 0)
    /// Set when the log itself could not be written (never throws to callers: logging must not break capture).
    public private(set) var lastWriteError: Error?

    public init(directory: URL, fileSystem: FileSystem = RealFileSystem(), clock: ClockSource = SystemClock(),
                maxBytes: Int64 = 5 * 1024 * 1024, minimumLevel: LogLevel = .info) {
        self.directory = directory; self.fs = fileSystem; self.clock = clock; self.maxBytes = maxBytes
        self.segmentBytes = max(1024, maxBytes / 10); self.minimumLevel = minimumLevel
        try? fs.createDirectory(directory)
        if let d = try? fs.read(stateURL), let s = try? JSONDecoder().decode(State.self, from: d) { state = s }
        let last = segments().last.flatMap { readSegment($0.1).last?.seq } ?? state.ackedThrough
        nextSeq = max(last, state.ackedThrough) + 1
    }

    /// How many entries were dropped because the buffer was full (never sent).
    public var droppedCount: Int64 { lock.lock(); defer { lock.unlock() }; return state.dropped }

    private var stateURL: URL { directory.appendingPathComponent("state.json") }
    private func segmentURL(_ n: Int) -> URL { directory.appendingPathComponent(String(format: "seg-%08d.jsonl", n)) }
    private func segments() -> [(Int, URL)] {
        ((try? fs.contentsOfDirectory(directory)) ?? []).compactMap { name in
            guard name.hasPrefix("seg-"), name.hasSuffix(".jsonl"),
                  let n = Int(name.dropFirst(4).dropLast(6)) else { return nil }
            return (n, directory.appendingPathComponent(name))
        }.sorted { $0.0 < $1.0 }
    }

    private func readSegment(_ url: URL) -> [Stored] {
        guard let d = try? fs.read(url) else { return [] }
        return d.split(separator: 0x0A).compactMap { try? JSONDecoder().decode(Stored.self, from: Data($0)) }
    }

    private func readAll() -> [Stored] { segments().flatMap { readSegment($0.1) } }

    private func saveState() throws {
        try fs.writeAtomically(try JSONEncoder().encode(state), to: stateURL, tempDirectory: directory)
    }

    /// Write one entry. Fields are scrubbed first; IDs that don't look like a visit ID or project number are dropped.
    public func log(_ event: LogEvent, level: LogLevel = .info, visitID: String? = nil, projectNumber: String? = nil,
                    code: ErrorCode? = nil, fields: [String: JSONValue] = [:]) {
        guard level >= minimumLevel else { return }
        let entry = LogEntry(ts: Timestamps.string(clock.now()), level: level, event: event,
                             visitID: visitID.flatMap { Identifiers.isVisitID($0) ? $0 : nil },
                             projectNumber: projectNumber.flatMap { Identifiers.isProjectNumber($0) ? $0 : nil },
                             code: code, fields: LogScrubber.scrub(fields: fields))
        lock.lock(); defer { lock.unlock() }
        do {
            var line = try JSONEncoder().encode(Stored(seq: nextSeq, entry: entry))
            line.append(0x0A)
            var segs = segments()
            var target = segs.last?.1 ?? segmentURL(1)
            if let (n, url) = segs.last, ((try? fs.size(url)) ?? 0) + Int64(line.count) > segmentBytes {
                target = segmentURL(n + 1)
            }
            try fs.appendAndSync(line, to: target)
            nextSeq += 1
            // Ring buffer: drop whole oldest segments until under the limit; count unsent entries dropped.
            segs = segments()
            var total = segs.reduce(Int64(0)) { $0 + ((try? fs.size($1.1)) ?? 0) }
            var changed = false
            while total > maxBytes, segs.count > 1 {
                let (_, oldest) = segs.removeFirst()
                let entries = readSegment(oldest)
                state.dropped += Int64(entries.filter { $0.seq > state.ackedThrough }.count)
                total -= (try? fs.size(oldest)) ?? 0
                try fs.remove(oldest)
                changed = true
            }
            if changed { try saveState() }
        } catch {
            lastWriteError = error
        }
    }

    /// Entries not yet accepted by the server, oldest first.
    public func pendingEntries() -> [LogEntry] {
        lock.lock(); defer { lock.unlock() }
        return readAll().filter { $0.seq > state.ackedThrough }.map(\.entry)
    }

    public struct Batch: Equatable, Sendable {
        public var entries: [LogEntry]
        /// Pass to `acknowledge` once the server accepted the batch.
        public var throughSeq: Int64
    }

    /// The oldest unsent entries, at most `max` (POST /logs takes 500).
    public func nextBatch(max: Int = 500) -> Batch? {
        lock.lock(); defer { lock.unlock() }
        let pending = readAll().filter { $0.seq > state.ackedThrough }.prefix(max)
        guard let last = pending.last else { return nil }
        return Batch(entries: pending.map(\.entry), throughSeq: last.seq)
    }

    /// The server accepted entries up to `throughSeq`: forget them and delete segments that hold nothing else.
    public func acknowledge(_ batch: Batch) throws {
        lock.lock(); defer { lock.unlock() }
        state.ackedThrough = max(state.ackedThrough, batch.throughSeq)
        try saveState()
        let segs = segments()
        for (i, seg) in segs.enumerated() where i < segs.count - 1 {
            if readSegment(seg.1).allSatisfy({ $0.seq <= state.ackedThrough }) { try fs.remove(seg.1) }
        }
        if let last = segs.last, readSegment(last.1).allSatisfy({ $0.seq <= state.ackedThrough }) {
            try fs.remove(last.1)
        }
    }

    /// Send everything pending in batches. Stops at the first failure; unsent entries stay on disk.
    @discardableResult
    public func flush(to sender: LogSender, batchSize: Int = 500) async throws -> Int {
        var sent = 0
        while let batch = nextBatch(max: batchSize) {
            try await sender.postLogs(batch.entries)
            try acknowledge(batch)
            sent += batch.entries.count
        }
        return sent
    }
}
