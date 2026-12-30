import SwiftUI
import AVKit
import MediaPlayer

// MARK: - Video

struct PhoneVideoPlayer: View {
    @Environment(AppModel.self) private var app
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @State private var showChannelButtons = true
    @State private var taps = 0

    private func channelButton(_ name: String, _ symbol: String, by step: Int) -> some View {
        Button { app.playback.video.changeChannel(by: step) } label: { Image(systemName: symbol).font(.headline).frame(width: 32, height: 32) }
            .buttonStyle(.glass).buttonBorderShape(.circle)
            .accessibilityLabel(name)
    }

    var body: some View {
        let video = app.playback.video
        ZStack {
            Color.black.ignoresSafeArea()
            // The Up Next card and the error message replace AVKit's controls, which they would otherwise cover.
            // While loading, AVKit would show a crossed-out play button behind the spinner.
            AVPlayerControllerView(player: video.player, showsControls: video.upNext == nil && !video.isLoading && video.error == nil) { taps += 1 }
                .ignoresSafeArea()
            if video.isLoading {
                ProgressView().controlSize(.large).tint(.white)
            }
            if let error = video.error {
                VStack(spacing: 12) {
                    Image(systemName: "exclamationmark.triangle.fill").font(.largeTitle).foregroundStyle(.yellow)
                    Text(error).multilineTextAlignment(.center)
                    HStack {
                        Button("Close") { video.stop() }.buttonStyle(.glass)
                        Button("Retry") { video.jump(to: video.index) }.buttonStyle(.glassProminent)
                    }
                }
                .padding(30)
            }
        }
        .overlay(alignment: .topLeading) {
            if video.isLoading {   // AVKit's own close button is hidden
                Button { video.stop() } label: { Image(systemName: "xmark").font(.headline).frame(width: 32, height: 32) }
                    .buttonStyle(.glass).buttonBorderShape(.circle)
                    .accessibilityLabel("Close")
                    .padding(.leading, 16)
                    .padding(.top, 8)
            }
        }
        .overlay(alignment: .leading) {
            if video.isLive, video.queue.count > 1, showChannelButtons || !video.isPlaying || voiceOver {
                // On the left edge: AVKit keeps its own controls along the top, middle and bottom.
                VStack(spacing: 14) {
                    channelButton("Next channel", "chevron.up", by: 1)
                    channelButton("Previous channel", "chevron.down", by: -1)
                }
                .padding(.leading, 16)
                // Upright, AVKit's skip buttons reach almost to the edge, so sit above them.
                .visualEffect { v, g in
                    let screen = g.bounds(of: .named("player")) ?? .zero
                    return v.offset(y: screen.height > screen.width ? -screen.height * 0.2 : 0)
                }
                .transition(.opacity)
            }
        }
        // Shown for a few seconds after a tap or a channel change, like AVKit's controls.
        .task(id: "\(taps)|\(video.index)") {
            withAnimation { showChannelButtons = true }
            try? await Task.sleep(for: .seconds(3))
            if !Task.isCancelled { withAnimation { showChannelButtons = false } }
        }
        .overlay(alignment: .bottomTrailing) {
            if let next = video.upNext {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Up Next in \(video.countdown)s").font(.caption).foregroundStyle(.secondary)
                    Text(next.name ?? "").font(.headline).lineLimit(1)
                    HStack {
                        Button("Play Now") { video.playUpNextNow() }.buttonStyle(.glassProminent)
                        Button("Cancel") { video.cancelUpNext() }.buttonStyle(.glass)
                    }
                }
                .padding(16)
                .glassEffect(.regular, in: .rect(cornerRadius: 18))
                .frame(maxWidth: 380, alignment: .trailing)
                .padding(24)
            }
        }
        .coordinateSpace(.named("player"))
        .statusBarHidden()
        .persistentSystemOverlays(.hidden)
    }
}

