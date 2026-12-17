#if os(iOS)
import CaptureModels
import Combine
import FloorPlan
import SwiftUI
import UIKit

// A1: while the screen is captured or mirrored (UIScreen.isCaptured: AirPlay, screen recording, a Mac mirroring the
// phone), iOS can give the app black video and silent audio. Shown on the photo, voice note and room scan screens;
// it clears when capture stops. NEEDS DEVICE TEST.
@MainActor
enum ScreenCapture {
    static var isCaptured: Bool {
        UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.contains { $0.screen.isCaptured }
    }
}

struct ScreenCaptureBanner: View {
    let area: String
    @State private var captured = false

    var body: some View {
        Group {
            if captured {
                Label(ScreenCaptureWarning.text, systemImage: "rectangle.on.rectangle.slash")
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Brand.error, in: RoundedRectangle(cornerRadius: 8))
                    .accessibilityIdentifier("screen-capture-warning")
            }
        }
        .onAppear { update() }
        .onReceive(NotificationCenter.default.publisher(for: UIScreen.capturedDidChangeNotification)) { _ in update() }
    }

    private func update() {
        let now = ScreenCapture.isCaptured
        guard now != captured else { return }
        captured = now
        CaptureEvents.record(now ? .captureScreenCaptureWarningShown : .captureScreenCaptureWarningCleared,
                             ["area": area])
    }
}
#endif
