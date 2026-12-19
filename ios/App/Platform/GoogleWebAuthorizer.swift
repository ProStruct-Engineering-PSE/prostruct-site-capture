import AuthenticationServices
import UIKit
import VisitFlow

/// Google's sign-in page in Apple's secure sign-in sheet (ASWebAuthenticationSession), as banking and work apps do.
/// It shares Safari's sign-ins, so someone already signed in to Google in Safari only taps their account. The app
/// never sees the Google password: only the one-time code Google sends back (docs/GOOGLE_SIGNIN.md).
@MainActor
final class GoogleWebAuthorizer: NSObject, GoogleAuthorizer, ASWebAuthenticationPresentationContextProviding {
    /// Kept while the sheet is open (the system does not keep it).
    private var session: ASWebAuthenticationSession?

    func authorize(url: URL, callbackScheme: String) async throws -> URL {
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<URL, Error>) in
            let s = ASWebAuthenticationSession(url: url, callbackURLScheme: callbackScheme) { [weak self] callback, error in
                Task { @MainActor in self?.session = nil }
                if let callback { return done.resume(returning: callback) }
                if let e = error as? ASWebAuthenticationSessionError, e.code == .canceledLogin {
                    return done.resume(throwing: GoogleAuthCancelled())
                }
                done.resume(throwing: error ?? GoogleAuthCancelled())
            }
            s.presentationContextProvider = self
            s.prefersEphemeralWebBrowserSession = false
            session = s
            if !s.start() {
                session = nil
                done.resume(throwing: GoogleAuthCancelled())
            }
        }
    }

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows).first { $0.isKeyWindow } ?? ASPresentationAnchor()
    }
}