/// AVKit's full player UI: scrubbing, audio/subtitle menus, AirPlay and Picture in Picture.
struct AVPlayerControllerView: UIViewControllerRepresentable {
    let player: AVPlayer
    var showsControls = true
    /// Called for every tap on the video, alongside AVKit's own handling.
    var onTap: () -> Void = {}

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var onTap: () -> Void = {}
        @objc func tapped() { onTap() }
        func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIViewController(context: Context) -> AVPlayerViewController {
        let vc = AVPlayerViewController()
        vc.player = player
        vc.allowsPictureInPicturePlayback = true
        vc.canStartPictureInPictureAutomaticallyFromInline = true
        vc.videoGravity = .resizeAspect
        // PlaybackCenter runs the lock screen. AVKit would take its buttons over and leave them off for music.
        vc.updatesNowPlayingInfoCenter = false
        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.tapped))
        tap.cancelsTouchesInView = false
        tap.delegate = context.coordinator
        vc.view.addGestureRecognizer(tap)
        return vc
    }

    func updateUIViewController(_ vc: AVPlayerViewController, context: Context) {
        context.coordinator.onTap = onTap
        if vc.player !== player { vc.player = player }
        if vc.showsPlaybackControls != showsControls { vc.showsPlaybackControls = showsControls }
    }
}

// MARK: - Now Playing

