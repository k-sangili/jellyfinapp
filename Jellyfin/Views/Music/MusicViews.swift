import SwiftUI

// MARK: - Track list

struct TrackList: View {
    @Environment(AppModel.self) private var app
    let tracks: [BaseItem]
    var showArtwork = false

    var body: some View {
        LazyVStack(spacing: 2) {
            ForEach(Array(tracks.enumerated()), id: \.element.id) { i, track in
                TrackRow(track: track, number: showArtwork ? nil : (track.indexNumber ?? i + 1), showArtwork: showArtwork) {
                    app.playback.playTracks(tracks, startAt: i)
                }
            }
        }
    }
}

struct TrackRow: View {
    @Environment(AppModel.self) private var app
    let track: BaseItem
    var number: Int?
    var showArtwork = false
    let action: () -> Void
    @State private var hovering = false

    private var isCurrent: Bool { app.playback.music.current?.id == track.id && app.playback.music.isActive }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 14) {
                ZStack {
                    if isCurrent {
                        Image(systemName: app.playback.music.isPlaying ? "waveform" : "pause.fill")
                            .symbolEffect(.variableColor.iterative, isActive: app.playback.music.isPlaying)
                            .foregroundStyle(Theme.accent)
                    } else if hovering {
                        Image(systemName: "play.fill")
                    } else if let number {
                        Text("\(number)").foregroundStyle(.secondary).monospacedDigit()
                    }
                }
                .font(.system(size: 13, weight: .medium))
                .frame(width: 26)

                if showArtwork {
                    RemoteImage(track.posterURL(app.client, width: 120), symbol: "music.note")
                        .frame(width: 40, height: 40)
                        .clipShape(.rect(cornerRadius: 6))
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(track.name ?? "").font(.system(size: 14, weight: isCurrent ? .semibold : .regular))
                        .foregroundStyle(isCurrent ? Theme.accent : .primary)
                        .lineLimit(1)
                    if let artist = track.artists?.joined(separator: ", "), !artist.isEmpty, artist != track.albumArtist || showArtwork {
                        Text(artist).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                Spacer()
                if track.userData?.isFavorite == true {
                    Image(systemName: "heart.fill").font(.system(size: 11)).foregroundStyle(.pink)
                }
                Text(Fmt.clock(track.runtime ?? 0)).font(.system(size: 12)).foregroundStyle(.secondary).monospacedDigit()
            }
            .padding(.horizontal, 12)
            .padding(.vertical, showArtwork ? 6 : 10)
            .background(RoundedRectangle(cornerRadius: 8).fill(.white.opacity(hovering ? 0.07 : 0)))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .itemContextMenu(track)
    }
}

// MARK: - Scrubber

struct Scrubber: View {
    let engine: PlayerEngine
    var showTimes = true
    @State private var dragValue: Double?
    @State private var hovering = false

    var body: some View {
        let duration = max(engine.duration, 0.01)
        let value = dragValue ?? engine.currentTime
        VStack(spacing: 4) {
            GeometryReader { geo in
                let progress = min(max(value / duration, 0), 1)
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.18))
                    Capsule().fill(Theme.accentGradient).frame(width: geo.size.width * progress)
                    Circle().fill(.white)
                        .frame(width: 12, height: 12)
                        .offset(x: geo.size.width * progress - 6)
                        .opacity(hovering || dragValue != nil ? 1 : 0)
                }
                .frame(height: hovering || dragValue != nil ? 6 : 4)
                .frame(maxHeight: .infinity)
                .contentShape(.rect)
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { g in
                            if dragValue == nil { engine.beginScrub() }
                            dragValue = min(max(g.location.x / geo.size.width, 0), 1) * duration
                        }
                        .onEnded { _ in
                            if let v = dragValue { engine.endScrub(at: v) }
                            dragValue = nil
                        }
                )
            }
            .frame(height: 14)
            .onHover { h in withAnimation(.easeOut(duration: 0.15)) { hovering = h } }

            if showTimes {
                HStack {
                    Text(Fmt.clock(value))
                    Spacer()
                    Text("-" + Fmt.clock(max(engine.duration - value, 0)))
                }
                .font(.system(size: 11, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(.secondary)
            }
        }
    }
}

// MARK: - Transport buttons

struct TransportControls: View {
    let engine: PlayerEngine
    var size: CGFloat = 1

    var body: some View {
        HStack(spacing: 22 * size) {
            Button { engine.previous() } label: { Image(systemName: "backward.fill").font(.system(size: 17 * size)) }
                .disabled(!engine.isActive)
            Button { engine.togglePlayPause() } label: {
                ZStack {
                    if engine.isLoading && !engine.isPlaying {
                        ProgressView().controlSize(size > 1 ? .regular : .small)
                    } else {
                        Image(systemName: engine.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 24 * size))
                            .contentTransition(.symbolEffect(.replace))
                    }
                }
                .frame(width: 34 * size, height: 34 * size)
            }
            Button { engine.next() } label: { Image(systemName: "forward.fill").font(.system(size: 17 * size)) }
                .disabled(!engine.hasNext)
        }
        .buttonStyle(.plain)
    }
}

