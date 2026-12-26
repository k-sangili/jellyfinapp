import SwiftUI

// MARK: - Theme

enum Theme {
    static let accent = Color(red: 0.55, green: 0.42, blue: 1.0)
    static let accentGradient = LinearGradient(colors: [Color(red: 0.67, green: 0.36, blue: 0.95), Color(red: 0.2, green: 0.6, blue: 1.0)],
                                               startPoint: .topLeading, endPoint: .bottomTrailing)
    static let background = Color(red: 0.06, green: 0.06, blue: 0.08)
    static let card = Color.white.opacity(0.06)
    static let posterWidth: CGFloat = 168
    static let landscapeWidth: CGFloat = 300
    static let corner: CGFloat = 12
}

// MARK: - Remote image

struct RemoteImage<Placeholder: View>: View {
    let url: URL?
    var contentMode: ContentMode = .fill
    @ViewBuilder var placeholder: () -> Placeholder

    @State private var image: PlatformImage?

    init(_ url: URL?, contentMode: ContentMode = .fill, @ViewBuilder placeholder: @escaping () -> Placeholder) {
        self.url = url
        self.contentMode = contentMode
        self.placeholder = placeholder
        _image = State(initialValue: url.flatMap { ImageLoader.shared.cached($0) })
    }

    var body: some View {
        ZStack {
            if let image {
                Image(platformImage: image)
                    .resizable()
                    .aspectRatio(contentMode: contentMode)
                    .transition(.opacity)
            } else {
                placeholder()
            }
        }
        .task(id: url) {
            guard let url else { image = nil; return }
            if let cached = ImageLoader.shared.cached(url) { image = cached; return }
            let img = await ImageLoader.shared.image(for: url)
            withAnimation(.easeOut(duration: 0.25)) { image = img }
        }
    }
}

extension RemoteImage where Placeholder == ArtworkPlaceholder {
    init(_ url: URL?, contentMode: ContentMode = .fill, symbol: String = "film") {
        self.init(url, contentMode: contentMode) { ArtworkPlaceholder(symbol: symbol) }
    }
}

struct ArtworkPlaceholder: View {
    var symbol = "film"
    var body: some View {
        ZStack {
            LinearGradient(colors: [Color.white.opacity(0.08), Color.white.opacity(0.03)], startPoint: .top, endPoint: .bottom)
            Image(systemName: symbol)
                .font(.system(size: 28, weight: .light))
                .foregroundStyle(.white.opacity(0.18))
        }
    }
}

// MARK: - Image URL helpers

extension BaseItem {
    func posterURL(_ client: JellyfinClient?, width: Int = 400) -> URL? {
        guard let client else { return nil }
        if let tag = imageTags?["Primary"] { return client.imageURL(id, .primary, tag: tag, maxWidth: width) }
        if kind == .episode || kind == .season, let sid = seriesId, let tag = seriesPrimaryImageTag {
            return client.imageURL(sid, .primary, tag: tag, maxWidth: width)
        }
        if let aid = albumId, let tag = albumPrimaryImageTag { return client.imageURL(aid, .primary, tag: tag, maxWidth: width) }
        return nil
    }

    func backdropURL(_ client: JellyfinClient?, width: Int = 1920) -> URL? {
        guard let client else { return nil }
        if let tag = backdropImageTags?.first { return client.imageURL(id, .backdrop, tag: tag, maxWidth: width, index: 0) }
        if let pid = parentBackdropItemId, let tag = parentBackdropImageTags?.first {
            return client.imageURL(pid, .backdrop, tag: tag, maxWidth: width, index: 0)
        }
        return nil
    }

    /// Wide artwork for "continue watching"-style cards.
    func landscapeURL(_ client: JellyfinClient?, width: Int = 640) -> URL? {
        guard let client else { return nil }
        if kind == .episode, let tag = imageTags?["Primary"] { return client.imageURL(id, .primary, tag: tag, maxWidth: width) }
        if let tag = imageTags?["Thumb"] { return client.imageURL(id, .thumb, tag: tag, maxWidth: width) }
        if let pid = parentThumbItemId, let tag = parentThumbImageTag { return client.imageURL(pid, .thumb, tag: tag, maxWidth: width) }
        return backdropURL(client, width: width) ?? posterURL(client, width: width)
    }

