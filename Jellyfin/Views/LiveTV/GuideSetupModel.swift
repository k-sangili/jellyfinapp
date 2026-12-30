import Foundation
import Observation

/// Manages the server's XMLTV guide sources: add (verified, undone if the feed doesn't load),
/// remove, channel matching and guide refresh. The server does the importing.
@MainActor @Observable
final class GuideSetupModel {
    private(set) var isAdmin: Bool?
    private(set) var sources: [GuideSource] = []
    private(set) var matches: [String: GuideMatches] = [:]   // source id → pairing
    private(set) var matchErrors: [String: String] = [:]
    /// What's happening right now, shown beside a spinner.
    private(set) var activity: String?
    private(set) var refreshing = false
    private(set) var refreshProgress: Double?
    private(set) var refreshResult: String?
    var error: String?

    /// Called when the server finished importing listings.
    @ObservationIgnored var onGuideUpdated: () -> Void = {}
    @ObservationIgnored private var refreshWatch: Task<Void, Never>?
    @ObservationIgnored private let pollInterval: Duration

    init(pollInterval: Duration = .seconds(1)) { self.pollInterval = pollInterval }

    enum InputError: LocalizedError {
        case notAnAddress
        var errorDescription: String? {
            "Enter a link that starts with http:// or https://, or the full path of a file on the server."
        }
    }

