import CaptureModels
import SwiftUI
import VisitFlow

/// App version, engineer, active stand-ins, server URL (Debug builds only), log and crash info.
struct SettingsScreen: View {
    @Bindable var app: AppModel
    @State private var confirmSignOut = false

    var body: some View {
        let info = SettingsInfo(appVersion: AppDependencies.appVersion, appBuild: AppDependencies.appBuild,
                                signedIn: app.signedIn, isDebugBuild: AppDependencies.isDebugBuild,
                                diagnostics: app.deps.diagnostics)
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
