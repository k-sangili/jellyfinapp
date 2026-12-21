import SwiftUI

/// Slowly drifting colour field used behind onboarding screens.
struct AuroraBackground: View {
    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30)) { ctx in
            let t = ctx.date.timeIntervalSinceReferenceDate / 8
            Canvas { gc, size in
                let blobs: [(Color, Double, Double)] = [
                    (Color(red: 0.55, green: 0.25, blue: 0.95), 0.0, 0.9),
                    (Color(red: 0.15, green: 0.5, blue: 1.0), 2.1, 0.75),
                    (Color(red: 0.9, green: 0.3, blue: 0.6), 4.2, 0.6),
                ]
                for (color, phase, scale) in blobs {
                    let x = size.width * (0.5 + 0.32 * cos(t + phase))
                    let y = size.height * (0.5 + 0.28 * sin(t * 1.3 + phase))
                    let r = max(size.width, size.height) * 0.42 * scale
                    gc.fill(Path(ellipseIn: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)),
                            with: .radialGradient(Gradient(colors: [color.opacity(0.55), color.opacity(0)]),
                                                  center: CGPoint(x: x, y: y), startRadius: 0, endRadius: r))
                }
            }
        }
        .background(Theme.background)
        .ignoresSafeArea()
    }
}

struct BrandMark: View {
    var size: CGFloat = 64
    var body: some View {
        // The app icon artwork has ~10% transparent margin on each side; scale up to compensate.
        Image(nsImage: NSApp.applicationIconImage)
            .resizable()
            .interpolation(.high)
            .frame(width: size * 1.25, height: size * 1.25)
            .frame(width: size, height: size)
            .shadow(color: Color(red: 0.6, green: 0.35, blue: 1).opacity(0.55), radius: 28, y: 6)
    }
}

// MARK: - Connect

struct ConnectView: View {
    @Environment(AppModel.self) private var app
    @State private var address = ""
    @State private var busy = false
    @State private var error: String?
    @State private var localNetworkBlocked = false
    @FocusState private var focused: Bool

    var body: some View {
        ZStack {
            AuroraBackground()
            VStack(spacing: 28) {
                BrandMark(size: 76)
                VStack(spacing: 8) {
                    Text("Welcome to Jellyfin").font(.system(size: 34, weight: .bold))
                    Text("Connect to your media server to get started.")
                        .font(.title3).foregroundStyle(.secondary)
                }
                VStack(spacing: 14) {
                    TextField("Server address", text: $address, prompt: Text("192.168.1.10:8096 or https://media.example.com"))
                        .textFieldStyle(.plain)
                        .font(.system(size: 15))
                        .padding(14)
                        .background(RoundedRectangle(cornerRadius: 12).fill(.black.opacity(0.25)))
                        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.white.opacity(focused ? 0.35 : 0.1)))
                        .focused($focused)
                        .onSubmit(connect)

                    if let error {
                        Label(error, systemImage: "exclamationmark.circle.fill")
                            .font(.callout).foregroundStyle(.red.opacity(0.9))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .transition(.opacity.combined(with: .move(edge: .top)))
                        if localNetworkBlocked {
                            Button("Open Local Network Settings") {
                                NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_LocalNetwork")!)
                            }
                            .buttonStyle(.glass)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }

                    Button(action: connect) {
                        ZStack {
                            Text("Connect").opacity(busy ? 0 : 1)
                            if busy { ProgressView().controlSize(.small) }
                        }
                        .font(.system(size: 15, weight: .semibold))
                        .frame(maxWidth: .infinity).padding(.vertical, 6)
                    }
                    .buttonStyle(.glassProminent)
                    .controlSize(.large)
                    .disabled(address.trimmingCharacters(in: .whitespaces).isEmpty || busy)
                    .keyboardShortcut(.defaultAction)
                }
                .padding(28)
                .frame(width: 440)
                .glassEffect(.regular, in: .rect(cornerRadius: 24))
            }
            .padding(40)
        }
        .onAppear {
            if address.isEmpty, let base = app.client?.baseURL { address = base.absoluteString }
            focused = true
        }
    }

    private func connect() {
        guard !busy else { return }
        busy = true
        withAnimation { error = nil; localNetworkBlocked = false }
        Task {
            do { try await app.connect(to: address) }
            catch { withAnimation { self.error = friendly(error) } }
            busy = false
        }
    }

    private var isLocalAddress: Bool {
        guard let host = JellyfinClient.normalize(address)?.host?.lowercased() else { return false }
        if host.hasSuffix(".local") || host == "localhost" || !host.contains(".") { return true }
        let o = host.split(separator: ".").compactMap { Int($0) }
        guard o.count == 4 else { return false }
        return o[0] == 10 || o[0] == 127 || (o[0] == 192 && o[1] == 168) || (o[0] == 172 && (16...31).contains(o[1])) || (o[0] == 169 && o[1] == 254)
    }

    private func friendly(_ error: Error) -> String {
        if let e = error as? URLError {
            switch e.code {
            case .notConnectedToInternet where isLocalAddress:
                localNetworkBlocked = true
                return "macOS is blocking access to your local network. Allow Jellyfin under Privacy & Security → Local Network, then try again."
            case .cannotFindHost, .cannotConnectToHost, .timedOut, .networkConnectionLost:
                if let url = JellyfinClient.normalize(address), JellyfinClient.isTailscale(url) {
                    return "Couldn't reach that Tailscale address. Make sure Tailscale is connected on this Mac and the server is online."
                }
                return "Couldn't reach a server at that address."
            case .secureConnectionFailed, .serverCertificateUntrusted:
                return "Secure connection failed. Check the server's certificate."
            default: break
            }
        }
        if case JellyfinError.decoding = error { return "That address doesn't look like a Jellyfin server." }
        return error.localizedDescription
    }
}

