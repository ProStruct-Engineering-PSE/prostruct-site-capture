import CaptureModels
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

// V-04 resumable uploads (docs/V2_ARCHITECTURE.md §7, decision D-27). Files over 32 MiB go through a storage upload
// session our server starts; the app sends 16 MiB chunks straight to storage and always takes the offset from what
// storage reports. Small files keep the v1 signed PUT. The session URL is a credential: never logged.

/// What kind of network the iPad is on now.
public enum NetworkKind: String, Codable, Sendable {
    /// Wi-Fi or Ethernet, not marked expensive.
    case unmetered
    /// Cellular or a personal hotspot.
    case metered
    case none
}

public protocol NetworkStatusSource: Sendable { func current() -> NetworkKind }

/// Tests and Linux: always Wi-Fi.
public struct AlwaysUnmetered: NetworkStatusSource {
    public init() {}
    public func current() -> NetworkKind { .unmetered }
}

/// The Wi-Fi rule only while the "3D scans and video" setting is on (D-29, review C): with it off the network always
/// counts as unmetered, so nothing waits for Wi-Fi and the app uploads exactly like v1.
public struct V2GatedNetwork: NetworkStatusSource {
    public let inner: NetworkStatusSource
    public let v2Enabled: @Sendable () -> Bool
    public init(_ inner: NetworkStatusSource, v2Enabled: @escaping @Sendable () -> Bool) {
        self.inner = inner; self.v2Enabled = v2Enabled
    }
    public func current() -> NetworkKind { v2Enabled() ? inner.current() : .unmetered }
}

public enum ResumablePolicy {
    /// Files above this go resumable (initial pick).
    public static let thresholdBytes: Int64 = 32 * 1024 * 1024
    /// Chunk size: a multiple of 256 KiB, as GCS requires.
    public static let chunkBytes: Int64 = 16 * 1024 * 1024
    /// Start a new session when the stored one is this close to `expires_at`.
    public static let sessionSafetyMargin: TimeInterval = 3600
    /// Storage committing less than sent this many times in a row for one file → UPLOAD_OFFSET_MISMATCH.
    public static let maxShortCommitsInARow = 3
    /// Sessions started per file in one run before giving up for now (a session that vanishes again and again).
    static let maxNewSessionsPerRun = 3

    /// Video waits for Wi-Fi unless the engineer allows cellular for the visit.
    public static func isWiFiOnly(contentType: String) -> Bool { contentType.lowercased().hasPrefix("video/") }

    public static func isResumable(bytes: Int64) -> Bool { bytes > thresholdBytes }
}

/// One storage upload session (openapi `ResumableSession`).
public struct ResumableSession: Codable, Equatable, Sendable {
    public var uploadID: String
    public var path: String
    /// A credential: never logged, never shown.
    public var sessionURL: URL
    public var bytes: Int64
    /// Bytes storage has committed; the next chunk starts here.
    public var offsetBytes: Int64
    public var chunkBytes: Int64
    public var state: State
    public var expiresAt: Date
    public enum State: String, Codable, Sendable { case active, complete, expired }

    public init(uploadID: String, path: String, sessionURL: URL, bytes: Int64, offsetBytes: Int64, chunkBytes: Int64,
                state: State, expiresAt: Date) {
        self.uploadID = uploadID; self.path = path; self.sessionURL = sessionURL; self.bytes = bytes
        self.offsetBytes = offsetBytes; self.chunkBytes = chunkBytes; self.state = state; self.expiresAt = expiresAt
    }

