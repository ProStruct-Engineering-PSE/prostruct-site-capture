import CaptureModels
import SwiftUI
import UIKit
import VisitFlow

/// App entry: the stand-in banner on top of every screen, then sign-in or the home tabs. A visit opens full screen
/// (the banner stays above it).
@main
struct SiteCaptureApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var app = AppModel(deps: .live())

    var body: some Scene {
        WindowGroup {
            RootView(app: app)
        }
    }
}

struct RootView: View {
    @Bindable var app: AppModel
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        VStack(spacing: 0) {
            if !AppDependencies.screenshotMode {
                StandInBanner(rows: app.standins, demoServer: app.isDemoServer)
            }
            OfflineBanner(isOnline: app.network.isOnline)
            if let vm = app.openVisit {
                VisitScreen(vm: vm)
            } else if app.signedIn == nil {
                SignInScreen(app: app)
            } else {
                HomeScreen(app: app)
            }
        }
        .onAppear { if AppDependencies.screenshotMode { app.serverChoice = .demo } }
        // C-02b: the projects are checked each time the app comes to the front.
        .onChange(of: scenePhase) { _, phase in if phase == .active, !AppDependencies.screenshotMode { app.syncProjects() } }
    }
}

#Preview {
    RootView(app: AppModel(deps: .preview()))
}

/// Starts crash reporting and upload scheduling at launch, and hands background upload events back to the
/// transport so uploads finished while the app was closed are recorded (NEEDS DEVICE TEST).
final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        LiveSystem.shared.start()
        #if DEBUG
        if AppDependencies.screenshotMode { TouchDots.install() }  // demo recordings show where the screen is touched
        #endif
        return true
    }

    func application(_ application: UIApplication, handleEventsForBackgroundURLSession identifier: String,
                     completionHandler: @escaping () -> Void) {
        if let t = LiveSystem.shared.transport.background {
            t.handleEvents(forSessionIdentifier: identifier, completionHandler: completionHandler)
        } else {
            completionHandler()
        }
    }
}
