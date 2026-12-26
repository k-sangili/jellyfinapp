import SwiftUI

enum TVMetrics {
    // Seven posters fill the 1760 pt between the TV safe-area margins.
    static let poster: CGFloat = 220
    static let gap: CGFloat = 36
    static let landscape: CGFloat = 400
    static let grid = Array(repeating: GridItem(.fixed(poster), spacing: gap, alignment: .top), count: 7)
}

enum TVRoute: Hashable {
    case item(BaseItem)
    case library(BaseItem)
    case person(BaseItemPerson)
}

extension View {
    func tvDestinations() -> some View {
        navigationDestination(for: TVRoute.self) { route in
            switch route {
            case .item(let item): TVDetailView(seed: item)
            case .library(let lib): TVLibraryView(library: lib)
            case .person(let p): TVPersonView(person: p)
            }
        }
    }
}

// MARK: - Siri Remote

/// The remote's Play/Pause button starts the focused card, unless music is on: then it
/// controls the music, as it does everywhere else on Apple TV.
private struct PlayPauseStarts: ViewModifier {
    @Environment(AppModel.self) private var app
    let action: () -> Void

    func body(content: Content) -> some View {
        content.onPlayPauseCommand {
            if app.playback.music.isActive { app.playback.remotePlayPause() } else { action() }
        }
    }
}

extension View {
    func playPauseStarts(_ action: @escaping () -> Void) -> some View { modifier(PlayPauseStarts(action: action)) }
}

// MARK: - Shelf

struct TVShelf<Content: View>: View {
    let title: String
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            Text(title).font(.headline)
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: TVMetrics.gap) { content() }
            }
            .scrollIndicators(.never)
            .scrollClipDisabled()   // focused cards grow past the row
        }
        .focusSection()
    }
}

// MARK: - Cards

/// Caption under a card.
private struct CardCaption: View {
    let title: String
    let subtitle: String?
    let width: CGFloat

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.system(size: 25, weight: .semibold)).lineLimit(1)
            Text(subtitle ?? " ").font(.system(size: 21)).foregroundStyle(.secondary).lineLimit(1)
        }
        .frame(width: width, alignment: .leading)
    }
}

/// Poster (or square cover for music) that opens the item; long-press for actions.
struct TVPoster: View {
    @Environment(AppModel.self) private var app
    let item: BaseItem
    var width: CGFloat = TVMetrics.poster

    private var isSquare: Bool { [.musicAlbum, .audio, .musicArtist, .playlist].contains(item.kind) }

    private var subtitle: String? {
        switch item.kind {
        case .musicAlbum, .audio: item.albumArtist ?? item.artists?.first ?? Fmt.year(item)
        case .episode: [item.episodeLabel, item.name].compactMap { $0 }.joined(separator: " · ")
        case .season: item.childCount.map { "\($0) episodes" }
        default: Fmt.year(item)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            NavigationLink(value: TVRoute.item(item)) {
                RemoteImage(item.posterURL(app.client, width: 500), symbol: item.placeholderSymbol)
                    .frame(width: width, height: isSquare ? width : width * 1.5)
                    .clipped()
                    .overlay(alignment: .topTrailing) { badge.padding(10) }
                    .overlay(alignment: .bottom) {
                        if let p = item.progress { ProgressBar(value: p).padding(12) }
                    }
            }
            .buttonStyle(.card)
            .itemContextMenu(item)
            .playPauseStarts { app.playback.play(item: item) }
            .accessibilityLabel(item.name ?? "")
            CardCaption(title: (item.kind == .episode ? item.seriesName : nil) ?? item.name ?? "", subtitle: subtitle, width: width)
        }
    }

    @ViewBuilder private var badge: some View {
        if item.userData?.played == true {
            Image(systemName: "checkmark").font(.system(size: 18, weight: .bold))
                .padding(9).background(Circle().fill(Theme.accent))
        } else if let n = item.userData?.unplayedItemCount, n > 0, item.kind == .series || item.kind == .season {
            Text("\(n)").font(.system(size: 20, weight: .bold))
                .padding(.horizontal, 11).padding(.vertical, 4).background(Capsule().fill(Theme.accent))
        }
    }
}

/// 16:9 card that starts playback right away (Continue Watching, Next Up, episodes).
struct TVPlayCard: View {
    @Environment(AppModel.self) private var app
    let item: BaseItem
    var width: CGFloat = TVMetrics.landscape
    /// In a series page the series name is redundant; lead with the episode.
    var episodeFirst = false