    func logoURL(_ client: JellyfinClient?, width: Int = 800) -> URL? {
        guard let client else { return nil }
        if let tag = imageTags?["Logo"] { return client.imageURL(id, .logo, tag: tag, maxWidth: width) }
        if let pid = parentLogoItemId, let tag = parentLogoImageTag { return client.imageURL(pid, .logo, tag: tag, maxWidth: width) }
        return nil
    }

    var placeholderSymbol: String {
        switch kind {
        case .series, .season, .episode: return "tv"
        case .musicAlbum, .audio, .playlist: return "music.note"
        case .musicArtist: return "music.mic"
        case .person: return "person.fill"
        case .boxSet: return "square.stack"
        case .collectionFolder, .folder: return "folder"
        default: return "film"
        }
    }
}

// MARK: - Hover lift

struct HoverLift: ViewModifier {
    @State private var hovering = false
    func body(content: Content) -> some View {
        content
            .scaleEffect(hovering ? 1.04 : 1)
            .shadow(color: .black.opacity(hovering ? 0.5 : 0.25), radius: hovering ? 18 : 8, y: hovering ? 10 : 4)
            .animation(.spring(response: 0.3, dampingFraction: 0.7), value: hovering)
            #if !os(tvOS)
            .onHover { hovering = $0 }
            #endif
    }
}

extension View {
    func hoverLift() -> some View { modifier(HoverLift()) }
}

// MARK: - Progress bar

struct ProgressBar: View {
    let value: Double
    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.25))
                Capsule().fill(Theme.accentGradient).frame(width: max(4, geo.size.width * value))
            }
        }
        .frame(height: 4)
    }
}

// MARK: - Cards

struct PosterCard: View {
    @Environment(AppModel.self) private var app
    let item: BaseItem
    var width: CGFloat = Theme.posterWidth

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            RemoteImage(item.posterURL(app.client), symbol: item.placeholderSymbol)
                .frame(width: width, height: isSquare ? width : width * 1.5)
                .clipShape(.rect(cornerRadius: Theme.corner))
                .overlay(alignment: .topTrailing) { badge.padding(8) }
                .overlay(alignment: .bottom) {
                    if let p = item.progress { ProgressBar(value: p).padding(8) }
                }
                .overlay(RoundedRectangle(cornerRadius: Theme.corner).strokeBorder(.white.opacity(0.08)))
                .hoverLift()

            VStack(alignment: .leading, spacing: 2) {
                Text(item.kind == .episode ? (item.seriesName ?? item.name ?? "") : (item.name ?? ""))
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
                if let sub = subtitle {
                    Text(sub).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            .frame(width: width, alignment: .leading)
        }
        .contentShape(.rect)
    }

    private var isSquare: Bool { [.musicAlbum, .audio, .musicArtist, .playlist].contains(item.kind) }

    private var subtitle: String? {
        if item.kind == .musicAlbum || item.kind == .audio { return item.albumArtist ?? item.artists?.first ?? Fmt.year(item) }
        if item.kind == .episode { return [item.episodeLabel, item.name].compactMap { $0 }.joined(separator: " · ") }
        if item.kind == .season, let c = item.childCount { return "\(c) episodes" }
        return Fmt.year(item)
    }

    @ViewBuilder private var badge: some View {
        if item.userData?.played == true {
            Image(systemName: "checkmark")
                .font(.system(size: 10, weight: .bold))
                .padding(6)
                .background(Circle().fill(Theme.accent))
        } else if let n = item.userData?.unplayedItemCount, n > 0, item.kind == .series || item.kind == .season {
            Text("\(n)")
                .font(.system(size: 11, weight: .bold))
                .padding(.horizontal, 7).padding(.vertical, 3)
                .background(Capsule().fill(Theme.accent))
        }
    }
}

