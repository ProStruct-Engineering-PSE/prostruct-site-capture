import CaptureModels
import Foundation

// C-01 Sign-in: email → code → session. The engineer stays signed in offline: a local "signed-in engineer" record
// (not secret, a small JSON file) plus the tokens (secret, Keychain on the iPad). Starting, capturing and finishing a
// visit never need the network or a valid token. Only upload and project download do.

/// Which server the app talks to. `demo` is the local stand-in (Debug builds only), so the whole flow runs with no
/// server at all.
public enum ServerChoice: Codable, Hashable, Sendable {
    case live(baseURL: String)
    case demo

    public var isStandIn: Bool { self == .demo }
    public var label: String {
        switch self {
        case .live(let url): return url
        case .demo: return "Demo server on this device (STAND-IN, made-up projects)"
        }
    }
}

/// The local record of who is signed in. Kept until the engineer signs out, even when tokens expire.
public struct SignedInEngineer: Codable, Equatable, Sendable {
    public var engineer: EngineerRef
    /// Kept on this device only, to fill in the sign-in screen when the session runs out. Never logged.
    public var email: String
    public var server: ServerChoice
    public var signedInAt: String
    /// Stand-ins the server said were active at sign-in.
    public var serverStandins: [String]
    public init(engineer: EngineerRef, email: String, server: ServerChoice, signedInAt: String,
                serverStandins: [String] = []) {
        self.engineer = engineer; self.email = email; self.server = server; self.signedInAt = signedInAt
        self.serverStandins = serverStandins
    }
}

/// Secret token storage. On the iPad this is the Keychain (Agent A's Platform code); `MemoryTokenStore` for tests.
public protocol TokenStore: AnyObject {
    func loadTokens() throws -> SessionTokens?
    func saveTokens(_ tokens: SessionTokens) throws
    func clearTokens() throws
}

/// Where the signed-in engineer record lives (not secret).
public protocol EngineerRecordStore: AnyObject {
    func loadRecord() throws -> SignedInEngineer?
    func saveRecord(_ record: SignedInEngineer) throws
    func clearRecord() throws
}

public final class MemoryTokenStore: TokenStore {
    public var tokens: SessionTokens?
    public init(_ tokens: SessionTokens? = nil) { self.tokens = tokens }
    public func loadTokens() throws -> SessionTokens? { tokens }
    public func saveTokens(_ tokens: SessionTokens) throws { self.tokens = tokens }
    public func clearTokens() throws { tokens = nil }
}

public final class MemoryEngineerRecordStore: EngineerRecordStore {
    public var record: SignedInEngineer?
    public init(_ record: SignedInEngineer? = nil) { self.record = record }
    public func loadRecord() throws -> SignedInEngineer? { record }
    public func saveRecord(_ record: SignedInEngineer) throws { self.record = record }
    public func clearRecord() throws { record = nil }
}

/// The engineer record as a JSON file in the app container (written atomically).
public final class FileEngineerRecordStore: EngineerRecordStore {
    public let url: URL
    public init(url: URL) { self.url = url }
    public func loadRecord() throws -> SignedInEngineer? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        return try JSONDecoder().decode(SignedInEngineer.self, from: Data(contentsOf: url))
    }
    public func saveRecord(_ record: SignedInEngineer) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try PackageJSON.encode(record).write(to: url, options: .atomic)
    }
    public func clearRecord() throws {
        if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
    }
}

/// Can the app upload right now?
public enum UploadAccess: Equatable, Sendable {
    case token(String)
    /// Session ran out (or nobody is signed in). Captures stay safe; upload waits for sign-in.
    case needsSignIn
    /// No connection to refresh the token. Try again later; not the engineer's problem.
    case offline
}

/// Text shown when upload needs a new sign-in.
public enum SignInText {
    public static let signInToUpload = "Sign in to upload. Your visits are safe on this iPad."
    public static let noConnection = "No connection. Signing in needs the internet once; after that the app works offline."
    /// The code was right but the sign-in couldn't be stored on the iPad (e.g. the Keychain refused). Not a network
    /// problem, so it doesn't say "no connection".
    public static let couldNotSave = "Your code was right, but this iPad couldn't save the sign-in. Try again. If it "
        + "keeps happening, close the app and open it again."
}

public extension Notification.Name {
    /// Posted by `SessionKeeper` after a successful sign-in. `UploadCoordinator` listens for it to resume uploads that
    /// were paused with "Sign in to upload", so no extra wiring is needed in the app.
    static let siteCaptureSignedIn = Notification.Name("SiteCaptureSignedIn")
}

/// Keeps the signed-in state. Works with no network: `engineer` comes from the local record.
public final class SessionKeeper {
    public let tokens: TokenStore
    public let records: EngineerRecordStore
    let now: () -> Date
    let log: FlowLog
    let notifications: NotificationCenter
    /// Refresh the access token this long before it runs out.
    public static let accessMargin: TimeInterval = 60

    public init(tokens: TokenStore, records: EngineerRecordStore, log: FlowLog = NoFlowLog(),
                now: @escaping () -> Date = Date.init, notifications: NotificationCenter = .default) {
        self.tokens = tokens; self.records = records; self.log = log; self.now = now
        self.notifications = notifications
    }

    /// Who is signed in on this device, from the local record (no network).
    public var signedIn: SignedInEngineer? { (try? records.loadRecord()) ?? nil }

    /// A visit can be started and finished whenever an engineer is signed in on this device, online or not,
    /// even with expired tokens.
    public var canStartVisit: Bool { signedIn != nil }