struct ModeButtons: View {
    let engine: PlayerEngine
    var body: some View {
        HStack(spacing: 14) {
            Button { engine.toggleShuffle() } label: {
                Image(systemName: "shuffle").foregroundStyle(engine.shuffleEnabled ? Theme.accent : .secondary)
            }
            .help("Shuffle")
            Button { engine.cycleRepeat() } label: {
                Image(systemName: engine.repeatMode == .one ? "repeat.1" : "repeat")
                    .foregroundStyle(engine.repeatMode == .off ? .secondary : Theme.accent)
            }
            .help("Repeat")
        }
        .buttonStyle(.plain)
        .font(.system(size: 13, weight: .semibold))
    }
}

struct VolumeControl: View {
    @Bindable var engine: PlayerEngine
    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: engine.volume == 0 ? "speaker.slash.fill" : "speaker.fill").font(.system(size: 10)).foregroundStyle(.secondary)
            Slider(value: $engine.volume, in: 0...1).controlSize(.mini).frame(width: 80)
            Image(systemName: "speaker.wave.3.fill").font(.system(size: 10)).foregroundStyle(.secondary)
        }
    }
}

// MARK: - Mini player

struct MiniPlayer: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        let engine = app.playback.music
        if let track = engine.current, engine.isActive {
            HStack(spacing: 16) {
                Button {
                    withAnimation(.smooth(duration: 0.4)) { app.playback.showNowPlaying = true }
                } label: {
                    HStack(spacing: 12) {
                        RemoteImage(track.posterURL(app.client, width: 160), symbol: "music.note")
                            .frame(width: 44, height: 44)
                            .clipShape(.rect(cornerRadius: 8))
                            .shadow(radius: 4)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(track.name ?? "").font(.system(size: 13, weight: .semibold)).lineLimit(1)
                            Text(track.albumArtist ?? track.artists?.first ?? track.album ?? "")
                                .font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                        }
                        .frame(width: 180, alignment: .leading)
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .help("Show Now Playing")

                TransportControls(engine: engine, size: 0.85)

                Scrubber(engine: engine, showTimes: false)
                    .frame(minWidth: 120)
                Text("\(Fmt.clock(engine.currentTime)) / \(Fmt.clock(engine.duration))")
                    .font(.system(size: 11, weight: .medium)).monospacedDigit().foregroundStyle(.secondary)
                    .fixedSize()

                ModeButtons(engine: engine)
                EQButton()
                VolumeControl(engine: engine)

                Button {
                    withAnimation(.smooth(duration: 0.4)) { app.playback.showNowPlaying = true }
                } label: { Image(systemName: "list.bullet") }
                .buttonStyle(.plain).help("Queue")

                Button { withAnimation(.smooth) { engine.stop() } } label: { Image(systemName: "xmark") }
                    .buttonStyle(.plain).foregroundStyle(.secondary).help("Stop")
            }
            .font(.system(size: 13, weight: .semibold))
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .glassEffect(.regular, in: .rect(cornerRadius: 22))
            .padding(.horizontal, 16)
            .padding(.bottom, 12)
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }
}

// MARK: - Now Playing

