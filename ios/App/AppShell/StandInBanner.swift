import CaptureModels
import SwiftUI
import VisitFlow

/// Always visible while any stand-in is active (on every screen, including the visit flow), so nobody mistakes a
/// test build for the real thing. UX-S19: one compact line; tap it for the full list.
struct StandInBanner: View {
    let rows: [StandInRow]
    let demoServer: Bool
    @State private var showingDetails = false

    var body: some View {
        if let text = StandInBannerText.short(rows, demoServer: demoServer) {
            Button { showingDetails = true } label: {
                Label(text, systemImage: "wrench.and.screwdriver")
                    .font(.footnote.weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .frame(maxWidth: .infinity, minHeight: 32)
                    .padding(.horizontal, 8)
                    .background(Brand.warning)
                    // Light text on the dark amber (light mode), dark text on the light amber (dark mode).
                    .foregroundStyle(Color(.systemBackground))
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("standin-banner")
            .accessibilityHint("Shows what is a stand-in in this test build")
            .sheet(isPresented: $showingDetails) {
                NavigationStack {
                    List {
                        Section {
                            Text(StandInBannerText.text(rows, demoServer: demoServer) ?? "")
                                .font(.callout)
                        } footer: {
                            Text("A stand-in is a placeholder for something we don't have yet. Release builds can't be "
                                 + "made while any is active.")
                        }
                        Section("Stand-ins (\(rows.count))") {
                            ForEach(rows) { s in
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(s.replaces).font(.body)
                                    Text(s.name).font(.footnote.monospaced()).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                    .navigationTitle("Test build")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) { Button("Done") { showingDetails = false } }
                    }
                }
                .presentationDetents([.medium, .large])
            }
        }
    }
}

/// UX-S15: one line in the app header while there is no connection. Work carries on; uploads wait.
struct OfflineBanner: View {
    let isOnline: Bool
    var body: some View {
        if !isOnline {
            Label("Offline · you can keep working; uploads wait for a connection", systemImage: "wifi.slash")
                .font(.footnote.weight(.semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity, minHeight: 28)
                .padding(.horizontal, 8)
                .background(Color.secondary.opacity(0.15))
                .accessibilityIdentifier("offline-banner")
        }
    }
}
