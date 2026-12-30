import SwiftUI

struct HomeView: View {
    @Environment(WatchModel.self) private var model
    @Environment(WatchPlayer.self) private var player

    var body: some View {
        NavigationStack {
            List {
                NowPlayingRow()

                if model.libraries.isEmpty {
                    ErrorRetry(message: "Couldn't load your libraries.") { Task { await model.reloadLibraries() } }
                }

                let music = model.musicLibraries
                if music.count == 1, let lib = music.first {
                    LibraryLinks(library: lib)
                } else {
                    ForEach(music) { lib in
                        NavigationLink { LibraryMenu(library: lib) } label: {
                            Label(lib.name ?? "Music", systemImage: "music.note.house")
                        }
                    }
                }

                if model.playlistsLibrary != nil || !music.isEmpty {
                    NavigationLink {
                        PagedItemsView(title: "Playlists") { c, start in
                            try await c.items(parentId: model.playlistsLibrary?.id, includeTypes: "Playlist", sortBy: "SortName",
                                              ascending: true, start: start, limit: 60)
                        }
                    } label: { Label("Playlists", systemImage: "music.note.list") }
                }

                NavigationLink { SearchView() } label: { Label("Search", systemImage: "magnifyingglass") }
                NavigationLink { RemoteSessionsView() } label: { Label("Remote", systemImage: "appletvremote.gen4") }

                Section {
                    NavigationLink { SettingsView() } label: { Label("Settings", systemImage: "gear") }
                }
            }
            .navigationTitle("Lumijelly")
            .refreshable { await model.reloadLibraries() }
        }
    }
}

/// Shortcuts into one music library.
struct LibraryLinks: View {
    @Environment(WatchModel.self) private var model
    @Environment(WatchPlayer.self) private var player
    let library: BaseItem
    @State private var shuffling = false

    var body: some View {
        Button {
            Task {
                guard let c = model.client else { return }
                shuffling = true
                defer { shuffling = false }
                if let tracks = try? await c.shuffledTracks(libraryId: library.id, limit: 150) {
                    player.play(queue: tracks)
                }
            }
        } label: {
            Label(shuffling ? "Shuffling…" : "Shuffle All", systemImage: "shuffle")
        }
        NavigationLink {
            PagedItemsView(title: "Recently Added") { c, start in
                start > 0 ? QueryResult(items: []) : QueryResult(items: try await c.latest(parentId: library.id, limit: 40))
            }
        } label: { Label("Recently Added", systemImage: "clock") }
        NavigationLink {
            PagedItemsView(title: "Albums") { c, start in
                try await c.items(parentId: library.id, includeTypes: "MusicAlbum", sortBy: "SortName", ascending: true, start: start, limit: 60)
            }
        } label: { Label("Albums", systemImage: "square.stack") }
        NavigationLink {
            PagedItemsView(title: "Artists") { c, start in
                try await c.albumArtists(parentId: library.id, start: start, limit: 60)
            }
        } label: { Label("Artists", systemImage: "music.microphone") }
        NavigationLink {
            PagedItemsView(title: "Favorites", playable: true) { c, start in
                try await c.items(parentId: library.id, includeTypes: "Audio", sortBy: "SortName", ascending: true,
                                  filters: "IsFavorite", start: start, limit: 100)
            }
        } label: { Label("Favorite Songs", systemImage: "heart") }
    }
}

struct LibraryMenu: View {
    let library: BaseItem
    var body: some View {
        List { LibraryLinks(library: library) }
            .navigationTitle(library.name ?? "Music")
    }
}

struct SettingsView: View {
    @Environment(WatchModel.self) private var model
    var body: some View {
        List {
            Section("Signed in") {
                Text(model.user?.name ?? "—")
                Text(model.serverInfo?.serverName ?? model.client?.baseURL.host() ?? "—").foregroundStyle(.secondary)
                Text(model.client?.baseURL.absoluteString ?? "").font(.caption2).foregroundStyle(.secondary)
            }
            Button("Sign Out", role: .destructive) { model.signOut() }
            Button("Change Server") { model.changeServer() }
        }
        .navigationTitle("Settings")
    }
}