// MARK: - Login

struct LoginView: View {
    @Environment(AppModel.self) private var app
    @State private var users: [UserDto] = []
    @State private var username = ""
    @State private var password = ""
    @State private var busy = false
    @State private var error: String?
    @State private var manual = false
    @FocusState private var field: Field?
    enum Field { case user, password }

    var body: some View {
        ZStack {
            AuroraBackground()
            VStack(spacing: 28) {
                VStack(spacing: 8) {
                    Text(app.serverInfo?.serverName ?? "Sign In").font(.system(size: 34, weight: .bold))
                    Text(subtitle).font(.title3).foregroundStyle(.secondary)
                }

                if !users.isEmpty && !manual && username.isEmpty {
                    userPicker
                } else {
                    form
                }

                Button("Change Server") { app.changeServer() }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
            }
            .padding(40)
        }
        .task {
            guard let client = app.client else { return }
            users = await client.publicUsers()
            if users.isEmpty { field = .user }
        }
    }

    private var subtitle: String {
        if !username.isEmpty || manual || users.isEmpty { return "Sign in to continue" }
        return "Who's watching?"
    }

    private var userPicker: some View {
        VStack(spacing: 24) {
            HStack(spacing: 28) {
                ForEach(users) { user in
                    Button {
                        withAnimation(.smooth) { username = user.name ?? "" }
                        field = .password
                    } label: {
                        VStack(spacing: 12) {
                            RemoteImage(user.primaryImageTag == nil ? nil : app.client?.userImageURL(user.id, tag: user.primaryImageTag)) {
                                ZStack {
                                    Theme.accentGradient
                                    Text(String(user.name?.prefix(1) ?? "?").uppercased())
                                        .font(.system(size: 40, weight: .bold)).foregroundStyle(.white)
                                }
                            }
                            .frame(width: 110, height: 110)
                            .clipShape(.rect(cornerRadius: 26))
                            .hoverLift()
                            Text(user.name ?? "").font(.headline)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
            Button("Sign in manually") { withAnimation(.smooth) { manual = true }; field = .user }
                .buttonStyle(.glass)
        }
    }

    private var form: some View {
        VStack(spacing: 14) {
            TextField("Username", text: $username)
                .textFieldStyle(.plain).font(.system(size: 15)).padding(14)
                .background(RoundedRectangle(cornerRadius: 12).fill(.black.opacity(0.25)))
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.white.opacity(field == .user ? 0.35 : 0.1)))
                .focused($field, equals: .user)
                .onSubmit { field = .password }
            SecureField("Password", text: $password)
                .textFieldStyle(.plain).font(.system(size: 15)).padding(14)
                .background(RoundedRectangle(cornerRadius: 12).fill(.black.opacity(0.25)))
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.white.opacity(field == .password ? 0.35 : 0.1)))
                .focused($field, equals: .password)
                .onSubmit(signIn)

            if let error {
                Label(error, systemImage: "exclamationmark.circle.fill")
                    .font(.callout).foregroundStyle(.red.opacity(0.9))
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            Button(action: signIn) {
                ZStack {
                    Text("Sign In").opacity(busy ? 0 : 1)
                    if busy { ProgressView().controlSize(.small) }
                }
                .font(.system(size: 15, weight: .semibold))
                .frame(maxWidth: .infinity).padding(.vertical, 6)
            }
            .buttonStyle(.glassProminent)
            .controlSize(.large)
            .disabled(username.isEmpty || busy)
            .keyboardShortcut(.defaultAction)

            if !users.isEmpty {
                Button("Back to users") {
                    withAnimation(.smooth) { username = ""; password = ""; manual = false; error = nil }
                }
                .buttonStyle(.plain).foregroundStyle(.secondary).font(.callout)
            }
        }
        .padding(28)
        .frame(width: 400)
        .glassEffect(.regular, in: .rect(cornerRadius: 24))
    }

    private func signIn() {
        guard !busy, !username.isEmpty else { return }
        busy = true
        error = nil
        Task {
            do { try await app.signIn(username: username, password: password) }
            catch {
                if case JellyfinError.unauthorized = error { self.error = "Incorrect username or password." }
                else { self.error = error.localizedDescription }
            }
            busy = false
        }
    }
}
