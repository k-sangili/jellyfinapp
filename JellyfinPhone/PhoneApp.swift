import SwiftUI

@main
struct JellyfinPhoneApp: App {
    @State private var app = AppModel()

    var body: some Scene {
        WindowGroup {
            PhoneRootView()
                .environment(app)
                .preferredColorScheme(.dark)
                .tint(Theme.accent)
                .onAppear { PhoneWatchBridge.shared.attach(app) }
        }
    }
}
