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
        // Face ID lock: over everything while locked, and in the app switcher while the lock is on.
        .overlay {
            if app.signedIn != nil, app.lock.isLocked || (app.lock.enabled && app.lock.inBackground) {
                LockCover(lock: app.lock, showButton: app.lock.isLocked && !app.lock.inBackground)
            }
        }
        .onAppear {
            if AppDependencies.screenshotMode { app.serverChoice = .demo }
            // The first "active" is not a change, so the lock's fresh-start check runs here once.
            app.lock.didBecomeActive(signedIn: app.signedIn != nil)
        }
        // C-02b: the projects are checked each time the app comes to the front.
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .background: app.lock.didEnterBackground()
            case .active:
                app.lock.didBecomeActive(signedIn: app.signedIn != nil)
                if !AppDependencies.screenshotMode { app.syncProjects() }
            default: break
            }
        }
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
        if identifier == BackgroundChunkTransport.sessionIdentifier,
           let chunks = LiveSystem.shared.transport.backgroundChunks {
            // v2: resumable chunk uploads have their own background session.
            chunks.handleEvents(forSessionIdentifier: identifier, completionHandler: completionHandler)
        } else if identifier == BackgroundUploadTransport.sessionIdentifier,
                  let t = LiveSystem.shared.transport.background {
            t.handleEvents(forSessionIdentifier: identifier, completionHandler: completionHandler)
        } else {
            completionHandler()
        }
    }
}
