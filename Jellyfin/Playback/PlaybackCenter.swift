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

    init() {
        music.onStateChange = { [weak self] in self?.updateNowPlaying() }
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

    private func installRemoteCommands() {
        let c = MPRemoteCommandCenter.shared()
        c.playCommand.addTarget { [weak self] _ in MainActor.assumeIsolated { self?.music.player.play() }; return .success }
        c.pauseCommand.addTarget { [weak self] _ in MainActor.assumeIsolated { self?.music.pause() }; return .success }
        c.togglePlayPauseCommand.addTarget { [weak self] _ in MainActor.assumeIsolated { self?.music.togglePlayPause() }; return .success }
        c.nextTrackCommand.addTarget { [weak self] _ in MainActor.assumeIsolated { self?.music.next() }; return .success }
        c.previousTrackCommand.addTarget { [weak self] _ in MainActor.assumeIsolated { self?.music.previous() }; return .success }
        c.changePlaybackPositionCommand.addTarget { [weak self] e in
            guard let e = e as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            MainActor.assumeIsolated { self?.music.seek(to: e.positionTime) }
            return .success
        }
    }

    private func updateNowPlaying() {
        let center = MPNowPlayingInfoCenter.default()
        guard let item = music.current, music.isActive else {
            center.nowPlayingInfo = nil
            center.playbackState = .stopped
            return
        }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: item.name ?? "",
            MPMediaItemPropertyArtist: item.albumArtist ?? item.artists?.first ?? "",
            MPMediaItemPropertyAlbumTitle: item.album ?? "",
            MPMediaItemPropertyPlaybackDuration: music.duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: music.currentTime,
            MPNowPlayingInfoPropertyPlaybackRate: music.isPlaying ? 1.0 : 0.0,
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.audio.rawValue,
        ]
        if let existing = center.nowPlayingInfo?[MPMediaItemPropertyArtwork], artworkItemId == item.id {
            info[MPMediaItemPropertyArtwork] = existing
        }
        center.nowPlayingInfo = info
        center.playbackState = music.isPlaying ? .playing : .paused

        guard artworkItemId != item.id, let url = item.posterURL(app?.client, width: 600) else { return }
        artworkItemId = item.id
        artworkTask?.cancel()
        artworkTask = Task {
            guard let image = await ImageLoader.shared.image(for: url), !Task.isCancelled else { return }
            let art = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
            var updated = center.nowPlayingInfo ?? [:]
            updated[MPMediaItemPropertyArtwork] = art
            center.nowPlayingInfo = updated
        }
    }
}
