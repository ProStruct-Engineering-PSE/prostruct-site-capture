import CaptureModels
import Foundation

/// Gives the upload transport and the server client a current access token. Our access tokens last 1 hour and the
/// refresh token 30 days, so this refreshes (and saves the rotated tokens) shortly before the access token expires.
/// Returns nil when signed out or when the refresh token was refused: the upload queue then shows "Sign in to upload".
public actor TokenProvider {
    let tokens: TokenStore
    let refresh: @Sendable (String) async throws -> SessionTokens
    let now: @Sendable () -> Date
    /// Refresh when less than this is left on the access token.
    public static let margin: TimeInterval = 120

    public init(tokens: TokenStore, now: @escaping @Sendable () -> Date = { Date() },
                refresh: @escaping @Sendable (String) async throws -> SessionTokens) {
        self.tokens = tokens; self.refresh = refresh; self.now = now
    }

    /// One refresh at a time: callers that arrive while it runs wait for its result. Two refreshes with the same
    /// refresh token would look like a replay to the server, which then revokes the whole session.
    private var inFlight: Task<String?, Never>?

    public func accessToken() async -> String? {
        guard let t = try? tokens.loadTokens() else { return nil }
        if let exp = Timestamps.date(t.accessExpiresAt), exp.timeIntervalSince(now()) > Self.margin { return t.accessToken }
        if let rexp = Timestamps.date(t.refreshExpiresAt), rexp <= now() { return nil }
        if let running = inFlight { return await running.value }
        let task = Task { await self.refreshNow(t) }
        inFlight = task
        let result = await task.value
        inFlight = nil
        return result
    }

    private func refreshNow(_ t: SessionTokens) async -> String? {
        do {
            let fresh = try await refresh(t.refreshToken)
            try tokens.saveTokens(fresh)
            return fresh.accessToken
        } catch let e as ServerError where e.code == .authSessionExpired || e.code == .authCodeInvalid {
            return nil
        } catch {
            // Offline or server trouble: hand back the old token; the call fails and the queue retries later.
            return t.accessToken
        }
    }
}
