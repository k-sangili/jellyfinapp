import SwiftUI

@main
struct JellyfinApp: App {
    @State private var app = AppModel()

    var body: some Scene {
        WindowGroup("Jellyfin", id: "main") {
            RootView()
                .environment(app)
                .preferredColorScheme(.dark)
                .tint(Theme.accent)
                .frame(minWidth: 960, minHeight: 620)
        }
        .defaultSize(width: 1360, height: 860)
        .windowToolbarStyle(.unified(showsTitle: false))
        .commands {
            CommandGroup(after: .appInfo) {
                Button("Sign Out") { app.signOut() }
                    .disabled(app.phase != .ready)
                Button("Change Server…") { app.changeServer() }
            }
            CommandMenu("Playback") {
                Button(app.playback.music.isPlaying ? "Pause" : "Play") { app.playback.music.togglePlayPause() }
                    .disabled(!app.playback.music.isActive || app.playback.video.isActive)
                Button("Next Track") { app.playback.music.next() }
                    .keyboardShortcut(.rightArrow, modifiers: .command)
                    .disabled(!app.playback.music.hasNext)
                Button("Previous Track") { app.playback.music.previous() }
                    .keyboardShortcut(.leftArrow, modifiers: .command)
                    .disabled(!app.playback.music.isActive)
                Divider()
                Button("Show Now Playing") { app.playback.showNowPlaying.toggle() }
                    .keyboardShortcut("p", modifiers: [.command, .shift])
                    .disabled(!app.playback.music.isActive)
                Divider()
                Menu("Equalizer") {
                    let eq = app.playback.equalizer
                    Toggle("Equalizer On", isOn: Binding(get: { eq.enabled }, set: { eq.enabled = $0 }))
                        .keyboardShortcut("e", modifiers: [.command, .option])
                    Button("Next Preset") { eq.cyclePreset(1) }
                        .keyboardShortcut("]", modifiers: [.command, .option])
                    Button("Previous Preset") { eq.cyclePreset(-1) }
                        .keyboardShortcut("[", modifiers: [.command, .option])
                    Divider()
                    Picker("Preset", selection: Binding(get: { eq.enabled ? eq.presetId : "" },
                                                        set: { id in EQPreset.named(id).map(eq.select) })) {
                        ForEach(EQPreset.all) { Text($0.name).tag($0.id) }
                    }
                    .pickerStyle(.inline)
                }
            }
        }
    }
}