    enum CodingKeys: String, CodingKey {
        case uploadID = "upload_id", path, sessionURL = "session_url", bytes, offsetBytes = "offset_bytes"
        case chunkBytes = "chunk_bytes", state, expiresAt = "expires_at"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        uploadID = try c.decode(String.self, forKey: .uploadID)
        path = try c.decode(String.self, forKey: .path)
        let raw = try c.decode(String.self, forKey: .sessionURL)
        guard let u = URL(string: raw) else {
            throw DecodingError.dataCorruptedError(forKey: .sessionURL, in: c, debugDescription: "not a URL")
        }
        sessionURL = u
        bytes = try c.decode(Int64.self, forKey: .bytes)
        offsetBytes = try c.decode(Int64.self, forKey: .offsetBytes)
        chunkBytes = try c.decode(Int64.self, forKey: .chunkBytes)
        state = try c.decode(State.self, forKey: .state)
        let exp = try c.decode(String.self, forKey: .expiresAt)
        guard let d = Timestamps.date(exp) else {
            throw DecodingError.dataCorruptedError(forKey: .expiresAt, in: c, debugDescription: "not an ISO 8601 time")
        }
        expiresAt = d
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(uploadID, forKey: .uploadID); try c.encode(path, forKey: .path)
        try c.encode(sessionURL.absoluteString, forKey: .sessionURL); try c.encode(bytes, forKey: .bytes)
        try c.encode(offsetBytes, forKey: .offsetBytes); try c.encode(chunkBytes, forKey: .chunkBytes)
        try c.encode(state, forKey: .state); try c.encode(Timestamps.string(expiresAt), forKey: .expiresAt)
    }
}

/// What storage said after a chunk (or an empty "how far?" PUT).
public enum ChunkOutcome: Equatable, Sendable {
    /// 308: storage has the first `bytes` bytes (from its Range header; none = 0).
    case committed(bytes: Int64)
    /// 200/201: the object is complete (storage checked the MD5).
    case complete
    /// 404/410: storage forgot the session. Start a new one (offset 0); not a failure.
    case sessionGone
}

/// The network side of resumable uploads. `HTTPUploadTransport` is the foreground one; the iOS background one is
/// `BackgroundChunkTransport` (ios/App/Platform). Errors as in `UploadTransport`.
public protocol ResumableTransport: Sendable {
    /// POST /visits/{id}/resumable-uploads (idempotent: the same file returns the same session).
    func startResumable(visitID: String, file: FileToUpload) async throws -> ResumableSession
    /// GET /visits/{id}/resumable-uploads/{uploadId}; 410 → ServerError(.uploadSessionExpired).
    func resumableStatus(visitID: String, uploadID: String) async throws -> ResumableSession
    /// DELETE /visits/{id}/resumable-uploads/{uploadId}.
    func cancelResumable(visitID: String, uploadID: String) async throws
    /// PUT "Content-Range: bytes */N" with an empty body, straight to storage: how far did it get?
    func queryOffset(_ session: ResumableSession) async throws -> ChunkOutcome
    /// PUT bytes `range` of the file with "Content-Range: bytes a-b/N", straight to storage.
    func putChunk(fileAt url: URL, range: Range<Int64>, session: ResumableSession) async throws -> ChunkOutcome
}

/// A large file's progress, saved in queue.json after every chunk so a kill resumes from disk.
public struct ResumableProgress: Codable, Equatable, Sendable {
    public var uploadID: String
    /// A credential (queue.json only, file protection as v1); never logged.
    public var sessionURL: URL
    /// What storage last said it has.
    public var committedBytes: Int64
    public var expiresAt: Date
    /// Chunks in a row that storage committed only partly.
    public var shortCommits: Int
    public init(uploadID: String, sessionURL: URL, committedBytes: Int64, expiresAt: Date, shortCommits: Int = 0) {
        self.uploadID = uploadID; self.sessionURL = sessionURL; self.committedBytes = committedBytes
        self.expiresAt = expiresAt; self.shortCommits = shortCommits
    }
}

// MARK: foreground HTTP

extension HTTPUploadTransport: ResumableTransport {
    public func startResumable(visitID: String, file: FileToUpload) async throws -> ResumableSession {
        let d = try await api.call("POST", "visits/\(visitID)/resumable-uploads",
                                   body: try APIRequester.encoder.encode(file), visitID: visitID)
        return try api.decode(ResumableSession.self, d)
    }

    public func resumableStatus(visitID: String, uploadID: String) async throws -> ResumableSession {
        let d = try await api.call("GET", "visits/\(visitID)/resumable-uploads/\(uploadID)", visitID: visitID,
                                   fallback: .uploadSessionExpired)
        return try api.decode(ResumableSession.self, d)
    }

