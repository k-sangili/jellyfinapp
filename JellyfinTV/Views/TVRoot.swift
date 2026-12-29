import SwiftUI

struct TVRootView: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            switch app.phase {
            case .launching: ProgressView()
            case .connect: TVConnectView()
            case .login: TVLoginView()
            case .ready: TVMainView()
            }
        }
        .animation(.smooth, value: app.phase)
    }
}

// MARK: - Onboarding

struct TVConnectView: View {
    @Environment(AppModel.self) private var app
    @State private var address = ""
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        VStack(spacing: 36) {
            Image("Logo").resizable().scaledToFit().frame(width: 200, height: 200).clipShape(.rect(cornerRadius: 44))
            Text("Connect to Jellyfin").font(.title2.bold())
            Text("Enter your server's address, for example 192.168.1.5:8096.\nYou can type it with your iPhone's keyboard.")
                .foregroundStyle(.secondary).multilineTextAlignment(.center)
            TextField("Server address", text: $address)
                .keyboardType(.URL).textContentType(.URL)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
                .onSubmit { Task { await connect() } }
                .frame(width: 800)
            Button { Task { await connect() } } label: {
                if busy { ProgressView() } else { Text("Connect").frame(minWidth: 240) }
            }
            .disabled(address.isEmpty || busy)
            if let error { Text(error).foregroundStyle(.red) }
        }
        .onAppear { if address.isEmpty, let base = app.client?.baseURL { address = base.absoluteString } }
    }

    private func connect() async {
        guard !busy, !address.isEmpty else { return }
        busy = true; error = nil
        defer { busy = false }
        do { try await app.connect(to: address) } catch { self.error = error.localizedDescription }
    }
}

struct TVLoginView: View {
    @Environment(AppModel.self) private var app
    @State private var users: [UserDto] = []
    @State private var username = ""
    @State private var password = ""
    @State private var busy = false
    @State private var error: String?
    @State private var code: String?
    @FocusState private var passwordFocused: Bool

    var body: some View {
        VStack(spacing: 50) {
            Text("Sign in to \(app.serverInfo?.serverName ?? "Jellyfin")").font(.title2.bold())
            HStack(alignment: .top, spacing: 100) {
                if let code { quickConnect(code) }
                form
            }
            if let error { Text(error).foregroundStyle(.red) }
        }
        .task { users = await app.client?.publicUsers() ?? [] }
        .task { await runQuickConnect() }
    }

    private func quickConnect(_ code: String) -> some View {
        VStack(spacing: 24) {
            Text("Quick Connect").font(.headline)
            Text(code).font(.system(size: 96, weight: .bold, design: .rounded)).monospacedDigit().tracking(8)
            Text("On a device that's already signed in, open your Jellyfin user menu, choose Quick Connect and enter this code.")
                .foregroundStyle(.secondary).multilineTextAlignment(.center)
        }
        .frame(width: 640)
        .padding(40)
        .background(RoundedRectangle(cornerRadius: 30).fill(Theme.card))
    }

    private var form: some View {
        VStack(spacing: 26) {
            if !users.isEmpty {
                ScrollView(.horizontal) {
                    HStack(spacing: 30) {
                        ForEach(users) { u in
                            Button {
                                username = u.name ?? ""
                                if u.hasPassword == false { Task { await signIn() } } else { passwordFocused = true }
                            } label: {
                                VStack(spacing: 10) {
                                    RemoteImage(u.primaryImageTag == nil ? nil : app.client?.userImageURL(u.id, tag: u.primaryImageTag), symbol: "person.fill")
                                        .frame(width: 110, height: 110).clipShape(.circle)
                                    Text(u.name ?? "").font(.system(size: 23)).lineLimit(1)
                                }
                                .padding(16)
                            }
                            .buttonStyle(.card)
                        }
                    }
                    .padding(24)
                }
                .scrollIndicators(.never).scrollClipDisabled()
                .focusSection()
            }
            TextField("Username", text: $username)
                .textContentType(.username).textInputAutocapitalization(.never).autocorrectionDisabled()
            SecureField("Password", text: $password)
                .textContentType(.password).focused($passwordFocused)
                .onSubmit { Task { await signIn() } }
            // Stacked, so moving down from the password always reaches Sign In first.
            Button { Task { await signIn() } } label: { if busy { ProgressView() } else { Text("Sign In").frame(minWidth: 260) } }
                .disabled(username.isEmpty || busy)
            Button("Change Server") { app.changeServer() }
        }
        .frame(width: 720)
    }

