import CaptureModels
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

// Requests and responses per contracts/api/openapi.yaml, over an injectable HTTP client (tests use a fake; the app
// uses URLSession; background uploads use the iOS background session in ios/App/Platform).

public struct HTTPRequest: Equatable, Sendable {
    public var method: String
    public var url: URL
    public var headers: [String: String]
    public var body: Data?
    public init(method: String, url: URL, headers: [String: String] = [:], body: Data? = nil) {
        self.method = method; self.url = url; self.headers = headers; self.body = body
    }
}

public struct HTTPResponse: Equatable, Sendable {
    public var status: Int
    public var headers: [String: String]
    public var body: Data
    public init(status: Int, headers: [String: String] = [:], body: Data = Data()) {
        self.status = status; self.headers = headers; self.body = body
    }
}

/// Sends requests. Throw for "no answer" (offline, timeout); return the response for any HTTP status.
public protocol HTTPClient: Sendable {
    func send(_ request: HTTPRequest) async throws -> HTTPResponse
    /// Same, with the body streamed from a file (large photos and scans are never loaded whole).
    func upload(_ request: HTTPRequest, fromFile file: URL) async throws -> HTTPResponse
}

/// Foreground URLSession client (FoundationNetworking on Linux).
public final class URLSessionHTTPClient: HTTPClient, @unchecked Sendable {
    private let session: URLSession
    /// The default session is ephemeral (no disk cache, no cookies) and refuses redirects (AS-4): a redirect answer
    /// comes back to the caller as a 3xx status, which maps to an error.
    public init(session: URLSession = URLSession(configuration: .ephemeral, delegate: NoRedirectDelegate(),
                                                 delegateQueue: nil)) { self.session = session }
    var sessionRefusesRedirects: Bool { session.delegate is NoRedirectDelegate }

    static func urlRequest(_ r: HTTPRequest) -> URLRequest {
        var u = URLRequest(url: r.url)
        u.httpMethod = r.method
        for (k, v) in r.headers { u.setValue(v, forHTTPHeaderField: k) }
        return u
    }

    static func response(_ data: Data?, _ resp: URLResponse?, _ error: Error?) throws -> HTTPResponse {
        if let error { throw error }
        guard let http = resp as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        var headers: [String: String] = [:]
        for (k, v) in http.allHeaderFields { headers["\(k)".lowercased()] = "\(v)" }
        return HTTPResponse(status: http.statusCode, headers: headers, body: data ?? Data())
    }

    public func send(_ request: HTTPRequest) async throws -> HTTPResponse {
        var u = Self.urlRequest(request)
        u.httpBody = request.body
        let s = session
        return try await withCheckedThrowingContinuation { cont in
            s.dataTask(with: u) { d, r, e in cont.resume(with: Result { try Self.response(d, r, e) }) }.resume()
        }
    }

    public func upload(_ request: HTTPRequest, fromFile file: URL) async throws -> HTTPResponse {
        let u = Self.urlRequest(request)
        let s = session
        return try await withCheckedThrowingContinuation { cont in
            s.uploadTask(with: u, fromFile: file) { d, r, e in cont.resume(with: Result { try Self.response(d, r, e) }) }
                .resume()
        }
    }
}

/// Shared request building and error mapping for our server.
struct APIRequester: Sendable {
    let baseURL: URL
    let appVersion: String
    let client: HTTPClient
    let policy: TransportPolicy
    let accessToken: @Sendable () async -> String?

