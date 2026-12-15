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
                .lineLimit(2)
                .frame(maxWidth: .infinity)
                .padding(6)
                .background(demoServer ? Color.yellow : Color.orange)
                .foregroundStyle(.black)
                .accessibilityIdentifier("standin-banner")
        }
    }
}