    /// Accepts an http(s) URL or an absolute path on the server (Unix, Windows or UNC).
    nonisolated static func normalize(_ input: String) throws -> String {
        let s = input.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = s.lowercased()
        if lower.hasPrefix("http://") || lower.hasPrefix("https://") {
            guard let host = URLComponents(string: s)?.host, !host.isEmpty else { throw InputError.notAnAddress }
            return s
        }
        if s.hasPrefix("/") && s.count > 1 || s.hasPrefix("\\\\") || s.range(of: #"^[A-Za-z]:[\\/]"#, options: .regularExpression) != nil { return s }
        throw InputError.notAnAddress
    }

    func load(client: JellyfinClient?) async {
        guard let client else { return }
        do {
            let admin = try await client.isAdministrator()
            isAdmin = admin
            guard admin else { return }
            sources = try await client.guideSources()
            error = nil
        } catch {
            if !Self.isCancellation(error) { self.error = error.localizedDescription }
            return
        }
        if let task = try? await client.guideRefreshTask(), task.state != "Idle" { watchRefresh(client: client, since: nil) }
        for s in sources where s.isXMLTV && matches[s.id] == nil { await loadMatches(s, client: client) }
    }

    func loadMatches(_ source: GuideSource, client: JellyfinClient) async {
        do {
            matches[source.id] = try await client.guideMatches(sourceId: source.id)
            matchErrors[source.id] = nil
        } catch {
            if !Self.isCancellation(error) { matchErrors[source.id] = Self.isServerVerdict(error) ? "The server can't load this feed." : error.localizedDescription }
        }
    }

    /// Returns true when the source was added.
    func add(_ input: String, client: JellyfinClient?) async -> Bool {
        guard let client, activity == nil else { return false }
        error = nil
        do {
            let path = try Self.normalize(input)
            if sources.contains(where: { $0.path == path }) { error = "That source is already added."; return false }
            activity = "Checking the feed…"
            defer { activity = nil }
            let before = try? await client.guideRefreshTask()?.lastExecutionResult?.endTimeUtc
            let source: GuideSource
            do { source = try await client.addXMLTVSource(path: path) }
            catch JellyfinError.http(404, _) { error = "The server can't find a file at that path."; return false }

            // Saving accepts any URL, so read the channels to prove the feed loads.
            do {
                let m = try await client.guideMatches(sourceId: source.id)
                if m.providerChannels.isEmpty { await undo(source, client: client); return false }
                matches[source.id] = m
            } catch where Self.isServerVerdict(error) {
                await undo(source, client: client)
                return false
            } catch {
                // No verdict (timeout, dropped connection): a big feed may still be downloading.
                matchErrors[source.id] = "The server is still loading this feed. Check again in a few minutes."
            }
            sources.append(source)
            watchRefresh(client: client, since: before)
            return true
        } catch {
            activity = nil
            self.error = error.localizedDescription
            return false
        }
    }

    private func undo(_ source: GuideSource, client: JellyfinClient) async {
        error = "The server couldn't read TV listings from that source, so it wasn't added. Check that it opens an XMLTV file; compressed feeds must end in .gz."
        do { try await client.removeGuideSource(source.id) }
        catch {
            sources.append(source)
            self.error = "The server couldn't read TV listings from that source, and it couldn't be removed again. Remove it below."
        }
    }

    func remove(_ source: GuideSource, client: JellyfinClient?) async {
        guard let client, activity == nil else { return }
        activity = "Removing…"; error = nil
        defer { activity = nil }
        do {
            let before = try? await client.guideRefreshTask()?.lastExecutionResult?.endTimeUtc
            try await client.removeGuideSource(source.id)
            sources.removeAll { $0.id == source.id }
            matches[source.id] = nil
            matchErrors[source.id] = nil
            watchRefresh(client: client, since: before)
        } catch { self.error = error.localizedDescription }
    }

    /// `feedChannelId` nil returns the channel to automatic matching.
    func assign(_ channel: GuideMatches.TunerChannel, to feedChannelId: String?, in source: GuideSource, client: JellyfinClient?) async {
        guard let client, activity == nil else { return }
        // Sending the current pairing again would clear it on the server.
        if let feedChannelId, feedChannelId == channel.providerChannelId { return }
        activity = "Updating \(channel.name ?? "channel")…"; error = nil
        defer { activity = nil }
        do {
            let before = try? await client.guideRefreshTask()?.lastExecutionResult?.endTimeUtc
            try await client.setGuideChannel(sourceId: source.id, tunerChannelId: channel.id, feedChannelId: feedChannelId)
            await loadMatches(source, client: client)
            watchRefresh(client: client, since: before)
        } catch { self.error = error.localizedDescription }
    }

    func refreshGuide(client: JellyfinClient?) async {
        guard let client, !refreshing else { return }
        error = nil
        do {
            guard let task = try await client.guideRefreshTask() else { error = "This server has no guide refresh task."; return }
            try await client.startTask(task.id)
            watchRefresh(client: client, since: task.lastExecutionResult?.endTimeUtc)
        } catch { self.error = error.localizedDescription }
    }

    /// Follows the server's refresh task until it finishes. Keeps going if the screen closes, so Live TV still updates.
    /// `since` is the end time of the last run before the change; a newer one means the refresh is done.
    private func watchRefresh(client: JellyfinClient, since before: String?) {
        refreshWatch?.cancel()
        refreshing = true; refreshProgress = nil; refreshResult = nil
        refreshWatch = Task {
            var sawRunning = false, idlePolls = 0, failures = 0
            while !Task.isCancelled {
                try? await Task.sleep(for: pollInterval)
                if Task.isCancelled { return }
                guard let task = try? await client.guideRefreshTask() else {
                    if Task.isCancelled { return }
                    failures += 1
                    if failures >= 10 { refreshing = false; refreshResult = "Lost contact with the server during the refresh."; return }
                    continue
                }
                if Task.isCancelled { return }
                failures = 0
                if task.state != "Idle" {
                    sawRunning = true; idlePolls = 0
                    refreshProgress = task.currentProgressPercentage.map { min(max($0 / 100, 0), 1) }
                    continue
                }
                idlePolls += 1
                let last = task.lastExecutionResult
                let finished = last?.status != "Cancelled" && (sawRunning || (before != nil && last?.endTimeUtc != before))
                // A cancelled run is normally followed by the queued one; allow it a few polls to start.
                guard finished || idlePolls >= 10 else { continue }
                refreshing = false; refreshProgress = nil
                refreshResult = finished && last?.status == "Completed" ? "Guide updated" : "The guide refresh didn't complete. Check the server log."
                onGuideUpdated()
                return
            }
        }
    }

    /// The server answered and rejected the request, as opposed to a timeout or a gateway giving up.
    private static func isServerVerdict(_ error: Error) -> Bool {
        if case let JellyfinError.http(code, _) = error { return !(502...504).contains(code) }
        return false
    }

    private static func isCancellation(_ error: Error) -> Bool {
        error is CancellationError || (error as? URLError)?.code == .cancelled
    }
}
