import CaptureModels
import SwiftUI
import VisitFlow

/// Projects, visits on this iPad, and settings.
struct HomeScreen: View {
    @Bindable var app: AppModel
    var body: some View {
        TabView {
            ProjectListScreen(app: app)
                .tabItem { Label("Projects", systemImage: "folder") }
            VisitListScreen(app: app)
                .tabItem { Label("Visits", systemImage: "list.bullet.rectangle") }
            SettingsScreen(app: app)
                .tabItem { Label("Settings", systemImage: "gear") }
        }
    }
}
