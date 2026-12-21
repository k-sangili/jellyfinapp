import SwiftUI

/// Control playback on other Jellyfin clients (web, TV apps, phones) from the wrist.
struct RemoteSessionsView: View {
    @Environment(WatchModel.self) private var model
    @State private var sessions: [SessionInfo] = []
    @State private var error: String?
    @State private var loaded = false

    var body: some View {
        List {
            ForEach(sessions) { s in
                NavigationLink { SessionRemoteView(sessionId: s.id, initial: s) } label: {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(s.deviceName ?? "Device").font(.footnote)
                        Text(s.nowPlayingItem?.name ?? s.client ?? "").font(.caption2)
                            .foregroundStyle(s.nowPlayingItem == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(.tint)).lineLimit(1)
                    }
                }
            }
            if let error { ErrorRetry(message: error) { Task { await load() } } }
            if loaded && sessions.isEmpty && error == nil {
                Text("No controllable devices. Open Jellyfin on a TV, browser or phone.")
                    .font(.caption2).foregroundStyle(.secondary)
            }
            if !loaded { ProgressView().frame(maxWidth: .infinity) }
        }
        .navigationTitle("Remote")
        .task {
            while !Task.isCancelled {
                await load()
                try? await Task.sleep(for: .seconds(5))
            }
        }
    }

    private func load() async {
        guard let client = model.client else { return }
        do {
            sessions = try await client.controllableSessions()
                .sorted { ($0.nowPlayingItem != nil ? 0 : 1, $1.lastActivityDate ?? "") < ($1.nowPlayingItem != nil ? 0 : 1, $0.lastActivityDate ?? "") }
            error = nil
        } catch { self.error = error.localizedDescription }
        loaded = true
    }
}

struct SessionRemoteView: View {
    @Environment(WatchModel.self) private var model
    @Environment(WatchPlayer.self) private var player
    let sessionId: String
    let initial: SessionInfo
    @State private var session: SessionInfo?

    private var s: SessionInfo { session ?? initial }

    var body: some View {
        VStack(spacing: 6) {
            if let item = s.nowPlayingItem {
                HStack(spacing: 8) {
                    Artwork(url: player.artworkURL(for: item, width: 120), size: 40,
                            placeholder: item.mediaType == "Video" ? "film" : "music.note")
                    VStack(alignment: .leading, spacing: 1) {
                        Text(item.name ?? "").font(.footnote).lineLimit(2)
                        Text(item.seriesName ?? item.albumArtist ?? item.episodeLabel ?? "").font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                if let total = item.runtime, let pos = s.playState?.positionTicks {
                    ProgressView(value: min(Double(pos) / 10_000_000 / total, 1))
                }
            } else {
                Text("Nothing playing on \(s.deviceName ?? "this device")").font(.footnote).foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }

            HStack {
                cmd("backward.fill") { try await $0.sendPlaystate(.previousTrack, session: sessionId) }
                cmd(s.playState?.isPaused == false ? "pause.fill" : "play.fill", big: true) { try await $0.sendPlaystate(.playPause, session: sessionId) }
                cmd("forward.fill") { try await $0.sendPlaystate(.nextTrack, session: sessionId) }
            }
            HStack {
                cmd("speaker.minus.fill") { try await $0.sendGeneralCommand("VolumeDown", session: sessionId) }
                cmd("stop.fill") { try await $0.sendPlaystate(.stop, session: sessionId) }
                cmd("speaker.plus.fill") { try await $0.sendGeneralCommand("VolumeUp", session: sessionId) }
            }
        }
        .buttonStyle(.plain)
        .navigationTitle(s.deviceName ?? "Remote")
        .task {
            while !Task.isCancelled {
                await refresh()
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }

    private func cmd(_ icon: String, big: Bool = false, _ action: @escaping (JellyfinClient) async throws -> Void) -> some View {
        Button {
            guard let client = model.client else { return }
            Task {
                try? await action(client)
                try? await Task.sleep(for: .milliseconds(400))
                await refresh()
            }
        } label: {
            Image(systemName: icon).font(big ? .title2 : .body)
                .frame(maxWidth: .infinity, minHeight: big ? 44 : 34)
                .background(.white.opacity(0.12), in: Capsule())
        }
    }

    private func refresh() async {
        guard let client = model.client else { return }
        if let all = try? await client.controllableSessions(), let match = all.first(where: { $0.id == sessionId }) {
            session = match
        }
    }
}
