import AVFoundation
import SwiftUI
import os

let playbackLog = Logger(subsystem: "com.kamesh.jellyfin", category: "playback")

/// One AVPlayer plus a queue, server progress reporting and UI-facing state.
/// The app owns two: one for video, one for music.
@MainActor
@Observable
final class PlayerEngine {
    enum Kind { case video, audio }
    enum RepeatMode: CaseIterable { case off, all, one }

    let kind: Kind
    let player = AVPlayer()
    weak var app: AppModel?

    // Queue
    private(set) var queue: [BaseItem] = []
    private(set) var index = 0
    var current: BaseItem? { queue.indices.contains(index) ? queue[index] : nil }
    var hasNext: Bool { index + 1 < queue.count || (repeatMode == .all && !queue.isEmpty) || (isLive && queue.count > 1) }
    var hasPrevious: Bool { index > 0 || (isLive && queue.count > 1) }

    // State
    private(set) var isActive = false
    private(set) var isLoading = false
    private(set) var isPlaying = false
    var error: String?
    private(set) var currentTime: Double = 0
    private(set) var duration: Double = 0
    var shuffleEnabled = false
    var repeatMode: RepeatMode = .off
    var volume: Float = 1 { didSet { player.volume = volume } }

    // Video "Up Next"
    private(set) var upNext: BaseItem?
    private(set) var countdown = 0
    /// The media source the server chose for the current item (codec, bitrate, streams).
    private(set) var currentSource: MediaSourceInfo?
    var isTranscoding: Bool { playMethod == "Transcode" }
    /// Music only: applied to each track as it loads.
    var equalizer: Equalizer?
    /// False when the current stream can't be equalized (an HLS transcode).
    private(set) var eqAvailable = true

    /// Called whenever the current item or play state changes (Now Playing integration).
    var onStateChange: (() -> Void)?

    private var client: JellyfinClient? { app?.client }
    private var mediaSourceId: String?
    private var liveStreamId: String?
    var isLive: Bool { current?.kind == .tvChannel }
    private var playSessionId: String?
    private var playMethod = "DirectPlay"
    private var reportedStart = false
    private var lastReport = Date.distantPast
    private var timeObserver: Any?
    private var observations: [NSKeyValueObservation] = []
    private var endObserver: NSObjectProtocol?
    private var countdownTask: Task<Void, Never>?
    private var loadGeneration = 0
    private var isScrubbing = false
    private var lastRate: Float = 0

