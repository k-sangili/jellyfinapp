import SwiftUI

struct SearchView: View {
    @Environment(AppModel.self) private var app
    @State private var query = ""
    @State private var results: [BaseItem] = []
    @State private var people: [BaseItem] = []
    @State private var searching = false
    @State private var suggestions: [BaseItem] = []

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 32) {
                if query.trimmingCharacters(in: .whitespaces).isEmpty {
                    if !suggestions.isEmpty {
                        Shelf(title: "Discover") {
                            ForEach(suggestions) { item in link(item) }
                        }
                    }
                } else if searching && results.isEmpty && people.isEmpty {
                    ProgressView().frame(maxWidth: .infinity).padding(60)
                } else if results.isEmpty && people.isEmpty {
                    ContentUnavailableView.search(text: query).padding(.top, 60)
                } else {
                    section("Movies", types: [.movie])
                    section("Shows", types: [.series])
                    section("Episodes", types: [.episode])
                    section("Collections", types: [.boxSet])
                    section("Albums", types: [.musicAlbum])
                    section("Videos", types: [.video, .musicVideo])
                    if !people.isEmpty {
                        Shelf(title: "People") {
                            ForEach(people) { p in
                                NavigationLink(value: Route.person(id: p.id, name: p.name ?? "")) {
                                    PersonCard(person: BaseItemPerson(id: p.id, name: p.name, role: nil, type: nil, primaryImageTag: p.imageTags?["Primary"]))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }
            .padding(.vertical, 24)
        }
        .navigationTitle("Search")
        .searchable(text: $query, placement: .toolbar, prompt: "Movies, shows, people…")
        .task(id: query) {
            let q = query.trimmingCharacters(in: .whitespaces)
            guard !q.isEmpty, let client = app.client else { results = []; people = []; return }
            searching = true
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            async let r = try? client.search(q)
            async let p = try? client.searchPeople(q)
            let (rv, pv) = await (r, p)
            guard !Task.isCancelled else { return }
            withAnimation(.smooth) {
                results = rv ?? []
                people = pv ?? []
            }
            searching = false
        }
        .task {
            suggestions = (try? await app.client?.featured(limit: 16)) ?? []
        }
    }

    @ViewBuilder private func section(_ title: String, types: [ItemKind]) -> some View {
        let items = results.filter { types.contains($0.kind) }
        if !items.isEmpty {
            Shelf(title: title) {
                ForEach(items) { item in link(item) }
            }
        }
    }

    private func link(_ item: BaseItem) -> some View {
        NavigationLink(value: Route.item(item)) {
            if item.kind == .episode { LandscapeCard(item: item, width: 260) } else { PosterCard(item: item) }
        }
        .buttonStyle(.plain)
        .itemContextMenu(item)
    }
}
