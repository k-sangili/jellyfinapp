import SwiftUI
import AVKit

// MARK: - Video

struct TVVideoPlayer: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        let video = app.playback.video
        ZStack {
            Color.black.ignoresSafeArea()
            if let error = video.error {
                // Replaces the player so the buttons can take focus.
                VStack(spacing: 30) {
                    Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 70)).foregroundStyle(.yellow)
                    Text(error).multilineTextAlignment(.center).frame(maxWidth: 1000)
                    HStack(spacing: 30) {
                        Button("Try Again") { retry() }
                        if video.isLive && video.queue.count > 1 { Button("Next Channel") { video.changeChannel(by: 1) } }
                        Button("Close") { video.stop() }
                    }
                }
            } else if let next = video.upNext {
                TVUpNextView(next: next)
            } else {
                TVPlayerController(video: video, currentId: video.current?.id).ignoresSafeArea()
                if video.isLoading && !video.isPlaying {
                    VStack(spacing: 24) {
                        ProgressView()
                        if video.isLive, let ch = video.current {
                            Text([ch.channelNumber, ch.name].compactMap { $0 }.joined(separator: "  ")).font(.headline)
                        }
                    }
                    .allowsHitTesting(false)
                }
            }
        }
    }

    private func retry() {
        let video = app.playback.video
        let ticks = Int64(video.currentTime * 10_000_000)
        video.play(queue: video.queue, startAt: video.index, startTicks: video.isLive || ticks <= 0 ? nil : ticks)
    }
}

/// Shown when an episode ends. Takes the player's place so its buttons get the focus.
private struct TVUpNextView: View {
    @Environment(AppModel.self) private var app
    let next: BaseItem

    var body: some View {
        let video = app.playback.video
        HStack(spacing: 70) {
            RemoteImage(next.landscapeURL(app.client, width: 1000), symbol: "tv")
                .frame(width: 720, height: 405).clipShape(.rect(cornerRadius: 24))
            VStack(alignment: .leading, spacing: 18) {
                Text("Up next in \(video.countdown)s").foregroundStyle(.secondary).monospacedDigit()
                Text(next.name ?? "").font(.title2.bold()).lineLimit(2)
                Text([next.seriesName, next.episodeLabel].compactMap { $0 }.joined(separator: " · ")).foregroundStyle(.secondary)
                HStack(spacing: 24) {
                    Button("Play Now", systemImage: "play.fill") { video.playUpNextNow() }
                    Button("Close") { video.stop() }
                }
                .padding(.top, 16)
            }
            .frame(maxWidth: 800, alignment: .leading)
        }
        .onPlayPauseCommand { video.playUpNextNow() }
    }
}

/// The system Apple TV player: Siri Remote scrubbing, audio and subtitle menus, info panel.
private struct TVPlayerController: UIViewControllerRepresentable {
    let video: PlayerEngine
    // Passed in so SwiftUI updates the controller when it changes.
    let currentId: String?

    func makeUIViewController(context: Context) -> AVPlayerViewController {
        let vc = AVPlayerViewController()
        vc.player = video.player
        vc.allowsPictureInPicturePlayback = false   // the player closes with its screen
        return vc
    }

    func updateUIViewController(_ vc: AVPlayerViewController, context: Context) {
        if vc.player !== video.player { vc.player = video.player }
        vc.transportBarCustomMenuItems = video.isLive && video.queue.count > 1 ? [
            UIAction(title: "Previous Channel", image: UIImage(systemName: "chevron.down")) { [video] _ in video.changeChannel(by: -1) },
            UIAction(title: "Next Channel", image: UIImage(systemName: "chevron.up")) { [video] _ in video.changeChannel(by: 1) },
        ] : []
    }
}

// MARK: - Music

struct TVNowPlayingView: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        let music = app.playback.music
        HStack(alignment: .center, spacing: 90) {
            VStack(spacing: 26) {
                RemoteImage(music.current?.posterURL(app.client, width: 1000), symbol: "music.note")
                    .frame(width: 440, height: 440).clipShape(.rect(cornerRadius: 24))
                    .shadow(color: .black.opacity(0.5), radius: 40, y: 20)
                VStack(spacing: 6) {
                    Text(music.current?.name ?? "").font(.headline).lineLimit(1)
                    Text(music.current?.albumArtist ?? music.current?.artists?.first ?? "").foregroundStyle(.secondary).lineLimit(1)
                }
                if let error = music.error { Text(error).font(.system(size: 23)).foregroundStyle(.red).lineLimit(2) }
                VStack(spacing: 10) {
                    ProgressBar(value: music.duration > 0 ? min(music.currentTime / music.duration, 1) : 0)
                    HStack {
                        Text(Fmt.clock(music.currentTime)); Spacer(); Text(Fmt.clock(music.duration))
                    }
                    .font(.system(size: 22).monospacedDigit()).foregroundStyle(.secondary)
                }
                controls(music)
            }
            .frame(width: 760)
            .focusSection()
            queue(music)
        }
        .onPlayPauseCommand { app.playback.remotePlayPause() }
    }

    private func controls(_ music: PlayerEngine) -> some View {
        HStack(spacing: 18) {
            Button { music.toggleShuffle() } label: {
                Image(systemName: "shuffle").foregroundStyle(music.shuffleEnabled ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(.primary))
            }
            .accessibilityLabel("Shuffle")
            Button { music.previous() } label: { Image(systemName: "backward.fill") }.accessibilityLabel("Previous")
            Button { music.togglePlayPause() } label: { Image(systemName: music.isPlaying ? "pause.fill" : "play.fill") }
                .accessibilityLabel(music.isPlaying ? "Pause" : "Play")
            Button { music.next() } label: { Image(systemName: "forward.fill") }.disabled(!music.hasNext).accessibilityLabel("Next")
            Button { music.cycleRepeat() } label: {
                Image(systemName: music.repeatMode == .one ? "repeat.1" : "repeat")
                    .foregroundStyle(music.repeatMode == .off ? AnyShapeStyle(.primary) : AnyShapeStyle(Theme.accent))
            }
            .accessibilityLabel("Repeat")
            Button { music.stop() } label: { Image(systemName: "stop.fill") }.accessibilityLabel("Stop")
        }
        .buttonBorderShape(.circle)
    }

    private func queue(_ music: PlayerEngine) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 10) {
                    ForEach(Array(music.queue.enumerated()), id: \.offset) { i, t in
                        Button { music.jump(to: i) } label: { TVTrackRow(track: t, showArt: true, isCurrent: i == music.index) }
                            .buttonStyle(TVRowStyle())
                            .id(i)
                    }
                }
                .padding(.vertical, 20)
            }
            .onAppear { proxy.scrollTo(music.index, anchor: .center) }
            .onChange(of: music.index) { _, i in withAnimation { proxy.scrollTo(i, anchor: .center) } }
        }
        .focusSection()
    }
}
