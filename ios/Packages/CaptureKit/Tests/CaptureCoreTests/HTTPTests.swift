import CaptureModels
import Foundation
import XCTest
@testable import CaptureCore

/// Records requests and answers from a script. No network.
final class FakeHTTPClient: HTTPClient, @unchecked Sendable {
    let lock = NSLock()
    var requests: [HTTPRequest] = []
    var uploadedFiles: [URL] = []
    var handler: (HTTPRequest) throws -> HTTPResponse = { _ in HTTPResponse(status: 200, body: Data("{}".utf8)) }

    private func record(_ request: HTTPRequest, _ file: URL?) -> (HTTPRequest) throws -> HTTPResponse {
        lock.lock(); defer { lock.unlock() }
        requests.append(request)
        if let f = file { uploadedFiles.append(f) }
        return handler
    }
    func send(_ request: HTTPRequest) async throws -> HTTPResponse { try record(request, nil)(request) }
    func upload(_ request: HTTPRequest, fromFile file: URL) async throws -> HTTPResponse { try record(request, file)(request) }
}

func jsonBody(_ o: Any, status: Int = 200) -> HTTPResponse {
    HTTPResponse(status: status, body: try! JSONSerialization.data(withJSONObject: o))
}

func errorBody(_ code: String, status: Int, requestID: String = "req-1") -> HTTPResponse {
    jsonBody(["error": ["code": code, "message": "m", "retry": "never", "request_id": requestID]], status: status)
}

final class HTTPTests: XCTestCase {
    let base = URL(string: "https://site-capture.example/v1")!
    let visitID = "V20261218-K7Q2M9XA"

    func api(_ c: FakeHTTPClient, token: String? = "tok") -> HTTPServerAPI {
        HTTPServerAPI(baseURL: base, appVersion: "0.1.0", client: c, accessToken: { token })
    }
    func transport(_ c: FakeHTTPClient, token: String? = "tok") -> HTTPUploadTransport {
        HTTPUploadTransport(baseURL: base, appVersion: "0.1.0", client: c, accessToken: { token })
    }

    func body(_ r: HTTPRequest) -> [String: Any] {
        (try? JSONSerialization.jsonObject(with: r.body ?? Data()) as? [String: Any]) ?? [:]
    }

    func testServerAPIRequestsFollowTheContract() async throws {
        let c = FakeHTTPClient()
        c.handler = { r in
            switch r.url.path {
            case "/v1/projects": return jsonBody(["projects": [["project_number": "0000000001", "address": "A", "job_type": "remodel",
                                                                "job_type_source": "hub_field", "scope_summary": "S"]]])
            case "/v1/projects/0000000001/files/F1": return jsonBody(["url": "https://dl.example/x", "expires_at": "2026-12-18T19:15:00Z"])
            case "/v1/auth/code/send": return HTTPResponse(status: 202)
            case "/v1/logs": return HTTPResponse(status: 202)
            default: return jsonBody([:])
            }
        }
        let a = api(c)
        let projects = try await a.projects()
        XCTAssertEqual(projects.map(\.projectNumber), ["0000000001"])
        let u = try await a.fileDownloadURL(projectNumber: "0000000001", fileID: "F1")
        XCTAssertEqual(u.absoluteString, "https://dl.example/x")
        try await a.sendCode(email: "eng@example.com")
        try await a.postLogs([LogEntry(ts: "2026-12-18T19:00:00Z", level: .info, event: .appLaunched, visitID: nil,
                                       projectNumber: nil, code: nil, fields: [:])])
        _ = try? await a.checklist(projectNumber: "0000000001", jobType: .garageConversion)

        let r0 = c.requests[0]
        XCTAssertEqual(r0.method, "GET")
        XCTAssertEqual(r0.headers["Authorization"], "Bearer tok")
        XCTAssertEqual(r0.headers["X-App-Version"], "0.1.0")
        // D-JT-7: this build reads every job type; without the header the server sends only the first four.
        XCTAssertEqual(r0.headers["X-Job-Types"], "2")
        let send = c.requests[2]
        XCTAssertEqual(send.url.path, "/v1/auth/code/send")
        XCTAssertNil(send.headers["Authorization"], "sign-in calls carry no token")
        XCTAssertEqual(body(send)["email"] as? String, "eng@example.com")
        let logs = c.requests[3]
        XCTAssertEqual((body(logs)["entries"] as? [[String: Any]])?.first?["event"] as? String, "app.launched")
        let cl = c.requests[4]
        XCTAssertEqual(cl.url.path, "/v1/projects/0000000001/checklist")
        XCTAssertEqual(cl.url.query, "jobType=garage_conversion")
    }

