import CaptureModels
import SwiftUI
import VisitFlow

/// v2: the setting "3D scans and video" (D-29), kept in UserDefaults under `V2Features.userDefaultsKey`. On by default
/// in Debug builds (Xcode, Expo preview), off in Release (TestFlight) until the v2 device tests pass (D-SPEC-2).
enum V2CaptureSetting {
    static let key = V2Features.userDefaultsKey
    static var defaultOn: Bool { V2Features.enabledByDefault(debugBuild: AppDependencies.isDebugBuild) }
    static var isEnabled: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? defaultOn }
}

/// App version, engineer, active stand-ins, server URL (Debug builds only), log and crash info.
struct SettingsScreen: View {
    @Bindable var app: AppModel
    @State private var confirmSignOut = false
    @AppStorage(V2CaptureSetting.key) private var v2CaptureEnabled = V2CaptureSetting.defaultOn

    var body: some View {
        let info = SettingsInfo(appVersion: AppDependencies.appVersion, appBuild: AppDependencies.appBuild,
                                signedIn: app.signedIn, isDebugBuild: AppDependencies.isDebugBuild,
                                diagnostics: app.deps.diagnostics, v2CaptureEnabled: v2CaptureEnabled)
        NavigationStack {
            Form {
                Section("This app") {
                    ForEach(info.rows) { r in LabeledContent(r.label, value: r.value) }
                }
                if !info.standins.isEmpty && !AppDependencies.screenshotMode {
                Section {
                    ForEach(info.standins) { s in
                        VStack(alignment: .leading) {
                            Text(s.replaces)
                            Text(s.name).font(.footnote.monospaced()).foregroundStyle(.secondary)
                        }
                    }
                } header: { Text("Stand-ins active (\(info.standins.count))") } footer: {
                    Text("A stand-in is a placeholder for something we don't have yet. Release builds are blocked while any is active.")
                }
                }
                Section {
                    Toggle("Lock with \(app.lock.methodName)", isOn: Binding(
                        get: { app.lock.enabled }, set: { on in Task { await app.lock.setEnabled(on) } }))
                        .disabled(!app.lock.available)
                } header: { Text("Privacy") } footer: {
                    Text(app.lock.available
                         ? "Asks for \(app.lock.methodName) when the app opens, and after a minute away. Keeps drawings and "
                           + "visit photos private if this phone is lost. Uploads carry on while it's locked."
                         : "Set up Face ID or a passcode in this phone's Settings first.")
                }
                Section {
                    Toggle("Download my projects on Wi-Fi", isOn: $app.autoDownloadProjects)
                } header: { Text("Projects") } footer: {
                    Text("On Wi-Fi, your projects and any new or changed drawings download by themselves, so they're ready "
                         + "on site. On mobile data the app only tells you when drawings changed.")
                }
                // UX-S17: the low-storage limits, explained once.
                Section("Space on this iPad") {
                    Text(StorageAdvice.explanation).font(.callout)
                }
                Section {
                    Toggle(V2Features.toggleTitle, isOn: $v2CaptureEnabled)
                } footer: {
                    Text("Adds the step \"3D scans and video\" to visits: LiDAR mesh scans and video with position. Not tested on a device yet.")
                }
                Section {
                    Button("Sign out", role: .destructive) { confirmSignOut = true }.frame(minHeight: 44)
                } footer: { Text("Visits stay on this iPad. You need a connection to sign in again.") }
            }
            .navigationTitle("Settings")
            .confirmationDialog("Sign out?", isPresented: $confirmSignOut) {
                Button("Sign out", role: .destructive) { app.signOut() }
            } message: { Text("Visits stay on this iPad. You need a connection to sign in again.") }
        }
    }
}
