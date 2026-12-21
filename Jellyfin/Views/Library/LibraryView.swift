import SwiftUI

@MainActor
@Observable
final class LibraryModel {
    enum Mode { case library, favorites }
    enum Sort: String, CaseIterable, Identifiable {
        case name = "SortName", added = "DateCreated", released = "PremiereDate,ProductionYear",
             rating = "CommunityRating", played = "DatePlayed", random = "Random"
        var id: String { rawValue }
        var label: String {
            switch self {
            case .name: "Name"; case .added: "Date Added"; case .released: "Release Date"
            case .rating: "Rating"; case .played: "Last Played"; case .random: "Random"
            }
        }
    }
    enum Filter: String, CaseIterable, Identifiable {
        case all, unplayed, favorites, resumable
        var id: String { rawValue }
        var label: String {
            switch self { case .all: "All"; case .unplayed: "Unwatched"; case .favorites: "Favorites"; case .resumable: "In Progress" }
        }
        var apiValue: String? {
            switch self { case .all: nil; case .unplayed: "IsUnplayed"; case .favorites: "IsFavorite"; case .resumable: "IsResumable" }
        }
    }

    let library: BaseItem?
    let mode: Mode
    var items: [BaseItem] = []
    var total = 0
    var loading = false
    var error: String?
    var sort: Sort = .name
    var ascending = true
    var filter: Filter = .all
    private var generation = 0

    init(library: BaseItem?, mode: Mode) {
        self.library = library
        self.mode = mode
        if library?.collectionType == "movies" || library?.collectionType == "tvshows" {
            sort = .added; ascending = false
        }
    }

    var includeTypes: String? {
        if mode == .favorites { return "Movie,Series,Episode,BoxSet,MusicAlbum,Video" }
        switch library?.collectionType {
        case "movies": return "Movie"
        case "tvshows": return "Series"
        case "boxsets": return "BoxSet"
        case "music": return "MusicAlbum"
        case "musicvideos": return "MusicVideo"
        default: return nil
        }
    }

    var recursive: Bool { mode == .favorites || includeTypes != nil }

    func reload(client: JellyfinClient?) async {
        generation += 1
        items = []
        total = 0
        await loadMore(client: client)
    }

    func loadMore(client: JellyfinClient?) async {
        guard let client, !loading, items.isEmpty || items.count < total else { return }
        loading = true
        error = nil
        let gen = generation
        let filters = mode == .favorites ? "IsFavorite" : filter.apiValue
        do {
            let r = try await client.items(parentId: library?.id, includeTypes: includeTypes, sortBy: sort.rawValue,
                                           ascending: ascending, filters: filters, start: items.count, limit: 120,
                                           recursive: recursive)
            guard gen == generation else { loading = false; return }
            items += r.items
            total = r.totalRecordCount ?? items.count
        } catch {
            self.error = error.localizedDescription
        }
        loading = false
    }
}

struct LibraryView: View {
    @Environment(AppModel.self) private var app
    @State private var model: LibraryModel

    init(library: BaseItem?, mode: LibraryModel.Mode) {
        _model = State(initialValue: LibraryModel(library: library, mode: mode))
    }

    private let columns = [GridItem(.adaptive(minimum: Theme.posterWidth, maximum: Theme.posterWidth + 30), spacing: 22, alignment: .top)]

    var body: some View {
        Group {
            if model.items.isEmpty && model.loading {
                LoadingView()
            } else if model.items.isEmpty, let error = model.error {
                ErrorView(message: error) { Task { await model.reload(client: app.client) } }
            } else if model.items.isEmpty {
                ContentUnavailableView(model.mode == .favorites ? "No Favorites Yet" : "Nothing Here",
                                       systemImage: model.mode == .favorites ? "heart" : "film.stack",
                                       description: Text(model.mode == .favorites ? "Items you favorite will appear here." : "Try a different filter."))
            } else {
                grid
            }
        }
        .navigationTitle(title)
        .navigationSubtitle(model.total > 0 ? "\(model.total) items" : "")
        .toolbar { toolbar }
        .task(id: app.refreshToken) { await model.reload(client: app.client) }
    }

    private var title: String {
        model.mode == .favorites ? "Favorites" : (model.library?.name ?? "Library")
    }

