import SwiftUI

// MARK: - Home

struct TVHomeView: View {
    @Environment(AppModel.self) private var app
    @State private var model = HomeModel()

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 50) {
                if !model.featured.isEmpty { TVHero(items: model.featured) }
                if !model.resume.isEmpty {
                    TVShelf(title: "Continue Watching") { ForEach(model.resume) { TVPlayCard(item: $0) } }
                }
                if !model.nextUp.isEmpty {
                    TVShelf(title: "Next Up") { ForEach(model.nextUp) { TVPlayCard(item: $0) } }
                }
                ForEach(model.latest, id: \.library.id) { row in
                    TVShelf(title: "Recently Added in \(row.library.name ?? "")") { ForEach(row.items) { TVPoster(item: $0) } }
                }
                if let error = model.error { ErrorView(message: error) { Task { await model.load(app: app) } } }
                if !model.loaded && model.error == nil { ProgressView().frame(maxWidth: .infinity).padding(.top, 300) }
            }
            .padding(.bottom, 60)
        }
        .scrollClipDisabled()
        .task(id: app.refreshToken) { await model.load(app: app) }
    }
}

/// Featured title with its artwork fading into the page. Paged by hand, so the
/// title never changes under a button you're about to press.
struct TVHero: View {
    @Environment(AppModel.self) private var app
    let items: [BaseItem]
    @State private var index = 0
    @FocusState private var playFocused: Bool

    var body: some View {
        let item = items[index % items.count]
        VStack(alignment: .leading, spacing: 18) {
            Spacer()
            if let logo = item.logoURL(app.client) {
                RemoteImage(logo, contentMode: .fit) { title(item) }.frame(maxWidth: 560, maxHeight: 170, alignment: .bottomLeading).id(logo)
            } else { title(item) }
            Text([Fmt.year(item), item.genres?.prefix(3).joined(separator: ", ")].compactMap { $0 }.joined(separator: " · "))
                .font(.system(size: 25)).foregroundStyle(.secondary)
            Text(item.overview ?? "").font(.system(size: 27)).foregroundStyle(.white.opacity(0.85)).lineLimit(3).frame(maxWidth: 900, alignment: .leading)
            HStack(spacing: 24) {
                Button("Play", systemImage: "play.fill") { app.playback.play(item: item) }
                    .focused($playFocused)
                NavigationLink(value: TVRoute.item(item)) { Label("Details", systemImage: "info.circle") }
                if items.count > 1 {
                    Button { withAnimation(.smooth) { index = (index + 1) % items.count } } label: { Image(systemName: "chevron.right") }
                        .accessibilityLabel("Next featured title")
                }
            }
            .padding(.top, 8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: 680)
        .background(alignment: .topTrailing) {
            RemoteImage(item.backdropURL(app.client)) { Color.clear }
                .id(item.id)
                .frame(width: 1920, height: 900).clipped()
                .overlay { LinearGradient(colors: [Theme.background.opacity(0.9), .clear], startPoint: .leading, endPoint: .center) }
                .overlay { LinearGradient(colors: [.clear, Theme.background], startPoint: .center, endPoint: .bottom) }
                .offset(x: 80, y: -180)   // bleed past the TV safe area
        }
        .focusSection()
        // Coming from the tab bar, land on Play rather than the nearest button.
        .defaultFocus($playFocused, true, priority: .userInitiated)
    }

    private func title(_ item: BaseItem) -> some View {
        Text(item.name ?? "").font(.system(size: 70, weight: .bold)).lineLimit(2).minimumScaleFactor(0.6)
    }
}

// MARK: - Libraries

struct TVLibrariesView: View {
    @Environment(AppModel.self) private var app

    /// Live TV has its own tab.
    private var libraries: [BaseItem] {
        app.libraries.filter { $0.collectionType != "livetv" } + [BaseItem(id: "favorites", name: "Favorites", collectionType: "favorites")]
    }

