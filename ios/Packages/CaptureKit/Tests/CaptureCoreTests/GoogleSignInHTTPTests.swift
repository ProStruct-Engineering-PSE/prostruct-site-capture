import CaptureCore
import CaptureModels
import Foundation
import XCTest

/// POST /auth/method and /auth/google as the API contract has them (contracts/api/openapi.yaml). Made-up values only.
final class GoogleSignInHTTPTests: XCTestCase {
    let base = URL(string: "https://site-capture.example/v1")!

    func testMethodAnswerIsReadAndGoogleSignInSendsTheContractFields() async throws {
        let c = FakeHTTPClient()
        c.handler = { r in
            switch r.url.path {
            case "/v1/auth/method":
                return jsonBody(["method": "google", "google": [
                    "client_id": "123-abc.apps.googleusercontent.com", "auth_url": "https://accounts.google.com/o/oauth2/v2/auth",
                    "redirect_uri": "com.googleusercontent.apps.123-abc:/oauth2redirect",
                    "callback_scheme": "com.googleusercontent.apps.123-abc"]])
            case "/v1/auth/google": return errorBody("AUTH_NOT_ALLOWED", status: 403)
            default: return jsonBody([:])
            }
        }
        let a = HTTPServerAPI(baseURL: base, appVersion: "0.1.0", client: c, accessToken: { nil })
        let m = try await a.signInMethod(email: "jane@example.invalid")
        XCTAssertEqual(m, .google(GoogleSignInConfig(
            clientID: "123-abc.apps.googleusercontent.com", authURL: URL(string: "https://accounts.google.com/o/oauth2/v2/auth")!,
            redirectURI: "com.googleusercontent.apps.123-abc:/oauth2redirect", callbackScheme: "com.googleusercontent.apps.123-abc")))
        do {
            _ = try await a.signInWithGoogle(email: "jane@example.invalid", code: "4/c", codeVerifier: String(repeating: "v", count: 43),
                                             deviceID: "install-1")
            XCTFail("refused")
        } catch let e as ServerError {
            XCTAssertEqual(e.code, .authNotAllowed)
        }
        let sent = try JSONSerialization.jsonObject(with: c.requests[1].body ?? Data()) as! [String: String]
        XCTAssertEqual(Set(sent.keys), ["email", "code", "code_verifier", "device_id"])
        XCTAssertNil(c.requests[1].headers["Authorization"], "sign-in calls carry no session")

        c.handler = { _ in jsonBody(["method": "code"]) }
        let code = try await a.signInMethod(email: "x@example.invalid")
        XCTAssertEqual(code, .code)
    }
}
