import SwiftUI

// Home data, play resolution and item actions shared by the Mac and iPhone apps.

@MainActor
@Observable
final class HomeModel {
    var featured: [BaseItem] = []
    var resume: [BaseItem] = []
    var nextUp: [BaseItem] = []
    var latest: [(library: BaseItem, items: [BaseItem])] = []
    var loaded = false
    var error: String?

    func load(app: AppModel) async {
        guard let client = app.client else { return }
        error = nil
        async let f = try? client.featured()
        async let r = try? client.resumeItems()
        async let n = try? client.nextUp()
        let libs = app.libraries.filter { ["movies", "tvshows", "homevideos", "musicvideos", "music", nil].contains($0.collectionType) }
        var latestResult: [(BaseItem, [BaseItem])] = []
        await withTaskGroup(of: (Int, [BaseItem]).self) { group in
            for (i, lib) in libs.enumerated() {
                group.addTask { (i, (try? await client.latest(parentId: lib.id)) ?? []) }
            }
            var tmp: [Int: [BaseItem]] = [:]
            for await (i, items) in group { tmp[i] = items }
            latestResult = libs.enumerated().compactMap { i, lib in
                guard let items = tmp[i], !items.isEmpty else { return nil }
                return (lib, items)
            }
        }
        let (fv, rv, nv) = await (f, r, n)
        // A cancelled load (view re-created during the sign-in transition) is not an error;
        // the replacement task will load again.
        if Task.isCancelled { return }
        if fv == nil && rv == nil && nv == nil && latestResult.isEmpty {
            error = "Couldn't load your home screen. Check that the server is reachable."
        }
        withAnimation(.smooth) {
            if featured.isEmpty { featured = fv ?? [] }
            resume = rv ?? []
            nextUp = nv ?? []
            latest = latestResult
            loaded = true
        }
    }
}


struct PlayableLandscape: View {
    @Environment(AppModel.self) private var app
    let item: BaseItem

    var body: some View {
        Button {
            app.playback.play(PlayRequest(itemId: item.id, startTicks: item.resumeTicks))
        } label: {
            LandscapeCard(item: item)
        }
        .buttonStyle(.plain)
        .itemContextMenu(item)
    }
}

// MARK: - Play button

struct PlayButton: View {
    @Environment(AppModel.self) private var app
    let item: BaseItem
    @State private var resolving = false

    var body: some View {
        Button {
            Task { await play() }
        } label: {
            Label(title, systemImage: "play.fill")
                .font(.system(size: 14, weight: .semibold))
                .padding(.horizontal, 10).padding(.vertical, 4)
        }
        .buttonStyle(.glassProminent)
        .controlSize(.large)
        .disabled(resolving)
    }

    private var title: String {
        if item.isPlayable, item.resumeTicks != nil { return "Resume" }
        return "Play"
    }

    private func play() async {
        app.playback.play(item: item)
    }
}

enum PlaybackResolver {
    /// Turns any item (movie, series, season, episode) into something we can play.
    @MainActor
    static func request(for item: BaseItem, client: JellyfinClient?) async -> PlayRequest? {
        if item.isPlayable { return PlayRequest(itemId: item.id, startTicks: item.resumeTicks) }
        guard let client else { return nil }
        switch item.kind {
        case .series:
            if let next = try? await client.nextUp(seriesId: item.id) {
                return PlayRequest(itemId: next.id, startTicks: next.resumeTicks)
            }
            if let first = try? await client.episodes(seriesId: item.id, limit: 1).first {
                return PlayRequest(itemId: first.id, startTicks: first.resumeTicks)
            }
        case .season:
            if let sid = item.seriesId, let eps = try? await client.episodes(seriesId: sid, seasonId: item.id) {
                let ep = eps.first { $0.userData?.played != true } ?? eps.first
                if let ep { return PlayRequest(itemId: ep.id, startTicks: ep.resumeTicks) }
            }
        default:
            if let children = try? await client.items(parentId: item.id, includeTypes: "Movie,Episode,Video", sortBy: "SortName", ascending: true, limit: 1).items.first {
                return PlayRequest(itemId: children.id, startTicks: children.resumeTicks)
            }
        }
        return nil
    }
}

// MARK: - Context menu

struct ItemContextMenu: ViewModifier {
    @Environment(AppModel.self) private var app
    let item: BaseItem

    func body(content: Content) -> some View {
        content.contextMenu {
            Button("Play", systemImage: "play.fill") {
                app.playback.play(item: item)
            }
            if [.musicAlbum, .playlist, .musicArtist].contains(item.kind) {
                Button("Shuffle", systemImage: "shuffle") { app.playback.shuffle(item) }
            }
            if item.kind == .audio || item.kind == .musicAlbum {
                Button("Play Next", systemImage: "text.line.first.and.arrowtriangle.forward") { enqueue(next: true) }
                Button("Add to Queue", systemImage: "text.append") { enqueue(next: false) }
            }
            if item.isPlayable, item.resumeTicks != nil {
                Button("Play from Beginning", systemImage: "backward.end.fill") {
                    app.playback.play(PlayRequest(itemId: item.id, startTicks: 0))
                }
            }
            Divider()
            let played = item.userData?.played == true
            Button(played ? "Mark as Unwatched" : "Mark as Watched", systemImage: played ? "eye.slash" : "checkmark.circle") {
                Task { try? await app.client?.setPlayed(item.id, !played); app.refreshToken += 1 }
            }
            let fav = item.userData?.isFavorite == true
            Button(fav ? "Remove from Favorites" : "Add to Favorites", systemImage: fav ? "heart.slash" : "heart") {
                Task { try? await app.client?.setFavorite(item.id, !fav); app.refreshToken += 1 }
            }
        }
    }
}

extension ItemContextMenu {
    func enqueue(next: Bool) {
        Task {
            let tracks = item.kind == .audio ? [item] : ((try? await app.client?.tracks(parentId: item.id)) ?? [])
            app.playback.music.enqueue(tracks, next: next)
        }
    }
}

extension View {
    func itemContextMenu(_ item: BaseItem) -> some View { modifier(ItemContextMenu(item: item)) }
}
