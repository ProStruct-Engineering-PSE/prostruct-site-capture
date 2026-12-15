import CaptureModels
import SwiftUI
import VisitFlow

/// App entry: the stand-in banner on top of every screen, then sign-in or the home tabs. A visit opens full screen
/// (the banner stays above it).
@main
struct SiteCaptureApp: App {
    @State private var app = AppModel(deps: .live())

    var body: some Scene {
        WindowGroup {
            RootView(app: app)
        }
    }
}

struct RootView: View {
    @Bindable var app: AppModel

    var body: some View {
        VStack(spacing: 0) {
            StandInBanner(rows: app.standins, demoServer: app.isDemoServer)
            if let vm = app.openVisit {
                VisitScreen(vm: vm)
            } else if app.signedIn == nil {
                SignInScreen(app: app)
            } else {
                HomeScreen(app: app)
            }
        }
    }
}

#Preview {
    RootView(app: AppModel(deps: .preview()))
}
