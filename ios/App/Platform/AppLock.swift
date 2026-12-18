import LocalAuthentication
import Observation
import SwiftUI
import VisitFlow

/// Face ID lock (VisitFlow `AppLockPolicy` decides when). Face ID, Touch ID, or the device passcode if those fail.
/// Off by default; turned on in Settings, which asks for Face ID once to make sure it works.
@MainActor
@Observable
final class AppLockController {
    static let enabledKey = "appLockEnabled"
    private(set) var enabled: Bool
    private(set) var isLocked = false
    /// The app is in the background (the switcher's snapshot then shows a cover, not project details).
    private(set) var inBackground = false
    @ObservationIgnored private var backgroundedAt: Date?
    @ObservationIgnored private var freshStart = true
    @ObservationIgnored private var unlocking = false

    init() {
        enabled = !AppDependencies.screenshotMode && UserDefaults.standard.bool(forKey: Self.enabledKey)
    }

    /// "Face ID", "Touch ID", or "passcode" when this device has neither.
    var methodName: String {
        let c = LAContext()
        _ = c.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
        switch c.biometryType {
        case .faceID: return "Face ID"
        case .touchID: return "Touch ID"
        default: return "passcode"
        }
    }

    /// The device has Face ID, Touch ID or at least a passcode set up.
    var available: Bool { LAContext().canEvaluatePolicy(.deviceOwnerAuthentication, error: nil) }

    private func authenticate(_ reason: String) async -> Bool {
        let c = LAContext()
        c.localizedFallbackTitle = "Use passcode"
        return (try? await c.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)) ?? false
    }

    /// Turning it on asks once, so nobody locks themselves out with a lock that doesn't work on this device.
    func setEnabled(_ on: Bool) async {
        if on {
            guard available, await authenticate("Turn on the lock for Site Capture") else { return }
        }
        enabled = on
        UserDefaults.standard.set(on, forKey: Self.enabledKey)
        if !on { isLocked = false }
    }

    func didEnterBackground(now: Date = Date()) {
        inBackground = true
        backgroundedAt = now
    }

    /// The app is in front: lock if the policy says so (and ask straight away).
    func didBecomeActive(signedIn: Bool, now: Date = Date()) {
        inBackground = false
        if AppLockPolicy.shouldLock(enabled: enabled, signedIn: signedIn, freshStart: freshStart,
                                    backgroundedAt: backgroundedAt, now: now) {
            isLocked = true
        }
        freshStart = false
        backgroundedAt = nil
        if isLocked { Task { await unlock() } }
    }

    func unlock() async {
        guard isLocked, !unlocking else { return }
        unlocking = true
        defer { unlocking = false }
        if await authenticate("Unlock Site Capture") { isLocked = false }
    }
}

/// Covers the app while it is locked, or while it is in the background with the lock on (app switcher snapshot).
struct LockCover: View {
    let lock: AppLockController
    let showButton: Bool

    var body: some View {
        VStack(spacing: 20) {
            Spacer()
            BrandWordmark(height: 48)
            Image(systemName: lock.methodName == "Face ID" ? "faceid" : "lock.fill")
                .font(.system(size: 44)).foregroundStyle(Brand.teal)
            Text("Site Capture is locked").font(.title3.weight(.semibold))
            if showButton {
                Button("Unlock with \(lock.methodName)") { Task { await lock.unlock() } }
                    .buttonStyle(.brandPrimary)
                    .frame(maxWidth: 360)
                Text("Uploads carry on while the app is locked.").font(.footnote).foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(.systemBackground))
    }
}