    static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return e
    }()

    func url(_ path: String, query: [String: String] = [:]) -> URL {
        var c = URLComponents(url: baseURL.appendingPathComponent(path), resolvingAgainstBaseURL: false)!
        if !query.isEmpty { c.queryItems = query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) } }
        return c.url!
    }

    /// Send and return the body of a 2xx answer; anything else becomes a `ServerError` with a contract code.
    func call(_ method: String, _ path: String, query: [String: String] = [:], body: Data? = nil,
              visitID: String? = nil, authenticated: Bool = true, fallback: ErrorCode? = nil) async throws -> Data {
        // X-Job-Types 2: this build reads every job type of D-JT-2; without it the server sends only the first four (D-JT-7).
        var h = ["X-App-Version": appVersion, "Accept": "application/json", "X-Job-Types": "2"]
        if let v = visitID { h["X-Visit-Id"] = v }
        if body != nil { h["Content-Type"] = "application/json" }
        // Release: never plain http, so neither the token nor the email goes over the air unencrypted (AS-3).
        guard policy.allows(baseURL) else { throw ServerError(code: .networkUnavailable) }
        if authenticated {
            guard let t = await accessToken() else { throw ServerError(code: .authSessionExpired) }
            h["Authorization"] = "Bearer \(t)"
        }
        let resp: HTTPResponse
        do { resp = try await client.send(HTTPRequest(method: method, url: url(path, query: query), headers: h, body: body)) } catch {
            throw ServerError(code: .uploadNetwork)
        }
        guard (200..<300).contains(resp.status) else { throw Self.error(resp, fallback: fallback) }
        return resp.body
    }

    static func error(_ r: HTTPResponse, fallback: ErrorCode?) -> ServerError {
        if let b = try? JSONDecoder().decode(APIErrorBody.self, from: r.body) {
            return ServerError(code: ErrorCode(rawValue: b.error.code) ?? fallbackCode(r.status, fallback),
                               requestID: b.error.requestID, details: b.error.details ?? [])
        }
        return ServerError(code: fallbackCode(r.status, fallback))
    }

    static func fallbackCode(_ status: Int, _ fallback: ErrorCode?) -> ErrorCode {
        switch status {
        case 401: return .authSessionExpired
        case 429: return .authRateLimited
        case 500...: return .serverError
        default: return fallback ?? .badRequest
        }
    }

    func decode<T: Decodable>(_ type: T.Type, _ data: Data) throws -> T {
        do { return try JSONDecoder().decode(type, from: data) } catch { throw ServerError(code: .serverError) }
    }
}

/// The app's calls to our server (`ServerAPI`), plus POST /logs.
public final class HTTPServerAPI: ServerAPI, LogSender, @unchecked Sendable {
    let api: APIRequester

    /// `baseURL` ends in `/v1`. `accessToken` returns the current session token (nil = signed out).
    public init(baseURL: URL, appVersion: String, client: HTTPClient = URLSessionHTTPClient(),
                policy: TransportPolicy = .release, accessToken: @escaping @Sendable () async -> String?) {
        api = APIRequester(baseURL: baseURL, appVersion: appVersion, client: client, policy: policy,
                           accessToken: accessToken)
    }

    private func body(_ o: [String: String]) -> Data { (try? APIRequester.encoder.encode(o)) ?? Data() }

    public func sendCode(email: String) async throws {
        _ = try await api.call("POST", "auth/code/send", body: body(["email": email]), authenticated: false)
    }

    public func verifyCode(email: String, code: String, deviceID: String) async throws -> SessionTokens {
        let d = try await api.call("POST", "auth/code/verify",
                                   body: body(["email": email, "code": code, "device_id": deviceID]),
                                   authenticated: false, fallback: .authCodeInvalid)
        return try api.decode(SessionTokens.self, d)
    }

    private struct MethodAnswer: Decodable { var method: String; var google: GoogleSignInConfig? }

    public func signInMethod(email: String) async throws -> SignInMethod {
        let a = try api.decode(MethodAnswer.self, try await api.call("POST", "auth/method", body: body(["email": email]),
                                                                     authenticated: false))
        if a.method == "google", let g = a.google { return .google(g) }
        return .code
    }

    public func signInWithGoogle(email: String, code: String, codeVerifier: String, deviceID: String) async throws -> SessionTokens {
        let d = try await api.call("POST", "auth/google",
                                   body: body(["email": email, "code": code, "code_verifier": codeVerifier, "device_id": deviceID]),
                                   authenticated: false, fallback: .authCodeInvalid)
        return try api.decode(SessionTokens.self, d)
    }

    public func refresh(refreshToken: String) async throws -> SessionTokens {
        let d = try await api.call("POST", "auth/refresh", body: body(["refresh_token": refreshToken]),
                                   authenticated: false)
        return try api.decode(SessionTokens.self, d)
    }

    private struct ProjectList: Decodable { var projects: [ProjectSummary] }

    public func projects() async throws -> [ProjectSummary] {
        try api.decode(ProjectList.self, try await api.call("GET", "projects")).projects
    }

    public func project(_ projectNumber: String) async throws -> ProjectDetail {
        try api.decode(ProjectDetail.self, try await api.call("GET", "projects/\(projectNumber)",
                                                              fallback: .hubProjectNotFound))
    }

    private struct FileURL: Decodable { var url: String }

    public func fileDownloadURL(projectNumber: String, fileID: String) async throws -> URL {
        let r = try api.decode(FileURL.self, try await api.call("GET", "projects/\(projectNumber)/files/\(fileID)",
                                                               fallback: .hubFileUnavailable))
        guard let u = URL(string: r.url) else { throw ServerError(code: .hubFileUnavailable) }
        return u
    }