    /// Has the refresh token run out (or are there no tokens)? Then the engineer must sign in again to upload.
    public var needsSignInToUpload: Bool {
        guard signedIn != nil, let t = (try? tokens.loadTokens()) ?? nil,
              let refreshEnd = Timestamps.date(t.refreshExpiresAt) else { return true }
        return refreshEnd <= now()
    }

    public func completeSignIn(_ t: SessionTokens, email: String, server: ServerChoice) throws {
        try tokens.saveTokens(t)
        let record = SignedInEngineer(engineer: t.engineer, email: email, server: server,
                                      signedInAt: Timestamps.string(now()), serverStandins: t.standinsActive ?? [])
        try records.saveRecord(record)
        log.log(.authSignedIn, ["engineer_id": t.engineer.engineerID])
        notifications.post(name: .siteCaptureSignedIn, object: nil)
    }

    /// Sign out on this device. Visits already captured stay on the iPad.
    public func signOut() throws {
        try tokens.clearTokens()
        try records.clearRecord()
    }

    /// A valid access token for upload or download, refreshing it when needed. Never throws: the caller shows the
    /// state (`needsSignIn` only blocks upload and download, never capture).
    public func uploadAccess(api: ServerAPI) async -> UploadAccess {
        guard signedIn != nil, let t = (try? tokens.loadTokens()) ?? nil else { return .needsSignIn }
        let n = now()
        if let accessEnd = Timestamps.date(t.accessExpiresAt), accessEnd.timeIntervalSince(n) > Self.accessMargin {
            return .token(t.accessToken)
        }
        guard let refreshEnd = Timestamps.date(t.refreshExpiresAt), refreshEnd > n else {
            log.log(.authSessionExpired, ["engineer_id": t.engineer.engineerID])
            return .needsSignIn
        }
        do {
            let fresh = try await api.refresh(refreshToken: t.refreshToken)
            try tokens.saveTokens(fresh)
            log.log(.authRefresh, ["engineer_id": fresh.engineer.engineerID])
            return .token(fresh.accessToken)
        } catch let e as ServerError where e.code == .authSessionExpired || e.code == .authCodeInvalid
                    || e.code == .authNotAllowed {
            log.log(.authSessionExpired, ["engineer_id": t.engineer.engineerID, "code": e.code.rawValue])
            return .needsSignIn
        } catch {
            return .offline
        }
    }
}

/// The sign-in screen's state: email, then code, then signed in.
public final class SignInModel {
    public enum Step: Equatable, Sendable {
        case email
        case code(email: String)
        case signedIn(EngineerRef)
    }

    public private(set) var step: Step = .email
    public private(set) var isBusy = false
    /// Shown under the form, plain English. nil = nothing wrong.
    public private(set) var errorMessage: String?
    public var server: ServerChoice
    let api: ServerAPI
    let keeper: SessionKeeper
    let deviceID: String
    let log: FlowLog

    /// `deviceID` is a random per-install ID (not a hardware ID), kept by the app.
    public init(api: ServerAPI, server: ServerChoice, keeper: SessionKeeper, deviceID: String,
                log: FlowLog = NoFlowLog()) {
        self.api = api; self.server = server; self.keeper = keeper; self.deviceID = deviceID; self.log = log
    }

    public static func cleanEmail(_ s: String) -> String? {
        let e = s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let parts = e.split(separator: "@", omittingEmptySubsequences: false)
        guard parts.count == 2, !parts[0].isEmpty, parts[1].contains("."), !parts[1].hasPrefix("."),
              !parts[1].hasSuffix("."), !e.contains(" ") else { return nil }
        return e
    }

    /// Codes are digits only; Hub's length is not fixed in the contract, so 4 to 8 digits are accepted.
    public static func cleanCode(_ s: String) -> String? {
        let c = s.filter { !$0.isWhitespace }
        guard (4...8).contains(c.count), c.allSatisfy(\.isNumber) else { return nil }
        return c
    }

    public func sendCode(email raw: String) async {
        guard let email = Self.cleanEmail(raw) else {
            errorMessage = "Enter your work email, like name@company.com."
            return
        }
        isBusy = true; errorMessage = nil
        defer { isBusy = false }
        do {
            try await api.sendCode(email: email)
            log.log(.authCodeSent, [:])
            step = .code(email: email)
        } catch {
            errorMessage = Self.message(for: error)
            if let e = error as? ServerError, e.code == .authNotAllowed { log.log(.authDenied, ["code": e.code.rawValue]) }
        }
    }

    public func verify(code raw: String) async {
        guard case .code(let email) = step else { return }
        guard let code = Self.cleanCode(raw) else {
            errorMessage = "Enter the code from the email (numbers only)."
            return
        }
        isBusy = true; errorMessage = nil
        defer { isBusy = false }
        let t: SessionTokens
        do {
            t = try await api.verifyCode(email: email, code: code, deviceID: deviceID)
        } catch {
            errorMessage = Self.message(for: error)
            return
        }
        do {
            try keeper.completeSignIn(t, email: email, server: server)
            step = .signedIn(t.engineer)
        } catch {
            errorMessage = SignInText.couldNotSave
        }
    }

    /// Back to the email box (wrong email, or code never arrived).
    public func startOver() { step = .email; errorMessage = nil }

    static func message(for error: Error) -> String {
        if let e = error as? ServerError {
            let m = e.code.userMessage
            return m.isEmpty ? "Something went wrong. Try again." : m
        }
        return SignInText.noConnection
    }
}
