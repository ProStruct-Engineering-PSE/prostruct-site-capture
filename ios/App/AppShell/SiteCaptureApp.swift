import CaptureModels
import SwiftUI

/// App entry. Agent C owns the screens; this shell only shows the root view and the stand-in banner.
@main
struct SiteCaptureApp: App {
    var body: some Scene {
        WindowGroup {
            RootView()
        }
    }
}

struct RootView: View {
    var body: some View {
        VStack(spacing: 0) {
            StandInBanner()
            NavigationStack {
                Text("Site Capture")
                    .font(.largeTitle)
                    .navigationTitle("Site Capture")
            }
        }
    }
}

/// Always visible while any stand-in is active, so nobody mistakes a test build for the real thing.
struct StandInBanner: View {
    private let active = StandIn.allCases.filter(\.activeInContract)
    var body: some View {
        if !active.isEmpty {
            Text("TEST BUILD: stand-ins active (\(active.map(\.rawValue).joined(separator: ", ")))")
                .font(.footnote.weight(.semibold))
                .frame(maxWidth: .infinity)
                .padding(6)
                .background(Color.orange)
                .foregroundStyle(.black)
                .accessibilityIdentifier("standin-banner")
        }
    }
}
