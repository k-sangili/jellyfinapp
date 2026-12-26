import SwiftUI

@main
struct JellyfinTVApp: App {
    @State private var app = AppModel()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            TVRootView()
                .environment(app)
                .preferredColorScheme(.dark)
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { leaveVideo() }
        }
    }

    /// The TV button suspends the app. Pause films so they resume in place, but let go of
    /// live TV: a suspended app would keep the tuner busy for everyone else.
    private func leaveVideo() {
        let video = app.playback.video
        guard video.isActive else { return }
        guard video.isLive else { video.pause(); return }
        let task = UIApplication.shared.beginBackgroundTask()
        video.stop()
        Task {
            try? await Task.sleep(for: .seconds(4))   // time for the "stopped" requests
            UIApplication.shared.endBackgroundTask(task)
        }
    }
}
