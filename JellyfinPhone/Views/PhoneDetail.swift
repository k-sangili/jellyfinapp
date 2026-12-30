import SwiftUI

/// Movie, series, season, episode, album, playlist, artist or folder.
struct PhoneDetailView: View {
    @Environment(AppModel.self) private var app
    let seed: BaseItem

    @State private var item: BaseItem?
    @State private var seasons: [BaseItem] = []
    @State private var season: BaseItem?
    @State private var episodes: [BaseItem] = []
    @State private var tracks: [BaseItem] = []
    @State private var children: [BaseItem] = []
    @State private var similar: [BaseItem] = []
    @State private var error: String?
    @State private var overviewExpanded = false
    @Environment(\.dynamicTypeSize) private var typeSize

    private var it: BaseItem { item ?? seed }
    private var isMusic: Bool { [.musicAlbum, .playlist].contains(it.kind) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                header
                actions.padding(.horizontal, 16)
                if let o = it.overview, !o.isEmpty {
                    Text(o).font(.callout).foregroundStyle(.secondary)
                        .lineLimit(overviewExpanded ? nil : 4)
                        .onTapGesture { withAnimation { overviewExpanded.toggle() } }
                        .padding(.horizontal, 16)
                }
                if it.kind == .series { seriesSection }
                if it.kind == .season { episodeList(episodes) }
                if isMusic { trackList }
                if [.musicArtist, .boxSet, .folder, .collectionFolder].contains(it.kind), !children.isEmpty {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: 12, alignment: .top)], spacing: 18) {
                        ForEach(children) { PhonePoster(item: $0, width: 104) }
                    }
                    .padding(.horizontal, 16)
                }
                if let cast = it.people?.filter({ $0.type == "Actor" || $0.type == "Director" }), !cast.isEmpty {
                    PhoneShelf(title: "Cast & Crew") {
                        ForEach(cast.prefix(20)) { p in
                            NavigationLink(value: PhoneRoute.person(p)) { PersonCard(person: p) }.buttonStyle(.plain)
                        }
                    }
                }
                if !similar.isEmpty {
                    PhoneShelf(title: "More Like This") { ForEach(similar) { PhonePoster(item: $0) } }
                }
                if let error { ErrorView(message: error) { Task { await load() } } }
            }
            .padding(.bottom, 30)
        }
        .ignoresSafeArea(edges: .top)
        .navigationBarTitleDisplayMode(.inline)
        .task(id: app.refreshToken) { await load() }
    }

    // MARK: Header

    @ViewBuilder private var header: some View {
        if isMusic || it.kind == .musicArtist {
            VStack(spacing: 10) {
                RemoteImage(it.posterURL(app.client, width: 600), symbol: it.placeholderSymbol)
                    .frame(width: 230, height: 230)
                    .clipShape(.rect(cornerRadius: it.kind == .musicArtist ? 115 : 14))
                    .shadow(radius: 20)
                Text(it.name ?? "").font(.title2.bold()).multilineTextAlignment(.center)
                if let a = it.albumArtist { Text(a).font(.headline).foregroundStyle(Theme.accent) }
                Text([Fmt.year(it), tracks.isEmpty ? nil : tracks.count == 1 ? "1 song" : "\(tracks.count) songs"].compactMap { $0 }.joined(separator: " · "))
                    .font(.caption).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 110)
        } else {
            ZStack(alignment: .bottomLeading) {
                // An overlay, so a wide backdrop can't stretch the page past the screen.
                Color.clear.frame(height: 330)
                    .overlay { RemoteImage(it.backdropURL(app.client, width: 1200) ?? it.posterURL(app.client, width: 800)) }
                    .clipped()
                LinearGradient(colors: [.clear, Theme.background], startPoint: .center, endPoint: .bottom)
                VStack(alignment: .leading, spacing: 6) {
                    if let logo = it.logoURL(app.client) {
                        RemoteImage(logo, contentMode: .fit) { title }
                            .frame(maxWidth: 240, maxHeight: 80, alignment: .leading)
                    } else { title }
                    if it.kind == .episode, let s = it.seriesName {
                        Text("\(s) · \(it.episodeLabel ?? "")").font(.subheadline).foregroundStyle(.secondary)
                    }
                    HStack(spacing: 8) {
                        if let y = Fmt.year(it) { Text(y) }
                        if let r = it.officialRating { MetaPill(text: r) }
                        if let rt = Fmt.runtime(it.runtime) { Text(rt) }
                        if let c = it.communityRating { RatingLabel(rating: c) }
                    }
                    .font(.caption).foregroundStyle(.secondary)
                    if let g = it.genres, !g.isEmpty {
                        Text(g.prefix(3).joined(separator: ", ")).font(.caption).foregroundStyle(.secondary)
                    }
                }
                .padding(16)
            }
        }
    }

    private var title: some View { Text(it.name ?? "").font(.largeTitle.bold()).lineLimit(2).minimumScaleFactor(0.6) }

    // MARK: Actions

    private var actions: some View {
        // At accessibility text sizes the labels don't fit side by side, so stack them.
        let row = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10)) : AnyLayout(HStackLayout(spacing: 10))
        return VStack(alignment: .leading, spacing: 8) {
            row {
                if isMusic || it.kind == .musicArtist {
                    Button { app.playback.play(item: it) } label: { Label("Play", systemImage: "play.fill").lineLimit(1).minimumScaleFactor(0.7).frame(maxWidth: .infinity) }
                        .buttonStyle(.glassProminent).controlSize(.large)
                    Button { app.playback.shuffle(it) } label: { Label("Shuffle", systemImage: "shuffle").lineLimit(1).minimumScaleFactor(0.7).frame(maxWidth: .infinity) }
                        .buttonStyle(.glass).controlSize(.large)
                } else {
                    Button { app.playback.play(item: it) } label: {
                        Label(it.isPlayable && it.resumeTicks != nil ? "Resume" : "Play", systemImage: "play.fill").lineLimit(1).minimumScaleFactor(0.7).frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.glassProminent).controlSize(.large)
                }
                HStack(spacing: 10) {
                    let played = it.userData?.played == true
                    if !isMusic && it.kind != .musicArtist {
                        Button {
                            Task { try? await app.client?.setPlayed(it.id, !played); app.refreshToken += 1 }
                        } label: { Image(systemName: played ? "checkmark.circle.fill" : "checkmark.circle") }
                            .buttonStyle(.glass).controlSize(.large)
                            .accessibilityLabel(played ? "Mark as Unwatched" : "Mark as Watched")
                    }
                    let fav = it.userData?.isFavorite == true
                    Button {
                        Task { try? await app.client?.setFavorite(it.id, !fav); app.refreshToken += 1 }
                    } label: { Image(systemName: fav ? "heart.fill" : "heart").foregroundStyle(fav ? .pink : .primary) }
                        .buttonStyle(.glass).controlSize(.large)
                        .accessibilityLabel(fav ? "Remove from Favorites" : "Add to Favorites")
                }
            }
            // On its own line: beside the buttons it squeezed "Resume" until the word broke.
            if !isMusic, it.kind != .musicArtist, let left = Fmt.remaining(it) {
                Text(left).font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    // MARK: Series

    @ViewBuilder private var seriesSection: some View {
        if !seasons.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                ScrollView(.horizontal) {
                    HStack(spacing: 8) {
                        ForEach(seasons) { s in
                            Button(s.name ?? "Season") { season = s }
                                .buttonStyle(.bordered)
                                .tint(season?.id == s.id ? Theme.accent : .gray)
                        }
                    }
                    .padding(.horizontal, 16)
                }
                .scrollIndicators(.never)
                episodeList(episodes)
            }
            .task(id: season?.id) {
                guard let s = season, let client = app.client else { return }
                episodes = (try? await client.episodes(seriesId: it.id, seasonId: s.id)) ?? []
            }
        }
    }

    private func episodeList(_ eps: [BaseItem]) -> some View {
        LazyVStack(alignment: .leading, spacing: 14) {
            ForEach(eps) { ep in
                Button { app.playback.play(item: ep) } label: {
                    HStack(alignment: .top, spacing: 12) {
                        ZStack(alignment: .bottom) {
                            RemoteImage(ep.landscapeURL(app.client, width: 400), symbol: "tv")
                                .frame(width: 140, height: 79).clipShape(.rect(cornerRadius: 8))
                            if let p = ep.progress { ProgressBar(value: p).padding(6) }
                        }
                        .overlay(alignment: .topTrailing) {
                            if ep.userData?.played == true {
                                Image(systemName: "checkmark.circle.fill").foregroundStyle(.white, Theme.accent).padding(4)
                            }
                        }
                        VStack(alignment: .leading, spacing: 3) {
                            Text("\(ep.indexNumber.map { "\($0). " } ?? "")\(ep.name ?? "")").font(.subheadline.weight(.semibold)).lineLimit(2)
                            Text(Fmt.runtime(ep.runtime) ?? "").font(.caption).foregroundStyle(.secondary)
                            Text(ep.overview ?? "").font(.caption).foregroundStyle(.secondary).lineLimit(2)
                        }
                        Spacer(minLength: 0)
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .itemContextMenu(ep)
            }
        }
        .padding(.horizontal, 16)
    }

    // MARK: Music

    private var trackList: some View {
        LazyVStack(spacing: 0) {
            ForEach(Array(tracks.enumerated()), id: \.element.id) { i, t in
                Button { app.playback.playTracks(tracks, startAt: i) } label: {
                    TrackRow(track: t, number: it.kind == .musicAlbum ? t.indexNumber : nil, showArt: it.kind == .playlist)
                }
                .buttonStyle(.plain)
                .itemContextMenu(t)
                Divider().opacity(0.4)
            }
        }
        .padding(.horizontal, 16)
    }

    // MARK: Loading

    private func load() async {
        guard let client = app.client else { return }
        error = nil
        do {
            let full = try await client.item(seed.id)
            item = full
            switch full.kind {
            case .series:
                seasons = try await client.seasons(seriesId: full.id)
                if season == nil {
                    let next = try? await client.nextUp(seriesId: full.id)
                    season = seasons.first { $0.id == next?.seasonId } ?? seasons.first
                } else if let s = season {
                    episodes = (try? await client.episodes(seriesId: full.id, seasonId: s.id)) ?? []
                }
            case .season:
                if let sid = full.seriesId { episodes = try await client.episodes(seriesId: sid, seasonId: full.id) }
            case .musicAlbum, .playlist:
                tracks = try await client.tracks(parentId: full.id)
            case .musicArtist:
                children = try await client.albums(artistId: full.id)
            case .boxSet, .folder, .collectionFolder:
                children = try await client.items(parentId: full.id, includeTypes: nil, sortBy: "SortName", ascending: true,
                                                   limit: 200, recursive: false).items
            default: break
            }
            if [.movie, .series].contains(full.kind) { similar = (try? await client.similar(full.id)) ?? [] }
        } catch {
            self.error = error.localizedDescription
        }
    }
}