    var body: some View {
        ScrollView {
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(410), spacing: 40, alignment: .top), count: 4), spacing: 50) {
                ForEach(libraries) { lib in
                    VStack(spacing: 22) {
                        NavigationLink(value: TVRoute.library(lib)) {
                            RemoteImage(lib.posterURL(app.client, width: 800), symbol: icon(lib.collectionType))
                                .frame(width: 410, height: 230).clipped()
                        }
                        .buttonStyle(.card)
                        .accessibilityLabel(lib.name ?? "Library")
                        Text(lib.name ?? "Library").font(.system(size: 27, weight: .semibold)).lineLimit(1)
                    }
                }
            }
            .padding(.vertical, 40)
        }
        .scrollClipDisabled()
        .task { if app.libraries.isEmpty { await app.reloadLibraries() } }
    }

    private func icon(_ type: String?) -> String {
        switch type {
        case "movies": "film"; case "tvshows": "tv"; case "music": "music.note"; case "boxsets": "square.stack"
        case "playlists": "music.note.list"; case "homevideos": "video"; case "favorites": "heart.fill"
        default: "folder"
        }
    }
}

struct TVLibraryView: View {
    @Environment(AppModel.self) private var app
    let library: BaseItem

    enum Sort: String, CaseIterable {
        case name = "SortName", added = "DateCreated", released = "PremiereDate,ProductionYear", rating = "CommunityRating", random = "Random"
        var label: String { switch self { case .name: "Name"; case .added: "Date Added"; case .released: "Release Date"; case .rating: "Rating"; case .random: "Random" } }
    }

    @State private var items: [BaseItem] = []
    @State private var total = Int.max
    @State private var generation = 0
    @State private var loading = false
    @State private var error: String?
    @State private var sort: Sort
    @State private var ascending: Bool
    @State private var unwatchedOnly = false

    init(library: BaseItem) {
        self.library = library
        let video = library.collectionType == "movies" || library.collectionType == "tvshows"
        _sort = State(initialValue: video ? .added : .name)
        _ascending = State(initialValue: !video)
    }

    private var isFavorites: Bool { library.collectionType == "favorites" }
    private var isVideo: Bool { library.collectionType == "movies" || library.collectionType == "tvshows" }
    private var includeTypes: String? {
        switch library.collectionType {
        case "favorites": "Movie,Series,Episode,BoxSet,MusicAlbum,Video"
        case "movies": "Movie"; case "tvshows": "Series"; case "boxsets": "BoxSet"
        case "music": "MusicAlbum"; case "musicvideos": "MusicVideo"; case "playlists": "Playlist"
        default: nil
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 40) {
                HStack(spacing: 24) {
                    Text(library.name ?? "").font(.title2.bold())
                    Spacer()
                    if library.collectionType == "music" {
                        Button("Shuffle", systemImage: "shuffle") { app.playback.shuffleLibrary(library.id) }
                    }
                    if isVideo {
                        Button(unwatchedOnly ? "Unwatched" : "All", systemImage: unwatchedOnly ? "eye.slash" : "eye") { unwatchedOnly.toggle() }
                    }
                    Menu {
                        Picker("Sort", selection: $sort) { ForEach(Sort.allCases, id: \.self) { Text($0.label).tag($0) } }
                    } label: { Label(sort.label, systemImage: "line.3.horizontal.decrease") }
                    Button { ascending.toggle() } label: { Image(systemName: ascending ? "arrow.up" : "arrow.down") }
                        .accessibilityLabel(ascending ? "Ascending" : "Descending")
                }
                .focusSection()
                LazyVGrid(columns: TVMetrics.grid, alignment: .leading, spacing: 44) {
                    ForEach(Array(items.enumerated()), id: \.element.id) { i, item in
                        TVPoster(item: item)
                            .onAppear { if i >= items.count - 21 { Task { await loadMore() } } }
                    }
                }
                .focusSection()
                if loading { ProgressView().frame(maxWidth: .infinity) }
                if let error { ErrorView(message: error) { Task { await reload() } } }
                if !loading, error == nil, items.isEmpty, total == 0 {
                    ContentUnavailableView("Nothing here yet", systemImage: "tray").frame(maxWidth: .infinity)
                }
            }
            .padding(.bottom, 60)
        }
        .scrollClipDisabled()
        .onChange(of: sort) { _, new in ascending = new == .name }   // A–Z, but newest and best first
        .task(id: "\(sort.rawValue)\(ascending)\(unwatchedOnly)") { await reload() }
    }

    private func reload() async {
        generation += 1
        items = []; total = .max; error = nil; loading = false
        await loadMore()
    }

    private func loadMore() async {
        guard !loading, items.count < total, let client = app.client else { return }
        loading = true
        let gen = generation
        defer { if gen == generation { loading = false } }
        var filters = [String]()
        if isFavorites { filters.append("IsFavorite") }
        if unwatchedOnly { filters.append("IsUnplayed") }
        do {
            let r = try await client.items(parentId: isFavorites ? nil : library.id, includeTypes: includeTypes, sortBy: sort.rawValue,
                                           ascending: ascending, filters: filters.isEmpty ? nil : filters.joined(separator: ","),
                                           start: items.count, limit: 70, recursive: isFavorites || includeTypes != nil)
            guard gen == generation else { return }
            let seen = Set(items.map(\.id))
            items += r.items.filter { !seen.contains($0.id) }
            total = r.items.isEmpty ? items.count : (r.totalRecordCount ?? items.count)
        } catch is CancellationError {
        } catch let e as URLError where e.code == .cancelled {
        } catch { if gen == generation { self.error = error.localizedDescription } }
    }
}