    private var isMusic: Bool { model.mode == .library && model.library?.collectionType == "music" }

    private var grid: some View {
        ScrollView {
            if isMusic, let lib = model.library {
                HStack {
                    Button {
                        app.playback.shuffleLibrary(lib.id)
                    } label: {
                        Label("Shuffle", systemImage: "shuffle")
                            .font(.system(size: 14, weight: .semibold))
                            .padding(.horizontal, 10).padding(.vertical, 4)
                    }
                    .buttonStyle(.glassProminent)
                    .controlSize(.large)
                    Spacer()
                }
                .padding(.horizontal, 32)
                .padding(.top, 20)
            }
            LazyVGrid(columns: columns, spacing: 28) {
                ForEach(model.items) { item in
                    NavigationLink(value: Route.item(item)) { PosterCard(item: item) }
                        .buttonStyle(.plain)
                        .itemContextMenu(item)
                        .onAppear {
                            if item.id == model.items.last?.id { Task { await model.loadMore(client: app.client) } }
                        }
                }
            }
            .padding(.horizontal, 32)
            .padding(.vertical, 24)
            if model.loading { ProgressView().padding() }
        }
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItemGroup {
            if model.mode == .library {
                Menu {
                    Picker("Show", selection: Binding(get: { model.filter }, set: { model.filter = $0; reload() })) {
                        ForEach(LibraryModel.Filter.allCases) { Text($0.label).tag($0) }
                    }
                    .pickerStyle(.inline)
                } label: {
                    Label("Filter", systemImage: model.filter == .all ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
                }
            }
            Menu {
                Picker("Sort By", selection: Binding(get: { model.sort }, set: { model.sort = $0; reload() })) {
                    ForEach(LibraryModel.Sort.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.inline)
                Picker("Order", selection: Binding(get: { model.ascending }, set: { model.ascending = $0; reload() })) {
                    Text("Ascending").tag(true)
                    Text("Descending").tag(false)
                }
                .pickerStyle(.inline)
            } label: {
                Label("Sort", systemImage: "arrow.up.arrow.down")
            }
        }
    }

    private func reload() { Task { await model.reload(client: app.client) } }
}

// MARK: - Person

struct PersonView: View {
    @Environment(AppModel.self) private var app
    let personId: String
    let name: String
    @State private var person: BaseItem?
    @State private var items: [BaseItem] = []
    @State private var loaded = false

    private let columns = [GridItem(.adaptive(minimum: Theme.posterWidth, maximum: Theme.posterWidth + 30), spacing: 22, alignment: .top)]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                HStack(alignment: .top, spacing: 28) {
                    RemoteImage(person?.posterURL(app.client, width: 500), symbol: "person.fill")
                        .frame(width: 180, height: 240)
                        .clipShape(.rect(cornerRadius: 16))
                        .shadow(radius: 16)
                    VStack(alignment: .leading, spacing: 12) {
                        Text(name).font(.system(size: 36, weight: .bold))
                        if let date = Fmt.airDate(person?.premiereDate) {
                            Text("Born \(date)").foregroundStyle(.secondary)
                        }
                        if let o = person?.overview, !o.isEmpty {
                            Text(o).font(.body).foregroundStyle(.white.opacity(0.8)).lineLimit(8).textSelection(.enabled)
                        }
                    }
                    .frame(maxWidth: 700, alignment: .leading)
                }
                Text("Filmography").font(.system(size: 20, weight: .bold))
                if !loaded { ProgressView() }
                LazyVGrid(columns: columns, spacing: 28) {
                    ForEach(items) { item in
                        NavigationLink(value: Route.item(item)) { PosterCard(item: item) }
                            .buttonStyle(.plain)
                            .itemContextMenu(item)
                    }
                }
            }
            .padding(32)
        }
        .navigationTitle(name)
        .task {
            guard let client = app.client else { return }
            async let p = try? client.item(personId)
            async let i = try? client.items(parentId: nil, includeTypes: "Movie,Series", sortBy: "PremiereDate,ProductionYear",
                                            ascending: false, personId: personId, limit: 200)
            person = await p
            items = await i?.items ?? []
            loaded = true
        }
    }
}
