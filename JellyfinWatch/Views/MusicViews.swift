import SwiftUI

/// A list of items loaded page by page. `playable`: rows are tracks, tapping plays from there.
struct PagedItemsView: View {
    @Environment(WatchModel.self) private var model
    @Environment(WatchPlayer.self) private var player
    let title: String
    var playable = false
    let load: (JellyfinClient, Int) async throws -> QueryResult<BaseItem>

    @State private var items: [BaseItem] = []
    @State private var total: Int?
    @State private var loading = false
    @State private var error: String?
    @State private var loaded = false

    var body: some View {
        List {
            if playable && !items.isEmpty {
                Button { player.play(queue: items, shuffled: true) } label: { Label("Shuffle", systemImage: "shuffle") }
            }
            ForEach(Array(items.enumerated()), id: \.element.id) { i, item in
                Group {
                    if playable || item.kind == .audio {
                        Button { player.play(queue: items, startAt: i) } label: { ItemRow(item: item) }
                    } else {
                        NavigationLink { destination(for: item) } label: { ItemRow(item: item) }
                    }
                }
                .onAppear { if i == items.count - 1 { Task { await loadMore() } } }
            }
            if loading { ProgressView().frame(maxWidth: .infinity) }
            if let error { ErrorRetry(message: error) { Task { await loadMore() } } }
            if loaded && items.isEmpty && error == nil { Text("Nothing here yet.").foregroundStyle(.secondary) }
        }
        .navigationTitle(title)
        .task { if items.isEmpty { await loadMore() } }
    }

    private func loadMore() async {
        guard !loading, let client = model.client else { return }
        if let total, items.count >= total { return }
        loading = true; error = nil
        defer { loading = false; loaded = true }
        do {
            let r = try await load(client, items.count)
            let seen = Set(items.map(\.id))
            items += r.items.filter { !seen.contains($0.id) }
            total = r.totalRecordCount ?? items.count   // no count: a single, non-paged source
        } catch {
            self.error = error.localizedDescription
        }
    }
}

/// Tracks of an album or playlist.
struct TracksView: View {
    @Environment(WatchModel.self) private var model
    @Environment(WatchPlayer.self) private var player
    let container: BaseItem
    @State private var tracks: [BaseItem] = []
    @State private var error: String?
    @State private var loaded = false

    var body: some View {
        List {
            VStack(spacing: 4) {
                Artwork(url: player.artworkURL(for: container, width: 240), size: 90, corner: 10,
                        placeholder: container.kind == .playlist ? "music.note.list" : "square.stack")
                Text(container.name ?? "").font(.headline).multilineTextAlignment(.center)
                if let a = container.albumArtist { Text(a).font(.caption2).foregroundStyle(.secondary) }
            }
            .frame(maxWidth: .infinity)
            .listRowBackground(Color.clear)

            if !tracks.isEmpty {
                HStack {
                    Button { player.play(queue: tracks) } label: { Image(systemName: "play.fill") }
                    Button { player.play(queue: tracks, shuffled: true) } label: { Image(systemName: "shuffle") }
                }
                .listRowBackground(Color.clear)
            }

            ForEach(Array(tracks.enumerated()), id: \.element.id) { i, t in
                Button { player.play(queue: tracks, startAt: i) } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        if container.kind == .musicAlbum {
                            Text(t.indexNumber.map(String.init) ?? "•").font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                                .frame(minWidth: 14, alignment: .trailing)
                            ItemRow(item: t, showArt: false)
                        } else {
                            ItemRow(item: t)
                        }
                    }
                }
            }
            if let error { ErrorRetry(message: error) { Task { await load() } } }
            if !loaded { ProgressView().frame(maxWidth: .infinity) }
        }
        .navigationTitle(container.kind == .playlist ? "Playlist" : "Album")
        .task { if tracks.isEmpty { await load() } }
    }

    private func load() async {
        guard let client = model.client else { return }
        error = nil
        do { tracks = try await client.tracks(parentId: container.id) }
        catch { self.error = error.localizedDescription }
        loaded = true
    }
}

struct ArtistView: View {
    @Environment(WatchModel.self) private var model
    @Environment(WatchPlayer.self) private var player
    let artist: BaseItem
    @State private var albums: [BaseItem] = []
    @State private var error: String?
    @State private var loaded = false

    var body: some View {
        List {
            if !albums.isEmpty {
                Button {
                    Task {
                        guard let c = model.client else { return }
                        var all: [BaseItem] = []
                        for a in albums.prefix(12) { all += (try? await c.tracks(parentId: a.id)) ?? [] }
                        player.play(queue: all, shuffled: true)
                    }
                } label: { Label("Shuffle Artist", systemImage: "shuffle") }
            }
            ForEach(albums) { a in
                NavigationLink { TracksView(container: a) } label: { ItemRow(item: a) }
            }
            if let error { ErrorRetry(message: error) { Task { await load() } } }
            if !loaded { ProgressView().frame(maxWidth: .infinity) }
        }
        .navigationTitle(artist.name ?? "Artist")
        .task { if albums.isEmpty { await load() } }
    }

    private func load() async {
        guard let client = model.client else { return }
        error = nil
        do { albums = try await client.albums(artistId: artist.id) }
        catch { self.error = error.localizedDescription }
        loaded = true
    }
}

struct SearchView: View {
    @Environment(WatchModel.self) private var model
    @Environment(WatchPlayer.self) private var player
    @State private var term = ""
    @State private var results: [BaseItem] = []
    @State private var searching = false
    @State private var error: String?

    var body: some View {
        List {
            TextField("Artist, album, song", text: $term)
                .onSubmit { Task { await search() } }
            if searching { ProgressView().frame(maxWidth: .infinity) }
            if let error { Text(error).font(.caption2).foregroundStyle(.red) }
            let tracks = results.filter { $0.kind == .audio }
            ForEach(results) { item in
                if item.kind == .audio {
                    Button { player.play(queue: tracks, startAt: tracks.firstIndex(of: item) ?? 0) } label: { ItemRow(item: item) }
                } else {
                    NavigationLink { destination(for: item) } label: { ItemRow(item: item) }
                }
            }
        }
        .navigationTitle("Search")
    }

    private func search() async {
        let q = term.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty, let client = model.client else { return }
        searching = true; error = nil
        defer { searching = false }
        do { results = try await client.searchMusic(q) }
        catch { self.error = error.localizedDescription }
    }
}
