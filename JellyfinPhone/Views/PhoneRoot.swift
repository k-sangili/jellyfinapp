import SwiftUI

struct PhoneRootView: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        Group {
            switch app.phase {
            case .launching: ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            case .connect: PhoneConnectView()
            case .login: PhoneLoginView()
            case .ready: PhoneMainView()
            }
        }
        .animation(.smooth, value: app.phase)
    }
}

// MARK: - Onboarding

struct PhoneConnectView: View {
    @Environment(AppModel.self) private var app
    @State private var address = ""
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    VStack(spacing: 12) {
                        Image("Logo").resizable().scaledToFit().frame(width: 96, height: 96)
                            .clipShape(.rect(cornerRadius: 22))
                        Text("Welcome to Lumijelly").font(.title2.bold())
                        Text("Enter your Jellyfin server's address, e.g. 192.168.1.5:8096 or a Tailscale name.")
                            .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity).listRowBackground(Color.clear)
                }
                Section {
                    TextField("Server address", text: $address)
                        .keyboardType(.URL).textContentType(.URL)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                        .onSubmit { Task { await connect() } }
                } footer: {
                    if let error { Text(error).foregroundStyle(.red) }
                }
                Section {
                    Button {
                        Task { await connect() }
                    } label: {
                        HStack { Spacer(); if busy { ProgressView() } else { Text("Connect").bold() }; Spacer() }
                    }
                    .disabled(address.isEmpty || busy)
                }
            }
        }
        .onAppear { if address.isEmpty, let base = app.client?.baseURL { address = base.absoluteString } }
    }

    private func connect() async {
        busy = true; error = nil
        defer { busy = false }
        do { try await app.connect(to: address) } catch { self.error = error.localizedDescription }
    }
}

struct PhoneLoginView: View {
    @Environment(AppModel.self) private var app
    @State private var users: [UserDto] = []
    @State private var username = ""
    @State private var password = ""
    @State private var busy = false
    @State private var error: String?
    @FocusState private var passwordFocused: Bool

