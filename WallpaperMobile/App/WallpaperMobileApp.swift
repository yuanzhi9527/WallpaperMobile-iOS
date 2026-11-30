import SwiftUI

@main
struct WallpaperMobileApp: App {
    @State private var app = AppModel()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(app)
                .environment(app.toast)
                .preferredColorScheme(.dark)
                .task { await app.start() }
                .onChange(of: scenePhase) { _, phase in
                    // A foreground return is a good moment to retry a silent
                    // logon that failed while the app was being killed.
                    guard phase == .active else { return }
                    Task { await app.account.restoreIfNeeded() }
                }
        }
    }
}