    init(kind: Kind) {
        self.kind = kind
        player.actionAtItemEnd = .pause
        #if os(iOS)
        // Keep the sound of a video going when the phone is locked.
        player.audiovisualBackgroundPlaybackPolicy = .continuesIfPossible
        #endif
        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.5, preferredTimescale: 600), queue: .main) { [weak self] time in
            MainActor.assumeIsolated { self?.tick(time) }
        }
        observations.append(player.observe(\.timeControlStatus, options: [.new]) { [weak self] p, _ in
            let status = p.timeControlStatus
            Task { @MainActor in self?.statusChanged(status) }
        })
    }

    // MARK: Public API

    func play(queue items: [BaseItem], startAt: Int = 0, startTicks: Int64? = nil) {
        guard !items.isEmpty else { return }
        cancelUpNext()
        queue = items
        index = min(max(0, startAt), items.count - 1)
        isActive = true
        Task { await loadCurrent(startTicks: startTicks) }
    }

    func togglePlayPause() {
        guard player.currentItem != nil else { return }
        if player.timeControlStatus == .paused {
            if duration > 0, currentTime >= duration - 0.5 { seek(to: 0) }
            player.play()
        } else {
            player.pause()
        }
    }

    /// Live TV: move `delta` channels through the ring, wrapping at either end.
    func changeChannel(by delta: Int) {
        let n = queue.count
        guard n > 1 else { return }
        jump(to: ((index + delta) % n + n) % n)
    }

    func next() {
        if isLive { changeChannel(by: 1); return }
        guard !queue.isEmpty else { return }
        if index + 1 < queue.count { index += 1 }
        else if repeatMode == .all { index = 0 }
        else { return }
        Task { await loadCurrent(startTicks: nil) }
    }

    func previous() {
        // Live TV has no "restart": previous always means the channel below.
        if isLive { changeChannel(by: -1); return }
        if currentTime > 3 || index == 0 { seek(to: 0); return }
        index -= 1
        Task { await loadCurrent(startTicks: nil) }
    }

    func jump(to i: Int) {
        guard queue.indices.contains(i) else { return }
        index = i
        Task { await loadCurrent(startTicks: nil) }
    }

    func seek(to seconds: Double) {
        currentTime = seconds
        player.seek(to: CMTime(seconds: seconds, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
        onStateChange?()
    }

    func skip(_ delta: Double) { seek(to: min(max(0, currentTime + delta), max(duration, 0))) }

    func beginScrub() { isScrubbing = true }
    func endScrub(at seconds: Double) { isScrubbing = false; seek(to: seconds) }

    func toggleShuffle() {
        shuffleEnabled.toggle()
        guard shuffleEnabled, index + 1 < queue.count else { return }
        let upcoming = queue[(index + 1)...].shuffled()
        queue = Array(queue[...index]) + upcoming
    }

    func cycleRepeat() {
        let all = RepeatMode.allCases
        repeatMode = all[(all.firstIndex(of: repeatMode)! + 1) % all.count]
    }

    func enqueue(_ items: [BaseItem], next playNext: Bool = false) {
        if queue.isEmpty { play(queue: items); return }
        if playNext { queue.insert(contentsOf: items, at: index + 1) } else { queue += items }
    }

    func remove(at i: Int) {
        guard queue.indices.contains(i), i != index else { return }
        queue.remove(at: i)
        if i < index { index -= 1 }
    }

    func pause() { player.pause() }

    /// Stops playback, reports to the server and hides the UI.
    func stop() {
        cancelUpNext()
        loadGeneration += 1
        let report = makeReport()
        let wasStarted = reportedStart
        let open = takeOpenSession()
        reportedStart = false
        player.pause()
        player.replaceCurrentItem(with: nil)
        isActive = false
        isLoading = false
        error = nil
        queue = []
        index = 0
        currentSource = nil
        currentTime = 0
        duration = 0
        onStateChange?()
        if let client {
            Task {
                if wasStarted { await client.reportStopped(report) }
                await client.releasePlayback(playSessionId: open.playSessionId, liveStreamId: open.liveStreamId)
                if wasStarted { self.app?.refreshToken += 1 }
            }
        }
    }

    func playUpNextNow() {
        guard let next = upNext else { return }
        cancelUpNext()
        queue.append(next)
        index = queue.count - 1
        Task { await loadCurrent(startTicks: nil) }
    }

    func cancelUpNext() {
        countdownTask?.cancel()
        countdownTask = nil
        upNext = nil
    }

    // MARK: Loading

    private func loadCurrent(startTicks: Int64?) async {
        guard let client, let item = current else { return }
        loadGeneration += 1
        let gen = loadGeneration
        await reportStoppedIfNeeded()
        isLoading = true
        error = nil
        currentTime = Double(startTicks ?? 0) / 10_000_000
        duration = item.runtime ?? 0
        currentSource = nil
        onStateChange?()
        do {
            let info = try await client.playbackInfo(itemId: item.id, startTicks: startTicks, live: item.kind == .tvChannel)
            // PlaybackInfo has now opened a tuner stream (live TV) and/or a transcode
            // session on the server. If this load was superseded (channel surfing, Close
            // while loading), free them right away instead of leaking the tuner.
            guard gen == loadGeneration else {
                await client.releasePlayback(playSessionId: info.playSessionId, liveStreamId: info.mediaSources.first?.liveStreamId)
                return
            }
            liveStreamId = info.mediaSources.first?.liveStreamId
            playSessionId = info.playSessionId
            guard let source = info.mediaSources.first,
                  let url = client.streamURL(for: item, source: source, playSessionId: info.playSessionId) else {
                await releaseOpenSession()
                throw JellyfinError.http(0, "This item can't be played on this device.")
            }
            mediaSourceId = source.id
            currentSource = source
            playMethod = source.transcodingUrl != nil && source.supportsDirectPlay != true ? "Transcode" : "DirectPlay"

            playbackLog.info("load \(item.name ?? "", privacy: .public) method=\(self.playMethod, privacy: .public) live=\(source.liveStreamId ?? "-", privacy: .public) path=\(url.path, privacy: .public)")
            let asset = AVURLAsset(url: url, options: ["AVURLAssetHTTPHeaderFieldsKey": ["Authorization": client.authorizationHeader]])
            let playerItem = AVPlayerItem(asset: asset)
            playerItem.preferredForwardBufferDuration = kind == .video ? 30 : 0
            #if !os(macOS)
            if kind == .video { playerItem.externalMetadata = Self.metadata(for: item) }
            #endif
            if item.kind == .tvChannel {
                // Start a few segments behind the live edge: a freshly opened tuner
                // transcode has only 1–2 segments, and starting at the very edge stalls.
                playerItem.automaticallyPreservesTimeOffsetFromLive = true
                playerItem.configuredTimeOffsetFromLive = CMTime(seconds: 9, preferredTimescale: 600)
            }
            if let equalizer {
                eqAvailable = await equalizer.attach(to: playerItem, asset: asset)
                guard gen == loadGeneration else { return }
            }
            observeItem(playerItem)
            player.replaceCurrentItem(with: playerItem)
            if let ticks = startTicks, ticks > 0 {
                await player.seek(to: CMTime(seconds: Double(ticks) / 10_000_000, preferredTimescale: 600),
                                  toleranceBefore: .zero, toleranceAfter: .zero)
            }
            guard gen == loadGeneration else { return }
            player.volume = volume
            player.play()
            reportedStart = true
            lastReport = Date()
            await client.reportStart(makeReport())
        } catch {
            guard gen == loadGeneration else { return }
            self.error = error.localizedDescription
            isLoading = false
        }
    }

    private func observeItem(_ item: AVPlayerItem) {
        observations = Array(observations.prefix(1))   // keep the timeControlStatus observer
        observations.append(item.observe(\.status, options: [.new]) { [weak self] obj, _ in
            let status = obj.status
            let err = obj.error?.localizedDescription
            Task { @MainActor in
                guard let self else { return }
                if status == .readyToPlay {
                    self.isLoading = false
                    let d = obj.duration.seconds
                    if d.isFinite, d > 0 { self.duration = d }
                    self.onStateChange?()
                } else if status == .failed {
                    let ns = obj.error as NSError?
                    let under = ns?.userInfo[NSUnderlyingErrorKey] as? NSError
                    playbackLog.error("item failed: \(ns?.domain ?? "", privacy: .public) \(ns?.code ?? 0) / \(under?.domain ?? "", privacy: .public) \(under?.code ?? 0) \(under?.userInfo[NSLocalizedDescriptionKey] as? String ?? (under?.userInfo["NSDescription"] as? String ?? ""), privacy: .public)")
                    self.isLoading = false
                    self.error = err ?? "Playback failed."
                }
            }
        })
        NotificationCenter.default.addObserver(forName: .AVPlayerItemNewErrorLogEntry, object: item, queue: .main) { n in
            if let e = (n.object as? AVPlayerItem)?.errorLog()?.events.last {
                playbackLog.error("stream error \(e.errorStatusCode) \(e.errorDomain, privacy: .public): \(e.errorComment ?? "", privacy: .public) path=\(URL(string: e.uri ?? "")?.path ?? "", privacy: .public)")
            }
        }
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        endObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { [weak self] _ in
            Task { @MainActor in await self?.didFinish() }
        }
    }

    private func tick(_ time: CMTime) {
        let playing = player.timeControlStatus == .playing
        if playing != isPlaying { isPlaying = playing; if playing { isLoading = false }; onStateChange?() }
        guard !isScrubbing else { return }
        let s = time.seconds
        let jumped = s.isFinite && abs(s - currentTime) > 2 || player.rate != lastRate   // moved or sped up with AVKit's controls
        if s.isFinite { currentTime = s }
        lastRate = player.rate
        if jumped { onStateChange?() }
        if let d = player.currentItem?.duration.seconds, d.isFinite, d > 0 { duration = d }
        if reportedStart, Date().timeIntervalSince(lastReport) > 10, let client {
            lastReport = Date()
            let r = makeReport()
            Task { await client.reportProgress(r) }
        }
    }

    private func statusChanged(_ status: AVPlayer.TimeControlStatus) {
        let playing = status == .playing
        if playing != isPlaying { isPlaying = playing; onStateChange?() }
        if playing { isLoading = false }
        if status == .paused, reportedStart, let client {
            let r = makeReport()
            Task { await client.reportProgress(r) }
        }
    }

    private func didFinish() async {
        if kind == .audio {
            if repeatMode == .one { seek(to: 0); player.play(); return }
            if hasNext { next() } else { await reportStoppedIfNeeded(); app?.refreshToken += 1 }
            return
        }
        // Video: offer next episode. If the player is closed or moves on while we ask
        // the server, the generation changes and nothing must start behind the user's back.
        let gen = loadGeneration
        await reportStoppedIfNeeded()
        app?.refreshToken += 1
        guard gen == loadGeneration else { return }
        guard let item = current, item.kind == .episode, let sid = item.seriesId, let client else { closeAfterLastVideo(); return }
        let eps = (try? await client.episodes(seriesId: sid, startItemId: item.id, limit: 2)) ?? []
        guard gen == loadGeneration else { return }
        guard let next = eps.first(where: { $0.id != item.id }) else { closeAfterLastVideo(); return }
        upNext = next
        #if os(iOS)
        // Nobody sees the countdown on a locked phone, and iOS suspends a silent app.
        if UIApplication.shared.applicationState == .background { playUpNextNow(); return }
        #endif
        countdown = 10
        countdownTask?.cancel()
        countdownTask = Task {
            while countdown > 0 {
                try? await Task.sleep(for: .seconds(1))
                if Task.isCancelled { return }
                countdown -= 1
            }
            playUpNextNow()
        }
    }

    /// Apple TV has no window to fall back to, so return to browsing instead of
    /// sitting on the last frame.
    private func closeAfterLastVideo() {
        #if os(tvOS)
        stop()
        #endif
    }

    #if !os(macOS)
    /// Fits the info panel's three lines. The panel once hung in text layout on tvOS 27
    /// (watchdog kill), so keep it off the path that truncates long text with "MORE".
    private static func shortened(_ text: String) -> String {
        let limit = 220
        let flat = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard flat.count > limit else { return flat }
        let cut = flat.prefix(limit)
        return (cut.lastIndex(of: " ").map { String(cut[..<$0]) } ?? String(cut)) + "…"
    }

    /// Title, subtitle and description shown in the system player's info panel.
    private static func metadata(for item: BaseItem) -> [AVMetadataItem] {
        func make(_ id: AVMetadataIdentifier, _ value: String?) -> AVMetadataItem? {
            guard let value, !value.isEmpty else { return nil }
            let m = AVMutableMetadataItem()
            m.identifier = id
            m.value = value as NSString
            m.extendedLanguageTag = "und"
            return m
        }
        let subtitle: String? = switch item.kind {
        case .episode: [item.seriesName, item.episodeLabel].compactMap { $0 }.joined(separator: " · ")
        case .tvChannel: item.currentProgram.flatMap { $0.isAiring() ? $0.name : nil }
        default: Fmt.year(item)
        }
        let title = item.kind == .tvChannel ? [item.channelNumber, item.name].compactMap { $0 }.joined(separator: "  ") : item.name
        return [make(.commonIdentifierTitle, title), make(.iTunesMetadataTrackSubTitle, subtitle),
                make(.commonIdentifierDescription, item.overview.map(shortened))].compactMap { $0 }
    }
    #endif

    /// Called when the app quits: tell the server playback stopped (which also frees a
    /// live TV tuner) and wait briefly for the request, since the process is about to exit.
    func stopForTermination() {
        guard let client, reportedStart || liveStreamId != nil || playSessionId != nil else { return }
        let wasStarted = reportedStart
        reportedStart = false
        player.pause()
        let report = makeReport()
        let open = takeOpenSession()
        let done = DispatchSemaphore(value: 0)
        Task.detached {
            if wasStarted { await client.reportStopped(report) }
            await client.releasePlayback(playSessionId: open.playSessionId, liveStreamId: open.liveStreamId)
            done.signal()
        }
        _ = done.wait(timeout: .now() + 2)
    }

    /// Ends the current server session (if any) before loading another item.
    private func reportStoppedIfNeeded() async {
        guard let client else { return }
        if reportedStart {
            reportedStart = false
            await client.reportStopped(makeReport())
        }
        await releaseOpenSession()
    }

    private func releaseOpenSession() async {
        let open = takeOpenSession()
        await client?.releasePlayback(playSessionId: open.playSessionId, liveStreamId: open.liveStreamId)
    }

    /// Hands over the ids of the server session this engine opened and forgets them,
    /// so each is released exactly once.
    private func takeOpenSession() -> (playSessionId: String?, liveStreamId: String?) {
        defer { playSessionId = nil; liveStreamId = nil }
        return (playSessionId, liveStreamId)
    }

    private func makeReport() -> JellyfinClient.PlaybackReport {
        .init(itemId: current?.id ?? "", mediaSourceId: mediaSourceId, playSessionId: playSessionId,
              positionTicks: Int64(max(0, currentTime) * 10_000_000),
              isPaused: player.timeControlStatus == .paused, playMethod: playMethod, liveStreamId: liveStreamId)
    }
}
