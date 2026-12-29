import AVFoundation
import MediaPlayer
import SwiftUI
import os

private let log = Logger(subsystem: "com.kamesh.lumijelly.watch", category: "playback")

/// Music playback on the watch: one AVPlayer, a queue, a long-form audio session
/// (routes to Bluetooth headphones), Now Playing integration and server reporting.
@MainActor
@Observable
final class WatchPlayer {
    enum RepeatMode: CaseIterable { case off, all, one }

    weak var model: WatchModel?
    let player = AVPlayer()

    private(set) var queue: [BaseItem] = []
    private(set) var index = 0
    var current: BaseItem? { queue.indices.contains(index) ? queue[index] : nil }
    var isActive: Bool { current != nil }

    private(set) var isPlaying = false
    private(set) var isLoading = false
    private(set) var currentTime: Double = 0
    private(set) var duration: Double = 0
    var error: String?
    var shuffleEnabled = false
    var repeatMode: RepeatMode = .off
    var volume: Double = 1 { didSet { player.volume = Float(volume) } }

    private var client: JellyfinClient? { model?.client }
    private var sessionActive = false
    private var mediaSourceId: String?
    private var playSessionId: String?
    private var playMethod = "DirectPlay"
    private var reportedStart = false
    private var lastReport = Date.distantPast
    private var loadGeneration = 0
    private var timeObserver: Any?
    private var statusObservation: NSKeyValueObservation?
    private var endObserver: NSObjectProtocol?

