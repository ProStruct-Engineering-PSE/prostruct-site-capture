import CaptureModels
import Foundation
import XCTest
@testable import VisitFlow

final class TokenProviderTests: XCTestCase {
    let engineer = EngineerRef(engineerID: "ENG-0007", name: "Sample Engineer (fictional)")
    func tokens(_ access: String, expires: String, refreshExpires: String = "2027-01-15T00:00:00Z") -> SessionTokens {
        SessionTokens(accessToken: access, accessExpiresAt: expires, refreshToken: "r-\(access)",
                      refreshExpiresAt: refreshExpires, engineer: engineer)
    }
    let now = Timestamps.date("2026-12-18T17:00:00Z")!

    func testFreshTokenIsUsedAsIs() async {
        let store = MemoryTokenStore()
        try? store.saveTokens(tokens("a1", expires: "2026-12-18T17:30:00Z"))
        let p = TokenProvider(tokens: store, now: { [now] in now }) { _ in XCTFail("no refresh"); throw ServerError(code: .serverError) }
        let t = await p.accessToken()
        XCTAssertEqual(t, "a1")
    }

    func testNearlyExpiredTokenIsRefreshedAndSaved() async throws {
        let store = MemoryTokenStore()
        try store.saveTokens(tokens("a1", expires: "2026-12-18T17:01:00Z"))
        let p = TokenProvider(tokens: store, now: { [now] in now }) { [engineer] r in
            XCTAssertEqual(r, "r-a1")
            return SessionTokens(accessToken: "a2", accessExpiresAt: "2026-12-18T18:00:00Z", refreshToken: "r-a2",
                                 refreshExpiresAt: "2027-01-17T00:00:00Z", engineer: engineer)
        }
        let t = await p.accessToken()
        XCTAssertEqual(t, "a2")
        XCTAssertEqual(try store.loadTokens()?.refreshToken, "r-a2", "rotated refresh token saved")
    }

    func testRefusedRefreshMeansSignInAgain() async {
        let store = MemoryTokenStore()
        try? store.saveTokens(tokens("a1", expires: "2026-12-18T16:00:00Z"))
        let p = TokenProvider(tokens: store, now: { [now] in now }) { _ in throw ServerError(code: .authSessionExpired) }
        let t = await p.accessToken()
        XCTAssertNil(t)
    }

    func testOfflineKeepsOldTokenSoTheQueueJustRetries() async {
        let store = MemoryTokenStore()
        try? store.saveTokens(tokens("a1", expires: "2026-12-18T16:00:00Z"))
        let p = TokenProvider(tokens: store, now: { [now] in now }) { _ in throw ServerError(code: .networkUnavailable) }
        let t = await p.accessToken()
        XCTAssertEqual(t, "a1")
    }

    func testExpiredRefreshTokenAndSignedOut() async {
        let store = MemoryTokenStore()
        let p = TokenProvider(tokens: store, now: { [now] in now }) { _ in throw ServerError(code: .serverError) }
        let none = await p.accessToken()
        XCTAssertNil(none)
        try? store.saveTokens(tokens("a1", expires: "2026-12-01T00:00:00Z", refreshExpires: "2026-12-10T00:00:00Z"))
        let expired = await p.accessToken()
        XCTAssertNil(expired)
    }
}
