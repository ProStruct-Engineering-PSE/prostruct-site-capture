import CaptureCore
import CaptureModels
import Foundation
import XCTest
@testable import VisitFlow

/// "Sign in with Google" in the app, with a fake server and a fake Google page. Made-up emails and ids only.
final class GoogleSignInTests: XCTestCase {
    static let config = GoogleSignInConfig(
        clientID: "123-abc.apps.googleusercontent.com",
        authURL: URL(string: "https://accounts.google.com/o/oauth2/v2/auth")!,
        redirectURI: "com.googleusercontent.apps.123-abc:/oauth2redirect",
        callbackScheme: "com.googleusercontent.apps.123-abc")

    /// The demo server, plus Google answers chosen by the test.
    final class FakeAPI: ServerAPI, @unchecked Sendable {
        let demo = DemoServerAPI(fileDirectory: tempDir())
        var method: SignInMethod = .google(GoogleSignInTests.config)
        var methodFails = false
        var googleError: ServerError?
        var googleCalls: [(email: String, code: String, verifier: String)] = []
        var codesSent: [String] = []
        func signInMethod(email: String) async throws -> SignInMethod {
            if methodFails { throw ServerError(code: .uploadNetwork) }
            return method
        }
        func signInWithGoogle(email: String, code: String, codeVerifier: String, deviceID: String) async throws -> SessionTokens {
            googleCalls.append((email, code, codeVerifier))
            if let e = googleError { throw e }
            return try await demo.verifyCode(email: email, code: "123456", deviceID: deviceID)
        }
        func sendCode(email: String) async throws { codesSent.append(email) }
        func verifyCode(email: String, code: String, deviceID: String) async throws -> SessionTokens {
            try await demo.verifyCode(email: email, code: code, deviceID: deviceID)
        }
        func refresh(refreshToken: String) async throws -> SessionTokens { try await demo.refresh(refreshToken: refreshToken) }
        func projects() async throws -> [ProjectSummary] { try await demo.projects() }
        func project(_ n: String) async throws -> ProjectDetail { try await demo.project(n) }
        func fileDownloadURL(projectNumber: String, fileID: String) async throws -> URL {
            try await demo.fileDownloadURL(projectNumber: projectNumber, fileID: fileID)
        }
        func checklist(projectNumber: String, jobType: JobType) async throws -> ChecklistResponse {
            try await demo.checklist(projectNumber: projectNumber, jobType: jobType)
        }
    }

    /// Google's page: answers with the URL the test builds from the page address it was given.
    final class FakePage: GoogleAuthorizer, @unchecked Sendable {
        var answer: (URL) -> URL? = { page in
            let state = URLComponents(url: page, resolvingAgainstBaseURL: false)!.queryItems!.first { $0.name == "state" }!.value!
            return URL(string: "com.googleusercontent.apps.123-abc:/oauth2redirect?code=4/fake-code&state=\(state)")
        }
        var opened: [URL] = []
        func authorize(url: URL, callbackScheme: String) async throws -> URL {
            opened.append(url)
            XCTAssertEqual(callbackScheme, GoogleSignInTests.config.callbackScheme)
            guard let u = answer(url) else { throw GoogleAuthCancelled() }
            return u
        }
    }

    func make() -> (SignInModel, FakeAPI, SessionKeeper, MemoryFlowLog) {
        let log = MemoryFlowLog()
        let keeper = SessionKeeper(tokens: MemoryTokenStore(), records: MemoryEngineerRecordStore(), log: log)
        let api = FakeAPI()
        return (SignInModel(api: api, server: .demo, keeper: keeper, deviceID: "install-1", log: log), api, keeper, log)
    }

    func testGoogleEmailGetsTheGoogleButtonAndSignsIn() async {
        let (m, api, keeper, log) = make()
        await m.continueWith(email: " Jane.Doe@Example.invalid ")
        XCTAssertEqual(m.step, .google(email: "jane.doe@example.invalid", config: Self.config))
        XCTAssertEqual(api.codesSent, [], "no email is sent for a Google email")
        let page = FakePage()
        await m.signInWithGoogle(using: page)
        XCTAssertEqual(m.step, .signedIn(DemoServerAPI.engineer))
        XCTAssertTrue(keeper.canStartVisit)
        XCTAssertNil(m.errorMessage)
        XCTAssertEqual(api.googleCalls.count, 1)
        XCTAssertEqual(api.googleCalls[0].email, "jane.doe@example.invalid")
        XCTAssertEqual(api.googleCalls[0].code, "4/fake-code")
        // The verifier goes to our server only; Google's page gets its SHA-256 (PKCE S256).
        let q = URLComponents(url: page.opened[0], resolvingAgainstBaseURL: false)!.queryItems!
        let v = { (n: String) in q.first { $0.name == n }?.value }
        XCTAssertEqual(v("login_hint"), "jane.doe@example.invalid")
        XCTAssertEqual(v("code_challenge_method"), "S256")
        XCTAssertEqual(v("client_id"), Self.config.clientID)
        XCTAssertNil(q.first { $0.value == api.googleCalls[0].verifier })
        let expected = GoogleOAuthRequest.base64URL(Data(SHA256Hasher.hash(Data(api.googleCalls[0].verifier.utf8))))
        XCTAssertEqual(v("code_challenge"), expected)
        XCTAssertEqual(log.forbiddenFieldsLogged, [])
    }

