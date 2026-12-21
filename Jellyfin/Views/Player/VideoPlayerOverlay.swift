import SwiftUI
import AVKit

/// Full-window video player shown on top of the main UI.
struct VideoPlayerOverlay: View {
    @Environment(AppModel.self) private var app
    @State private var chromeVisible = true
    @State private var hideTask: Task<Void, Never>?

    var body: some View {
        let engine = app.playback.video
        ZStack {
            Color.black.ignoresSafeArea()
            AVPlayerViewRepresentable(player: engine.player)
                .ignoresSafeArea()

            if engine.isLoading && engine.error == nil, let item = engine.current {
                loading(item).transition(.opacity)
            }
            if let error = engine.error {
                VStack(spacing: 16) {
                    Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 40)).foregroundStyle(.yellow)
                    Text("Couldn't play this item").font(.title2.bold())
                    Text(error).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 420)
                    HStack {
                        Button("Close") { close() }.buttonStyle(.glass)
                        Button("Retry") {
                            if engine.isLive { engine.jump(to: engine.index) }
                            else if let item = engine.current { engine.play(queue: [item]) }
                        }
                        .buttonStyle(.glassProminent)
                    }
                }
                .padding(32)
                .glassEffect(.regular, in: .rect(cornerRadius: 24))
            }
            if let next = engine.upNext {
                upNextCard(next, engine: engine)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                    .padding(32).padding(.bottom, 60)
                    .transition(.move(edge: .trailing).combined(with: .opacity))
            }
        }
        .overlay(alignment: .topLeading) {
            HStack(spacing: 14) {
                Button(action: close) {
                    Image(systemName: "chevron.left").font(.system(size: 15, weight: .bold)).padding(8)
                }
                .buttonStyle(.glass)
                .keyboardShortcut(.cancelAction)
                .help("Back (Esc)")
                if let item = engine.current, item.kind == .tvChannel {
                    liveHeader(item, engine: engine)
                } else if let item = engine.current {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(item.kind == .episode ? (item.seriesName ?? "") : (item.name ?? "")).font(.headline)
                        if item.kind == .episode {
                            Text([item.episodeLabel, item.name].compactMap { $0 }.joined(separator: " · "))
                                .font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                    .shadow(radius: 6)
                }
            }
            .padding(.leading, 20)
            .padding(.top, 60)
            .opacity(chromeVisible || !engine.isPlaying ? 1 : 0)
            .animation(.easeInOut(duration: 0.3), value: chromeVisible)
        }
        .onContinuousHover { phase in
            if case .active = phase { poke() }
        }
        .onAppear { poke() }
        .animation(.smooth, value: engine.isLoading)
        .animation(.smooth, value: engine.upNext?.id)
    }

    private func poke() {
        chromeVisible = true
        hideTask?.cancel()
        hideTask = Task {
            try? await Task.sleep(for: .seconds(2.5))
            if !Task.isCancelled { chromeVisible = false }
        }
    }

    private func close() {
        withAnimation(.smooth(duration: 0.35)) { app.playback.video.stop() }
    }

    private func loading(_ item: BaseItem) -> some View {
        ZStack {
            RemoteImage(item.backdropURL(app.client)) { Color.black }
                .ignoresSafeArea()
                .overlay(Color.black.opacity(0.55))
            VStack(spacing: 18) {
                if item.kind == .tvChannel {
                    RemoteImage(item.posterURL(app.client, width: 400), contentMode: .fit) {
                        Image(systemName: "tv").font(.system(size: 60)).foregroundStyle(.secondary)
                    }
                        .frame(maxWidth: 220, maxHeight: 110)
                    Text([item.channelNumber, item.name].compactMap { $0 }.joined(separator: "  ")).font(.system(size: 28, weight: .heavy))
                    Text("Tuning…").foregroundStyle(.secondary)
                } else if let logo = item.logoURL(app.client) {
                    RemoteImage(logo, contentMode: .fit) { EmptyView() }.frame(maxWidth: 360, maxHeight: 110)
                } else {
                    Text(item.kind == .episode ? item.seriesName ?? "" : item.name ?? "").font(.system(size: 34, weight: .heavy))
                }
                ProgressView().controlSize(.large).padding(.top, 8)
            }
        }
        .allowsHitTesting(false)
    }

    @ViewBuilder
    private func liveHeader(_ item: BaseItem, engine: PlayerEngine) -> some View {
        HStack(spacing: 12) {
            Text("LIVE").font(.system(size: 10, weight: .heavy)).padding(.horizontal, 6).padding(.vertical, 3)
                .background(RoundedRectangle(cornerRadius: 4).fill(.red))
            VStack(alignment: .leading, spacing: 1) {
                Text([item.channelNumber, item.name].compactMap { $0 }.joined(separator: "  ")).font(.headline)
                if let p = item.currentProgram, p.isAiring() {
                    Text(p.name ?? "").font(.subheadline).foregroundStyle(.secondary)
                }
            }
            if engine.queue.count > 1 {
                HStack(spacing: 6) {
                    Button { channel(engine, -1) } label: { Image(systemName: "chevron.down").padding(4) }
                        .keyboardShortcut(.downArrow, modifiers: .command)
                        .help("Previous channel (⌘↓)")
                    Button { channel(engine, 1) } label: { Image(systemName: "chevron.up").padding(4) }
                        .keyboardShortcut(.upArrow, modifiers: .command)
                        .help("Next channel (⌘↑)")
                }
                .buttonStyle(.glass)
            }
        }
        .shadow(radius: 6)
    }

    private func channel(_ engine: PlayerEngine, _ delta: Int) {
        engine.changeChannel(by: delta)
        poke()
    }

    private func upNextCard(_ next: BaseItem, engine: PlayerEngine) -> some View {
        HStack(spacing: 16) {
            RemoteImage(next.landscapeURL(app.client, width: 400), symbol: "tv")
                .frame(width: 160, height: 90)
                .clipShape(.rect(cornerRadius: 10))
            VStack(alignment: .leading, spacing: 6) {
                Text("UP NEXT · \(engine.countdown)s").font(.caption.bold()).foregroundStyle(.secondary)
                Text(next.name ?? "").font(.headline).lineLimit(1)
                if let e = next.episodeLabel { Text(e).font(.caption).foregroundStyle(.secondary) }
                HStack {
                    Button("Play Now") { engine.playUpNextNow() }.buttonStyle(.glassProminent)
                    Button("Cancel") { engine.cancelUpNext() }.buttonStyle(.glass)
                }
                .padding(.top, 2)
            }
        }
        .padding(14)
        .frame(width: 420, alignment: .leading)
        .glassEffect(.regular, in: .rect(cornerRadius: 20))
    }
}

struct AVPlayerViewRepresentable: NSViewRepresentable {
    let player: AVPlayer

    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.player = player
        view.controlsStyle = .floating
        view.showsFullScreenToggleButton = true
        view.allowsPictureInPicturePlayback = true
        view.videoGravity = .resizeAspect
        DispatchQueue.main.async { view.window?.makeFirstResponder(view) }
        return view
    }

    func updateNSView(_ view: AVPlayerView, context: Context) {
        if view.player !== player { view.player = player }
    }
}
