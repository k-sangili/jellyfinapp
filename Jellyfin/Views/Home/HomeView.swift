import SwiftUI

struct HomeView: View {
    @Environment(AppModel.self) private var app
    @State private var model = HomeModel()

    var body: some View {
        Group {
            if !model.loaded {
                LoadingView()
            } else if let error = model.error {
                ErrorView(message: error) { Task { await model.load(app: app) } }
            } else {
                content
            }
        }
        .task(id: app.refreshToken) { await model.load(app: app) }
        .navigationTitle("Home")
        .toolbar {
            ToolbarItem {
                Button("Refresh", systemImage: "arrow.clockwise") { Task { await model.load(app: app) } }
            }
        }
    }

    private var content: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 36) {
                if !model.featured.isEmpty {
                    HeroCarousel(items: model.featured)
                } else {
                    Spacer().frame(height: 20)
                }

                if !model.resume.isEmpty {
                    Shelf(title: "Continue Watching") {
                        ForEach(model.resume) { item in PlayableLandscape(item: item) }
                    }
                }
                if !model.nextUp.isEmpty {
                    Shelf(title: "Next Up") {
                        ForEach(model.nextUp) { item in PlayableLandscape(item: item) }
                    }
                }
                ForEach(model.latest, id: \.library.id) { entry in
                    Shelf(title: "Recently Added", subtitle: entry.library.name) {
                        ForEach(entry.items) { item in
                            NavigationLink(value: Route.item(item)) { PosterCard(item: item) }
                                .buttonStyle(.plain)
                                .itemContextMenu(item)
                        }
                    }
                }
            }
            .padding(.bottom, 40)
        }
        .scrollIndicators(.hidden)
        .ignoresSafeArea(edges: .top)
    }
}

/// A landscape card that starts playback on click, with navigation in its context menu.
// MARK: - Hero

struct HeroCarousel: View {
    @Environment(AppModel.self) private var app
    let items: [BaseItem]
    @State private var index = 0
    @State private var hovering = false

    private var item: BaseItem { items[min(index, items.count - 1)] }

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            ZStack {
                ForEach(Array(items.enumerated()), id: \.element.id) { i, it in
                    if i == index {
                        RemoteImage(it.backdropURL(app.client), symbol: it.placeholderSymbol)
                            .transition(.opacity)
                    }
                }
            }
            .frame(height: 560)
            .frame(maxWidth: .infinity)
            .clipped()
            .overlay {
                LinearGradient(stops: [.init(color: .clear, location: 0.35), .init(color: Theme.background, location: 1)],
                               startPoint: .top, endPoint: .bottom)
            }
            .overlay {
                LinearGradient(stops: [.init(color: Theme.background.opacity(0.85), location: 0), .init(color: .clear, location: 0.6)],
                               startPoint: .leading, endPoint: .trailing)
            }

            VStack(alignment: .leading, spacing: 16) {
                if let logo = item.logoURL(app.client) {
                    RemoteImage(logo, contentMode: .fit) {
                        Text(item.name ?? "").font(.system(size: 46, weight: .heavy))
                    }
                    .frame(maxWidth: 420, maxHeight: 130, alignment: .bottomLeading)
                    .shadow(color: .black.opacity(0.5), radius: 12)
                } else {
                    Text(item.name ?? "")
                        .font(.system(size: 46, weight: .heavy))
                        .shadow(color: .black.opacity(0.5), radius: 12)
                }

                HStack(spacing: 10) {
                    if let y = Fmt.year(item) { Text(y) }
                    if let r = item.officialRating { MetaPill(text: r) }
                    if let rt = Fmt.runtime(item.runtime) { Text(rt) }
                    if let c = item.communityRating { RatingLabel(rating: c) }
                    if let g = item.genres?.prefix(3), !g.isEmpty { Text(g.joined(separator: " · ")) }
                }
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.white.opacity(0.85))

                if let overview = item.overview {
                    Text(overview)
                        .font(.system(size: 14))
                        .foregroundStyle(.white.opacity(0.8))
                        .lineLimit(3)
                        .frame(maxWidth: 560, alignment: .leading)
                }

                HStack(spacing: 12) {
                    PlayButton(item: item)
                    NavigationLink(value: Route.item(item)) {
                        Label("More Info", systemImage: "info.circle")
                            .font(.system(size: 14, weight: .semibold))
                            .padding(.horizontal, 6).padding(.vertical, 4)
                    }
                    .buttonStyle(.glass)
                    .controlSize(.large)
                }
                .padding(.top, 4)
            }
            .padding(.horizontal, 40)
            .padding(.bottom, 24)
            .id(item.id)
            .transition(.opacity.combined(with: .offset(y: 10)))

            HStack(spacing: 6) {
                ForEach(items.indices, id: \.self) { i in
                    Capsule()
                        .fill(i == index ? .white : .white.opacity(0.3))
                        .frame(width: i == index ? 22 : 7, height: 7)
                        .onTapGesture { withAnimation(.smooth) { index = i } }
                }
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
            .padding(.horizontal, 40)
            .padding(.bottom, 30)
        }
        .onHover { hovering = $0 }
        .task(id: index) {
            try? await Task.sleep(for: .seconds(9))
            guard !Task.isCancelled, !hovering else { return }
            withAnimation(.smooth(duration: 0.8)) { index = (index + 1) % items.count }
        }
    }
}
