import SwiftUI
import MediaPlayer

/// Routes play requests to the right engine and drives the system Now Playing / media keys.
@MainActor
@Observable
final class PlaybackCenter {
    let video = PlayerEngine(kind: .video)
    let music = PlayerEngine(kind: .audio)
    let equalizer = Equalizer()
    var showNowPlaying = false
    var lastError: String?

    private weak var app: AppModel?
    private var artworkTask: Task<Void, Never>?
    private var artworkItemId: String?
    private var lastRemotePress = Date.distantPast
    #if DEBUG
    private var lockLogCount = 0
    #endif

    init() {
        music.onStateChange = { [weak self] in self?.updateNowPlaying() }
        #if os(iOS)
        video.onStateChange = { [weak self] in self?.updateNowPlaying() }
        #endif
        music.equalizer = equalizer
        installRemoteCommands()
    }

    func attach(_ app: AppModel) {
        self.app = app
        video.app = app
        music.app = app
    }

    // MARK: Entry points

    /// Plays anything: movies/episodes go to the video player, tracks/albums/folders of music to the music player.
    func play(_ request: PlayRequest) {
        Task { await resolveAndPlay(request) }
    }

    func play(item: BaseItem, startTicks: Int64? = nil) {
        if item.kind == .audio { startMusic([item]); return }
        if item.kind == .musicAlbum || item.kind == .playlist { Task { await playContainer(item, shuffle: false) }; return }
        if item.isPlayable { startVideo(item, startTicks: startTicks ?? item.resumeTicks); return }
        Task {
            if let req = await PlaybackResolver.request(for: item, client: app?.client) { await resolveAndPlay(req) }
        }
    }

    func shuffle(_ container: BaseItem) {
        Task { await playContainer(container, shuffle: true) }
    }

    func shuffleLibrary(_ libraryId: String) {
        Task {
            guard let client = app?.client else { return }
            do {
                let tracks = try await client.shuffledTracks(libraryId: libraryId)
                guard !tracks.isEmpty else { lastError = "No tracks to shuffle."; return }
                music.shuffleEnabled = true
                startMusic(tracks)
            } catch { lastError = error.localizedDescription }
        }
    }

    func playTracks(_ tracks: [BaseItem], startAt: Int = 0) { startMusic(tracks, startAt: startAt) }

    // MARK: Internals

    private func resolveAndPlay(_ request: PlayRequest) async {
        guard let client = app?.client else { return }
        do {
            let item = try await client.item(request.itemId)
            if item.kind == .audio { startMusic([item]) }
            else { startVideo(item, startTicks: request.startTicks) }
        } catch {
            lastError = error.localizedDescription
        }
    }

    private func playContainer(_ container: BaseItem, shuffle: Bool) async {
        guard let client = app?.client else { return }
        do {
            var tracks = try await client.tracks(parentId: container.id)
            guard !tracks.isEmpty else { lastError = "Nothing to play."; return }
            if shuffle { tracks.shuffle() }
            music.shuffleEnabled = shuffle
            startMusic(tracks)
        } catch { lastError = error.localizedDescription }
    }

    /// Plays a channel; the rest of the list becomes the channel-up/down ring.
    func playChannel(_ channels: [BaseItem], startAt: Int) {
        guard channels.indices.contains(startAt) else { return }
        music.pause()
        withAnimation(.smooth) { showNowPlaying = false }
        video.play(queue: channels, startAt: startAt)
    }

    private func startVideo(_ item: BaseItem, startTicks: Int64?) {
        music.pause()
        withAnimation(.smooth) { showNowPlaying = false }
        video.play(queue: [item], startTicks: startTicks)
    }

    private func startMusic(_ tracks: [BaseItem], startAt: Int = 0) {
        if video.isActive { video.stop() }
        music.play(queue: tracks, startAt: startAt)
    }

    // MARK: Now Playing

    /// The engine media keys act on. On Apple TV the system player handles the remote itself
    /// while a video is up, so music paused in the background must not react as well.
    private var remoteTarget: PlayerEngine? {
        #if os(tvOS)
        return video.isActive ? nil : music
        #else
        return shownEngine
        #endif
    }

    /// On Apple TV one press of the remote's Play/Pause button can arrive twice: from the
    /// focused view and from the system command center. Only the first one counts, or the
    /// second would undo it.
    func remotePlayPause(_ action: @MainActor (PlayerEngine) -> Void = { $0.togglePlayPause() }) {
        guard let target = remoteTarget else { return }
        #if os(tvOS)
        let now = Date()
        guard now.timeIntervalSince(lastRemotePress) > 0.3 else { return }
        playbackLog.info("remote play/pause, was playing=\(target.isPlaying)")
        lastRemotePress = now
        #endif
        action(target)
    }

