import CaptureCore
import CaptureModels
import Foundation

// B6 app security review (docs/SECURITY_REVIEW.md, section "App"): rules the app wiring applies, kept here so they
// are tested on Linux.

public extension ServerChoice {
    /// The server's base URL under this build's rules (AS-8), or nil: the demo server has none, and Release never
    /// allows plain http (the dev server on Talha's Mac), file URLs, or an address with a query.
    func baseURL(policy: TransportPolicy, allowDemo: Bool) -> URL? {
        guard case .live(let s) = self else { return nil }
        return policy.serverURL(s)
    }

    /// May the app use this server at all in this build? The demo server only when `allowDemo` (Debug builds).
    func isAllowed(policy: TransportPolicy, allowDemo: Bool) -> Bool {
        switch self {
        case .demo: return allowDemo
        case .live: return baseURL(policy: policy, allowDemo: allowDemo) != nil
        }
    }
}

public extension SessionKeeper {
    /// Call at launch (AS-8). A signed-in record for a server this build may not use (a Debug build's dev server or
    /// demo server, left on the device when a Release build is installed over it) is signed out, tokens included:
    /// otherwise Release would keep sending the token over plain http. Visits stay on the device.
    func enforceServerPolicy(_ policy: TransportPolicy, allowDemo: Bool) {
        guard let rec = signedIn, !rec.server.isAllowed(policy: policy, allowDemo: allowDemo) else { return }
        try? signOut()
    }

    /// The same, with the app's build rules: Debug allows the dev server (plain http) and the demo server.
    func enforceServerPolicy(isDebugBuild: Bool) {
        enforceServerPolicy(TransportPolicy.forBuild(isDebug: isDebugBuild), allowDemo: isDebugBuild)
    }
}

/// Downloads project files only from web addresses the build allows (AS-9). The server hands out the download URL;
/// a `file:` URL would make the app copy any file on this device into the project cache, and plain http in Release
/// would send the drawing unencrypted. The demo server's local drawings use `LocalFileFetcher` directly.
public struct PolicyCheckedFetcher: FileFetching {
    let policy: TransportPolicy
    let inner: FileFetching
    public init(policy: TransportPolicy, inner: FileFetching) { self.policy = policy; self.inner = inner }
    public func fetch(_ url: URL) async throws -> Data {
        guard policy.allows(url) else { throw ServerError(code: .hubFileUnavailable) }
        return try await inner.fetch(url)
    }
}

public extension VisitList {
    /// The visit list for the signed-in engineer (AS-7): visits recorded by another engineer on this device are not
    /// shown (their addresses are not this engineer's to see, and the server would refuse them under this session).
    /// `engineerID` nil = signed out: show everything, as before.
    static func rows(listing: VisitListing, repository: VisitRepository, source: UploadStatusSource,
                     engineerID: String?) -> [VisitRow] {
        let ids = (try? listing.visitIDs()) ?? []
        return ids.compactMap { id -> VisitRow? in
            guard let d = try? repository.open(visitID: id).draft else { return nil }
            if let e = engineerID, d.engineer.engineerID != e { return nil }
            return row(d, source: source)
        }.sorted { $0.startedAt > $1.startedAt }
    }

    /// How many visits on this device belong to other engineers (shown as one line, without their details).
    static func hiddenCount(listing: VisitListing, repository: VisitRepository, engineerID: String?) -> Int {
        guard let e = engineerID else { return 0 }
        return ((try? listing.visitIDs()) ?? []).filter { id in
            guard let d = try? repository.open(visitID: id).draft else { return false }
            return d.engineer.engineerID != e
        }.count
    }

    /// The line shown under the list when `hiddenCount` > 0.
    static func hiddenText(_ n: Int) -> String {
        "\(n) visit\(n == 1 ? "" : "s") by another engineer \(n == 1 ? "is" : "are") on this device. "
            + "\(n == 1 ? "It uploads" : "They upload") when that engineer signs in here."
    }
}
