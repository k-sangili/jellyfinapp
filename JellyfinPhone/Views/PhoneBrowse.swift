import SwiftUI

// MARK: - Shared bits

struct PhoneShelf<Content: View>: View {
    let title: String
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.title3.bold()).padding(.horizontal, 16)
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 12) { content() }
                    .padding(.horizontal, 16)
            }
            .scrollIndicators(.never)
        }
    }
}

/// Poster that opens the item; long-press for actions.
struct PhonePoster: View {
    let item: BaseItem
    var width: CGFloat = 118
    var body: some View {
        NavigationLink(value: PhoneRoute.item(item)) { PosterCard(item: item, width: width) }
            .buttonStyle(.plain)
            .itemContextMenu(item)
    }
}

// MARK: - Home

struct PhoneHomeView: View {
    @Environment(AppModel.self) private var app
    @State private var model = HomeModel()

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 26) {
                if !model.featured.isEmpty { PhoneHero(items: model.featured) }
                if !model.resume.isEmpty {
                    PhoneShelf(title: "Continue Watching") {
                        ForEach(model.resume) { item in
                            Button { app.playback.play(PlayRequest(itemId: item.id, startTicks: item.resumeTicks)) } label: {
                                LandscapeCard(item: item, width: 250)
                            }
                            .buttonStyle(.plain).itemContextMenu(item)
                        }
                    }
                }
                if !model.nextUp.isEmpty {
                    PhoneShelf(title: "Next Up") {
                        ForEach(model.nextUp) { item in
                            Button { app.playback.play(item: item) } label: { LandscapeCard(item: item, width: 250) }
                                .buttonStyle(.plain).itemContextMenu(item)
                        }
                    }
                }
                ForEach(model.latest, id: \.library.id) { row in
                    PhoneShelf(title: "Recently Added in \(row.library.name ?? "")") {
                        ForEach(row.items) { PhonePoster(item: $0) }
                    }
                }
                if let error = model.error { ErrorView(message: error) { Task { await model.load(app: app) } } }
                if !model.loaded { ProgressView().frame(maxWidth: .infinity).padding(.top, 80) }
            }
            .padding(.bottom, 24)
        }
        .navigationTitle("Home")
        .toolbarTitleDisplayMode(.inlineLarge)
        .refreshable { await model.load(app: app) }
        .task(id: app.refreshToken) { await model.load(app: app) }
    }
}

struct PhoneHero: View {
    @Environment(AppModel.self) private var app
    let items: [BaseItem]

    var body: some View {
        TabView {
            ForEach(items) { item in
                NavigationLink(value: PhoneRoute.item(item)) {
                    ZStack(alignment: .bottomLeading) {
                        // An overlay, so an unusually shaped backdrop can't push the title off the card.
                        Color.clear.overlay { RemoteImage(item.backdropURL(app.client, width: 1200)) }
                        LinearGradient(colors: [.clear, .black.opacity(0.85)], startPoint: .center, endPoint: .bottom)
                        VStack(alignment: .leading, spacing: 4) {
                            if let logo = item.logoURL(app.client) {
                                RemoteImage(logo, contentMode: .fit) { Text(item.name ?? "").font(.title.bold()) }
                                    .frame(maxWidth: 200, maxHeight: 60, alignment: .leading)
                            } else {
                                Text(item.name ?? "").font(.title.bold())
                            }
                            Text([Fmt.year(item), item.genres?.prefix(2).joined(separator: ", ")].compactMap { $0 }.joined(separator: " · "))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        .padding(16).padding(.bottom, 18)
                    }
                    .clipShape(.rect(cornerRadius: 16))
                    .padding(.horizontal, 16)
                }
                .buttonStyle(.plain)
            }
        }
        .tabViewStyle(.page)
        .frame(height: 230)
    }
}

// MARK: - Libraries

struct PhoneLibrariesView: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        List {
            Section {
                ForEach(app.libraries) { lib in
                    NavigationLink(value: PhoneRoute.library(lib)) {
                        Label(lib.name ?? "Library", systemImage: icon(lib.collectionType)).lineLimit(1).minimumScaleFactor(0.5)
                    }
                }
            }
            Section {
                NavigationLink(value: PhoneRoute.library(BaseItem(id: "favorites", name: "Favorites", collectionType: "favorites"))) {
                    Label("Favorites", systemImage: "heart.fill").lineLimit(1).minimumScaleFactor(0.5)
                }
            }
        }
        .navigationTitle("Library")
        .refreshable { await app.reloadLibraries() }
    }

    private func icon(_ type: String?) -> String {
        switch type {
        case "movies": "film"; case "tvshows": "tv"; case "music": "music.note"; case "boxsets": "square.stack"
        case "playlists": "music.note.list"; case "livetv": "antenna.radiowaves.left.and.right"; case "homevideos": "video"
        default: "folder"
        }
    }
}

