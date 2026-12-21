import SwiftUI

/// Session state for the watch: server, signed-in user and the music player.
@MainActor
@Observable
final class WatchModel {
    enum Phase { case launching, connect, login, ready }

    var phase: Phase = .launching
    var client: JellyfinClient?
    var serverInfo: PublicSystemInfo?
    var user: UserDto?
    var libraries: [BaseItem] = []
    let player = WatchPlayer()

    private struct Saved: Codable {
        var server: URL
        var userId: String
        var user: UserDto
        var serverName: String?
        var addresses: [URL]?
    }
    private let savedKey = "jf.session"

    var musicLibraries: [BaseItem] { libraries.filter { $0.collectionType == "music" } }
    var playlistsLibrary: BaseItem? { libraries.first { $0.collectionType == "playlists" } }

    /// True while signing in with help from the iPhone (it approves the Quick Connect code).
    var phoneAssisted = false

    init() {
        player.model = self
        WatchBridge.shared.attach(self)
        Task { await restore() }
    }

    /// Fastest of several addresses (LAN, Tailscale, internet) that answers as the expected server.
    private static func fastest(_ urls: [URL], serverId: String? = nil) async -> (URL, PublicSystemInfo)? {
        await withTaskGroup(of: (URL, PublicSystemInfo)?.self) { group in
            for url in urls {
                group.addTask {
                    guard let info = await JellyfinClient.probe(url, timeout: 5) else { return nil }
                    if let serverId, let id = info.id, id != serverId { return nil }
                    return (url, info)
                }
            }
            for await r in group { if let r { group.cancelAll(); return r } }
            return nil
        }
    }

    /// Applies the iPhone's sign-in: connects to its server and starts phone-approved Quick Connect.
    func adopt(_ setup: WatchSetup) async {
        guard setup.signedIn, !setup.addresses.isEmpty else { return }
        if phase == .ready, user != nil {
            // Already signed in: just learn any new addresses for this server.
            if var saved = loadSaved() {
                saved.addresses = Array(Set((saved.addresses ?? []) + setup.addresses)).sorted { $0.absoluteString < $1.absoluteString }
                save(saved)
            }
            return
        }
        guard phase != .launching else { return }   // restore() will pick it up
        guard let (url, info) = await Self.fastest(setup.addresses) else { return }
        client = JellyfinClient(baseURL: url)
        serverInfo = info
        UserDefaults.standard.set(url, forKey: "jf.lastServer")
        UserDefaults.standard.set(try? JSONEncoder().encode(setup.addresses), forKey: "jf.phoneAddresses")
        phoneAssisted = true
        phase = .login
    }

    private func loadSaved() -> Saved? {
        UserDefaults.standard.data(forKey: savedKey).flatMap { try? JSONDecoder().decode(Saved.self, from: $0) }
    }

    private func save(_ saved: Saved) {
        UserDefaults.standard.set(try? JSONEncoder().encode(saved), forKey: savedKey)
    }

    private func restore() async {
        #if DEBUG
        // Dev hook (simulator: SIMCTL_CHILD_JF_SERVER=... xcrun simctl launch ...).
        // Signs in for this launch; JF_SHUFFLE=1 starts shuffling the first music library.
        let env = ProcessInfo.processInfo.environment
        if let server = env["JF_SERVER"], let name = env["JF_USER"] {
            do {
                try await connect(to: server)
                guard let client else { return }
                let r = try await client.authenticate(username: name, password: env["JF_PASS"] ?? "")
                user = r.user
                libraries = try await client.userViews()
                phase = .ready
                if env["JF_SHUFFLE"] != nil, let lib = musicLibraries.first {
                    player.play(queue: try await client.shuffledTracks(libraryId: lib.id, limit: 50))
                }
                return
            } catch { print("JF dev login failed:", error) }
        }
        #endif
        guard let data = UserDefaults.standard.data(forKey: savedKey),
              let saved = try? JSONDecoder().decode(Saved.self, from: data),
              let token = Keychain.get(saved.userId) else {
            if let last = UserDefaults.standard.url(forKey: "jf.lastServer") { client = JellyfinClient(baseURL: last) }
            phase = .connect
            if let setup = WatchBridge.shared.setup { await adopt(setup) }
            return
        }
        var base = saved.server
        let all = [saved.server] + (saved.addresses ?? []).filter { $0 != saved.server }
        if all.count > 1, let (best, _) = await Self.fastest(all) { base = best }
        let c = JellyfinClient(baseURL: base, token: token, userId: saved.userId)
        client = c
        user = saved.user
        serverInfo = PublicSystemInfo(serverName: saved.serverName)
        do {
            libraries = try await c.userViews()
            phase = .ready
        } catch JellyfinError.unauthorized {
            phase = .login
        } catch {
            phase = .ready   // offline: show the shell, lists surface errors and can retry
        }
    }

    /// Tries the address as typed, then :8096, then https.
    func connect(to input: String) async throws {
        guard let url = JellyfinClient.normalize(input) else { throw JellyfinError.invalidURL }
        var candidates = [url]
        if url.port == nil, url.scheme == "http" {
            var c = URLComponents(url: url, resolvingAgainstBaseURL: false)!
            c.port = 8096; candidates.append(c.url!)
            c.port = nil; c.scheme = "https"; candidates.append(c.url!)
        }
        var lastError: Error = JellyfinError.invalidURL
        for candidate in candidates {
            let c = JellyfinClient(baseURL: candidate)
            do {
                serverInfo = try await c.publicInfo()
                client = c
                UserDefaults.standard.set(candidate, forKey: "jf.lastServer")
                phase = .login
                return
            } catch { lastError = error }
        }
        throw lastError
    }

    func signIn(username: String, password: String) async throws {
        guard let client else { phase = .connect; return }
        finish(try await client.authenticate(username: username, password: password))
    }

    func signIn(quickConnectSecret secret: String) async throws {
        guard let client else { phase = .connect; return }
        finish(try await client.authenticate(quickConnectSecret: secret))
    }

    private func finish(_ result: AuthenticationResult) {
        guard let client else { return }
        user = result.user
        Keychain.set(result.accessToken, for: result.user.id)
        let phoneAddrs = UserDefaults.standard.data(forKey: "jf.phoneAddresses").flatMap { try? JSONDecoder().decode([URL].self, from: $0) } ?? []
        save(Saved(server: client.baseURL, userId: result.user.id, user: result.user, serverName: serverInfo?.serverName,
                   addresses: phoneAddrs.isEmpty ? nil : phoneAddrs))
        phoneAssisted = false
        Task {
            libraries = (try? await client.userViews()) ?? []
            withAnimation { phase = .ready }
        }
    }

    func reloadLibraries() async {
        guard let client else { return }
        if let views = try? await client.userViews() { libraries = views }
    }

    func signOut() {
        player.stop()
        let old = client
        Task { await old?.logout() }
        if let id = user?.id { Keychain.set(nil, for: id) }
        UserDefaults.standard.removeObject(forKey: savedKey)
        user = nil
        libraries = []
        if let base = old?.baseURL { client = JellyfinClient(baseURL: base) }
        phase = .login
    }

    func changeServer() {
        if user != nil { signOut() }
        phase = .connect
    }
}
