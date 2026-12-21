import SwiftUI

@main
struct JellyfinWatchApp: App {
    @State private var model = WatchModel()

    var body: some Scene {
        WindowGroup {
            WatchRootView()
                .environment(model)
                .environment(model.player)
        }
    }
}