struct PhoneLibraryView: View {
    @Environment(AppModel.self) private var app
    let library: BaseItem

    enum Sort: String, CaseIterable { case name = "SortName", added = "DateCreated", released = "PremiereDate,ProductionYear", rating = "CommunityRating", random = "Random"
        var label: String { switch self { case .name: "Name"; case .added: "Date Added"; case .released: "Release Date"; case .rating: "Rating"; case .random: "Random" } }
    }

    @State private var items: [BaseItem] = []
    @State private var total = Int.max
    @State private var loading = false
    @State private var error: String?
    @State private var sort: Sort = .name
    @State private var ascending = true
    @State private var unwatchedOnly = false

    init(library: BaseItem) {
        self.library = library
        // Pick the default sort up front so the first load isn't cancelled and restarted by a sort change.
        if library.collectionType == "movies" || library.collectionType == "tvshows" {
            _sort = State(initialValue: .added)
            _ascending = State(initialValue: false)
        }
    }

    private var isFavorites: Bool { library.collectionType == "favorites" }
    private var includeTypes: String? {
        if isFavorites { return "Movie,Series,Episode,BoxSet,MusicAlbum,Video" }
        switch library.collectionType {
        case "movies": return "Movie"; case "tvshows": return "Series"; case "boxsets": return "BoxSet"
        case "music": return "MusicAlbum"; case "musicvideos": return "MusicVideo"; case "playlists": return "Playlist"
        default: return nil
        }
    }

    var body: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: 12, alignment: .top)], spacing: 18) {
                ForEach(Array(items.enumerated()), id: \.element.id) { i, item in
                    PhonePoster(item: item, width: 104)
                        .onAppear { if i >= items.count - 12 { Task { await loadMore() } } }
                }
            }
            .padding(16)
            if loading { ProgressView().padding() }
            if let error { ErrorView(message: error) { Task { await reload() } } }
        }
        .overlay {
            // total stays .max until a load finishes.
            if items.isEmpty, !loading, error == nil, total != .max {
                if isFavorites {
                    ContentUnavailableView("No Favorites", systemImage: "heart", description: Text("Tap the heart on anything to add it here."))
                } else if unwatchedOnly {
                    ContentUnavailableView("Nothing Unwatched", systemImage: "checkmark.circle", description: Text("You've watched everything here."))
                } else {
                    ContentUnavailableView("Nothing Here Yet", systemImage: "folder", description: Text("This library is empty on your server."))
                }
            }
        }
        .navigationTitle(library.name ?? "")
        .toolbar {
            if library.collectionType == "music" {
                ToolbarItem { Button("Shuffle", systemImage: "shuffle") { app.playback.shuffleLibrary(library.id) } }
            }
            ToolbarItem {
                Menu {
                    Picker("Sort", selection: $sort) { ForEach(Sort.allCases, id: \.self) { Text($0.label).tag($0) } }
                    Toggle("Ascending", isOn: $ascending)
                    if library.collectionType == "movies" || library.collectionType == "tvshows" {
                        Toggle("Unwatched Only", isOn: $unwatchedOnly)
                    }
                } label: { Image(systemName: "line.3.horizontal.decrease") }
                    .accessibilityLabel("Sort and Filter")
            }
        }
        .task(id: "\(sort.rawValue)\(ascending)\(unwatchedOnly)\(app.refreshToken)") { await reload() }
    }

    private func reload() async {
        items = []; total = .max; error = nil
        await loadMore()
    }

    private func loadMore() async {
        guard !loading, items.count < total, let client = app.client else { return }
        loading = true
        defer { loading = false }
        var filters = [String]()
        if isFavorites { filters.append("IsFavorite") }
        if unwatchedOnly { filters.append("IsUnplayed") }
        do {
            let r = try await client.items(parentId: isFavorites ? nil : library.id, includeTypes: includeTypes, sortBy: sort.rawValue,
                                           ascending: ascending, filters: filters.isEmpty ? nil : filters.joined(separator: ","),
                                           start: items.count, limit: 60, recursive: isFavorites || includeTypes != nil)
            guard !Task.isCancelled else { return }
            let seen = Set(items.map(\.id))
            items += r.items.filter { !seen.contains($0.id) }
            total = r.totalRecordCount ?? items.count
            if r.items.isEmpty { total = items.count }
        } catch is CancellationError {
        } catch let e as URLError where e.code == .cancelled {
        } catch { self.error = error.localizedDescription }
    }
}

