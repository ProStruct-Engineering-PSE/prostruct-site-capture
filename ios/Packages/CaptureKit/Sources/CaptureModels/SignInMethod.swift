import Foundation

/// How an email signs in (POST /auth/method), as Delivery Hub decides it: Google emails with "Sign in with Google",
/// everyone else with a code by email (docs/GOOGLE_SIGNIN.md).
public enum SignInMethod: Equatable, Sendable {
    case code
    case google(GoogleSignInConfig)
}

/// What the app needs to open Google's sign-in page. Nothing secret: the client ID is public.
public struct GoogleSignInConfig: Codable, Equatable, Sendable {
    public var clientID: String
    public var authURL: URL
    public var redirectURI: String
    public var callbackScheme: String
    public init(clientID: String, authURL: URL, redirectURI: String, callbackScheme: String) {
        self.clientID = clientID; self.authURL = authURL; self.redirectURI = redirectURI; self.callbackScheme = callbackScheme
    }
    enum CodingKeys: String, CodingKey {
        case clientID = "client_id", authURL = "auth_url", redirectURI = "redirect_uri", callbackScheme = "callback_scheme"
    }
}

/// Google sign-in calls. Default: email code only (the demo server and test fakes need nothing).
public extension ServerAPI {
    func signInMethod(email: String) async throws -> SignInMethod { .code }
    func signInWithGoogle(email: String, code: String, codeVerifier: String, deviceID: String) async throws -> SessionTokens {
        throw ServerError(code: .authNotAllowed)
    }
}
