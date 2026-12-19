import Foundation

/// Face ID lock (Settings switch, off by default). With it on, the app asks for Face ID (or the device passcode)
/// when it opens, and when it comes back after more than `grace` in the background, the way banking and work apps
/// do. Short trips out (a phone call, a quick message) don't lock it, and nothing locks during a visit's own camera,
/// scan or Face ID prompts: only time spent in the background counts. Uploads keep going while it is locked.
public enum AppLockPolicy {
    /// Time in the background before the app locks again.
    public static let grace: TimeInterval = 60

    /// Should the app be locked now? `backgroundedAt`: when it last went to the background (nil: it didn't, or this is
    /// a fresh start). `freshStart`: the app process just started.
    public static func shouldLock(enabled: Bool, signedIn: Bool, freshStart: Bool, backgroundedAt: Date?,
                                  now: Date) -> Bool {
        guard enabled, signedIn else { return false }
        if freshStart { return true }
        guard let at = backgroundedAt else { return false }
        return now.timeIntervalSince(at) >= grace
    }
}