    private var title: String {
        guard item.kind == .episode else { return item.name ?? "" }
        return episodeFirst ? [item.indexNumber.map(String.init), item.name].compactMap { $0 }.joined(separator: ". ") : (item.seriesName ?? item.name ?? "")
    }

    private var subtitle: String? {
        guard item.kind == .episode else { return Fmt.year(item) }
        return episodeFirst ? Fmt.runtime(item.runtime) : [item.episodeLabel, item.name].compactMap { $0 }.joined(separator: " · ")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            Button { app.playback.play(item: item) } label: {
                RemoteImage(item.landscapeURL(app.client, width: 800), symbol: item.placeholderSymbol)
                    .frame(width: width, height: width * 9 / 16)
                    .clipped()
                    .overlay {
                        if item.progress != nil {
                            LinearGradient(colors: [.clear, .black.opacity(0.75)], startPoint: .center, endPoint: .bottom)
                        }
                    }
                    .overlay(alignment: .bottomLeading) {
                        if let p = item.progress {
                            VStack(alignment: .leading, spacing: 8) {
                                if let left = Fmt.remaining(item) { Text(left).font(.system(size: 21, weight: .semibold)).foregroundStyle(.white) }
                                ProgressBar(value: p)
                            }
                            .padding(16)
                        }
                    }
                    .overlay(alignment: .topTrailing) {
                        if item.userData?.played == true {
                            Image(systemName: "checkmark").font(.system(size: 18, weight: .bold))
                                .padding(9).background(Circle().fill(Theme.accent)).padding(12)
                        }
                    }
            }
            .buttonStyle(.card)
            .itemContextMenu(item)
            .playPauseStarts { app.playback.play(item: item) }
            .accessibilityLabel(title)
            CardCaption(title: title, subtitle: subtitle, width: width)
        }
    }
}

struct TVPersonCard: View {
    @Environment(AppModel.self) private var app
    let person: BaseItemPerson

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            NavigationLink(value: TVRoute.person(person)) {
                RemoteImage(person.primaryImageTag.flatMap { app.client?.imageURL(person.id, .primary, tag: $0, maxWidth: 400) }, symbol: "person.fill")
                    .frame(width: 180, height: 240).clipped()
            }
            .buttonStyle(.card)
            .accessibilityLabel(person.name ?? "")
            CardCaption(title: person.name ?? "", subtitle: person.role?.isEmpty == false ? person.role : person.type, width: 180)
        }
    }
}

// MARK: - Rows

/// Full-width list row that inverts when focused, like the system lists.
struct TVRowStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Row(configuration: configuration) }

    private struct Row: View {
        @Environment(\.isFocused) private var focused
        let configuration: Configuration
        var body: some View {
            configuration.label
                .padding(.horizontal, 24).padding(.vertical, 12)
                .background(RoundedRectangle(cornerRadius: 14).fill(focused ? Color.white : Color.white.opacity(0.05)))
                .environment(\.colorScheme, focused ? .light : .dark)
                .scaleEffect(configuration.isPressed ? 0.98 : 1)
                .animation(.easeOut(duration: 0.15), value: focused)
        }
    }
}

struct TVTrackRow: View {
    @Environment(AppModel.self) private var app
    let track: BaseItem
    var number: Int?
    var showArt = false
    var isCurrent: Bool?

    var body: some View {
        let current = isCurrent ?? (app.playback.music.current?.id == track.id)
        HStack(spacing: 20) {
            if showArt {
                RemoteImage(track.posterURL(app.client, width: 160), symbol: "music.note")
                    .frame(width: 60, height: 60).clipShape(.rect(cornerRadius: 8))
            } else {
                Text(number.map(String.init) ?? "").monospacedDigit().foregroundStyle(.secondary).frame(width: 48)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(track.name ?? "").font(.system(size: 28, weight: current ? .bold : .medium)).lineLimit(1)
                    .foregroundStyle(current ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(.primary))
                if showArt || track.artists?.first != track.albumArtist {
                    Text(track.artists?.joined(separator: ", ") ?? track.albumArtist ?? "")
                        .font(.system(size: 22)).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer()
            if current { Image(systemName: "speaker.wave.2.fill").foregroundStyle(Theme.accent) }
            Text(Fmt.clock(track.runtime ?? 0)).font(.system(size: 24).monospacedDigit()).foregroundStyle(.secondary)
        }
    }
}
