import Foundation

// Lead-owned interfaces between modules. Implementations live in the owning modules.

/// How capture code and screens change a visit. Implemented by CaptureCore's `VisitSession` (Agent A).
/// Files first (atomic), then the change that names them.
public protocol VisitWriter: AnyObject {
    var draft: VisitDraft { get }
    /// Journal the change to disk, then apply it. Throws if the visit is sealed or the write fails.
    func apply(_ change: VisitChange) throws
    /// Write bytes to `relativePath` inside the visit folder atomically (temp file, fsync, rename).
    func saveFile(_ data: Data, at relativePath: String) throws
    /// Move or copy a finished file (e.g. a recorded .m4a or exported .usdz) into the visit folder atomically.
    func importFile(from url: URL, to relativePath: String) throws
    /// Where a saved file lives, for reading (e.g. to show a photo).
    func fileURL(_ relativePath: String) -> URL
}

/// The app's calls to our server (contracts/api/openapi.yaml). Implemented by CaptureCore's `HTTPServerAPI`
/// (Agent A) and by the app's local demo stand-in (Agent C).
public protocol ServerAPI: Sendable {
    func sendCode(email: String) async throws
    func verifyCode(email: String, code: String, deviceID: String) async throws -> SessionTokens
    /// POST /auth/method. Default (SignInMethod.swift): `.code`.
    func signInMethod(email: String) async throws -> SignInMethod
    /// POST /auth/google. Default: not available.
    func signInWithGoogle(email: String, code: String, codeVerifier: String, deviceID: String) async throws -> SessionTokens
    func refresh(refreshToken: String) async throws -> SessionTokens
    func projects() async throws -> [ProjectSummary]
    func project(_ projectNumber: String) async throws -> ProjectDetail
    func fileDownloadURL(projectNumber: String, fileID: String) async throws -> URL
    func checklist(projectNumber: String, jobType: JobType) async throws -> ChecklistResponse
}

/// A server error carrying a contract error code.
public struct ServerError: Error, Equatable, Sendable {
    public var code: ErrorCode
    public var requestID: String?
    /// Machine-readable detail from the error body, e.g. ["identical"] or ["different"] for MANIFEST_EXISTS.
    public var details: [String]
    public init(code: ErrorCode, requestID: String? = nil, details: [String] = []) {
        self.code = code; self.requestID = requestID; self.details = details
    }
}