// MARK: - Search

struct TVSearchView: View {
    @Environment(AppModel.self) private var app
    @State private var query = ""
    @State private var results: [BaseItem] = []
    @State private var tracks: [BaseItem] = []
    @State private var people: [BaseItem] = []
    @State private var searching = false

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 50) {
                if !results.isEmpty {
                    LazyVGrid(columns: TVMetrics.grid, alignment: .leading, spacing: 44) { ForEach(results) { TVPoster(item: $0) } }
                        .focusSection()
                }
                if !tracks.isEmpty {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Songs").font(.headline)
                        ForEach(Array(tracks.enumerated()), id: \.element.id) { i, t in
                            Button { app.playback.playTracks(tracks, startAt: i) } label: { TVTrackRow(track: t, showArt: true) }
                                .buttonStyle(TVRowStyle()).itemContextMenu(t)
                        }
                    }
                    .focusSection()
                }
                if !people.isEmpty {
                    TVShelf(title: "People") {
                        ForEach(people) { p in
                            TVPersonCard(person: BaseItemPerson(id: p.id, name: p.name, primaryImageTag: p.imageTags?["Primary"]))
                        }
                    }
                }
                if searching { ProgressView().frame(maxWidth: .infinity) }
                if !searching && query.count >= 2 && results.isEmpty && tracks.isEmpty && people.isEmpty {
                    ContentUnavailableView.search(text: query)
                }
            }
            .padding(.vertical, 30)
        }
        .scrollClipDisabled()
        .searchable(text: $query, prompt: "Movies, shows, music, people")
        .task(id: query) {
            let q = query.trimmingCharacters(in: .whitespaces)
            guard q.count >= 2, let client = app.client else { results = []; tracks = []; people = []; return }
            searching = true
            try? await Task.sleep(for: .milliseconds(400))
            if Task.isCancelled { return }
            async let r = try? client.search(q)
            async let t = try? client.searchMusic(q)
            async let p = try? client.searchPeople(q)
            let (rv, tv, pv) = await (r, t, p)
            if Task.isCancelled { return }
            results = rv ?? []
            tracks = (tv ?? []).filter { $0.kind == .audio }
            people = pv ?? []
            searching = false
        }
    }
}

// MARK: - Person

struct TVPersonView: View {
    @Environment(AppModel.self) private var app
    let person: BaseItemPerson
    @State private var items: [BaseItem] = []
    @State private var loaded = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 44) {
                HStack(spacing: 40) {
                    RemoteImage(app.client?.imageURL(person.id, .primary, tag: person.primaryImageTag, maxWidth: 400), symbol: "person.fill")
                        .frame(width: 200, height: 200).clipShape(.circle)
                    Text(person.name ?? "").font(.title2.bold())
                    Spacer()
                }
                LazyVGrid(columns: TVMetrics.grid, alignment: .leading, spacing: 44) { ForEach(items) { TVPoster(item: $0) } }
                if !loaded { ProgressView().frame(maxWidth: .infinity) }
            }
            .padding(.bottom, 60)
        }
        .scrollClipDisabled()
        .task {
            items = (try? await app.client?.items(parentId: nil, includeTypes: "Movie,Series", sortBy: "PremiereDate,ProductionYear",
                                                   ascending: false, personId: person.id, limit: 200).items) ?? []
            loaded = true
        }
    }
}

