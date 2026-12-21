import SwiftUI

struct ItemDetailView: View {
    @Environment(AppModel.self) private var app
    let item: BaseItem

    var body: some View {
        switch item.kind {
        case .collectionFolder, .folder:
            LibraryView(library: item, mode: .library)
        default:
            ItemDetailContent(seed: item)
        }
    }
}

private struct ItemDetailContent: View {
    @Environment(AppModel.self) private var app
    let seed: BaseItem

    @State private var item: BaseItem
    @State private var seasons: [BaseItem] = []
    @State private var selectedSeason: String?
    @State private var episodes: [BaseItem] = []
    @State private var children: [BaseItem] = []
    @State private var similar: [BaseItem] = []
    @State private var error: String?

    init(seed: BaseItem) {
        self.seed = seed
        _item = State(initialValue: seed)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 36) {
                header
                if item.kind == .series || item.kind == .season, !seasons.isEmpty { seasonSection }
                if isMusicContainer, !children.isEmpty {
                    TrackList(tracks: children, showArtwork: item.kind == .playlist)
                        .padding(.horizontal, 28)
                }
                if item.kind == .boxSet, !children.isEmpty {
                    Shelf(title: "In This Collection") {
                        ForEach(children) { c in
                            NavigationLink(value: Route.item(c)) { PosterCard(item: c) }.buttonStyle(.plain).itemContextMenu(c)
                        }
                    }
                }
                if let cast = item.people, !cast.isEmpty {
                    Shelf(title: "Cast & Crew") {
                        ForEach(cast.prefix(30), id: \.self) { p in
                            NavigationLink(value: Route.person(id: p.id, name: p.name ?? "")) { PersonCard(person: p) }
                                .buttonStyle(.plain)
                        }
                    }
                }
                if !similar.isEmpty {
                    Shelf(title: "More Like This") {
                        ForEach(similar) { s in
                            NavigationLink(value: Route.item(s)) { PosterCard(item: s) }.buttonStyle(.plain).itemContextMenu(s)
                        }
                    }
                }
                if let error { Text(error).foregroundStyle(.secondary).padding(.horizontal, 40) }
            }
            .padding(.bottom, 48)
        }
        .scrollIndicators(.hidden)
        .ignoresSafeArea(edges: .top)
        .navigationTitle(item.name ?? "")
        .task(id: app.refreshToken) { await load() }
    }

    // MARK: Header

    private var header: some View {
        ZStack(alignment: .bottomLeading) {
            RemoteImage(item.backdropURL(app.client) ?? item.posterURL(app.client, width: 1200)) { Theme.background }
                .frame(height: 620)
                .frame(maxWidth: .infinity)
                .clipped()
                .overlay {
                    LinearGradient(stops: [.init(color: .clear, location: 0.25), .init(color: Theme.background, location: 1)],
                                   startPoint: .top, endPoint: .bottom)
                }
                .overlay {
                    LinearGradient(stops: [.init(color: Theme.background.opacity(0.9), location: 0), .init(color: .clear, location: 0.65)],
                                   startPoint: .leading, endPoint: .trailing)
                }

            HStack(alignment: .bottom, spacing: 32) {
                RemoteImage(item.posterURL(app.client, width: 600), symbol: item.placeholderSymbol)
                    .frame(width: isMusicContainer ? 260 : 220, height: item.kind == .episode ? 124 : (isMusicContainer ? 260 : 330))
                    .clipShape(.rect(cornerRadius: 16))
                    .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(.white.opacity(0.12)))
                    .shadow(color: .black.opacity(0.6), radius: 30, y: 16)

                VStack(alignment: .leading, spacing: 14) {
                    if item.kind == .episode || item.kind == .season, let series = item.seriesName, let sid = item.seriesId {
                        NavigationLink(value: Route.item(BaseItem(id: sid, name: series, type: "Series"))) {
                            Text(series.uppercased()).font(.system(size: 13, weight: .bold)).tracking(1.5).foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                    title
                    metaRow
                    if let tagline = item.taglines?.first, !tagline.isEmpty {
                        Text(tagline).font(.system(size: 15, weight: .medium)).italic().foregroundStyle(.white.opacity(0.75))
                    }
                    if let o = item.overview, !o.isEmpty {
                        Text(o)
                            .font(.system(size: 14))
                            .foregroundStyle(.white.opacity(0.85))
                            .lineLimit(5)
                            .frame(maxWidth: 680, alignment: .leading)
                            .textSelection(.enabled)
                    }
                    actions
                    if let tech = techSummary { Text(tech).font(.caption).foregroundStyle(.secondary) }
                }
            }
            .padding(.horizontal, 40)
        }
    }

    @ViewBuilder private var title: some View {
        if let logo = item.logoURL(app.client), item.kind != .episode {
            RemoteImage(logo, contentMode: .fit) { Text(item.name ?? "").font(.system(size: 42, weight: .heavy)) }
                .frame(maxWidth: 440, maxHeight: 120, alignment: .leading)
        } else {
            Text(item.name ?? "").font(.system(size: 40, weight: .heavy)).lineLimit(2)
        }
    }

    private var metaRow: some View {
        HStack(spacing: 12) {
            if let e = item.episodeLabel { Text(e).fontWeight(.semibold) }
            if isMusicContainer, let artist = item.albumArtist { Text(artist).fontWeight(.semibold) }
            if isMusicContainer, !children.isEmpty {
                Text("\(children.count) songs · \(Fmt.runtime(children.compactMap(\.runtime).reduce(0, +)) ?? "")")
            }
            if let y = Fmt.year(item) { Text(y) }
            if let r = item.officialRating { MetaPill(text: r) }
            if let rt = Fmt.runtime(item.runtime) { Text(rt) }
            if let c = item.communityRating { RatingLabel(rating: c) }
            if let cr = item.criticRating {
                Label("\(Int(cr))%", systemImage: cr >= 60 ? "leaf.fill" : "leaf")
                    .foregroundStyle(cr >= 60 ? .green : .orange)
            }
            if let g = item.genres?.prefix(3), !g.isEmpty { Text(g.joined(separator: " · ")) }
        }
        .font(.system(size: 13, weight: .medium))
        .foregroundStyle(.white.opacity(0.85))
    }

    private var isMusicContainer: Bool { item.kind == .musicAlbum || item.kind == .playlist }

    private var actions: some View {
        HStack(spacing: 12) {
            PlayButton(item: item)
            if isMusicContainer {
                Button {
                    app.playback.shuffle(item)
                } label: {
                    Label("Shuffle", systemImage: "shuffle").font(.system(size: 14, weight: .semibold)).padding(.vertical, 4)
                }
                .buttonStyle(.glass).controlSize(.large)
            }
            if item.isPlayable, item.resumeTicks != nil {
                Button {
                    app.playback.play(PlayRequest(itemId: item.id, startTicks: 0))
                } label: {
                    Label("Restart", systemImage: "backward.end.fill").padding(.vertical, 4)
                }
                .buttonStyle(.glass).controlSize(.large)
            }
            let played = item.userData?.played == true
            Button {
                Task { await toggle(played: !played) }
            } label: {
                Image(systemName: played ? "checkmark.circle.fill" : "checkmark.circle").font(.system(size: 16)).padding(4)
            }
            .buttonStyle(.glass).controlSize(.large)
            .help(played ? "Mark as unwatched" : "Mark as watched")

            let fav = item.userData?.isFavorite == true
            Button {
                Task { await toggle(favorite: !fav) }
            } label: {
                Image(systemName: fav ? "heart.fill" : "heart").font(.system(size: 16)).padding(4)
                    .foregroundStyle(fav ? .pink : .primary)
                    .contentTransition(.symbolEffect(.replace))
            }
            .buttonStyle(.glass).controlSize(.large)
            .help(fav ? "Remove from favorites" : "Add to favorites")
        }
        .padding(.top, 4)
    }

    private var techSummary: String? {
        guard let streams = item.mediaStreams, !streams.isEmpty else { return nil }
        var parts: [String] = []
        if let v = streams.first(where: { $0.type == "Video" }) {
            if let h = v.height { parts.append(h >= 2000 ? "4K" : h >= 1000 ? "1080p" : h >= 700 ? "720p" : "\(h)p") }
            if let range = v.videoRangeType, range != "SDR" { parts.append(range) }
            if let c = v.codec { parts.append(c.uppercased()) }
        }
        if let a = streams.first(where: { $0.type == "Audio" && $0.isDefault == true }) ?? streams.first(where: { $0.type == "Audio" }) {
            if let t = a.displayTitle { parts.append(t) }
        }
        let subs = streams.filter { $0.type == "Subtitle" }.count
        if subs > 0 { parts.append("\(subs) subtitle\(subs == 1 ? "" : "s")") }
        return parts.isEmpty ? nil : parts.joined(separator: "  ·  ")
    }

    // MARK: Seasons & episodes

    private var seasonSection: some View {
        VStack(alignment: .leading, spacing: 18) {
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    ForEach(seasons) { s in
                        let selected = s.id == selectedSeason
                        Button {
                            withAnimation(.smooth) { selectedSeason = s.id }
                        } label: {
                            Text(s.name ?? "Season")
                                .font(.system(size: 13, weight: .semibold))
                                .padding(.horizontal, 14).padding(.vertical, 8)
                                .foregroundStyle(selected ? .white : .secondary)
                                .background(Capsule().fill(selected ? AnyShapeStyle(Theme.accentGradient) : AnyShapeStyle(Color.white.opacity(0.06))))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 40)
            }
            .scrollIndicators(.never)

            LazyVStack(spacing: 6) {
                ForEach(episodes) { ep in EpisodeRow(episode: ep) }
            }
            .padding(.horizontal, 28)
        }
        .task(id: selectedSeason) { await loadEpisodes() }
    }

    // MARK: Loading

    private func load() async {
        guard let client = app.client else { return }
        do {
            item = try await client.item(seed.id)
        } catch {
            self.error = error.localizedDescription
        }
        switch item.kind {
        case .series:
            seasons = (try? await client.seasons(seriesId: item.id)) ?? []
            if selectedSeason == nil || !seasons.contains(where: { $0.id == selectedSeason }) {
                // Default to the season of the next-up episode.
                let next = try? await client.nextUp(seriesId: item.id)
                selectedSeason = next?.seasonId.flatMap { sid in seasons.first { $0.id == sid }?.id } ?? seasons.first?.id
            } else {
                await loadEpisodes()
            }
        case .season:
            if let sid = item.seriesId { seasons = (try? await client.seasons(seriesId: sid)) ?? [] }
            if selectedSeason == nil { selectedSeason = item.id } else { await loadEpisodes() }
        case .musicAlbum, .playlist:
            children = (try? await client.tracks(parentId: item.id)) ?? []
        case .boxSet:
            children = (try? await client.items(parentId: item.id, includeTypes: nil, sortBy: "PremiereDate,ProductionYear,SortName",
                                                ascending: true, limit: 200, recursive: false).items) ?? []
        default: break
        }
        if item.kind == .movie || item.kind == .series {
            similar = (try? await client.similar(item.id)) ?? []
        }
    }

    private func loadEpisodes() async {
        guard let client = app.client, let season = selectedSeason else { return }
        let seriesId = item.kind == .series ? item.id : (item.seriesId ?? item.id)
        let eps = (try? await client.episodes(seriesId: seriesId, seasonId: season)) ?? []
        withAnimation(.smooth) { episodes = eps }
    }

    private func toggle(played: Bool) async {
        try? await app.client?.setPlayed(item.id, played)
        app.refreshToken += 1
    }

    private func toggle(favorite: Bool) async {
        withAnimation { item.userData = item.userData.map { var u = $0; u.isFavorite = favorite; return u } }
        try? await app.client?.setFavorite(item.id, favorite)
    }
}