    private func signIn() async {
        guard !busy, !username.isEmpty else { return }
        busy = true; error = nil
        defer { busy = false }
        do { try await app.signIn(username: username, password: password) } catch { self.error = error.localizedDescription }
    }

    /// Shows a code and waits for approval; codes expire on the server, so ask for a new one when that happens.
    private func runQuickConnect() async {
        guard let client = app.client, await client.quickConnectEnabled() else { return }
        while !Task.isCancelled {
            guard let request = try? await client.quickConnectInitiate() else {
                code = nil
                try? await Task.sleep(for: .seconds(10))
                continue
            }
            code = request.code
            var misses = 0
            while !Task.isCancelled, misses < 3 {
                try? await Task.sleep(for: .seconds(3))
                guard let state = try? await client.quickConnectState(secret: request.secret) else { misses += 1; continue }
                misses = 0
                guard state.authenticated == true else { continue }
                do { try await app.signIn(quickConnectSecret: request.secret); return }
                catch { self.error = error.localizedDescription; break }
            }
        }
    }
}

// MARK: - Main

struct TVMainView: View {
    @Environment(AppModel.self) private var app
    @State private var hasLiveTV = false
    @State private var homePath: [TVRoute] = []
    /// Debug builds: JF_TAB=home|library|livetv|settings|search opens that tab on launch.
    @State private var tab: String = {
        #if DEBUG
        return ProcessInfo.processInfo.environment["JF_TAB"] ?? "home"
        #else
        return "home"
        #endif
    }()

    var body: some View {
        TabView(selection: $tab) {
            Tab("Home", systemImage: "house.fill", value: "home") {
                NavigationStack(path: $homePath) { TVHomeView().tvDestinations() }
            }
            Tab("Library", systemImage: "square.grid.2x2.fill", value: "library") {
                NavigationStack { TVLibrariesView().tvDestinations() }
            }
            if hasLiveTV {
                Tab("Live TV", systemImage: "tv", value: "livetv") { TVLiveView() }
            }
            if app.playback.music.isActive {
                Tab("Now Playing", systemImage: "music.note", value: "nowplaying") { TVNowPlayingView() }
            }
            Tab("Settings", systemImage: "gearshape.fill", value: "settings") {
                TVSettingsView()
            }
            Tab(value: "search", role: .search) {
                NavigationStack { TVSearchView().tvDestinations() }
            }
        }
        // Also covers the tab bar, so Play/Pause controls the music wherever the focus is.
        .onPlayPauseCommand { app.playback.remotePlayPause() }
        .fullScreenCover(isPresented: Binding(get: { app.playback.video.isActive }, set: { if !$0 { app.playback.video.stop() } })) {
            TVVideoPlayer().environment(app)
        }
        .alert("Playback", isPresented: Binding(get: { app.playback.lastError != nil }, set: { if !$0 { app.playback.lastError = nil } })) {
            Button("OK") { app.playback.lastError = nil }
        } message: { Text(app.playback.lastError ?? "") }
        .onChange(of: app.playback.music.isActive) { _, active in
            if active { tab = "nowplaying" } else if tab == "nowplaying" { tab = "home" }
        }
        #if DEBUG
        .task {
            // JF_ITEM=<itemId>: open that item's page on launch.
            if let id = ProcessInfo.processInfo.environment["JF_ITEM"], let item = try? await app.client?.item(id) { homePath = [.item(item)] }
        }
        #endif
        .task(id: "\(app.client?.baseURL.absoluteString ?? "")|\(app.libraries.count)") {
            if app.libraries.contains(where: { $0.collectionType == "livetv" }) { hasLiveTV = true; return }
            for attempt in 0..<3 {
                if let info = await app.client?.liveTvInfo() { hasLiveTV = info.enabled; return }
                if Task.isCancelled { return }
                try? await Task.sleep(for: .seconds(2 << attempt))
            }
        }
    }
}