    private func installRemoteCommands() {
        let c = MPRemoteCommandCenter.shared()
        c.playCommand.addTarget { [weak self] _ in MainActor.assumeIsolated { self?.remotePlayPause { $0.player.play() } }; return .success }
        c.pauseCommand.addTarget { [weak self] _ in MainActor.assumeIsolated { self?.remotePlayPause { $0.pause() } }; return .success }
        c.togglePlayPauseCommand.addTarget { [weak self] _ in MainActor.assumeIsolated { self?.remotePlayPause { $0.togglePlayPause() } }; return .success }
        c.nextTrackCommand.addTarget { [weak self] _ in MainActor.assumeIsolated { self?.remoteTarget?.next() }; return .success }
        c.previousTrackCommand.addTarget { [weak self] _ in MainActor.assumeIsolated { self?.remoteTarget?.previous() }; return .success }
        c.changePlaybackPositionCommand.addTarget { [weak self] e in
            guard let e = e as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            MainActor.assumeIsolated { self?.remoteTarget?.seek(to: e.positionTime) }
            return .success
        }
        #if os(iOS)
        c.skipForwardCommand.preferredIntervals = [10]
        c.skipBackwardCommand.preferredIntervals = [10]
        c.skipForwardCommand.addTarget { [weak self] _ in MainActor.assumeIsolated { self?.remoteTarget?.skip(10) }; return .success }
        c.skipBackwardCommand.addTarget { [weak self] _ in MainActor.assumeIsolated { self?.remoteTarget?.skip(-10) }; return .success }
        #endif
    }

    /// The engine shown on the lock screen and in Control Center.
    private var shownEngine: PlayerEngine {
        #if os(iOS)
        return video.isActive ? video : music
        #else
        return music
        #endif
    }

    #if os(iOS)
    /// Turns on the lock screen buttons that suit what's playing.
    private func updateCommands(for engine: PlayerEngine) {
        let c = MPRemoteCommandCenter.shared()
        let isVideo = engine.kind == .video, live = engine.isLive
        for command in [c.playCommand, c.pauseCommand, c.togglePlayPauseCommand] { command.isEnabled = true }
        // Songs and channels step to the next one; movies and episodes skip within the video.
        c.nextTrackCommand.isEnabled = !isVideo || (live && engine.hasNext)
        c.previousTrackCommand.isEnabled = !isVideo || (live && engine.hasPrevious)
        c.skipForwardCommand.isEnabled = isVideo && !live
        c.skipBackwardCommand.isEnabled = isVideo && !live
        c.changePlaybackPositionCommand.isEnabled = !live
    }
    #endif

    #if DEBUG
    /// JF_LOCKLOG=1 tells the (pretend) server which lock screen buttons are on, so UI tests can check them.
    private func logCommands(_ engine: PlayerEngine) {
        let env = ProcessInfo.processInfo.environment
        guard env["JF_LOCKLOG"] != nil, let server = env["JF_SERVER"], var url = URLComponents(string: server + "/LockScreen") else { return }
        let c = MPRemoteCommandCenter.shared(), info = MPNowPlayingInfoCenter.default().nowPlayingInfo
        let on = [("play", c.playCommand), ("next", c.nextTrackCommand), ("skip", c.skipForwardCommand), ("scrub", c.changePlaybackPositionCommand)]
            .filter { $0.1.isEnabled }.map(\.0).joined(separator: ",")
        lockLogCount += 1   // requests can arrive out of order
        url.queryItems = [.init(name: "n", value: String(format: "%05d", lockLogCount)), .init(name: "on", value: on), .init(name: "playing", value: "\(engine.isPlaying)"),
                          .init(name: "title", value: info?[MPMediaItemPropertyTitle] as? String ?? "none")]
        if let u = url.url { URLSession.shared.dataTask(with: u).resume() }
    }
    #endif

    private func subtitle(for item: BaseItem) -> String {
        switch item.kind {
        case .tvChannel: item.currentProgram.flatMap { $0.isAiring() ? $0.name : nil } ?? ""
        case .episode: [item.seriesName, item.episodeLabel].compactMap { $0 }.joined(separator: " · ")
        case .audio: item.albumArtist ?? item.artists?.first ?? ""
        default: Fmt.year(item) ?? ""
        }
    }

    private func updateNowPlaying() {
        let center = MPNowPlayingInfoCenter.default()
        let engine = shownEngine
        #if DEBUG
        defer { logCommands(engine) }
        #endif
        #if os(iOS)
        updateCommands(for: engine)
        #endif
        guard let item = engine.current, engine.isActive else {
            artworkTask?.cancel()
            artworkItemId = nil
            center.nowPlayingInfo = nil
            center.playbackState = .stopped
            return
        }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: item.name ?? "",
            MPMediaItemPropertyArtist: subtitle(for: item),
            MPMediaItemPropertyAlbumTitle: item.album ?? "",
            MPMediaItemPropertyPlaybackDuration: engine.duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: engine.currentTime,
            MPNowPlayingInfoPropertyPlaybackRate: engine.isPlaying ? Double(engine.player.rate) : 0.0,
            MPNowPlayingInfoPropertyMediaType: (engine.kind == .video ? MPNowPlayingInfoMediaType.video : .audio).rawValue,
        ]
        if engine.isLive {
            info[MPNowPlayingInfoPropertyIsLiveStream] = true
            info[MPMediaItemPropertyPlaybackDuration] = nil
            info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = nil
        }
        if let existing = center.nowPlayingInfo?[MPMediaItemPropertyArtwork], artworkItemId == item.id {
            info[MPMediaItemPropertyArtwork] = existing
        }
        center.nowPlayingInfo = info
        center.playbackState = engine.isPlaying ? .playing : .paused

        guard artworkItemId != item.id, let url = item.posterURL(app?.client, width: 600) else { return }
        artworkItemId = item.id
        artworkTask?.cancel()
        artworkTask = Task {
            guard let image = await ImageLoader.shared.image(for: url), !Task.isCancelled else { return }
            let art = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
            guard var updated = center.nowPlayingInfo else { return }
            updated[MPMediaItemPropertyArtwork] = art
            center.nowPlayingInfo = updated
        }
    }
}