    init() {
        player.actionAtItemEnd = .pause
        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 1, preferredTimescale: 600), queue: .main) { [weak self] t in
            MainActor.assumeIsolated { self?.tick(t) }
        }
        statusObservation = player.observe(\.timeControlStatus, options: [.new]) { [weak self] p, _ in
            let status = p.timeControlStatus
            Task { @MainActor in self?.statusChanged(status) }
        }
        endObserver = NotificationCenter.default.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification, object: nil, queue: .main) { [weak self] note in
            let item = note.object as? AVPlayerItem
            MainActor.assumeIsolated {
                guard let self, item === self.player.currentItem else { return }
                self.trackEnded()
            }
        }
        NotificationCenter.default.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.sessionActive = false }
        }
        setUpRemoteCommands()
    }

    // MARK: Public API

    func play(queue items: [BaseItem], startAt: Int = 0, shuffled: Bool = false) {
        let tracks = items.filter { $0.kind == .audio }
        guard !tracks.isEmpty else { return }
        shuffleEnabled = shuffled
        if shuffled {
            queue = tracks.shuffled()
            index = 0
        } else {
            queue = tracks
            index = min(max(0, startAt), tracks.count - 1)
        }
        Task { await loadCurrent() }
    }

    func togglePlayPause() {
        guard player.currentItem != nil else {
            if current != nil { Task { await loadCurrent() } }
            return
        }
        if player.timeControlStatus == .paused {
            Task {
                guard await ensureAudioSession() else { return }
                player.play()
            }
        } else {
            player.pause()
        }
    }

    func next() {
        guard !queue.isEmpty else { return }
        if index + 1 < queue.count { index += 1 }
        else if repeatMode == .all { index = 0 }
        else { return }
        Task { await loadCurrent() }
    }

    func previous() {
        if currentTime > 3 || index == 0 { seek(to: 0); return }
        index -= 1
        Task { await loadCurrent() }
    }

    func jump(to i: Int) {
        guard queue.indices.contains(i) else { return }
        index = i
        Task { await loadCurrent() }
    }

    func seek(to seconds: Double) {
        currentTime = seconds
        player.seek(to: CMTime(seconds: seconds, preferredTimescale: 600))
        updateNowPlaying()
    }

    func toggleShuffle() {
        shuffleEnabled.toggle()
        guard shuffleEnabled, index + 1 < queue.count else { return }
        queue = Array(queue[...index]) + queue[(index + 1)...].shuffled()
    }

    func cycleRepeat() {
        let all = RepeatMode.allCases
        repeatMode = all[(all.firstIndex(of: repeatMode)! + 1) % all.count]
    }

    func stop() {
        loadGeneration += 1
        let report = makeReport()
        let wasStarted = reportedStart
        reportedStart = false
        player.pause()
        player.replaceCurrentItem(with: nil)
        queue = []
        index = 0
        currentTime = 0
        duration = 0
        isLoading = false
        error = nil
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        if wasStarted, let client { Task { await client.reportStopped(report) } }
    }

    // MARK: Audio session

    /// watchOS only plays long-form audio to Bluetooth headphones/speakers; activating the
    /// session shows the system route picker when none is connected.
    private func ensureAudioSession() async -> Bool {
        if sessionActive { return true }
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playback, mode: .default, policy: .longFormAudio)
            sessionActive = try await session.activate(options: [])
            if !sessionActive { error = "Connect Bluetooth headphones to listen." }
        } catch {
            log.error("audio session: \(error.localizedDescription, privacy: .public)")
            self.error = "Couldn't start audio. Connect Bluetooth headphones and try again."
            sessionActive = false
        }
        return sessionActive
    }

    // MARK: Loading

    private func loadCurrent() async {
        guard let client, let item = current else { return }
        loadGeneration += 1
        let gen = loadGeneration
        await reportStoppedIfNeeded()
        isLoading = true
        error = nil
        currentTime = 0
        duration = item.runtime ?? 0
        updateNowPlaying()

        guard await ensureAudioSession() else { isLoading = false; return }
        do {
            let info = try await client.playbackInfo(itemId: item.id, startTicks: nil, profile: .watch)
            guard gen == loadGeneration else { return }
            guard let source = info.mediaSources.first, let url = client.streamURL(for: item, source: source, playSessionId: info.playSessionId) else {
                throw JellyfinError.http(0, "This track can't be played on Apple Watch.")
            }
            mediaSourceId = source.id
            playSessionId = info.playSessionId
            playMethod = source.supportsDirectPlay == true ? "DirectPlay" : (source.transcodingUrl != nil ? "Transcode" : "DirectStream")
            log.info("play \(item.name ?? item.id, privacy: .public) via \(self.playMethod, privacy: .public)")
            let asset = AVURLAsset(url: url, options: ["AVURLAssetHTTPHeaderFieldsKey": ["Authorization": client.authorizationHeader]])
            player.replaceCurrentItem(with: AVPlayerItem(asset: asset))
            player.volume = Float(volume)
            player.play()
            reportedStart = true
            lastReport = .now
            let report = makeReport()
            Task { await client.reportStart(report) }
        } catch {
            guard gen == loadGeneration else { return }
            self.error = error.localizedDescription
            isLoading = false
        }
    }

    private func trackEnded() {
        if repeatMode == .one { seek(to: 0); player.play(); return }
        if index + 1 < queue.count || repeatMode == .all { next() }
        else {
            player.pause()
            seek(to: 0)
        }
    }

    private func tick(_ time: CMTime) {
        let t = time.seconds
        guard t.isFinite else { return }
        currentTime = t
        if let d = player.currentItem?.duration.seconds, d.isFinite, d > 0 { duration = d }
        if reportedStart, Date.now.timeIntervalSince(lastReport) >= 10, let client {
            lastReport = .now
            let report = makeReport()
            Task { await client.reportProgress(report) }
        }
    }

    private func statusChanged(_ status: AVPlayer.TimeControlStatus) {
        isPlaying = status == .playing
        isLoading = status == .waitingToPlayAtSpecifiedRate
        if status == .playing { error = nil }
        if let e = player.currentItem?.error { error = e.localizedDescription; isLoading = false }
        updateNowPlaying()
        if reportedStart, let client {
            let report = makeReport()
            Task { await client.reportProgress(report) }
        }
    }

    private func makeReport() -> JellyfinClient.PlaybackReport {
        JellyfinClient.PlaybackReport(itemId: current?.id ?? "", mediaSourceId: mediaSourceId, playSessionId: playSessionId,
                                      positionTicks: Int64(max(currentTime, 0) * 10_000_000),
                                      isPaused: player.timeControlStatus == .paused, playMethod: playMethod)
    }

    private func reportStoppedIfNeeded() async {
        guard reportedStart, let client else { return }
        reportedStart = false
        await client.reportStopped(makeReport())
    }

    // MARK: Now Playing / remote commands

    private func updateNowPlaying() {
        guard let item = current else { MPNowPlayingInfoCenter.default().nowPlayingInfo = nil; return }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: item.name ?? "",
            MPMediaItemPropertyArtist: item.albumArtist ?? item.artists?.first ?? "",
            MPMediaItemPropertyAlbumTitle: item.album ?? "",
            MPNowPlayingInfoPropertyElapsedPlaybackTime: currentTime,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? 1.0 : 0.0,
        ]
        if duration > 0 { info[MPMediaItemPropertyPlaybackDuration] = duration }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    private func setUpRemoteCommands() {
        let c = MPRemoteCommandCenter.shared()
        c.playCommand.addTarget { [weak self] _ in MainActor.assumeIsolated { self?.player.play() }; return .success }
        c.pauseCommand.addTarget { [weak self] _ in MainActor.assumeIsolated { self?.player.pause() }; return .success }
        c.togglePlayPauseCommand.addTarget { [weak self] _ in MainActor.assumeIsolated { self?.togglePlayPause() }; return .success }
        c.nextTrackCommand.addTarget { [weak self] _ in MainActor.assumeIsolated { self?.next() }; return .success }
        c.previousTrackCommand.addTarget { [weak self] _ in MainActor.assumeIsolated { self?.previous() }; return .success }
    }

    // MARK: Helpers for views

    func artworkURL(for item: BaseItem, width: Int = 200) -> URL? {
        guard let client else { return nil }
        if let tag = item.imageTags?["Primary"] { return client.imageURL(item.id, .primary, tag: tag, maxWidth: width) }
        if let album = item.albumId, let tag = item.albumPrimaryImageTag { return client.imageURL(album, .primary, tag: tag, maxWidth: width) }
        return nil
    }
}