struct NowPlayingView: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        let engine = app.playback.music
        GeometryReader { geo in
        let art = max(160, min(440, geo.size.height - 380))
        let showInfo = geo.size.width >= 1240
        ZStack {
            if let track = engine.current {
                RemoteImage(track.posterURL(app.client, width: 600)) { Theme.background }
                    .scaleEffect(1.4)
                    .blur(radius: 90)
                    .overlay(Color.black.opacity(0.45))
                    .ignoresSafeArea()
                    .animation(.easeInOut(duration: 0.6), value: track.id)

                VStack(spacing: 0) {
                Spacer(minLength: 60)
                HStack(alignment: .center, spacing: 40) {
                    if showInfo {
                        TrackInfoPanel(engine: engine)
                            .frame(width: 250)
                            .transition(.opacity.combined(with: .move(edge: .leading)))
                    }
                    VStack(spacing: 22) {
                        RemoteImage(track.posterURL(app.client, width: 900), symbol: "music.note")
                            .frame(width: art, height: art)
                            .clipShape(.rect(cornerRadius: 20))
                            .shadow(color: .black.opacity(0.5), radius: 40, y: 20)
                            .scaleEffect(engine.isPlaying ? 1 : 0.92)
                            .animation(.spring(response: 0.5, dampingFraction: 0.7), value: engine.isPlaying)
                            .id(track.id)
                            .transition(.opacity)

                        VStack(spacing: 6) {
                            Text(track.name ?? "").font(.system(size: 24, weight: .bold)).lineLimit(1)
                            Text([track.albumArtist ?? track.artists?.first, track.album].compactMap { $0 }.joined(separator: " — "))
                                .font(.system(size: 15)).foregroundStyle(.secondary).lineLimit(1)
                            if !showInfo {
                                let q = AudioQuality(source: engine.currentSource, transcoding: engine.isTranscoding)
                                if !q.summary.isEmpty {
                                    Text((q.badge.map { $0 + "  ·  " } ?? "") + q.summary)
                                        .font(.system(size: 11, weight: .semibold)).monospacedDigit()
                                        .foregroundStyle(.tertiary).lineLimit(1)
                                        .padding(.top, 2)
                                }
                            }
                        }

                        Scrubber(engine: engine).frame(width: max(art, 360))

                        HStack {
                            ModeButtons(engine: engine)
                            Spacer()
                            TransportControls(engine: engine, size: 1.35)
                            Spacer()
                            Color.clear.frame(width: 44, height: 1)
                        }
                        .frame(width: max(art, 360))
                        VolumeControl(engine: engine)
                        HStack(alignment: .top, spacing: 10) {
                            EQPresetStrip(compact: true)
                            EQButton().font(.system(size: 13, weight: .semibold)).padding(.top, 5)
                        }
                        .frame(width: max(art, 440))
                    }
                    .frame(maxWidth: 480)

                    QueueList(engine: engine)
                        .frame(width: 360)
                        .frame(maxHeight: geo.size.height - 120)
                }
                .padding(.horizontal, 40)
                .animation(.smooth, value: showInfo)
                Spacer(minLength: 24)
                }
            }
        }
        .frame(width: geo.size.width, height: geo.size.height)
        .clipped()
        .overlay(alignment: .topLeading) {
            Button {
                withAnimation(.smooth(duration: 0.4)) { app.playback.showNowPlaying = false }
            } label: {
                Label("Library", systemImage: "chevron.down")
                    .font(.system(size: 13, weight: .semibold))
                    .padding(.horizontal, 6).padding(.vertical, 2)
            }
            .buttonStyle(.glass)
            .keyboardShortcut(.cancelAction)
            .help("Back to library (Esc)")
            .padding(.leading, 24)
            .padding(.top, 60)
        }
        }
        .background(Theme.background)
    }
}

struct QueueList: View {
    @Environment(AppModel.self) private var app
    let engine: PlayerEngine

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Up Next").font(.system(size: 18, weight: .bold))
                Spacer()
                Text("\(max(engine.queue.count - engine.index - 1, 0)) songs").font(.caption).foregroundStyle(.secondary)
            }
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(Array(engine.queue.enumerated()), id: \.offset) { i, track in
                            Button { engine.jump(to: i) } label: {
                                HStack(spacing: 10) {
                                    RemoteImage(track.posterURL(app.client, width: 100), symbol: "music.note")
                                        .frame(width: 38, height: 38)
                                        .clipShape(.rect(cornerRadius: 6))
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(track.name ?? "").font(.system(size: 13, weight: i == engine.index ? .bold : .regular))
                                            .foregroundStyle(i == engine.index ? Theme.accent : .primary).lineLimit(1)
                                        Text(track.albumArtist ?? track.artists?.first ?? "").font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                                    }
                                    Spacer()
                                    if i == engine.index {
                                        Image(systemName: "waveform").foregroundStyle(Theme.accent)
                                            .symbolEffect(.variableColor.iterative, isActive: engine.isPlaying)
                                    } else {
                                        Text(Fmt.clock(track.runtime ?? 0)).font(.system(size: 11)).foregroundStyle(.secondary).monospacedDigit()
                                    }
                                }
                                .padding(8)
                                .background(RoundedRectangle(cornerRadius: 8).fill(i == engine.index ? .white.opacity(0.08) : .clear))
                                .opacity(i < engine.index ? 0.45 : 1)
                                .contentShape(.rect)
                            }
                            .buttonStyle(.plain)
                            .contextMenu {
                                if i != engine.index { Button("Remove from Queue", systemImage: "minus.circle") { engine.remove(at: i) } }
                            }
                            .id(i)
                        }
                    }
                }
                .scrollIndicators(.never)
                .onAppear { proxy.scrollTo(engine.index, anchor: .top) }
                .onChange(of: engine.index) { withAnimation { proxy.scrollTo(engine.index, anchor: .top) } }
            }
        }
        .padding(18)
        .frame(maxHeight: 560)
        .glassEffect(.regular, in: .rect(cornerRadius: 22))
    }
}