struct PhoneNowPlayingView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var scrub: Double?
    @State private var showQueue = false

    var body: some View {
        let music = app.playback.music
        VStack(spacing: 18) {
            Capsule().fill(.secondary).frame(width: 40, height: 5).padding(.top, 8)
            if showQueue {
                queue
            } else {
                Spacer(minLength: 0)
                // An overlay, so a cover that isn't square can't stretch the player past the screen.
                Color.clear.aspectRatio(1, contentMode: .fit)
                    .overlay { RemoteImage(music.current?.posterURL(app.client, width: 900), symbol: "music.note") }
                    .clipShape(.rect(cornerRadius: 16))
                    .shadow(color: .black.opacity(0.5), radius: 30, y: 16)
                    .scaleEffect(music.isPlaying ? 1 : 0.88)
                    .animation(.spring(response: 0.4, dampingFraction: 0.7), value: music.isPlaying)
                    .padding(.horizontal, 8)
                Spacer(minLength: 0)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(music.current?.name ?? "").font(.title3.bold()).lineLimit(1)
                Text(music.current?.albumArtist ?? music.current?.artists?.first ?? "").foregroundStyle(.secondary).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            VStack(spacing: 4) {
                Slider(value: Binding(get: { scrub ?? music.currentTime }, set: { scrub = $0 }),
                       in: 0...max(music.duration, 1)) { editing in
                    if editing { music.beginScrub() } else if let s = scrub { music.endScrub(at: s); scrub = nil }
                }
                .accessibilityLabel("Position").accessibilityValue(Fmt.clock(scrub ?? music.currentTime))
                HStack {
                    Text(Fmt.clock(scrub ?? music.currentTime))
                    Spacer()
                    if music.isTranscoding { Text("Transcoding").font(.caption2) }
                    Spacer()
                    Text("-" + Fmt.clock(max(music.duration - (scrub ?? music.currentTime), 0)))
                }
                .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }

            HStack {
                Button { music.toggleShuffle() } label: {
                    Image(systemName: "shuffle").foregroundStyle(music.shuffleEnabled ? Theme.accent : .secondary)
                }
                .accessibilityLabel("Shuffle").accessibilityValue(music.shuffleEnabled ? "On" : "Off")
                Spacer()
                Button { music.previous() } label: { Image(systemName: "backward.fill").font(.title) }
                    .accessibilityLabel("Previous Track")
                Spacer()
                Button { music.togglePlayPause() } label: {
                    Image(systemName: music.isPlaying ? "pause.fill" : "play.fill").font(.system(size: 44))
                }
                .accessibilityLabel(music.isPlaying ? "Pause" : "Play")
                Spacer()
                Button { music.next() } label: { Image(systemName: "forward.fill").font(.title) }.disabled(!music.hasNext)
                    .accessibilityLabel("Next Track")
                Spacer()
                Button { music.cycleRepeat() } label: {
                    Image(systemName: music.repeatMode == .one ? "repeat.1" : "repeat")
                        .foregroundStyle(music.repeatMode == .off ? .secondary : Theme.accent)
                }
                .accessibilityLabel("Repeat").accessibilityValue(music.repeatMode == .off ? "Off" : music.repeatMode == .one ? "One" : "All")
            }
            .buttonStyle(.plain)

            HStack(spacing: 14) {
                Image(systemName: "speaker.fill").foregroundStyle(.secondary)
                SystemVolumeSlider().frame(height: 30)
                Image(systemName: "speaker.wave.3.fill").foregroundStyle(.secondary)
            }

            HStack {
                AirPlayButton().frame(width: 36, height: 36)
                Spacer()
                Button { withAnimation { showQueue.toggle() } } label: {
                    Image(systemName: "list.bullet").font(.title3).foregroundStyle(showQueue ? Theme.accent : .secondary)
                }
                .accessibilityLabel(showQueue ? "Hide Queue" : "Show Queue")
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 28)
        .padding(.bottom, 12)
        .background {
            RemoteImage(music.current?.posterURL(app.client, width: 300), symbol: "music.note")
                .blur(radius: 60).opacity(0.6).ignoresSafeArea()
                .overlay(Color.black.opacity(0.35).ignoresSafeArea())
        }
        .presentationDragIndicator(.hidden)
        .onChange(of: music.isActive) { _, active in if !active { dismiss() } }
    }

    private var queue: some View {
        let music = app.playback.music
        return ScrollViewReader { proxy in
            List {
                ForEach(Array(music.queue.enumerated()), id: \.offset) { i, t in
                    Button { music.jump(to: i) } label: { TrackRow(track: t, showArt: true) }
                        .listRowBackground(Color.clear)
                        .opacity(i < music.index ? 0.45 : 1)
                        .id(i)
                        .swipeActions { if i != music.index { Button("Remove", role: .destructive) { music.remove(at: i) } } }
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .onAppear { proxy.scrollTo(music.index, anchor: .top) }
        }
    }
}

struct SystemVolumeSlider: UIViewRepresentable {
    func makeUIView(context: Context) -> MPVolumeView {
        let v = MPVolumeView()
        v.showsVolumeSlider = true
        return v
    }
    func updateUIView(_ uiView: MPVolumeView, context: Context) {}
}

struct AirPlayButton: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let v = AVRoutePickerView()
        v.tintColor = .secondaryLabel
        v.activeTintColor = UIColor(Theme.accent)
        return v
    }
    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {}
}

// MARK: - Live TV

struct PhoneLiveTVView: View {
    @Environment(AppModel.self) private var app
    @State private var channels: [BaseItem] = []
    @State private var error: String?
    @State private var loaded = false
    @State private var favoritesOnly = false
    @State private var query = ""
    #if DEBUG
    nonisolated(unsafe) static var debugAutoplayed = false
    #endif

    private var shown: [BaseItem] {
        channels.filter { c in
            (!favoritesOnly || c.userData?.isFavorite == true) &&
            (query.isEmpty || (c.name ?? "").localizedCaseInsensitiveContains(query)
                || (c.channelNumber ?? "").hasPrefix(query)
                || (c.currentProgram?.name ?? "").localizedCaseInsensitiveContains(query))
        }
    }
    /// The server returned channels but no program for any of them: it has no guide source.
    private var noGuide: Bool { loaded && !channels.isEmpty && channels.allSatisfy { $0.currentProgram == nil } }

    var body: some View {
        TimelineView(.everyMinute) { ctx in
            List {
                if noGuide && !favoritesOnly && query.isEmpty {
                    Section {
                        Label {
                            Text("No TV guide data. Channels play fine; add an XMLTV guide source to see what's on.")
                                .font(.footnote).foregroundStyle(.secondary)
                        } icon: { Image(systemName: "calendar.badge.exclamationmark").foregroundStyle(.orange) }
                        NavigationLink("Set Up Guide") { GuideSourceView() }
                    }
                }
                ForEach(shown) { ch in row(ch, now: ctx.date) }
            }
            .overlay {
                if !loaded {
                    ProgressView()
                } else if let error, channels.isEmpty {
                    ErrorView(message: error) { Task { await load() } }
                } else if channels.isEmpty {
                    ContentUnavailableView("No Channels", systemImage: "antenna.radiowaves.left.and.right",
                                           description: Text("Your server has no Live TV channels. Add a tuner (e.g. HDHomeRun) in the Jellyfin Dashboard under Live TV."))
                } else if shown.isEmpty && !query.isEmpty {
                    ContentUnavailableView.search(text: query)
                } else if shown.isEmpty && favoritesOnly {
                    ContentUnavailableView("No Favorite Channels", systemImage: "star",
                                           description: Text("Swipe left on a channel to add it to your favorites."))
                }
            }
        }
        .navigationTitle("Live TV")
        .searchable(text: $query, prompt: "Channel or show")
        .toolbar {
            ToolbarItem {
                Button { favoritesOnly.toggle() } label: { Image(systemName: favoritesOnly ? "star.fill" : "star") }
                    .accessibilityLabel(favoritesOnly ? "Show all channels" : "Show favorites only")
            }
        }
        .refreshable { await load() }
        .task(id: app.refreshToken) {
            await load()
            #if DEBUG
            // JF_LIVETV=play tunes the first channel once (dev testing).
            if ProcessInfo.processInfo.environment["JF_LIVETV"] == "play", !Self.debugAutoplayed, let first = shown.first {
                Self.debugAutoplayed = true
                play(first)
            }
            #endif
            // Keep "on now" current while the tab is open.
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(120))
                if Task.isCancelled { return }
                await load()
            }
        }
    }

    private func row(_ ch: BaseItem, now: Date) -> some View {
        Button { play(ch) } label: {
            HStack(spacing: 12) {
                RemoteImage(ch.imageTags?["Primary"] == nil ? nil : app.client?.imageURL(ch.id, .primary, tag: ch.imageTags?["Primary"], maxWidth: 160),
                            contentMode: .fit, symbol: "tv")
                    .frame(width: 56, height: 40)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(ch.channelNumber ?? "").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        Text(ch.name ?? "").font(.subheadline.weight(.semibold)).lineLimit(1)
                        if ch.userData?.isFavorite == true { Image(systemName: "star.fill").font(.caption2).foregroundStyle(.yellow) }
                    }
                    if let p = ch.currentProgram, p.isAiring(at: now) {
                        Text(p.name ?? "").font(.caption).lineLimit(1)
                        if let pr = p.progress(at: now) { ProgressView(value: pr).tint(Theme.accent) }
                    }
                }
                Spacer(minLength: 0)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .swipeActions {
            let fav = ch.userData?.isFavorite == true
            Button(fav ? "Unfavorite" : "Favorite", systemImage: fav ? "star.slash" : "star") { toggleFavorite(ch) }
                .tint(.yellow)
        }
    }

    /// The channel-up/down ring is the list as currently shown (favorites / search applied).
    private func play(_ ch: BaseItem) {
        let ring = shown
        app.playback.playChannel(ring, startAt: ring.firstIndex(where: { $0.id == ch.id }) ?? 0)
    }

    private func toggleFavorite(_ ch: BaseItem) {
        guard let i = channels.firstIndex(where: { $0.id == ch.id }) else { return }
        let on = channels[i].userData?.isFavorite != true
        func set(_ v: Bool) {
            guard let j = channels.firstIndex(where: { $0.id == ch.id }) else { return }
            if channels[j].userData == nil { channels[j].userData = UserItemData() }
            channels[j].userData?.isFavorite = v
        }
        set(on)   // optimistic; undone if the server refuses
        Task {
            do { try await app.client?.setFavorite(ch.id, on) } catch { set(!on) }
        }
    }

    private func load() async {
        guard let client = app.client else { return }
        do {
            let ch = try await client.liveTvChannels()
            if Task.isCancelled { return }
            channels = ch.sorted(by: BaseItem.channelOrder)
            error = nil
        } catch is CancellationError {
            return
        } catch let e as URLError where e.code == .cancelled {
            return
        } catch {
            self.error = error.localizedDescription
        }
        loaded = true
    }
}