    var body: some View {
        NavigationStack {
            Form {
                if !users.isEmpty {
                    Section("Who's watching?") {
                        ScrollView(.horizontal) {
                            HStack(spacing: 16) {
                                ForEach(users) { u in
                                    Button {
                                        username = u.name ?? ""
                                        passwordFocused = true
                                    } label: {
                                        VStack {
                                            RemoteImage(u.primaryImageTag == nil ? nil : app.client?.userImageURL(u.id, tag: u.primaryImageTag),
                                                        symbol: "person.fill")
                                                .frame(width: 64, height: 64).clipShape(.circle)
                                                .overlay(Circle().strokeBorder(username == u.name ? Theme.accent : .clear, lineWidth: 2))
                                            Text(u.name ?? "").font(.caption).lineLimit(1)
                                        }
                                        .frame(width: 72)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                        .scrollIndicators(.never)
                    }
                }
                Section {
                    TextField("Username", text: $username)
                        .textContentType(.username).textInputAutocapitalization(.never).autocorrectionDisabled()
                    SecureField("Password", text: $password)
                        .textContentType(.password).focused($passwordFocused)
                        .onSubmit { Task { await signIn() } }
                } footer: {
                    if let error { Text(error).foregroundStyle(.red) }
                }
                Section {
                    Button {
                        Task { await signIn() }
                    } label: {
                        HStack { Spacer(); if busy { ProgressView() } else { Text("Sign In").bold() }; Spacer() }
                    }
                    .disabled(username.isEmpty || busy)
                    Button("Change Server") { app.changeServer() }.foregroundStyle(.secondary)
                }
            }
            .navigationTitle(app.serverInfo?.serverName ?? "Sign In")
        }
        .task { users = await app.client?.publicUsers() ?? [] }
    }

    private func signIn() async {
        busy = true; error = nil
        defer { busy = false }
        do { try await app.signIn(username: username, password: password) } catch { self.error = error.localizedDescription }
    }
}

// MARK: - Main

enum PhoneRoute: Hashable {
    case item(BaseItem)
    case library(BaseItem)
    case person(BaseItemPerson)
}

extension View {
    func phoneDestinations() -> some View {
        navigationDestination(for: PhoneRoute.self) { route in
            switch route {
            case .item(let item): PhoneDetailView(seed: item)
            // Live TV has channels rather than items, so the poster grid would be empty.
            case .library(let lib) where lib.collectionType == "livetv": PhoneLiveTVView()
            case .library(let lib): PhoneLibraryView(library: lib)
            case .person(let p): PhonePersonView(person: p)
            }
        }
    }
}

struct PhoneMainView: View {
    @Environment(AppModel.self) private var app
    @State private var hasLiveTV = false
    /// Debug builds: JF_TAB=home|library|livetv|settings|search opens that tab on launch.
    @State private var tab: String = {
        #if DEBUG
        return ProcessInfo.processInfo.environment["JF_TAB"] ?? "home"
        #else
        return "home"
        #endif
    }()

    var body: some View {
        @Bindable var playback = app.playback
        TabView(selection: $tab) {
            Tab("Home", systemImage: "house.fill", value: "home") {
                NavigationStack { PhoneHomeView().phoneDestinations() }
            }
            Tab("Library", systemImage: "square.grid.2x2.fill", value: "library") {
                NavigationStack { PhoneLibrariesView().phoneDestinations() }
            }
            if hasLiveTV {
                Tab("Live TV", systemImage: "tv", value: "livetv") {
                    NavigationStack { PhoneLiveTVView() }
                }
            }
            Tab("Settings", systemImage: "gearshape.fill", value: "settings") {
                NavigationStack { PhoneSettingsView() }
            }
            Tab(value: "search", role: .search) {
                NavigationStack { PhoneSearchView().phoneDestinations() }
            }
        }
        .tabBarMinimizeBehavior(.onScrollDown)
        .tabViewBottomAccessory(isEnabled: app.playback.music.isActive) {
            MiniPlayer()
        }
        .sheet(isPresented: $playback.showNowPlaying) { PhoneNowPlayingView() }
        .fullScreenCover(isPresented: Binding(get: { app.playback.video.isActive }, set: { if !$0 { app.playback.video.stop() } })) {
            PhoneVideoPlayer()
        }
        // The music player has nowhere to show an error, so use the alert.
        .onChange(of: app.playback.music.error) { _, error in
            if let error { app.playback.lastError = "Couldn't play \(app.playback.music.current?.name ?? "this song"). \(error)" }
        }
        .alert("Playback", isPresented: Binding(get: { app.playback.lastError != nil }, set: { if !$0 { app.playback.lastError = nil } })) {
            Button("OK") { app.playback.lastError = nil }
        } message: { Text(app.playback.lastError ?? "") }
        .task(id: "\(app.client?.baseURL.absoluteString ?? "")|\(app.libraries.count)") {
            // A "livetv" library view is enough; otherwise ask the server (retrying while it's unreachable).
            if app.libraries.contains(where: { $0.collectionType == "livetv" }) { hasLiveTV = true; return }
            for attempt in 0..<3 {
                if let info = await app.client?.liveTvInfo() { hasLiveTV = info.enabled; return }
                if Task.isCancelled { return }
                try? await Task.sleep(for: .seconds(2 << attempt))
            }
        }
    }
}

// MARK: - Mini player

struct MiniPlayer: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        let music = app.playback.music
        HStack(spacing: 10) {
            if let item = music.current {
                RemoteImage(item.posterURL(app.client, width: 120), symbol: "music.note")
                    .frame(width: 32, height: 32).clipShape(.rect(cornerRadius: 6))
                VStack(alignment: .leading, spacing: 0) {
                    Text(item.name ?? "").font(.subheadline.weight(.semibold)).lineLimit(1)
                    Text(item.albumArtist ?? item.artists?.first ?? "").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
                Button { music.togglePlayPause() } label: {
                    Image(systemName: music.isPlaying ? "pause.fill" : "play.fill").font(.title3)
                }
                .accessibilityLabel(music.isPlaying ? "Pause" : "Play")
                Button { music.next() } label: { Image(systemName: "forward.fill") }.disabled(!music.hasNext)
                    .accessibilityLabel("Next Track")
            }
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 12)
        .contentShape(.rect)
        .onTapGesture { app.playback.showNowPlaying = true }
    }
}

// MARK: - Settings

struct PhoneSettingsView: View {
    @Environment(AppModel.self) private var app
    @State private var newAddress = ""
    @State private var adding = false
    @State private var addError: String?
    /// Debug builds: JF_GUIDE_SETUP=1 with JF_TAB=settings opens the guide source screen on launch.
    @State private var showGuideSource: Bool = {
        #if DEBUG
        return ProcessInfo.processInfo.environment["JF_GUIDE_SETUP"] != nil
        #else
        return false
        #endif
    }()
    @AppStorage("jf.remoteBitrate") private var remoteBitrate = 20_000_000

    var body: some View {
        Form {
            Section("Account") {
                HStack(spacing: 12) {
                    RemoteImage(app.userAvatarURL, symbol: "person.fill").frame(width: 44, height: 44).clipShape(.circle)
                    VStack(alignment: .leading) {
                        Text(app.user?.name ?? "").font(.headline)
                        Text(app.serverInfo?.serverName ?? app.client?.baseURL.host() ?? "").font(.caption).foregroundStyle(.secondary)
                    }
                }
                Button("Sign Out", role: .destructive) { app.signOut() }
                Button("Change Server") { app.changeServer() }
            }
            Section {
                ForEach(app.serverAddresses, id: \.self) { url in
                    HStack {
                        VStack(alignment: .leading) {
                            Text(url.absoluteString).font(.callout)
                            Text(JellyfinClient.isTailscale(url) ? "Tailscale" : JellyfinClient.isLAN(url) ? "Local network" : "Internet")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if url == app.client?.baseURL { Image(systemName: "checkmark.circle.fill").foregroundStyle(.green) }
                    }
                    .swipeActions {
                        if url != app.client?.baseURL && app.serverAddresses.count > 1 {
                            Button("Remove", role: .destructive) { app.removeServerAddress(url) }
                        }
                    }
                }
                HStack {
                    TextField("Add address (LAN, Tailscale…)", text: $newAddress)
                        .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                    Button {
                        Task {
                            adding = true; addError = nil
                            defer { adding = false }
                            do { try await app.addServerAddress(newAddress); newAddress = "" }
                            catch { addError = error.localizedDescription }
                        }
                    } label: { if adding { ProgressView() } else { Text("Add") } }
                        .disabled(newAddress.isEmpty || adding)
                }
            } header: { Text("Server Addresses") } footer: {
                Text(addError ?? "The fastest reachable address is used automatically. These are also sent to your Apple Watch.")
                    .foregroundStyle(addError == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(.red))
            }
            Section("Streaming away from home") {
                Picker("Max quality", selection: $remoteBitrate) {
                    Text("4 Mbps").tag(4_000_000)
                    Text("8 Mbps").tag(8_000_000)
                    Text("20 Mbps").tag(20_000_000)
                    Text("40 Mbps").tag(40_000_000)
                    Text("Original").tag(DeviceProfile.maxBitrate)
                }
            }
            Section("Live TV") {
                Button { showGuideSource = true } label: { LabeledContent("TV Guide Source") { Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary) } }
                    .foregroundStyle(.primary)
            }
            Section("Music") {
                NavigationLink("Equalizer") { PhoneEqualizerView() }
            }
            Section {
                Label("Signed in on Apple Watch automatically", systemImage: "applewatch")
                    .font(.footnote).foregroundStyle(.secondary)
            } footer: {
                Text("Open Lumijelly on your watch while this iPhone is nearby; it connects and signs in on its own.")
            }
            Section("About") {
                LabeledContent("Version", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")
                Link("Privacy Policy", destination: URL(string: "https://github.com/k-sangili/jellyfinapp/blob/main/PRIVACY.md")!)
                Link("Support", destination: URL(string: "https://github.com/k-sangili/jellyfinapp/issues")!)
            }
        }
        .navigationTitle("Settings")
        .navigationDestination(isPresented: $showGuideSource) { GuideSourceView() }
    }
}

struct PhoneEqualizerView: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        let eq = app.playback.equalizer
        Form {
            Toggle("Equalizer", isOn: Binding(get: { eq.enabled }, set: { eq.enabled = $0 }))
            Section("Preset") {
                ForEach(EQPreset.all) { p in
                    Button {
                        eq.select(p)
                    } label: {
                        HStack {
                            Text(p.name).foregroundStyle(.primary)
                            Spacer()
                            if eq.enabled && eq.presetId == p.id { Image(systemName: "checkmark").foregroundStyle(.tint) }
                        }
                    }
                }
            }
            Section {
            } footer: { Text("Applies to music that plays directly; tracks the server transcodes play unequalized.") }
        }
        .navigationTitle("Equalizer")
    }
}