    public func cancelResumable(visitID: String, uploadID: String) async throws {
        _ = try await api.call("DELETE", "visits/\(visitID)/resumable-uploads/\(uploadID)", visitID: visitID)
    }

    public func queryOffset(_ session: ResumableSession) async throws -> ChunkOutcome {
        guard api.policy.allows(session.sessionURL) else { throw ServerError(code: .uploadSessionExpired) }
        let req = HTTPRequest(method: "PUT", url: session.sessionURL,
                              headers: ["Content-Range": "bytes */\(session.bytes)", "Content-Length": "0"],
                              body: Data())
        let resp: HTTPResponse
        do { resp = try await api.client.send(req) } catch { throw ServerError(code: .uploadNetwork) }
        return try Self.chunkOutcome(resp)
    }

    public func putChunk(fileAt url: URL, range: Range<Int64>, session: ResumableSession) async throws -> ChunkOutcome {
        guard api.policy.allows(session.sessionURL) else { throw ServerError(code: .uploadSessionExpired) }
        guard !range.isEmpty, range.upperBound <= session.bytes else { throw ServerError(code: .badRequest) }
        let body: Data
        do {
            let h = try FileHandle(forReadingFrom: url)
            defer { try? h.close() }
            try h.seek(toOffset: UInt64(range.lowerBound))
            body = h.readData(ofLength: Int(range.count))
        } catch { throw ServerError(code: .uploadFileMissing) }
        guard body.count == range.count else { throw ServerError(code: .uploadFileMissing) }
        // Nothing but the range goes to storage (no token, no visit header).
        let req = HTTPRequest(method: "PUT", url: session.sessionURL,
                              headers: ["Content-Range": "bytes \(range.lowerBound)-\(range.upperBound - 1)/\(session.bytes)",
                                        "Content-Length": String(range.count)],
                              body: body)
        let resp: HTTPResponse
        do { resp = try await api.client.send(req) } catch { throw ServerError(code: .uploadNetwork) }
        return try Self.chunkOutcome(resp)
    }

    /// 308 with "Range: bytes=0-N" → committed N+1 (no Range → 0); 200/201 → complete; 404/410 → session gone;
    /// 400 BadDigest → checksum mismatch (the finished object's MD5 differs); anything else → storage unavailable.
    public static func chunkOutcome(_ r: HTTPResponse) throws -> ChunkOutcome {
        try chunkOutcome(status: r.status, rangeHeader: r.headers.first { $0.key.lowercased() == "range" }?.value,
                         body: r.body)
    }

    /// The one reading of a storage answer to a chunk or offset query, shared by this foreground transport and the
    /// app's background chunk transport, so both agree (review C): a refused MD5 is never mistaken for a network drop.
    /// 412 (a precondition failed: the object is already there with other content) counts as a checksum mismatch.
    public static func chunkOutcome(status: Int, rangeHeader: String?, body: Data) throws -> ChunkOutcome {
        switch status {
        case 308: return .committed(bytes: committedBytes(rangeHeader: rangeHeader))
        case 200, 201: return .complete
        case 404, 410: return .sessionGone
        case 400 where String(decoding: body.prefix(64 * 1024), as: UTF8.self).contains("BadDigest"):
            throw ServerError(code: .uploadChecksumMismatch)
        case 412: throw ServerError(code: .uploadChecksumMismatch)
        default: throw ServerError(code: .storageUnavailable)
        }
    }

    /// "bytes=0-1048575" → 1048576. Missing or unreadable → 0 (storage has nothing we can count on).
    public static func committedBytes(rangeHeader: String?) -> Int64 {
        guard let h = rangeHeader?.trimmingCharacters(in: .whitespaces), h.hasPrefix("bytes=") else { return 0 }
        let parts = h.dropFirst("bytes=".count).split(separator: "-")
        guard parts.count == 2, Int64(parts[0]) == 0, let last = Int64(parts[1]), last >= 0 else { return 0 }
        return last + 1
    }
}
