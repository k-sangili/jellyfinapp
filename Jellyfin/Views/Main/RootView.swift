import SwiftUI

enum Route: Hashable {
    case item(BaseItem)
    case person(id: String, name: String)
}

enum SidebarItem: Hashable {
    case home, search, favorites
    case library(String)
}

struct RootView: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            switch app.phase {
            case .launching: LoadingView()
            case .connect: ConnectView().transition(.opacity.combined(with: .scale(scale: 0.98)))
            case .login: LoginView().transition(.opacity.combined(with: .scale(scale: 0.98)))
            case .ready: MainView().transition(.opacity)
            }
            if app.phase == .ready && app.playback.showNowPlaying && app.playback.music.isActive {
                NowPlayingView()
                    .ignoresSafeArea()
                    .transition(.move(edge: .bottom))
                    .zIndex(1)
            }
            if app.phase == .ready && app.playback.video.isActive {
                VideoPlayerOverlay()
                    .ignoresSafeArea()
                    .transition(.opacity.combined(with: .scale(scale: 1.02)))
                    .zIndex(2)
            }
        }
        .animation(.smooth(duration: 0.35), value: app.phase)
    }
}

struct MainView: View {
    @Environment(AppModel.self) private var app
    @State private var selection: SidebarItem? = .home
    @State private var path: [Route] = []

    var body: some View {
        NavigationSplitView {
            Sidebar(selection: $selection)
                .navigationSplitViewColumnWidth(min: 200, ideal: 230, max: 300)
        } detail: {
            NavigationStack(path: $path) {
                detailRoot
                    .navigationDestination(for: Route.self) { route in
                        switch route {
                        case .item(let item): ItemDetailView(item: item)
                        case .person(let id, let name): PersonView(personId: id, name: name)
                        }
                    }
            }
            .background(Theme.background)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if !app.playback.showNowPlaying { MiniPlayer() }
            }
        }
        .onChange(of: selection) { path = [] }
        #if DEBUG
        // Dev hook: JF_LIVETV=1 opens Live TV on launch (JF_LIVETV=play also tunes the first channel).
        .task(id: app.libraries.count) {
            if ProcessInfo.processInfo.environment["JF_LIVETV"] != nil,
               let lib = app.libraries.first(where: { $0.collectionType == "livetv" }) {
                selection = .library(lib.id)
            }
        }
        #endif
        .toolbar(app.playback.video.isActive ? .hidden : .automatic, for: .windowToolbar)
        .animation(.smooth(duration: 0.35), value: app.playback.video.isActive)
        .animation(.smooth(duration: 0.35), value: app.playback.music.isActive)
        .onChange(of: app.playback.music.isActive) { _, active in if !active { app.playback.showNowPlaying = false } }
        .alert("Playback Error", isPresented: Binding(get: { app.playback.lastError != nil }, set: { if !$0 { app.playback.lastError = nil } })) {
            Button("OK") {}
        } message: {
            Text(app.playback.lastError ?? "")
        }
    }

    @ViewBuilder private var detailRoot: some View {
        switch selection ?? .home {
        case .home: HomeView()
        case .search: SearchView()
        case .favorites: LibraryView(library: nil, mode: .favorites).id("favorites")
        case .library(let id):
            if let lib = app.libraries.first(where: { $0.id == id }) {
                if lib.collectionType == "livetv" {
                    LiveTVView().id(id)
                } else {
                    LibraryView(library: lib, mode: .library).id(id)
                }
            }
        }
    }
}

struct Sidebar: View {
    @Environment(AppModel.self) private var app
    @Binding var selection: SidebarItem?
    @State private var showAddresses = false
    @State private var showGuideSource = false

    var body: some View {
        List(selection: $selection) {
            Section {
                Label("Home", systemImage: "house").tag(SidebarItem.home)
                Label("Search", systemImage: "magnifyingglass").tag(SidebarItem.search)
                Label("Favorites", systemImage: "heart").tag(SidebarItem.favorites)
            }
            Section("Libraries") {
                ForEach(app.libraries) { lib in
                    Label(lib.name ?? "Library", systemImage: symbol(for: lib.collectionType))
                        .tag(SidebarItem.library(lib.id))
                }
            }
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .bottom) { userFooter }
        .sheet(isPresented: $showAddresses) { ServerAddressesView() }
        .sheet(isPresented: $showGuideSource) { GuideSourceSheet() }
        .task { if app.libraries.isEmpty { await app.reloadLibraries() } }
    }

    private var userFooter: some View {
        Menu {
            if let name = app.serverInfo?.serverName { Text("Server: \(name)") }
            Divider()
            Button("Sign Out", systemImage: "rectangle.portrait.and.arrow.right") { app.signOut() }
            Button("Server Addresses…", systemImage: "point.3.connected.trianglepath.dotted") { showAddresses = true }
            if app.libraries.contains(where: { $0.collectionType == "livetv" }) {
                Button("TV Guide Source…", systemImage: "calendar") { showGuideSource = true }
            }
            Button("Change Server…", systemImage: "server.rack") { app.changeServer() }
        } label: {
            HStack(spacing: 10) {
                RemoteImage(app.userAvatarURL) {
                    ZStack {
                        Theme.accentGradient
                        Text(String(app.user?.name?.prefix(1) ?? "?").uppercased())
                            .font(.system(size: 14, weight: .bold)).foregroundStyle(.white)
                    }
                }
                .frame(width: 30, height: 30)
                .clipShape(.circle)
                VStack(alignment: .leading, spacing: 1) {
                    Text(app.user?.name ?? "").font(.system(size: 12, weight: .semibold))
                    Text(app.serverInfo?.serverName ?? "Jellyfin").font(.system(size: 10)).foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 9)).foregroundStyle(.secondary)
            }
            .padding(10)
            .contentShape(.rect)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .glassEffect(.regular, in: .rect(cornerRadius: 14))
        .padding(10)
    }

    private func symbol(for type: String?) -> String {
        switch type {
        case "movies": return "film"
        case "tvshows": return "tv"
        case "music": return "music.note"
        case "boxsets": return "square.stack"
        case "homevideos", "photos": return "photo.on.rectangle"
        case "musicvideos": return "music.note.tv"
        case "livetv": return "dot.radiowaves.left.and.right"
        case "books": return "book"
        case "playlists": return "music.note.list"
        default: return "folder"
        }
    }
}
