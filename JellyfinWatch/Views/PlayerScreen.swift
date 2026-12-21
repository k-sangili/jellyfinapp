import SwiftUI

/// Now Playing: artwork, transport controls, Digital Crown volume, and a queue page.
struct PlayerScreen: View {
    @Environment(WatchPlayer.self) private var player

    var body: some View {
        TabView {
            ControlsPage()
            QueuePage()
        }
        .tabViewStyle(.verticalPage)
    }
}

private struct ControlsPage: View {
    @Environment(WatchPlayer.self) private var player
    @State private var crownVolume = 1.0

    var body: some View {
        @Bindable var player = player
        VStack(spacing: 4) {
            if let item = player.current {
                VStack(spacing: 1) {
                    Text(item.name ?? "").font(.headline).lineLimit(1)
                    Text(item.albumArtist ?? item.artists?.first ?? "").font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                }
                ProgressView(value: player.duration > 0 ? min(player.currentTime / player.duration, 1) : 0)
                    .tint(.accentColor)
                HStack {
                    Text(Fmt.clock(player.currentTime))
                    Spacer()
                    Text("-" + Fmt.clock(max(player.duration - player.currentTime, 0)))
                }
                .font(.system(size: 10).monospacedDigit()).foregroundStyle(.secondary)

                if let error = player.error {
                    Text(error).font(.caption2).foregroundStyle(.yellow).multilineTextAlignment(.center).lineLimit(3)
                }

                HStack {
                    Button { player.previous() } label: { Image(systemName: "backward.fill") }
                    Button { player.togglePlayPause() } label: {
                        if player.isLoading { ProgressView() }
                        else { Image(systemName: player.isPlaying ? "pause.fill" : "play.fill").font(.title2) }
                    }
                    Button { player.next() } label: { Image(systemName: "forward.fill") }
                }
                .buttonStyle(.plain)
                .font(.title3)
                .padding(.vertical, 4)

                HStack {
                    Button { player.toggleShuffle() } label: {
                        Image(systemName: "shuffle").foregroundStyle(player.shuffleEnabled ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                    }
                    Spacer()
                    Image(systemName: player.volume == 0 ? "speaker.slash.fill" : "speaker.wave.2.fill")
                        .font(.caption2).foregroundStyle(.secondary)
                    Gauge(value: player.volume) { EmptyView() }.gaugeStyle(.accessoryLinearCapacity).tint(.accentColor).frame(width: 36)
                    Spacer()
                    Button { player.cycleRepeat() } label: {
                        Image(systemName: player.repeatMode == .one ? "repeat.1" : "repeat")
                            .foregroundStyle(player.repeatMode == .off ? AnyShapeStyle(.secondary) : AnyShapeStyle(.tint))
                    }
                }
                .buttonStyle(.plain)
            } else {
                Text("Nothing playing").foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 4)
        .background {
            if let item = player.current {
                Artwork(url: player.artworkURL(for: item, width: 300), size: 220, corner: 0)
                    .blur(radius: 18).opacity(0.45).ignoresSafeArea()
            }
        }
        .focusable()
        .digitalCrownRotation($crownVolume, from: 0, through: 1, by: 0.05, sensitivity: .low, isContinuous: false, isHapticFeedbackEnabled: true)
        .onChange(of: crownVolume) { _, v in player.volume = v }
        .onAppear { crownVolume = player.volume }
    }
}

private struct QueuePage: View {
    @Environment(WatchPlayer.self) private var player

    var body: some View {
        List {
            Section("Up Next") {
                ForEach(Array(player.queue.enumerated()), id: \.offset) { i, item in
                    Button { player.jump(to: i) } label: {
                        HStack {
                            if i == player.index { Image(systemName: "speaker.wave.2.fill").foregroundStyle(.tint).font(.caption2) }
                            ItemRow(item: item)
                        }
                    }
                    .opacity(i < player.index ? 0.5 : 1)
                }
            }
            if player.isActive {
                Button("Stop", role: .destructive) { player.stop() }
            }
        }
    }
}