// MARK: - Settings

struct TVSettingsView: View {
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

    private static let qualities: [(name: String, bitrate: Int)] = [
        ("4 Mbps", 4_000_000), ("8 Mbps", 8_000_000), ("20 Mbps", 20_000_000), ("40 Mbps", 40_000_000), ("Original", DeviceProfile.maxBitrate),
    ]

    var body: some View {
        let eq = app.playback.equalizer
        Form {
            Section("Account") {
                LabeledContent("User", value: app.user?.name ?? "")
                LabeledContent("Server", value: app.serverInfo?.serverName ?? app.client?.baseURL.host() ?? "")
                Button("Change Server") { app.changeServer() }
                Button("Sign Out", role: .destructive) { app.signOut() }
            }
            Section {
                ForEach(app.serverAddresses, id: \.self) { url in
                    let inUse = url == app.client?.baseURL
                    Button {} label: {
                        LabeledContent(url.absoluteString) {
                            Text(inUse ? "In use" : JellyfinClient.isTailscale(url) ? "Tailscale" : JellyfinClient.isLAN(url) ? "Local network" : "Internet")
                        }
                    }
                    .contextMenu {
                        if !inUse { Button("Remove", role: .destructive) { app.removeServerAddress(url) } }
                    }
                }
                TextField("Add another address", text: $newAddress)
                    .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                Button(adding ? "Checking…" : "Add Address") { Task { await add() } }
                    .disabled(newAddress.isEmpty || adding)
            } header: { Text("Server Addresses") } footer: {
                Text(addError ?? "The fastest reachable address is used automatically. Hold the select button on an address to remove it.")
                    .foregroundStyle(addError == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(.red))
            }
            Section("Streaming away from home") {
                // A Menu, not a plain Picker: that pushes a page which stays blank on tvOS 27.
                Menu {
                    Picker("Max quality", selection: $remoteBitrate) {
                        ForEach(Self.qualities, id: \.bitrate) { Text($0.name).tag($0.bitrate) }
                    }
                } label: {
                    LabeledContent("Max quality", value: Self.qualities.first { $0.bitrate == remoteBitrate }?.name ?? "Custom")
                }
            }
            Section("Live TV") {
                Button("TV Guide Source") { showGuideSource = true }
            }
            Section {
                Toggle("Equalizer", isOn: Binding(get: { eq.enabled }, set: { eq.enabled = $0 }))
                Menu {
                    Picker("Preset", selection: Binding(get: { eq.presetId }, set: { id in
                        if let p = EQPreset.all.first(where: { $0.id == id }) { eq.select(p) }
                    })) {
                        ForEach(EQPreset.all) { Text($0.name).tag($0.id) }
                    }
                } label: {
                    LabeledContent("Preset", value: eq.preset?.name ?? "Custom")
                }
            } header: { Text("Music") } footer: { Text("Applies to music that plays directly; tracks the server transcodes play unequalized.") }
        }
        .frame(maxWidth: 1200)
        .fullScreenCover(isPresented: $showGuideSource) { GuideSourceSheet().environment(app) }
    }

    private func add() async {
        adding = true; addError = nil
        defer { adding = false }
        do { try await app.addServerAddress(newAddress); newAddress = "" } catch { addError = error.localizedDescription }
    }
}