// MARK: - Live TV

struct TVLiveView: View {
    @Environment(AppModel.self) private var app
    @State private var channels: [BaseItem] = []
    @State private var loaded = false
    @State private var error: String?
    @AppStorage("jf.tv.favoriteChannelsOnly") private var favoritesOnly = false

    /// What's on screen is also the channel up/down ring in the player.
    private var shown: [BaseItem] { favoritesOnly ? channels.filter { $0.userData?.isFavorite == true } : channels }

    private var noGuide: Bool { loaded && !channels.isEmpty && channels.allSatisfy { $0.currentProgram == nil } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 40) {
                HStack {
                    Text("Live TV").font(.title2.bold())
                    Spacer()
                    Button(favoritesOnly ? "Favorites" : "All Channels", systemImage: favoritesOnly ? "heart.fill" : "list.bullet") { favoritesOnly.toggle() }
                }
                .focusSection()
                if noGuide {
                    Label("No TV guide data. Add an XMLTV source under Settings, TV Guide Source.", systemImage: "calendar.badge.exclamationmark")
                        .font(.system(size: 23)).foregroundStyle(.secondary)
                }
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(410), spacing: 40, alignment: .top), count: 4), alignment: .leading, spacing: 40) {
                    ForEach(Array(shown.enumerated()), id: \.element.id) { i, ch in
                        Button { app.playback.playChannel(shown, startAt: i) } label: { card(ch) }
                            .buttonStyle(.card)
                            .playPauseStarts { app.playback.playChannel(shown, startAt: i) }
                            .contextMenu {
                                let fav = ch.userData?.isFavorite == true
                                Button(fav ? "Remove from Favorites" : "Add to Favorites", systemImage: fav ? "heart.slash" : "heart") {
                                    Task { try? await app.client?.setFavorite(ch.id, !fav); await load() }
                                }
                            }
                    }
                }
                .focusSection()
                if let error, channels.isEmpty { ErrorView(message: error) { Task { await load() } } }
                else if !loaded { ProgressView().frame(maxWidth: .infinity).padding(.top, 200) }
                else if shown.isEmpty {
                    ContentUnavailableView(favoritesOnly ? "No Favorite Channels" : "No Channels", systemImage: "tv",
                                           description: Text(favoritesOnly ? "Hold the select button on a channel to add it." : "Check the tuner in your Jellyfin dashboard."))
                        .frame(maxWidth: .infinity)
                }
            }
            .padding(.bottom, 60)
        }
        .scrollClipDisabled()
        .task(id: app.client?.baseURL) {
            // Keep "what's on" current while the tab is visible.
            while !Task.isCancelled {
                await load()
                try? await Task.sleep(for: .seconds(60))
            }
        }
    }

    private func card(_ ch: BaseItem) -> some View {
        HStack(spacing: 20) {
            RemoteImage(ch.posterURL(app.client, width: 240), contentMode: .fit, symbol: "tv").frame(width: 100, height: 100)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(ch.channelNumber ?? "").foregroundStyle(.secondary)
                    if ch.userData?.isFavorite == true { Image(systemName: "heart.fill").foregroundStyle(.pink) }
                }
                .font(.system(size: 22, weight: .semibold))
                Text(ch.name ?? "").font(.system(size: 28, weight: .semibold)).lineLimit(1)
                if let p = ch.currentProgram, p.isAiring() {
                    Text(p.name ?? "").font(.system(size: 21)).foregroundStyle(.secondary).lineLimit(1)
                    if let v = p.progress() { ProgressBar(value: v) }
                }
            }
            Spacer(minLength: 0)
        }
        .padding(20)
        .frame(width: 410, height: 160)
        .background(Theme.card)
    }

    private func load() async {
        guard let client = app.client else { return }
        do {
            channels = try await client.liveTvChannels().sorted(by: BaseItem.channelOrder)
            error = nil
            loaded = true
        } catch is CancellationError {
        } catch let e as URLError where e.code == .cancelled {
        } catch { self.error = error.localizedDescription }
    }
}