// MARK: - Episode row

struct EpisodeRow: View {
    @Environment(AppModel.self) private var app
    let episode: BaseItem
    @State private var hovering = false

    var body: some View {
        Button {
            app.playback.play(PlayRequest(itemId: episode.id, startTicks: episode.resumeTicks))
        } label: {
            HStack(alignment: .top, spacing: 18) {
                ZStack(alignment: .bottom) {
                    RemoteImage(episode.landscapeURL(app.client, width: 480), symbol: "tv")
                        .frame(width: 240, height: 135)
                    if let p = episode.progress { ProgressBar(value: p).padding(8) }
                }
                .frame(width: 240, height: 135)
                .clipShape(.rect(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.white.opacity(0.08)))
                .overlay {
                    Image(systemName: "play.fill")
                        .font(.system(size: 18, weight: .bold))
                        .frame(width: 44, height: 44)
                        .glassEffect(.regular, in: .circle)
                        .opacity(hovering ? 1 : 0)
                }

                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(episode.indexNumber.map { "\($0). " } ?? "").foregroundStyle(.secondary)
                        + Text(episode.name ?? "")
                        Spacer()
                        if episode.userData?.played == true {
                            Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.accent)
                        }
                    }
                    .font(.system(size: 15, weight: .semibold))
                    HStack(spacing: 10) {
                        if let d = Fmt.airDate(episode.premiereDate) { Text(d) }
                        if let r = Fmt.runtime(episode.runtime) { Text(r) }
                        if let rem = Fmt.remaining(episode) { Text(rem).foregroundStyle(Theme.accent) }
                    }
                    .font(.system(size: 12)).foregroundStyle(.secondary)
                    if let o = episode.overview {
                        Text(o).font(.system(size: 13)).foregroundStyle(.white.opacity(0.7)).lineLimit(3)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 14).fill(.white.opacity(hovering ? 0.06 : 0)))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { h in withAnimation(.easeOut(duration: 0.15)) { hovering = h } }
        .itemContextMenu(episode)
    }
}
