import CaptureModels
import Foundation
import XCTest
@testable import CaptureCore
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// B6 app security review (docs/SECURITY_REVIEW.md, section "App"). Each test was written to fail before its fix.
final class AppSecurityReviewTests: XCTestCase {
    var root: URL!
    override func setUp() { root = tempDir() }
    override func tearDown() { try? FileManager.default.removeItem(at: root) }

    // MARK: AS-1 the app log never keeps signed URLs, query secrets or client drawing names

    func testAS1_signedURLsAreMaskedInLogText() {
        let gcs = "PUT failed https://storage.googleapis.com/bucket/0000000001/V20261218-K7Q2M9XA/photos/IMG_001.jpg"
            + "?X-Goog-Algorithm=GOOG4-RSA-SHA256&X-Goog-Credential=sa%40proj.iam&X-Goog-Signature=abc123def"
        let out = LogScrubber.scrub(gcs)
        XCTAssertFalse(out.contains("X-Goog-Signature"), out)
        XCTAssertFalse(out.contains("abc123def"), out)
        XCTAssertFalse(out.contains("bucket/0000000001"), out)
        XCTAssertTrue(out.hasPrefix("PUT failed [url]"), out)
        // Our own server's short-lived download links carry their signature in the query too.
        let local = LogScrubber.scrub("GET http://192.168.1.10:8080/v1/_files/abc?exp=1&sig=SECRETSIG done")
        XCTAssertFalse(local.contains("SECRETSIG"), local)
        // A query secret outside a URL ("token=..." in an error text).
        let kv = LogScrubber.scrub("refresh failed: refresh_token=RT-SECRET-1234567890&x=1, sig=ZZZ")
        XCTAssertFalse(kv.contains("RT-SECRET"), kv)
        XCTAssertFalse(kv.contains("ZZZ"), kv)
    }

    func testAS1_urlAndSignatureFieldsAreDropped() {
        let out = LogScrubber.scrub(fields: ["url": .string("https://x.invalid/a?b=c"), "signed_url": .string("x"),
                                             "download_url": .string("x"), "signature": .string("x"),
                                             "path": .string("photos/IMG_001.jpg")])
        XCTAssertEqual(Set(out.keys), ["path"])
    }

    func testAS1_clientDrawingFileNamesAreMasked() {
        // Hub file names often carry the client's name or address. Our own package paths stay readable.
        let out = LogScrubber.scrub("could not open Smith_Residence_Permit_Set.pdf (2 of 3)")
        XCTAssertFalse(out.contains("Smith"), out)
        XCTAssertEqual(out, "could not open [file] (2 of 3)")
        XCTAssertEqual(LogScrubber.scrub("Jones Kitchen Remodel rev2.DWG"), "Jones Kitchen Remodel [file]")
        XCTAssertEqual(LogScrubber.scrub("photos/IMG_001.jpg scans/R1.usdz notes/NOTE_001.m4a"),
                       "photos/IMG_001.jpg scans/R1.usdz notes/NOTE_001.m4a")
        let fields = LogScrubber.scrub(fields: ["file_name": .string("x"), "filename": .string("x"),
                                                "label": .string("Smith plans"), "original_name": .string("x"),
                                                "file_id": .string("F1")])
        XCTAssertEqual(Set(fields.keys), ["file_id"])
    }

    // MARK: AS-2 package paths: same rule as the server

    func testAS2_relativePathRefusesWhatTheServerRefuses() {
        let bad = ["photos/IMG\u{0}_001.jpg", "photos\\..\\x", "photos/IMG 001.jpg", "photos/ＩＭＧ.jpg", "manifest.json",
                   "photos/" + String(repeating: "a", count: 121) + ".jpg",
                   String(repeating: "a/", count: 151) + "b", "files/.tmp/x", "~/x", "photos/IMG_001.jpg\n"]
        for p in bad { XCTAssertThrowsError(try RelativePath.validate(p), p.debugDescription) }
        for p in ["photos/IMG_001.jpg", "notes/NOTE_001.m4a", "scans/R1.usdz", "floorplan_model_L1.usdz", "photos/IMG_001.json"] {
            XCTAssertNoThrow(try RelativePath.validate(p), p)
        }
    }