struct LandscapeCard: View {
    @Environment(AppModel.self) private var app
    let item: BaseItem
    var width: CGFloat = Theme.landscapeWidth

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ZStack(alignment: .bottomLeading) {
                RemoteImage(item.landscapeURL(app.client), symbol: item.placeholderSymbol)
                    .frame(width: width, height: width * 9 / 16)
                LinearGradient(colors: [.clear, .black.opacity(0.75)], startPoint: .center, endPoint: .bottom)
                VStack(alignment: .leading, spacing: 6) {
                    if let r = Fmt.remaining(item) {
                        Text(r).font(.system(size: 11, weight: .semibold)).foregroundStyle(.white.opacity(0.9))
                    }
                    if let p = item.progress { ProgressBar(value: p) }
                }
                .padding(10)
            }
            .frame(width: width, height: width * 9 / 16)
            .clipShape(.rect(cornerRadius: Theme.corner))
            .overlay(RoundedRectangle(cornerRadius: Theme.corner).strokeBorder(.white.opacity(0.08)))
            .overlay { PlayGlyphOnHover() }
            .hoverLift()

            VStack(alignment: .leading, spacing: 2) {
                Text(item.kind == .episode ? (item.seriesName ?? "") : (item.name ?? ""))
                    .font(.system(size: 13, weight: .semibold)).lineLimit(1)
                Text(item.kind == .episode ? [item.episodeLabel, item.name].compactMap { $0 }.joined(separator: " · ") : (Fmt.year(item) ?? " "))
                    .font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
            }
            .frame(width: width, alignment: .leading)
        }
        .contentShape(.rect)
    }
}

struct PlayGlyphOnHover: View {
    @State private var hovering = false
    var body: some View {
        Image(systemName: "play.fill")
            .font(.system(size: 20, weight: .bold))
            .foregroundStyle(.white)
            .frame(width: 48, height: 48)
            .glassEffect(.regular, in: .circle)
            .opacity(hovering ? 1 : 0)
            .scaleEffect(hovering ? 1 : 0.8)
            .animation(.spring(response: 0.25), value: hovering)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(.rect)
            #if !os(tvOS)
            .onHover { hovering = $0 }
            #endif
    }
}

struct PersonCard: View {
    @Environment(AppModel.self) private var app
    let person: BaseItemPerson

    var body: some View {
        VStack(spacing: 8) {
            RemoteImage(person.primaryImageTag.flatMap { app.client?.imageURL(person.id, .primary, tag: $0, maxWidth: 300) },
                        symbol: "person.fill")
                .frame(width: 96, height: 96)
                .clipShape(.circle)
                .overlay(Circle().strokeBorder(.white.opacity(0.1)))
                .hoverLift()
            VStack(spacing: 2) {
                Text(person.name ?? "").font(.system(size: 12, weight: .semibold)).lineLimit(1)
                Text(person.role?.isEmpty == false ? person.role! : (person.type ?? ""))
                    .font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
            }
            .frame(width: 110)
        }
        .contentShape(.rect)
    }
}

// MARK: - Shelf

struct Shelf<Content: View>: View {
    let title: String
    var subtitle: String?
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(.system(size: 20, weight: .bold))
                if let subtitle { Text(subtitle).font(.callout).foregroundStyle(.secondary) }
            }
            .padding(.horizontal, 40)
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 18) { content() }
                    .padding(.horizontal, 40)
                    .padding(.vertical, 12)
            }
            .scrollIndicators(.never)
            .scrollClipDisabled()
        }
    }
}

// MARK: - States

struct LoadingView: View {
    var body: some View {
        ProgressView().controlSize(.large).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct ErrorView: View {
    let message: String
    var retry: (() -> Void)?
    var body: some View {
        ContentUnavailableView {
            Label("Something went wrong", systemImage: "exclamationmark.triangle")
        } description: {
            Text(message)
        } actions: {
            if let retry { Button("Try Again", action: retry).buttonStyle(.glass) }
        }
    }
}

// MARK: - Pills

struct MetaPill: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.system(size: 11, weight: .semibold))
            .padding(.horizontal, 8).padding(.vertical, 3)
            .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(.white.opacity(0.4)))
    }
}

struct RatingLabel: View {
    let rating: Double
    var body: some View {
        Label(String(format: "%.1f", rating), systemImage: "star.fill")
            .labelStyle(.titleAndIcon)
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(.yellow)
    }
}
