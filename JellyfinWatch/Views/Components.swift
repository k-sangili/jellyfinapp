import SwiftUI

struct Artwork: View {
    let url: URL?
    var size: CGFloat = 36
    var corner: CGFloat = 6
    var placeholder = "music.note"
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: corner).fill(.white.opacity(0.12))
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                Image(systemName: placeholder).foregroundStyle(.secondary).font(.system(size: size * 0.4))
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: corner))
        .task(id: url) {
            guard let url else { image = nil; return }
            if let c = WatchImageLoader.shared.cached(url) { image = c; return }
            image = await WatchImageLoader.shared.image(for: url)
        }
    }
}

/// A row for an album, artist, playlist or track.
struct ItemRow: View {
    @Environment(WatchPlayer.self) private var player
    let item: BaseItem
    var showArt = true

    var body: some View {
        HStack(spacing: 8) {
            if showArt {
                Artwork(url: player.artworkURL(for: item, width: 120), size: 34,
                        corner: item.kind == .musicArtist ? 17 : 6,
                        placeholder: item.kind == .musicArtist ? "person.fill" : item.kind == .playlist ? "music.note.list" : "music.note")
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(item.name ?? "Untitled").font(.footnote).lineLimit(2)
                    .foregroundStyle(player.current?.id == item.id ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
                if let sub = subtitle { Text(sub).font(.caption2).foregroundStyle(.secondary).lineLimit(1) }
            }
        }
    }

    private var subtitle: String? {
        switch item.kind {
        case .musicAlbum: return [item.albumArtist, item.productionYear.map(String.init)].compactMap { $0 }.joined(separator: " · ")
        case .audio: return item.albumArtist ?? item.artists?.first
        case .playlist: return item.childCount.map { "\($0) items" }
        default: return nil
        }
    }
}

/// Where a tapped item leads.
@ViewBuilder
func destination(for item: BaseItem) -> some View {
    switch item.kind {
    case .musicArtist: ArtistView(artist: item)
    default: TracksView(container: item)
    }
}

/// Mini "now playing" row shown at the top of lists.
struct NowPlayingRow: View {
    @Environment(WatchPlayer.self) private var player

    var body: some View {
        if let item = player.current {
            NavigationLink { PlayerScreen() } label: {
                HStack(spacing: 8) {
                    Artwork(url: player.artworkURL(for: item, width: 120), size: 34)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(item.name ?? "").font(.footnote).lineLimit(1)
                        Text(player.isPlaying ? "Now Playing" : "Paused").font(.caption2).foregroundStyle(.tint)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: player.isPlaying ? "waveform" : "pause.fill").foregroundStyle(.tint)
                        .symbolEffect(.variableColor.iterative, isActive: player.isPlaying)
                }
            }
        }
    }
}

struct ErrorRetry: View {
    let message: String
    let retry: () -> Void
    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: "exclamationmark.triangle").foregroundStyle(.yellow)
            Text(message).font(.caption2).multilineTextAlignment(.center)
            Button("Retry", action: retry)
        }
    }
}
