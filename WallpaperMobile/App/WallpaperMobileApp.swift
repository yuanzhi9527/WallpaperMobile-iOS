import SwiftUI

@main
struct WallpaperMobileApp: App {
    @State private var app = AppModel()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(app)
                .environment(app.toast)
                .preferredColorScheme(.dark)
                .task { await app.start() }
        }
    }
}