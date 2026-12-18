import CaptureCore
import CaptureModels
import Foundation

// "Sign in with Google" in the app (docs/GOOGLE_SIGNIN.md). The app opens Google's own page (the app's version uses
// ASWebAuthenticationSession), Google sends the browser back with a one-time code, and our server finishes the
// sign-in with the Hub. PKCE (RFC 7636): only this app, holding the verifier, can use that code.

/// Opens Google's page and returns the address Google sent the browser back to.
public protocol GoogleAuthorizer: Sendable {
    /// Throws `GoogleAuthCancelled` when the person closed the page.
    func authorize(url: URL, callbackScheme: String) async throws -> URL
}

public struct GoogleAuthCancelled: Error, Equatable {
    public init() {}
}

/// One sign-in attempt: a fresh verifier and state, the page address, and reading Google's answer.
public struct GoogleOAuthRequest: Sendable {
    public let config: GoogleSignInConfig
    /// PKCE code verifier: 43 characters, sent to our server only, never to Google's page.
    public let verifier: String
    /// Ties Google's answer to this attempt.
    public let state: String

    public init(config: GoogleSignInConfig, verifier: String = GoogleOAuthRequest.random(32),
                state: String = GoogleOAuthRequest.random(16)) {
        self.config = config; self.verifier = verifier; self.state = state
    }

    /// URL-safe random text from `bytes` random bytes (the system's secure generator).
    public static func random(_ bytes: Int) -> String {
        var g = SystemRandomNumberGenerator()
        return base64URL(Data((0..<bytes).map { _ in UInt8.random(in: .min ... .max, using: &g) }))
    }

    static func base64URL(_ d: Data) -> String {
        d.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    /// SHA-256 of the verifier (PKCE "S256"). The package's own SHA-256: CryptoKit is Apple-only and CI also builds on Linux.
    public var challenge: String { Self.base64URL(Data(SHA256Hasher.hash(Data(verifier.utf8)))) }

    /// Google's page, with the typed email suggested (`login_hint`), as Delivery Hub does.
    public func pageURL(loginHint: String) -> URL {
        var c = URLComponents(url: config.authURL, resolvingAgainstBaseURL: false)!
        c.queryItems = [
            URLQueryItem(name: "client_id", value: config.clientID),
            URLQueryItem(name: "redirect_uri", value: config.redirectURI),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "scope", value: "openid email profile"),
            URLQueryItem(name: "code_challenge", value: challenge),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "state", value: state),
            URLQueryItem(name: "login_hint", value: loginHint),
        ]
        return c.url!
    }

    public enum Answer: Equatable { case code(String), cancelled, failed }

    /// Google's answer: the code (only with this attempt's state and on our own address), "cancelled", or "failed".
    public func read(_ callback: URL) -> Answer {
        guard callback.scheme?.lowercased() == config.callbackScheme.lowercased(),
              let items = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems else { return .failed }
        let v = { (name: String) in items.first { $0.name == name }?.value }
        if v("error") == "access_denied" { return .cancelled }
        guard v("state") == state, let code = v("code"), !code.isEmpty else { return .failed }
        return .code(code)
    }
}