    public func checklist(projectNumber: String, jobType: JobType) async throws -> ChecklistResponse {
        try api.decode(ChecklistResponse.self, try await api.call("GET", "projects/\(projectNumber)/checklist",
                                                                  query: ["jobType": jobType.rawValue]))
    }

    private struct LogBody: Encodable { var entries: [LogEntry] }

    public func postLogs(_ entries: [LogEntry]) async throws {
        _ = try await api.call("POST", "logs", body: try APIRequester.encoder.encode(LogBody(entries: entries)))
    }
}

/// The upload calls to our server and the PUTs to cloud storage.
public final class HTTPUploadTransport: UploadTransport, @unchecked Sendable {
    let api: APIRequester

    public init(baseURL: URL, appVersion: String, client: HTTPClient = URLSessionHTTPClient(),
                policy: TransportPolicy = .release, accessToken: @escaping @Sendable () async -> String?) {
        api = APIRequester(baseURL: baseURL, appVersion: appVersion, client: client, policy: policy,
                           accessToken: accessToken)
    }

    public func registerVisit(_ request: RegisterVisitRequest) async throws -> RemoteVisitStatus {
        let d = try await api.call("POST", "visits", body: try APIRequester.encoder.encode(request),
                                   visitID: request.visitID)
        return try api.decode(RemoteVisitStatus.self, d)
    }

    private struct FilesBody: Encodable { var files: [FileToUpload] }
    private struct URLsBody: Decodable { var urls: [UploadURL] }

    public func requestUploadURLs(visitID: String, files: [FileToUpload]) async throws -> [UploadURL] {
        precondition(files.count <= UploadQueue.batchSize, "at most 50 files per request")
        let d = try await api.call("POST", "visits/\(visitID)/upload-urls",
                                   body: try APIRequester.encoder.encode(FilesBody(files: files)), visitID: visitID)
        return try api.decode(URLsBody.self, d).urls
    }

    public func put(fileAt url: URL, to target: UploadURL, visitID: String) async throws -> PutOutcome {
        guard let dest = URL(string: target.url), api.policy.allows(dest) else { throw ServerError(code: .uploadUrlExpired) }
        // Exactly the signed headers; nothing else goes to cloud storage (no token, no visit header).
        let req = HTTPRequest(method: target.method, url: dest, headers: target.headers)
        let resp: HTTPResponse
        do { resp = try await api.client.upload(req, fromFile: url) } catch { throw ServerError(code: .uploadNetwork) }
        return try Self.putOutcome(resp)
    }

    /// Cloud storage answers: 200/201 stored; 412 already there; MD5 mismatch; expired or bad signature.
    public static func putOutcome(_ r: HTTPResponse) throws -> PutOutcome {
        let text = String(decoding: r.body, as: UTF8.self)
        switch r.status {
        case 200, 201: return .stored
        case 412: return .alreadyExists
        case 400 where text.contains("BadDigest") || text.contains("InvalidDigest"):
            throw ServerError(code: .uploadChecksumMismatch)
        case 400 where text.contains("ExpiredToken") || text.lowercased().contains("expired"):
            throw ServerError(code: .uploadUrlExpired)
        case 401, 403: throw ServerError(code: .uploadUrlExpired)
        case 413: throw ServerError(code: .uploadFileTooLarge)
        default: throw ServerError(code: .storageUnavailable)
        }
    }

    private struct PathsBody: Encodable { var paths: [String] }
    private struct FilesStatus: Decodable { var files: [RemoteFileStatus] }

    public func verify(visitID: String, paths: [String]) async throws -> [RemoteFileStatus] {
        let d = try await api.call("POST", "visits/\(visitID)/verify",
                                   body: try APIRequester.encoder.encode(PathsBody(paths: paths)), visitID: visitID)
        return try api.decode(FilesStatus.self, d).files
    }

    public func finalize(visitID: String, manifest: Data) async throws -> RemoteVisitStatus {
        guard let m = try? JSONDecoder().decode(JSONValue.self, from: manifest) else {
            throw ServerError(code: .packageInvalid)
        }
        let d = try await api.call("POST", "visits/\(visitID)/finalize",
                                   body: try APIRequester.encoder.encode(["manifest": m]), visitID: visitID,
                                   fallback: .manifestExists)
        return try api.decode(RemoteVisitStatus.self, d)
    }

    public func status(visitID: String) async throws -> RemoteVisitStatus {
        try api.decode(RemoteVisitStatus.self, try await api.call("GET", "visits/\(visitID)", visitID: visitID,
                                                                  fallback: .visitNotFound))
    }
}