    func testErrorsMapToContractCodes() async throws {
        let c = FakeHTTPClient()
        let a = api(c)
        c.handler = { _ in errorBody("AUTH_SESSION_EXPIRED", status: 401, requestID: "req-77") }
        do { _ = try await a.projects(); XCTFail() } catch let e as ServerError {
            XCTAssertEqual(e, ServerError(code: .authSessionExpired, requestID: "req-77"))
        }
        c.handler = { _ in errorBody("SOMETHING_NEW", status: 404) }
        do { _ = try await a.project("0000000001"); XCTFail() } catch let e as ServerError {
            XCTAssertEqual(e.code, .hubProjectNotFound, "unknown code: fall back by endpoint")
        }
        c.handler = { _ in HTTPResponse(status: 503, body: Data("<html>".utf8)) }
        do { _ = try await a.projects(); XCTFail() } catch let e as ServerError { XCTAssertEqual(e.code, .serverError) }
        c.handler = { _ in throw URLError(.notConnectedToInternet) }
        do { _ = try await a.projects(); XCTFail() } catch let e as ServerError { XCTAssertEqual(e.code, .uploadNetwork) }
        c.handler = { _ in jsonBody(["unexpected": true]) }
        do { _ = try await a.projects(); XCTFail() } catch let e as ServerError { XCTAssertEqual(e.code, .serverError) }
        // Signed out: no request is made.
        let before = c.requests.count
        do { _ = try await api(c, token: nil).projects(); XCTFail() } catch let e as ServerError {
            XCTAssertEqual(e.code, .authSessionExpired)
        }
        XCTAssertEqual(c.requests.count, before)
    }