    func testOtherEmailsAndAnUnreachableServerUseTheEmailCode() async {
        let (m, api, _, _) = make()
        api.method = .code
        await m.continueWith(email: "someone@example.invalid")
        XCTAssertEqual(m.step, .code(email: "someone@example.invalid"))
        let (m2, api2, _, _) = make()
        api2.methodFails = true
        await m2.continueWith(email: "jane@example.invalid")
        XCTAssertEqual(m2.step, .code(email: "jane@example.invalid"))
        XCTAssertEqual(api2.codesSent, ["jane@example.invalid"])
    }

    func testCodeInsteadAndStartOver() async {
        let (m, api, _, _) = make()
        await m.continueWith(email: "jane@example.invalid")
        await m.useCodeInstead()
        XCTAssertEqual(m.step, .code(email: "jane@example.invalid"))
        XCTAssertEqual(api.codesSent, ["jane@example.invalid"])
        await m.continueWith(email: "jane@example.invalid")
        m.startOver()
        XCTAssertEqual(m.step, .email)
    }

    func testClosingTheGooglePageIsNotAnError() async {
        let (m, api, _, _) = make()
        await m.continueWith(email: "jane@example.invalid")
        let page = FakePage()
        page.answer = { _ in nil }
        await m.signInWithGoogle(using: page)
        XCTAssertNil(m.errorMessage)
        XCTAssertEqual(m.step, .google(email: "jane@example.invalid", config: Self.config))
        page.answer = { _ in URL(string: "com.googleusercontent.apps.123-abc:/oauth2redirect?error=access_denied") }
        await m.signInWithGoogle(using: page)
        XCTAssertNil(m.errorMessage)
        XCTAssertEqual(api.googleCalls.count, 0)
    }

    func testAnAnswerForAnotherAttemptOrAppIsRefused() async {
        let (m, api, _, _) = make()
        await m.continueWith(email: "jane@example.invalid")
        let page = FakePage()
        page.answer = { _ in URL(string: "com.googleusercontent.apps.123-abc:/oauth2redirect?code=4/x&state=someone-elses") }
        await m.signInWithGoogle(using: page)
        XCTAssertEqual(m.errorMessage, SignInText.googleDidNotFinish)
        page.answer = { p in
            let s = URLComponents(url: p, resolvingAgainstBaseURL: false)!.queryItems!.first { $0.name == "state" }!.value!
            return URL(string: "evil-app:/oauth2redirect?code=4/x&state=\(s)")
        }
        await m.signInWithGoogle(using: page)
        XCTAssertEqual(m.errorMessage, SignInText.googleDidNotFinish)
        XCTAssertEqual(api.googleCalls.count, 0, "nothing is sent to the server")
    }

    func testPlainMessagesForTheWrongAccountNotACpAndARefusedCode() async {
        let (m, api, _, _) = make()
        await m.continueWith(email: "jane@example.invalid")
        api.googleError = ServerError(code: .authNotAllowed, details: ["google_email_mismatch"])
        await m.signInWithGoogle(using: FakePage())
        XCTAssertEqual(m.errorMessage, SignInText.pickGoogleAccount("jane@example.invalid"))
        api.googleError = ServerError(code: .authNotAllowed)
        await m.signInWithGoogle(using: FakePage())
        XCTAssertEqual(m.errorMessage, ErrorCode.authNotAllowed.userMessage)
        api.googleError = ServerError(code: .authCodeInvalid)
        await m.signInWithGoogle(using: FakePage())
        XCTAssertEqual(m.errorMessage, SignInText.googleDidNotFinish)
        api.googleError = ServerError(code: .uploadNetwork)
        await m.signInWithGoogle(using: FakePage())
        XCTAssertEqual(m.errorMessage, SignInModel.message(for: ServerError(code: .uploadNetwork)))
        XCTAssertEqual(m.step, .google(email: "jane@example.invalid", config: Self.config))
    }

    func testChallengeMatchesTheRFC7636Example() {
        // RFC 7636 appendix B: this verifier must give this challenge.
        let r = GoogleOAuthRequest(config: Self.config, verifier: "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk", state: "s")
        XCTAssertEqual(r.challenge, "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM")
    }

    func testEachAttemptHasAFreshVerifierAndState() {
        let a = GoogleOAuthRequest(config: Self.config), b = GoogleOAuthRequest(config: Self.config)
        XCTAssertNotEqual(a.verifier, b.verifier)
        XCTAssertNotEqual(a.state, b.state)
        XCTAssertEqual(a.verifier.count, 43, "PKCE needs 43-128 characters")
        XCTAssertTrue(a.verifier.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" })
    }
}
