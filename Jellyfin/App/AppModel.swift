import SwiftUI
import Network
#if !os(macOS)
import AVFoundation
#endif

/// Global session state shared by every window.
@MainActor
@Observable
final class AppModel {
    enum Phase { case launching, connect, login, ready }

    var phase: Phase = .launching
    var client: JellyfinClient?
    var serverInfo: PublicSystemInfo?
    var user: UserDto?
    var libraries: [BaseItem] = []

    /// Bumped whenever playback state changes so views can refresh.
    var refreshToken = 0

    let playback = PlaybackCenter()

    private struct Saved: Codable {
        var server: URL
        var userId: String
        var user: UserDto
        var serverName: String?
        var serverId: String?
        var addresses: [URL]?
    }

    /// Every known address of the signed-in server (e.g. LAN IP and Tailscale name).
    private(set) var serverAddresses: [URL] = []
    private var pathMonitor: NWPathMonitor?
    private var lastPathSignature = ""
    private var failoverTask: Task<Void, Never>?
    private let savedKey = "jf.session"

    nonisolated(unsafe) private static var termSource: DispatchSourceSignal?

    init() {
        playback.attach(self)
        #if os(macOS)
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [playback] _ in
            MainActor.assumeIsolated {
                playback.video.stopForTermination()
                playback.music.stopForTermination()
            }
        }
        // Treat SIGTERM like Quit so open streams (and tuners) are released.
        signal(SIGTERM, SIG_IGN)
        let term = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        term.setEventHandler { NSApplication.shared.terminate(nil) }
        term.resume()
        AppModel.termSource = term
        #else
        // Background audio, lock-screen controls and AirPlay.
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default, policy: .longFormAudio)
        // Swiping the app away: free any open stream / tuner before the process dies.
        NotificationCenter.default.addObserver(forName: UIApplication.willTerminateNotification, object: nil, queue: .main) { [playback] _ in
            MainActor.assumeIsolated {
                playback.video.stopForTermination()
                playback.music.stopForTermination()
            }
        }
        #endif
        Task { await restore() }
    }

    private func restore() async {
        #if DEBUG
        // Dev hook: JF_SERVER / JF_USER / JF_PASS sign in for this launch only (nothing is saved).
        let env = ProcessInfo.processInfo.environment
        if let server = env["JF_SERVER"], let user = env["JF_USER"] {
            do {
                try await connect(to: server)
                try await signIn(username: user, password: env["JF_PASS"] ?? "", persist: false)
                if let id = env["JF_AUTOPLAY"] { playback.play(PlayRequest(itemId: id, startTicks: env["JF_START"].flatMap(Int64.init).map { $0 * 10_000_000 })) }
                if env["JF_MUTE"] != nil { playback.music.volume = 0 }
                if let id = env["JF_SHUFFLE"] { playback.shuffleLibrary(id); playback.showNowPlaying = env["JF_NOWPLAYING"] != nil }
                return
            } catch { print("JF dev login failed:", error) }
        }
        #endif
        guard let data = UserDefaults.standard.data(forKey: savedKey),
              let saved = try? JSONDecoder().decode(Saved.self, from: data),
              let token = Keychain.get(saved.userId) else {
            if let last = UserDefaults.standard.url(forKey: "jf.lastServer") {
                client = JellyfinClient(baseURL: last)
            }
            phase = .connect
            return
        }
        serverAddresses = Self.dedupe([saved.server] + (saved.addresses ?? []))
        var c = JellyfinClient(baseURL: saved.server, token: token, userId: saved.userId)
        if serverAddresses.count > 1, let best = await fastestAddress(serverId: saved.serverId) {
            c = c.rebased(to: best)
        }
        client = c
        startNetworkMonitor()
        user = saved.user
        serverInfo = PublicSystemInfo(serverName: saved.serverName)
        do {
            libraries = try await c.userViews()
            phase = .ready
        } catch JellyfinError.unauthorized {
            phase = .login
        } catch {
            // Offline or server unreachable — still show the shell; views will surface errors and can retry.
            phase = .ready
        }
    }

    func connect(to input: String) async throws {
        guard let url = JellyfinClient.normalize(input) else { throw JellyfinError.invalidURL }
        // Try as entered, then fall back to https / default port variants.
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
                let info = try await c.publicInfo()
                client = c
                serverInfo = info
                UserDefaults.standard.set(candidate, forKey: "jf.lastServer")
                phase = .login
                return
            } catch { lastError = error }
        }
        throw lastError
    }

    func signIn(username: String, password: String, persist: Bool = true) async throws {
        guard let client else { phase = .connect; return }
        let result = try await client.authenticate(username: username, password: password)
        await completeSignIn(result, client: client, persist: persist)
    }

    /// Finishes a Quick Connect sign-in once the code was approved on another device.
    func signIn(quickConnectSecret secret: String) async throws {
        guard let client else { phase = .connect; return }
        let result = try await client.authenticate(quickConnectSecret: secret)
        await completeSignIn(result, client: client, persist: true)
    }

    private func completeSignIn(_ result: AuthenticationResult, client: JellyfinClient, persist: Bool) async {
        user = result.user
        if persist {
            Keychain.set(result.accessToken, for: result.user.id)
            // Keep addresses learned earlier for this same server.
            let previous = loadSaved()
            let keep = previous?.serverId != nil && previous?.serverId == serverInfo?.id ? (previous?.addresses ?? []) + [previous!.server] : []
            serverAddresses = Self.dedupe([client.baseURL] + keep)
            let saved = Saved(server: client.baseURL, userId: result.user.id, user: result.user, serverName: serverInfo?.serverName,
                              serverId: serverInfo?.id, addresses: serverAddresses)
            UserDefaults.standard.set(try? JSONEncoder().encode(saved), forKey: savedKey)
            startNetworkMonitor()
        }
        libraries = (try? await client.userViews()) ?? []
        withAnimation(.smooth) { phase = .ready }
    }

    func signOut() {
        playback.video.stop()
        playback.music.stop()
        let old = client
        Task { await old?.logout() }
        if let id = user?.id { Keychain.set(nil, for: id) }
        UserDefaults.standard.removeObject(forKey: savedKey)
        user = nil
        libraries = []
        if let base = old?.baseURL { client = JellyfinClient(baseURL: base) }
        withAnimation(.smooth) { phase = .login }
    }

    func changeServer() {
        signOutSilently()
        withAnimation(.smooth) { phase = .connect }
    }

    private func signOutSilently() {
        if user != nil { signOut() }
    }

    // MARK: Server addresses (LAN / Tailscale failover)

    private func loadSaved() -> Saved? {
        UserDefaults.standard.data(forKey: savedKey).flatMap { try? JSONDecoder().decode(Saved.self, from: $0) }
    }

    private func persistAddresses() {
        guard var saved = loadSaved() else { return }
        saved.addresses = serverAddresses
        if let base = client?.baseURL { saved.server = base }
        UserDefaults.standard.set(try? JSONEncoder().encode(saved), forKey: savedKey)
    }

    private static func dedupe(_ urls: [URL]) -> [URL] {
        var seen = Set<String>()
        return urls.filter { seen.insert($0.absoluteString.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "/"))).inserted }
    }

    /// Probes all known addresses at once and returns the first that answers as this server.
    private func fastestAddress(serverId: String?) async -> URL? {
        let candidates = serverAddresses
        return await withTaskGroup(of: URL?.self) { group in
            for url in candidates {
                group.addTask {
                    guard let info = await JellyfinClient.probe(url) else { return nil }
                    if let serverId, let id = info.id, id != serverId { return nil }
                    return url
                }
            }
            for await result in group {
                if let result { group.cancelAll(); return result }
            }
            return nil
        }
    }

    /// Adds another address for the current server after checking it reaches the same server.
    func addServerAddress(_ input: String) async throws {
        guard let url = JellyfinClient.normalize(input) else { throw JellyfinError.invalidURL }
        var candidates = [url]
        if url.port == nil, url.scheme == "http" {
            var c = URLComponents(url: url, resolvingAgainstBaseURL: false)!
            c.port = 8096; candidates.append(c.url!)
            c.port = nil; c.scheme = "https"; candidates.append(c.url!)
        }
        let currentId: String? = if let base = client?.baseURL { await JellyfinClient.probe(base)?.id } else { nil }
        let expected = loadSaved()?.serverId ?? serverInfo?.id ?? currentId
        for candidate in candidates {
            guard let info = await JellyfinClient.probe(candidate, timeout: 6) else { continue }
            if let expected, let id = info.id, id != expected {
                throw JellyfinError.http(0, "That address reaches a different Jellyfin server (\(info.serverName ?? "unknown")).")
            }
            serverAddresses = Self.dedupe(serverAddresses + [candidate])
            if var saved = loadSaved(), saved.serverId == nil {
                saved.serverId = info.id
                UserDefaults.standard.set(try? JSONEncoder().encode(saved), forKey: savedKey)
            }
            persistAddresses()
            return
        }
        throw JellyfinError.http(0, JellyfinClient.isTailscale(url)
            ? "Couldn't reach that Tailscale address. Make sure Tailscale is connected on this Mac."
            : "Couldn't reach a Jellyfin server at that address.")
    }

    func removeServerAddress(_ url: URL) {
        guard serverAddresses.count > 1, url != client?.baseURL else { return }
        serverAddresses.removeAll { $0 == url }
        persistAddresses()
    }

    /// Switches to whichever address answers first (used after network changes).
    func reselectAddress() async {
        guard let client, serverAddresses.count > 1 else { return }
        if await JellyfinClient.probe(client.baseURL, timeout: 2) != nil { return }   // current one still fine
        guard let best = await fastestAddress(serverId: loadSaved()?.serverId), best != client.baseURL else { return }
        self.client = client.rebased(to: best)
        persistAddresses()
        refreshToken += 1
        await reloadLibraries()
    }

    private func startNetworkMonitor() {
        guard pathMonitor == nil else { return }
        let m = NWPathMonitor()
        m.pathUpdateHandler = { [weak self] path in
            let sig = "\(path.status)|" + path.availableInterfaces.map(\.name).joined(separator: ",")
            Task { @MainActor in
                guard let self, sig != self.lastPathSignature else { return }
                let first = self.lastPathSignature.isEmpty
                self.lastPathSignature = sig
                guard !first, path.status == .satisfied else { return }
                self.failoverTask?.cancel()
                self.failoverTask = Task {
                    try? await Task.sleep(for: .seconds(2))   // let VPN/Wi-Fi settle
                    if Task.isCancelled { return }
                    await self.reselectAddress()
                }
            }
        }
        m.start(queue: .main)
        pathMonitor = m
    }

    func reloadLibraries() async {
        guard let client else { return }
        if let views = try? await client.userViews() { libraries = views }
    }

    var userAvatarURL: URL? {
        guard let user, let client else { return nil }
        return user.primaryImageTag == nil ? nil : client.userImageURL(user.id, tag: user.primaryImageTag)
    }
}
