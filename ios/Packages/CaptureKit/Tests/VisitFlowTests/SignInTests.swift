import CaptureModels
import Foundation
import XCTest
@testable import VisitFlow

final class SignInTests: XCTestCase {
    func makeModel(_ clock: TestClock = TestClock()) -> (SignInModel, SessionKeeper, MemoryFlowLog) {
        let log = MemoryFlowLog()
        let keeper = SessionKeeper(tokens: MemoryTokenStore(), records: MemoryEngineerRecordStore(), log: log,
                                   now: { clock.now })
        let api = DemoServerAPI(fileDirectory: tempDir(), now: { clock.now })
        return (SignInModel(api: api, server: .demo, keeper: keeper, deviceID: "install-1", log: log), keeper, log)
    }

    func testEmailThenCodeSignsIn() async {
        let (m, keeper, log) = makeModel()
        XCTAssertFalse(keeper.canStartVisit)
        await m.sendCode(email: "  Engineer@Example.com ")
        XCTAssertEqual(m.step, .code(email: "engineer@example.com"))
        await m.verify(code: "123 456")
        XCTAssertEqual(m.step, .signedIn(DemoServerAPI.engineer))
        XCTAssertTrue(keeper.canStartVisit)
        XCTAssertEqual(keeper.signedIn?.server, .demo)
        XCTAssertEqual(keeper.signedIn?.serverStandins, DemoServerAPI.standins)
        XCTAssertEqual(log.names, [.authCodeSent, .authSignedIn])
        XCTAssertEqual(log.forbiddenFieldsLogged, [])
    }

    func testBadEmailAndBadCodeShowPlainMessages() async {
        let (m, _, _) = makeModel()
        await m.sendCode(email: "not-an-email")
        XCTAssertEqual(m.step, .email)
        XCTAssertNotNil(m.errorMessage)
        await m.sendCode(email: "a@b.co")
        await m.verify(code: "12ab")
        XCTAssertEqual(m.errorMessage, "Enter the code from the email (numbers only).")
        await m.verify(code: DemoServerAPI.refusedCode)
        XCTAssertEqual(m.errorMessage, ErrorCode.authCodeInvalid.userMessage)
        XCTAssertEqual(m.step, .code(email: "a@b.co"))
        m.startOver()
        XCTAssertEqual(m.step, .email)
    }

    func testRightCodeButSaveFailsSaysSoNotNoConnection() async {
        final class RefusingTokenStore: TokenStore {
            struct Refused: Error {}
            func loadTokens() throws -> SessionTokens? { nil }
            func saveTokens(_ tokens: SessionTokens) throws { throw Refused() }
            func clearTokens() throws {}
        }
        let keeper = SessionKeeper(tokens: RefusingTokenStore(), records: MemoryEngineerRecordStore())
        let m = SignInModel(api: DemoServerAPI(fileDirectory: tempDir()), server: .demo, keeper: keeper,
                            deviceID: "install-1", log: MemoryFlowLog())
        await m.sendCode(email: "a@b.co")
        await m.verify(code: "123456")
        XCTAssertEqual(m.errorMessage, SignInText.couldNotSave)
        XCTAssertEqual(m.step, .code(email: "a@b.co"))
        XCTAssertFalse(keeper.canStartVisit)
    }

    func testStaysSignedInOfflineWithExpiredTokens() async {
        let clock = TestClock()
        let records = MemoryEngineerRecordStore()
        let tokens = MemoryTokenStore()
        let keeper = SessionKeeper(tokens: tokens, records: records, now: { clock.now })
        try! keeper.completeSignIn(makeTokens(accessIn: 3600, refreshIn: 30 * 86400, now: clock.now),
                                   email: "e@x.co", server: .demo)
        clock.advance(40 * 86400)
        // A visit can still be started: the local record is enough.
        XCTAssertTrue(keeper.canStartVisit)
        XCTAssertTrue(keeper.needsSignInToUpload)
        let api = FakeServerAPI(dir: tempDir())
        let access = await keeper.uploadAccess(api: api)
        XCTAssertEqual(access, .needsSignIn)
        XCTAssertEqual(api.refreshCalls, 0, "an expired refresh token is not even tried")
        XCTAssertEqual(SignInText.signInToUpload, "Sign in to upload. Your visits are safe on this iPad.")
    }

    func testUploadAccessRefreshesAndHandlesOffline() async {
        let clock = TestClock()
        let keeper = SessionKeeper(tokens: MemoryTokenStore(), records: MemoryEngineerRecordStore(), now: { clock.now })
        try! keeper.completeSignIn(makeTokens(accessIn: 3600, refreshIn: 86400, now: clock.now), email: "e@x.co",
                                   server: .demo)
        // The server's clock is the test's: with the real clock this test failed once real time passed the test's.
        let api = FakeServerAPI(dir: tempDir(), now: { clock.now })
        var access = await keeper.uploadAccess(api: api)
        XCTAssertEqual(access, .token("a"))
        clock.advance(3600)
        api.failRefresh = Offline()
        access = await keeper.uploadAccess(api: api)
        XCTAssertEqual(access, .offline)
        api.failRefresh = nil
        access = await keeper.uploadAccess(api: api)
        guard case .token(let t) = access else { return XCTFail("\(access)") }
        XCTAssertTrue(t.hasPrefix("demo-access-"))
        api.failRefresh = ServerError(code: .authSessionExpired)
        clock.advance(7200)
        access = await keeper.uploadAccess(api: api)
        XCTAssertEqual(access, .needsSignIn)
        XCTAssertTrue(keeper.canStartVisit, "capture never needs a token")
    }

    func testSignOutAndFileRecordStore() throws {
        let url = tempDir().appendingPathComponent("engineer.json")
        let store = FileEngineerRecordStore(url: url)
        XCTAssertNil(try store.loadRecord())
        let r = SignedInEngineer(engineer: DemoServerAPI.engineer, email: "e@x.co", server: .live(baseURL: "https://x"),
                                 signedInAt: "2026-12-18T17:00:00Z")
        try store.saveRecord(r)
        XCTAssertEqual(try FileEngineerRecordStore(url: url).loadRecord(), r)
        let keeper = SessionKeeper(tokens: MemoryTokenStore(), records: store)
        XCTAssertTrue(keeper.canStartVisit)
        try keeper.signOut()
        XCTAssertFalse(keeper.canStartVisit)
    }
}