    func testAS2_aDraftPathThatLeavesTheVisitFolderIsNeverPackaged() throws {
        let store = VisitStore(root: root.appendingPathComponent("Visits"))
        var d = try sampleDraft()
        // A journal or base.json that names a file outside the visit folder (corrupted, or an old app's bug).
        let secret = root.appendingPathComponent("Visits").appendingPathComponent("engineer.json")
        try FileManager.default.createDirectory(at: secret.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("not package data".utf8).write(to: secret)
        d.photos[0].file = "../../engineer.json"
        let s = try store.create(d)
        for path in try sampleBinaries() { try s.importFile(from: samplePackage.appendingPathComponent(path), to: path) }
        XCTAssertFalse(PackageChecker.check(draft: s.draft, fileExists: { s.hasFile($0) }).isEmpty)
        XCTAssertThrowsError(try PackageAssembler.sealAndAssemble(session: s, endedAt: "2026-12-18T18:00:00Z",
                                                                  timeZone: TimeZone(identifier: "UTC")!))
        XCTAssertFalse(s.hasFile("../../engineer.json") && s.draft.state == .sealed)
    }

    // MARK: AS-3 transport: Release never sends anything over plain http, never reads local files from the server

    func testAS3_transportPolicyRefusesPlainHTTPInRelease() {
        let rel = TransportPolicy.release, dev = TransportPolicy.debug
        let https = URL(string: "https://storage.googleapis.com/b/o?X-Goog-Signature=x")!
        let http = URL(string: "http://192.168.1.10:8080/v1/_upload/x")!
        XCTAssertTrue(rel.allows(https)); XCTAssertFalse(rel.allows(http))
        XCTAssertTrue(dev.allows(https)); XCTAssertTrue(dev.allows(http))
        for s in ["file:///etc/passwd", "ftp://x.invalid/a", "https://user:pw@x.invalid/a", "data:text/plain,hi", "https:///nohost"] {
            let u = URL(string: s)!
            XCTAssertFalse(rel.allows(u), s); XCTAssertFalse(dev.allows(u), s)
        }
    }

    func testAS3_uploadTransportRefusesAPlainHTTPTargetInRelease() async throws {
        let client = RecordingClient()
        let t = HTTPUploadTransport(baseURL: URL(string: "https://api.invalid/v1")!, appVersion: "1", client: client,
                                    policy: .release, accessToken: { "T" })
        let file = root.appendingPathComponent("f.bin")
        try Data("x".utf8).write(to: file)
        let target = UploadURL(path: "photos/IMG_001.jpg", url: "http://evil.invalid/put", method: "PUT", headers: [:],
                               expiresAt: "2026-12-18T18:00:00Z")
        do {
            _ = try await t.put(fileAt: file, to: target, visitID: "V20261218-K7Q2M9XA")
            XCTFail("a plain-http PUT target must be refused in Release")
        } catch let e as ServerError {
            XCTAssertEqual(e.code, .uploadUrlExpired)
        }
        XCTAssertEqual(client.requests.count, 0)
    }

    func testAS3_apiClientRefusesAPlainHTTPServerInRelease() async throws {
        let client = RecordingClient()
        let api = HTTPServerAPI(baseURL: URL(string: "http://192.168.1.10:8080/v1")!, appVersion: "1", client: client,
                                policy: .release, accessToken: { "SECRET-ACCESS" })
        do { _ = try await api.projects(); XCTFail("must refuse") } catch {}
        do { try await api.sendCode(email: "a@b.invalid"); XCTFail("must refuse") } catch {}
        XCTAssertEqual(client.requests.count, 0, "nothing, and no token, goes over plain http")
    }

    // MARK: AS-4 the foreground client never follows a redirect (the bearer token would go with it)

    func testAS4_foregroundClientRefusesRedirects() {
        let delegate = NoRedirectDelegate()
        let session = URLSession(configuration: .ephemeral)
        let task = session.dataTask(with: URL(string: "https://api.invalid/v1/projects")!)
        let response = HTTPURLResponse(url: URL(string: "https://api.invalid/v1/projects")!, statusCode: 302,
                                       httpVersion: nil, headerFields: ["Location": "https://elsewhere.invalid/"])!
        final class Box: @unchecked Sendable { var called = false; var next: URLRequest? }
        let box = Box()
        delegate.urlSession(session, task: task, willPerformHTTPRedirection: response,
                            newRequest: URLRequest(url: URL(string: "https://elsewhere.invalid/")!)) {
            box.called = true; box.next = $0
        }
        XCTAssertTrue(box.called)
        XCTAssertNil(box.next)
        XCTAssertTrue(URLSessionHTTPClient().sessionRefusesRedirects)
    }
}

/// Records requests and answers 200 with an empty JSON list.
final class RecordingClient: HTTPClient, @unchecked Sendable {
    private let lock = NSLock()
    private var _requests: [HTTPRequest] = []
    var requests: [HTTPRequest] { lock.lock(); defer { lock.unlock() }; return _requests }
    private func record(_ r: HTTPRequest) { lock.lock(); _requests.append(r); lock.unlock() }
    func send(_ request: HTTPRequest) async throws -> HTTPResponse {
        record(request)
        return HTTPResponse(status: 200, body: Data(#"{"projects":[]}"#.utf8))
    }
    func upload(_ request: HTTPRequest, fromFile file: URL) async throws -> HTTPResponse {
        record(request)
        return HTTPResponse(status: 200)
    }
}
