import SwiftUI

/// Movie, series, season, episode, album, playlist, artist or folder.
struct TVDetailView: View {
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
    @FocusState private var playFocused: Bool

    private var it: BaseItem { item ?? seed }
    private var isMusic: Bool { [.musicAlbum, .playlist, .musicArtist].contains(it.kind) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 50) {
                if isMusic { musicHeader } else { header }
                if it.kind == .series { seriesSection }
                if it.kind == .season, !episodes.isEmpty { episodeShelf("Episodes") }
                if !tracks.isEmpty { trackList }
                if !children.isEmpty {
                    LazyVGrid(columns: TVMetrics.grid, alignment: .leading, spacing: 44) { ForEach(children) { TVPoster(item: $0) } }
                        .focusSection()
                }
                if let cast = it.people?.filter({ $0.type == "Actor" || $0.type == "Director" }), !cast.isEmpty {
                    // The same person can be listed twice (director and actor), so identify by position.
                    TVShelf(title: "Cast & Crew") {
                        ForEach(Array(cast.prefix(20).enumerated()), id: \.offset) { TVPersonCard(person: $0.element) }
                    }
                }
                if !similar.isEmpty { TVShelf(title: "More Like This") { ForEach(similar) { TVPoster(item: $0) } } }
                if let error { ErrorView(message: error) { Task { await load() } } }
            }
            .padding(.bottom, 60)
        }
        .scrollClipDisabled()
        .background {
            if !isMusic {
                RemoteImage(it.backdropURL(app.client)) { Color.clear }
                    .overlay { LinearGradient(colors: [Theme.background.opacity(0.92), Theme.background.opacity(0.35)], startPoint: .leading, endPoint: .trailing) }
                    .overlay { LinearGradient(colors: [.clear, Theme.background], startPoint: .top, endPoint: .bottom) }
                    .ignoresSafeArea()
            }
        }
        .task(id: app.refreshToken) { await load() }
        .task(id: season?.id) {
            guard it.kind == .series, let s = season, let client = app.client else { return }
            let eps = (try? await client.episodes(seriesId: it.id, seasonId: s.id)) ?? []
            if !Task.isCancelled { episodes = eps }
        }
    }

    // MARK: Header

    private var title: some View { Text(it.name ?? "").font(.system(size: 66, weight: .bold)).lineLimit(2).minimumScaleFactor(0.6) }

    private var header: some View {
        VStack(alignment: .leading, spacing: 20) {
            if let logo = it.logoURL(app.client) {
                RemoteImage(logo, contentMode: .fit) { title }.frame(maxWidth: 620, maxHeight: 190, alignment: .bottomLeading)
            } else { title }
            if it.kind == .episode {
                Text([it.seriesName, it.episodeLabel, it.logoURL(app.client) == nil ? nil : it.name].compactMap { $0 }.joined(separator: " · ")).font(.headline)
            } else if it.kind == .season {
                Text([it.seriesName, it.name].compactMap { $0 }.joined(separator: " · ")).font(.headline)
            }
            HStack(spacing: 18) {
                if let y = Fmt.year(it) { Text(y) }
                if let r = it.officialRating {
                    Text(r).font(.system(size: 21, weight: .semibold)).padding(.horizontal, 10).padding(.vertical, 3)
                        .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(.white.opacity(0.4)))
                }
                if let rt = Fmt.runtime(it.runtime) { Text(rt) }
                if let c = it.communityRating { Label(String(format: "%.1f", c), systemImage: "star.fill").foregroundStyle(.yellow) }
                if let g = it.genres, !g.isEmpty { Text(g.prefix(3).joined(separator: ", ")) }
            }
            .font(.system(size: 25)).foregroundStyle(.secondary)
            if let o = it.overview, !o.isEmpty {
                Text(o).font(.system(size: 27)).foregroundStyle(.white.opacity(0.85)).lineLimit(5).frame(maxWidth: 1000, alignment: .leading)
            }
            actions
        }
        .frame(maxWidth: .infinity, minHeight: 560, alignment: .bottomLeading)
        .focusSection()
        .defaultFocus($playFocused, true, priority: .userInitiated)
    }

    private var musicHeader: some View {
        HStack(alignment: .bottom, spacing: 50) {
            RemoteImage(it.posterURL(app.client, width: 800), symbol: it.placeholderSymbol)
                .frame(width: 360, height: 360).clipShape(.rect(cornerRadius: it.kind == .musicArtist ? 180 : 20))
            VStack(alignment: .leading, spacing: 14) {
                title
                if let a = it.albumArtist { Text(a).font(.headline).foregroundStyle(Theme.accent) }
                Text([Fmt.year(it), tracks.isEmpty ? nil : "\(tracks.count) songs"].compactMap { $0 }.joined(separator: " · ")).foregroundStyle(.secondary)
                actions
            }
            Spacer(minLength: 0)
        }
        .focusSection()
        .defaultFocus($playFocused, true, priority: .userInitiated)
    }

    // MARK: Actions

    private var actions: some View {
        HStack(spacing: 24) {
            let resumable = it.isPlayable && it.resumeTicks != nil
            Button { app.playback.play(item: it) } label: {
                Label(resumable ? ["Resume", Fmt.remaining(it)].compactMap { $0 }.joined(separator: " · ") : "Play", systemImage: "play.fill")
            }
            .focused($playFocused)
            if resumable {
                Button("From Beginning", systemImage: "backward.end.fill") { app.playback.play(PlayRequest(itemId: it.id, startTicks: 0)) }
            }
            if isMusic {
                Button("Shuffle", systemImage: "shuffle") { app.playback.shuffle(it) }
            } else {
                let played = it.userData?.played == true
                Button { Task { try? await app.client?.setPlayed(it.id, !played); app.refreshToken += 1 } } label: {
                    Image(systemName: played ? "checkmark.circle.fill" : "checkmark.circle")
                }
                .accessibilityLabel(played ? "Mark as Unwatched" : "Mark as Watched")
            }
            let fav = it.userData?.isFavorite == true
            Button { Task { try? await app.client?.setFavorite(it.id, !fav); app.refreshToken += 1 } } label: {
                Image(systemName: fav ? "heart.fill" : "heart").foregroundStyle(fav ? AnyShapeStyle(.pink) : AnyShapeStyle(.primary))
            }
            .accessibilityLabel(fav ? "Remove from Favorites" : "Add to Favorites")
        }
        .padding(.top, 10)
    }

    // MARK: Episodes

    @ViewBuilder private var seriesSection: some View {
        if seasons.count > 1 {
            ScrollView(.horizontal) {
                HStack(spacing: 20) {
                    ForEach(seasons) { s in
                        Button { season = s } label: {
                            Text(s.name ?? "Season").fontWeight(season?.id == s.id ? .bold : .regular)
                                .foregroundStyle(season?.id == s.id ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(.primary))
                        }
                    }
                }
            }
            .scrollIndicators(.never).scrollClipDisabled()
            .focusSection()
        }
        if !episodes.isEmpty { episodeShelf(season?.name ?? "Episodes") }
    }

    private func episodeShelf(_ title: String) -> some View {
        TVShelf(title: title) { ForEach(episodes) { TVPlayCard(item: $0, episodeFirst: true) } }
    }

    // MARK: Music

    private var trackList: some View {
        LazyVStack(spacing: 10) {
            ForEach(Array(tracks.enumerated()), id: \.offset) { i, t in
                Button { app.playback.playTracks(tracks, startAt: i) } label: {
                    TVTrackRow(track: t, number: t.indexNumber, showArt: it.kind == .playlist)
                }
                .buttonStyle(TVRowStyle())
                .itemContextMenu(t)
            }
        }
        .focusSection()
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
                if let s = season {
                    episodes = (try? await client.episodes(seriesId: full.id, seasonId: s.id)) ?? episodes
                } else {
                    let next = try? await client.nextUp(seriesId: full.id)
                    season = seasons.first { $0.id == next?.seasonId } ?? seasons.first
                }
            case .season:
                if let sid = full.seriesId { episodes = try await client.episodes(seriesId: sid, seasonId: full.id) }
            case .musicAlbum, .playlist:
                tracks = try await client.tracks(parentId: full.id)
            case .musicArtist:
                children = try await client.albums(artistId: full.id)
            case .boxSet, .folder, .collectionFolder:
                children = try await client.items(parentId: full.id, includeTypes: nil, sortBy: "SortName", ascending: true, limit: 200, recursive: false).items
            default: break
            }
            if [.movie, .series].contains(full.kind), similar.isEmpty { similar = (try? await client.similar(full.id)) ?? [] }
        } catch is CancellationError {
        } catch let e as URLError where e.code == .cancelled {
        } catch { self.error = error.localizedDescription }
    }
}
