import CaptureModels
import SwiftUI
import VisitFlow

/// Always visible while any stand-in is active (on every screen, including the visit flow), so nobody mistakes a
/// test build for the real thing.
struct StandInBanner: View {
    let rows: [StandInRow]
    let demoServer: Bool

    var body: some View {
        if let text = StandInBannerText.text(rows, demoServer: demoServer) {
            Text(text)
                .font(.footnote.weight(.semibold))
                // B7: up to 4 lines, so the list of stand-ins isn't cut off on an iPhone (2 lines did).
                .lineLimit(4)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                .padding(6)
                .background(demoServer ? Color.yellow : Color.orange)
                .foregroundStyle(.black)
                .accessibilityIdentifier("standin-banner")
        }
    }
}