    func testUploadCallsCarryVisitHeaderAndContractBodies() async throws {
        let c = FakeHTTPClient()
        let status: [String: Any] = ["visit_id": visitID, "project_number": "0000000001", "state": "registered",
                                     "files_total": 1, "files_verified": 0, "manifest_written_at": NSNull(), "files": []]
        c.handler = { r in
            switch r.url.path {
            case "/v1/visits": return jsonBody(status, status: 201)
            case "/v1/visits/\(self.visitID)/upload-urls":
                return jsonBody(["urls": [["path": "photos/IMG_001.jpg", "url": "https://storage.example/x?sig=1", "method": "PUT",
                                           "headers": ["Content-MD5": "abc==", "Content-Type": "image/jpeg",
                                                       "x-goog-if-generation-match": "0"],
                                           "expires_at": "2026-12-18T19:15:00Z"]]])
            case "/v1/visits/\(self.visitID)/verify":
                return jsonBody(["files": [["path": "photos/IMG_001.jpg", "state": "verified"]]])
            default: return jsonBody(status)
            }
        }
        let t = transport(c)
        _ = try await t.registerVisit(RegisterVisitRequest(visitID: visitID, projectNumber: "0000000001", filesTotal: 1, replaces: nil))
        let urls = try await t.requestUploadURLs(visitID: visitID, files: [
            FileToUpload(path: "photos/IMG_001.jpg", bytes: 3, sha256: String(repeating: "a", count: 64), md5Base64: "abc==",
                         contentType: "image/jpeg")])
        let v = try await t.verify(visitID: visitID, paths: ["photos/IMG_001.jpg"])
        XCTAssertEqual(v.first?.state, .verified)
        _ = try await t.finalize(visitID: visitID, manifest: Data(#"{"format":"site-capture-package"}"#.utf8))
        _ = try await t.status(visitID: visitID)

        let reg = c.requests[0]
        XCTAssertEqual(reg.headers["X-Visit-Id"], visitID)
        XCTAssertEqual(body(reg)["visit_id"] as? String, visitID)
        XCTAssertTrue(body(reg)["replaces"] is NSNull, "replaces is always sent, null when none")
        let files = body(c.requests[1])["files"] as? [[String: Any]]
        XCTAssertEqual(files?.first?["md5_base64"] as? String, "abc==")
        XCTAssertEqual(urls.first?.headers["x-goog-if-generation-match"], "0")
        XCTAssertEqual(body(c.requests[2])["paths"] as? [String], ["photos/IMG_001.jpg"])
        let fin = c.requests[3]
        XCTAssertEqual(fin.url.path, "/v1/visits/\(visitID)/finalize")
        XCTAssertEqual((body(fin)["manifest"] as? [String: Any])?["format"] as? String, "site-capture-package",
                       "the manifest goes as a JSON object")
        XCTAssertEqual(c.requests[4].method, "GET")
        for r in c.requests { XCTAssertEqual(r.headers["X-Visit-Id"], visitID); XCTAssertEqual(r.headers["X-App-Version"], "0.1.0") }
    }

    func testPutSendsExactlyTheSignedHeadersAndMapsStorageAnswers() async throws {
        let c = FakeHTTPClient()
        let t = transport(c)
        let target = decodeJSON(UploadURL.self, ["path": "photos/IMG_001.jpg", "url": "https://storage.example/x?sig=1",
                                                 "method": "PUT", "expires_at": "2026-12-18T19:15:00Z",
                                                 "headers": ["Content-MD5": "abc==", "Content-Type": "image/jpeg",
                                                             "x-goog-if-generation-match": "0"]])
        let file = URL(fileURLWithPath: "/tmp/x.jpg")
        c.handler = { _ in HTTPResponse(status: 200) }
        let ok = try await t.put(fileAt: file, to: target, visitID: visitID)
        XCTAssertEqual(ok, .stored)
        XCTAssertEqual(c.requests[0].headers, target.headers, "no token, no extra headers to cloud storage")
        XCTAssertEqual(c.requests[0].url.absoluteString, target.url)
        XCTAssertEqual(c.uploadedFiles, [file], "streamed from the file")

        func code(_ r: HTTPResponse) async -> ErrorCode? {
            c.handler = { _ in r }
            do { _ = try await t.put(fileAt: file, to: target, visitID: visitID); return nil } catch {
                return (error as? ServerError)?.code
            }
        }
        c.handler = { _ in HTTPResponse(status: 412) }
        let exists = try await t.put(fileAt: file, to: target, visitID: visitID)
        XCTAssertEqual(exists, .alreadyExists)
        let badDigest = await code(HTTPResponse(status: 400, body: Data("<Code>BadDigest</Code>".utf8)))
        XCTAssertEqual(badDigest, .uploadChecksumMismatch)
        let expired = await code(HTTPResponse(status: 400, body: Data("<Code>ExpiredToken</Code>".utf8)))
        XCTAssertEqual(expired, .uploadUrlExpired)
        let sig = await code(HTTPResponse(status: 403, body: Data("<Code>SignatureDoesNotMatch</Code>".utf8)))
        XCTAssertEqual(sig, .uploadUrlExpired)
        let busy = await code(HTTPResponse(status: 503))
        XCTAssertEqual(busy, .storageUnavailable)
        c.handler = { _ in throw URLError(.networkConnectionLost) }
        do { _ = try await t.put(fileAt: file, to: target, visitID: visitID); XCTFail() } catch let e as ServerError {
            XCTAssertEqual(e.code, .uploadNetwork)
        }
    }

    func testFinalizeConflictWithoutBodyIsManifestExists() async throws {
        let c = FakeHTTPClient()
        c.handler = { _ in HTTPResponse(status: 409) }
        do { _ = try await transport(c).finalize(visitID: visitID, manifest: Data("{}".utf8)); XCTFail() } catch let e as ServerError {
            XCTAssertEqual(e.code, .manifestExists)
        }
        c.handler = { _ in errorBody("UPLOAD_FILE_MISSING", status: 409) }
        do { _ = try await transport(c).finalize(visitID: visitID, manifest: Data("{}".utf8)); XCTFail() } catch let e as ServerError {
            XCTAssertEqual(e.code, .uploadFileMissing)
        }
    }
}