// MARK: - Search

struct PhoneSearchView: View {
    @Environment(AppModel.self) private var app
    @State private var query = ""
    @State private var results: [BaseItem] = []
    @State private var tracks: [BaseItem] = []
    @State private var people: [BaseItem] = []
    @State private var searching = false

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 22) {
                if !results.isEmpty {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: 12, alignment: .top)], spacing: 18) {
                        ForEach(results) { PhonePoster(item: $0, width: 104) }
                    }
                    .padding(.horizontal, 16)
                }
                if !tracks.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Songs").font(.title3.bold()).padding(.horizontal, 16)
                        ForEach(Array(tracks.enumerated()), id: \.element.id) { i, t in
                            Button { app.playback.playTracks(tracks, startAt: i) } label: { TrackRow(track: t, showArt: true) }
                                .buttonStyle(.plain).padding(.horizontal, 16).itemContextMenu(t)
                        }
                    }
                }
                if !people.isEmpty {
                    PhoneShelf(title: "People") {
                        ForEach(people) { p in
                            let person = BaseItemPerson(id: p.id, name: p.name, primaryImageTag: p.imageTags?["Primary"])
                            NavigationLink(value: PhoneRoute.person(person)) { PersonCard(person: person) }.buttonStyle(.plain)
                        }
                    }
                }
                if searching { ProgressView().frame(maxWidth: .infinity) }
                if !searching && !query.isEmpty && results.isEmpty && tracks.isEmpty && people.isEmpty {
                    ContentUnavailableView.search(text: query)
                }
            }
            .padding(.vertical, 12)
        }
        .navigationTitle("Search")
        .searchable(text: $query, prompt: "Movies, shows, music, people")
        .task(id: query) {
            let q = query.trimmingCharacters(in: .whitespaces)
            guard q.count >= 2, let client = app.client else { results = []; tracks = []; people = []; return }
            try? await Task.sleep(for: .milliseconds(350))
            if Task.isCancelled { return }
            searching = true
            defer { searching = false }
            async let r = try? client.search(q)
            async let t = try? client.searchMusic(q)
            async let p = try? client.searchPeople(q)
            let (rv, tv, pv) = await (r, t, p)
            if Task.isCancelled { return }
            results = rv ?? []
            tracks = (tv ?? []).filter { $0.kind == .audio }
            people = pv ?? []
        }
    }
}

struct TrackRow: View {
    @Environment(AppModel.self) private var app
    let track: BaseItem
    var number: Int?
    var showArt = false

    var body: some View {
        HStack(spacing: 12) {
            if showArt {
                RemoteImage(track.posterURL(app.client, width: 120), symbol: "music.note").frame(width: 40, height: 40).clipShape(.rect(cornerRadius: 6))
            } else {
                Text(number.map(String.init) ?? "").font(.callout.monospacedDigit()).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.4).frame(width: 24)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(track.name ?? "").font(.body).lineLimit(1)
                    .foregroundStyle(app.playback.music.current?.id == track.id ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(.primary))
                if showArt || track.artists?.first != track.albumArtist {
                    Text(track.artists?.joined(separator: ", ") ?? track.albumArtist ?? "").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer()
            Text(Fmt.clock(track.runtime ?? 0)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
        }
        .padding(.vertical, 4)
        .contentShape(.rect)
    }
}

// MARK: - Person

struct PhonePersonView: View {
    @Environment(AppModel.self) private var app
    let person: BaseItemPerson
    @State private var items: [BaseItem] = []
    @State private var loaded = false

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                RemoteImage(app.client?.imageURL(person.id, .primary, tag: person.primaryImageTag, maxWidth: 300), symbol: "person.fill")
                    .frame(width: 120, height: 120).clipShape(.circle)
                Text(person.name ?? "").font(.title2.bold())
            }
            .padding(.top)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: 12, alignment: .top)], spacing: 18) {
                ForEach(items) { PhonePoster(item: $0, width: 104) }
            }
            .padding(16)
            if !loaded { ProgressView() }
        }
        .navigationTitle(person.name ?? "")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            items = (try? await app.client?.items(parentId: nil, includeTypes: "Movie,Series", sortBy: "PremiereDate,ProductionYear",
                                                   ascending: false, personId: person.id, limit: 200).items) ?? []
            loaded = true
        }
    }
}
