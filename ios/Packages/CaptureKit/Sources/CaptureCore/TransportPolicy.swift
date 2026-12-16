import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Which URLs the app may talk to (B6 app security review, AS-3). Release builds: `https` only. Debug builds also
/// allow plain `http`, because the dev server runs on Talha's Mac on the local Wi-Fi. Never: `file:` and other
/// schemes, URLs without a host, URLs with a user name or password in them.
public struct TransportPolicy: Equatable, Sendable {
    public var allowPlainHTTP: Bool
    public init(allowPlainHTTP: Bool) { self.allowPlainHTTP = allowPlainHTTP }
    public static let release = TransportPolicy(allowPlainHTTP: false)
    public static let debug = TransportPolicy(allowPlainHTTP: true)

    /// `.debug` in Debug builds of the app, `.release` otherwise. The app passes this in; CaptureKit itself is built
    /// without the DEBUG flag in some setups, so it never decides on its own.
    public static func forBuild(isDebug: Bool) -> TransportPolicy { isDebug ? .debug : .release }

    public func allows(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(), let host = url.host, !host.isEmpty,
              url.user == nil, url.password == nil else { return false }
        return scheme == "https" || (scheme == "http" && allowPlainHTTP)
    }

    /// A server address typed on the sign-in screen (Debug) or built in (Release): trimmed, parsed, allowed, no
    /// query or fragment. nil = refused.
    public func serverURL(_ text: String) -> URL? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let u = URL(string: t), allows(u), u.query == nil, u.fragment == nil else { return nil }
        return u
    }
}

/// Refuses every HTTP redirect (AS-4). Our server never redirects; following one would send the request (and on
/// some systems its Authorization header) to another address.
public final class NoRedirectDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    public func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                           newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}
