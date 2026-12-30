import SwiftUI

struct WatchRootView: View {
    @Environment(WatchModel.self) private var model

    var body: some View {
        switch model.phase {
        case .launching: ProgressView()
        case .connect: ConnectView()
        case .login: LoginView()
        case .ready:
            #if DEBUG
            if ProcessInfo.processInfo.environment["JF_NOWPLAYING"] != nil { NavigationStack { PlayerScreen() } } else { HomeView() }
            #else
            HomeView()
            #endif
        }
    }
}

struct ConnectView: View {
    @Environment(WatchModel.self) private var model
    @State private var address = ""
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 10) {
                    Image(systemName: "server.rack").font(.title2).foregroundStyle(.tint)
                    Text("Enter your Jellyfin server address").font(.footnote).multilineTextAlignment(.center)
                    TextField("192.168.1.5:8096", text: $address)
                        .textContentType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    if let error { Text(error).font(.caption2).foregroundStyle(.red).multilineTextAlignment(.center) }
                    Button {
                        Task { await connect() }
                    } label: {
                        if busy { ProgressView() } else { Text("Connect") }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(address.isEmpty || busy)
                }
            }
            .navigationTitle("Lumijelly")
        }
        .onAppear { if address.isEmpty, let base = model.client?.baseURL { address = base.absoluteString } }
    }

    private func connect() async {
        busy = true; error = nil
        defer { busy = false }
        do { try await model.connect(to: address) } catch { self.error = error.localizedDescription }
    }
}

/// Quick Connect is the default: typing a password on a watch is painful, so the watch
/// shows a code you approve from the Jellyfin web/Mac/phone app (Settings ▸ Quick Connect).
struct LoginView: View {
    @Environment(WatchModel.self) private var model
    @State private var code: String?
    @State private var qcAvailable: Bool?
    @State private var error: String?
    @State private var usePassword = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 10) {
                    Text(model.serverInfo?.serverName ?? model.client?.baseURL.host() ?? "Server")
                        .font(.headline)
                    if usePassword || qcAvailable == false {
                        PasswordForm()
                    } else if let code {
                        Text("Quick Connect code").font(.caption2).foregroundStyle(.secondary)
                        Text(code).font(.system(.title, design: .monospaced).weight(.bold)).foregroundStyle(.tint)
                        Text(model.phoneAssisted ? "Approving on your iPhone…"
                             : "On another signed-in device, open your profile ▸ Quick Connect and enter this code.")
                            .font(.caption2).multilineTextAlignment(.center).foregroundStyle(.secondary)
                        ProgressView().padding(.top, 2)
                    } else if qcAvailable == nil {
                        ProgressView()
                    }
                    if let error { Text(error).font(.caption2).foregroundStyle(.red).multilineTextAlignment(.center) }
                    if !usePassword && qcAvailable != false {
                        Button("Use Password") { usePassword = true }.font(.footnote)
                    }
                    Button("Change Server") { model.changeServer() }.font(.footnote).foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Sign In")
        }
        .task(id: "\(usePassword)\(model.phoneAssisted)") {
            guard !usePassword else { return }
            await runQuickConnect()
        }
    }

    private func runQuickConnect() async {
        guard let client = model.client else { return }
        qcAvailable = await client.quickConnectEnabled()
        guard qcAvailable == true else { return }
        do {
            let start = try await client.quickConnectInitiate()
            code = start.code
            if model.phoneAssisted { WatchBridge.shared.requestApproval(code: start.code) }
            // Codes expire after a few minutes server-side; poll every 3s until approved or cancelled.
            while !Task.isCancelled {
                try await Task.sleep(for: .seconds(3))
                let state = try await client.quickConnectState(secret: start.secret)
                if state.authenticated == true {
                    try await model.signIn(quickConnectSecret: start.secret)
                    return
                }
            }
        } catch is CancellationError {
        } catch {
            self.error = "Quick Connect expired. Go back and try again, or use a password."
            code = nil
            usePassword = true
        }
    }
}

private struct PasswordForm: View {
    @Environment(WatchModel.self) private var model
    @State private var username = ""
    @State private var password = ""
    @State private var users: [UserDto] = []
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        VStack(spacing: 8) {
            if !users.isEmpty && username.isEmpty {
                ForEach(users) { u in
                    Button(u.name ?? "User") { username = u.name ?? "" }
                }
            }
            TextField("Username", text: $username)
                .textContentType(.username).textInputAutocapitalization(.never).autocorrectionDisabled()
            SecureField("Password", text: $password).textContentType(.password)
            if let error { Text(error).font(.caption2).foregroundStyle(.red) }
            Button {
                Task {
                    busy = true; error = nil
                    defer { busy = false }
                    do { try await model.signIn(username: username, password: password) }
                    catch { self.error = error.localizedDescription }
                }
            } label: { if busy { ProgressView() } else { Text("Sign In") } }
                .buttonStyle(.borderedProminent)
                .disabled(username.isEmpty || busy)
        }
        .task { users = await model.client?.publicUsers() ?? [] }
    }
}
