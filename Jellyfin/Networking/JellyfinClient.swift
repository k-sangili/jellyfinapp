import Foundation
#if os(watchOS)
import WatchKit
#endif

enum JellyfinError: LocalizedError {
    case invalidURL
    case http(Int, String?)
    case unauthorized
    case decoding(Error)

    var errorDescription: String? {
        switch self {
        case .invalidURL: return "That doesn't look like a valid server address."
        case .unauthorized: return "Your session has expired. Please sign in again."
        case let .http(code, msg): return msg ?? "The server responded with an error (\(code))."
        case let .decoding(err): return "Unexpected response from server. \(err.localizedDescription)"
        }
    }
}

/// Thin, stateless-ish client for the Jellyfin REST API (10.9+ routes).
final class JellyfinClient: @unchecked Sendable {
    let baseURL: URL
    private(set) var token: String?
    private(set) var userId: String?

    #if os(watchOS)
    static let clientName = "Lumijelly for Apple Watch"
    static let deviceName = WKInterfaceDevice.current().name
    #elseif os(iOS)
    static let clientName = "Lumijelly for iPhone"
    static let deviceName = "iPhone"   // iOS no longer exposes the user-assigned device name
    #elseif os(tvOS)
    static let clientName = "Jellyfin for Apple TV"
    static let deviceName = "Apple TV"
    #else
    static let clientName = "Jellyfin for Mac"
    static let deviceName = Host.current().localizedName ?? "Mac"
    #endif
    static let clientVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
    static let deviceId: String = {
        let key = "jf.deviceId"
        if let id = UserDefaults.standard.string(forKey: key) { return id }
        let id = UUID().uuidString
        UserDefaults.standard.set(id, forKey: key)
        return id
    }()

    /// Quick reachability check: returns the server's public info, or nil within `timeout`.
    static func probe(_ base: URL, timeout: TimeInterval = 3) async -> PublicSystemInfo? {
        var req = URLRequest(url: base.appending(path: "System/Info/Public"), timeoutInterval: timeout)
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.cachePolicy = .reloadIgnoringLocalCacheData
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              (resp as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return try? decoder.decode(PublicSystemInfo.self, from: data)
    }

    /// The same session pointed at a different address of the same server.
    func rebased(to url: URL) -> JellyfinClient { JellyfinClient(baseURL: url, token: token, userId: userId) }

    /// Is this address on the local network (vs. Tailscale or the internet)?
    var isLAN: Bool { Self.isLAN(baseURL) }

    static func isLAN(_ url: URL) -> Bool {
        guard let host = url.host?.lowercased() else { return false }
        if host.hasSuffix(".local") || host == "localhost" || !host.contains(".") && !host.contains(":") { return true }
        let o = host.split(separator: ".").compactMap { Int($0) }
        guard o.count == 4 else { return false }
        return o[0] == 10 || o[0] == 127 || (o[0] == 192 && o[1] == 168) || (o[0] == 172 && (16...31).contains(o[1])) || (o[0] == 169 && o[1] == 254)
    }

    /// Tailscale addresses: 100.64.0.0/10 and MagicDNS names.
    static func isTailscale(_ url: URL) -> Bool {
        guard let host = url.host?.lowercased() else { return false }
        if host.hasSuffix(".ts.net") { return true }
        let o = host.split(separator: ".").compactMap { Int($0) }
        return o.count == 4 && o[0] == 100 && (64...127).contains(o[1])
    }

    /// Max streaming bitrate for this address: full quality on the LAN, the user's
    /// remote cap (default 20 Mbps) over Tailscale or the internet.
    var streamingBitrate: Int {
        if isLAN { return DeviceProfile.maxBitrate }
        let cap = UserDefaults.standard.integer(forKey: "jf.remoteBitrate")
        return cap > 0 ? cap : 20_000_000
    }

    private let session: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 30
        config.requestCachePolicy = .useProtocolCachePolicy
        return URLSession(configuration: config)
    }()

    static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.keyDecodingStrategy = .custom { keys in
            let raw = keys.last!.stringValue
            return AnyKey(raw.prefix(1).lowercased() + raw.dropFirst())
        }
        return d
    }()

    static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.keyEncodingStrategy = .custom { keys in
            let raw = keys.last!.stringValue
            return AnyKey(raw.prefix(1).uppercased() + raw.dropFirst())
        }
        return e
    }()

    init(baseURL: URL, token: String? = nil, userId: String? = nil) {
        self.baseURL = baseURL
        self.token = token
        self.userId = userId
    }

    /// Normalises user input like "192.168.1.5:8096" into a URL.
    static func normalize(_ input: String) -> URL? {
        var s = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return nil }
        if !s.contains("://") { s = "http://" + s }
        while s.hasSuffix("/") { s.removeLast() }
        if s.lowercased().hasSuffix("/web") { s.removeLast(4) }
        guard let url = URL(string: s), url.host != nil else { return nil }
        return url
    }

    var authorizationHeader: String {
        var parts = [
            "Client=\"\(Self.clientName)\"",
            "Device=\"\(Self.deviceName.replacingOccurrences(of: "\"", with: ""))\"",
            "DeviceId=\"\(Self.deviceId)\"",
            "Version=\"\(Self.clientVersion)\"",
        ]
        if let token { parts.append("Token=\"\(token)\"") }
        return "MediaBrowser " + parts.joined(separator: ", ")
    }

    // MARK: Core request

    func url(_ path: String, query: [String: String?] = [:]) -> URL {
        var comps = URLComponents(url: baseURL.appendingPathComponent(path), resolvingAgainstBaseURL: false)!
        let items = query.compactMap { k, v in v.map { URLQueryItem(name: k, value: $0) } }
        if !items.isEmpty { comps.queryItems = items.sorted { $0.name < $1.name } }
        return comps.url!
    }

    private func request(_ method: String, _ path: String, query: [String: String?] = [:], body: Data? = nil,
                         timeout: TimeInterval? = nil) async throws -> Data {
        var req = URLRequest(url: url(path, query: query))
        if let timeout { req.timeoutInterval = timeout }
        req.httpMethod = method
        req.setValue(authorizationHeader, forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        if let body {
            req.httpBody = body
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let (data, response) = try await session.data(for: req)
        guard let http = response as? HTTPURLResponse else { return data }
        switch http.statusCode {
        case 200..<300: return data
        case 401: throw JellyfinError.unauthorized
        default:
            let msg = String(data: data, encoding: .utf8).flatMap { $0.isEmpty || $0.count > 200 ? nil : $0 }
            throw JellyfinError.http(http.statusCode, msg)
        }
    }

    private func get<T: Decodable>(_ path: String, query: [String: String?] = [:], timeout: TimeInterval? = nil) async throws -> T {
        let data = try await request("GET", path, query: query, timeout: timeout)
        do { return try Self.decoder.decode(T.self, from: data) }
        catch { throw JellyfinError.decoding(error) }
    }

    private func send<B: Encodable, T: Decodable>(_ method: String, _ path: String, query: [String: String?] = [:], body: B) async throws -> T {
        let data = try await request(method, path, query: query, body: try Self.encoder.encode(body))
        do { return try Self.decoder.decode(T.self, from: data) }
        catch { throw JellyfinError.decoding(error) }
    }

    private func fire(_ method: String, _ path: String, query: [String: String?] = [:], body: (any Encodable)? = nil) async throws {
        let data = try body.map { try Self.encoder.encode($0) }
        _ = try await request(method, path, query: query, body: data)
    }

    // MARK: Server & auth

    func publicInfo() async throws -> PublicSystemInfo {
        try await get("System/Info/Public")
    }

    func publicUsers() async -> [UserDto] {
        (try? await get("Users/Public")) ?? []
    }

    func authenticate(username: String, password: String) async throws -> AuthenticationResult {
        struct Body: Encodable { let username: String; let pw: String }
        let result: AuthenticationResult = try await send("POST", "Users/AuthenticateByName", body: Body(username: username, pw: password))
        token = result.accessToken
        userId = result.user.id
        return result
    }

    func logout() async {
        try? await fire("POST", "Sessions/Logout")
    }

    // MARK: Library

    static let itemFields = "Overview,Genres,People,Studios,Taglines,PrimaryImageAspectRatio,ChildCount,MediaStreams,OriginalTitle"
    private var uid: String? { userId }

    func userViews() async throws -> [BaseItem] {
        let r: QueryResult<BaseItem> = try await get("UserViews", query: ["userId": uid])
        return r.items
    }

    func resumeItems(limit: Int = 20) async throws -> [BaseItem] {
        let r: QueryResult<BaseItem> = try await get("UserItems/Resume", query: [
            "userId": uid, "limit": "\(limit)", "mediaTypes": "Video",
            "fields": "Overview,PrimaryImageAspectRatio", "enableImageTypes": "Primary,Backdrop,Thumb,Logo",
        ])
        return r.items
    }

    func nextUp(limit: Int = 20) async throws -> [BaseItem] {
        let r: QueryResult<BaseItem> = try await get("Shows/NextUp", query: [
            "userId": uid, "limit": "\(limit)", "fields": "Overview,PrimaryImageAspectRatio",
            "enableResumable": "false", "enableImageTypes": "Primary,Backdrop,Thumb,Logo",
        ])
        return r.items
    }

    func nextUp(seriesId: String) async throws -> BaseItem? {
        let r: QueryResult<BaseItem> = try await get("Shows/NextUp", query: [
            "userId": uid, "seriesId": seriesId, "limit": "1", "enableResumable": "true",
        ])
        return r.items.first
    }

    func latest(parentId: String, limit: Int = 24) async throws -> [BaseItem] {
        try await get("Items/Latest", query: [
            "userId": uid, "parentId": parentId, "limit": "\(limit)",
            "fields": "Overview,PrimaryImageAspectRatio", "groupItems": "true",
        ])
    }

    /// Items for the home hero carousel.
    func featured(limit: Int = 8) async throws -> [BaseItem] {
        let r: QueryResult<BaseItem> = try await get("Items", query: [
            "userId": uid, "recursive": "true", "includeItemTypes": "Movie,Series",
            "sortBy": "Random", "limit": "\(limit)", "hasOverview": "true",
            "imageTypes": "Backdrop", "fields": "Overview,Genres,Taglines",
            "enableImageTypes": "Primary,Backdrop,Logo",
        ])
        return r.items
    }

    func items(parentId: String?, includeTypes: String?, sortBy: String, ascending: Bool,
               filters: String? = nil, genre: String? = nil, personId: String? = nil,
               start: Int = 0, limit: Int = 100, recursive: Bool = true) async throws -> QueryResult<BaseItem> {
        try await get("Items", query: [
            "userId": uid, "parentId": parentId, "includeItemTypes": includeTypes,
            "recursive": recursive ? "true" : "false",
            "sortBy": sortBy, "sortOrder": ascending ? "Ascending" : "Descending",
            "filters": filters, "genres": genre, "personIds": personId,
            "startIndex": "\(start)", "limit": "\(limit)",
            "fields": "PrimaryImageAspectRatio,ChildCount", "enableTotalRecordCount": "true",
            "enableImageTypes": "Primary,Backdrop,Thumb",
        ])
    }

    func shuffledTracks(libraryId: String, limit: Int = 200) async throws -> [BaseItem] {
        let r: QueryResult<BaseItem> = try await get("Items", query: [
            "userId": uid, "parentId": libraryId, "recursive": "true", "includeItemTypes": "Audio",
            "sortBy": "Random", "limit": "\(limit)", "enableImageTypes": "Primary",
        ])
        return r.items
    }

    /// Tracks inside an album, playlist or folder, in album order.
    func tracks(parentId: String) async throws -> [BaseItem] {
        let r: QueryResult<BaseItem> = try await get("Items", query: [
            "userId": uid, "parentId": parentId, "recursive": "true", "includeItemTypes": "Audio",
            "sortBy": "ParentIndexNumber,IndexNumber,SortName", "limit": "1000", "enableImageTypes": "Primary",
        ])
        return r.items
    }

    /// Album artists in a music library.
    func albumArtists(parentId: String?, start: Int = 0, limit: Int = 100) async throws -> QueryResult<BaseItem> {
        try await get("Artists/AlbumArtists", query: [
            "userId": uid, "parentId": parentId, "sortBy": "SortName", "sortOrder": "Ascending",
            "startIndex": "\(start)", "limit": "\(limit)", "enableTotalRecordCount": "true", "enableImageTypes": "Primary",
        ])
    }

    /// An artist's albums, newest first.
    func albums(artistId: String) async throws -> [BaseItem] {
        let r: QueryResult<BaseItem> = try await get("Items", query: [
            "userId": uid, "albumArtistIds": artistId, "includeItemTypes": "MusicAlbum", "recursive": "true",
            "sortBy": "ProductionYear,SortName", "sortOrder": "Descending", "enableImageTypes": "Primary",
        ])
        return r.items
    }

    /// Music-only search (tracks, albums, artists, playlists).
    func searchMusic(_ term: String, limit: Int = 40) async throws -> [BaseItem] {
        let r: QueryResult<BaseItem> = try await get("Items", query: [
            "userId": uid, "searchTerm": term, "recursive": "true", "limit": "\(limit)",
            "includeItemTypes": "MusicArtist,MusicAlbum,Playlist,Audio", "enableImageTypes": "Primary",
        ])
        return r.items
    }

    func search(_ term: String, limit: Int = 60) async throws -> [BaseItem] {
        let r: QueryResult<BaseItem> = try await get("Items", query: [
            "userId": uid, "searchTerm": term, "recursive": "true", "limit": "\(limit)",
            "includeItemTypes": "Movie,Series,Episode,BoxSet,MusicAlbum,Video",
            "fields": "PrimaryImageAspectRatio", "enableImageTypes": "Primary,Thumb,Backdrop",
        ])
        return r.items
    }

    func searchPeople(_ term: String, limit: Int = 20) async throws -> [BaseItem] {
        let r: QueryResult<BaseItem> = try await get("Persons", query: [
            "userId": uid, "searchTerm": term, "limit": "\(limit)",
        ])
        return r.items
    }

    func item(_ id: String) async throws -> BaseItem {
        try await get("Items/\(id)", query: ["userId": uid])
    }

    func seasons(seriesId: String) async throws -> [BaseItem] {
        let r: QueryResult<BaseItem> = try await get("Shows/\(seriesId)/Seasons", query: [
            "userId": uid, "fields": "PrimaryImageAspectRatio,ChildCount",
        ])
        return r.items
    }

    func episodes(seriesId: String, seasonId: String? = nil, startItemId: String? = nil, limit: Int? = nil) async throws -> [BaseItem] {
        let r: QueryResult<BaseItem> = try await get("Shows/\(seriesId)/Episodes", query: [
            "userId": uid, "seasonId": seasonId, "startItemId": startItemId,
            "limit": limit.map { "\($0)" }, "fields": "Overview,PrimaryImageAspectRatio",
        ])
        return r.items
    }

    func similar(_ id: String, limit: Int = 16) async throws -> [BaseItem] {
        let r: QueryResult<BaseItem> = try await get("Items/\(id)/Similar", query: [
            "userId": uid, "limit": "\(limit)", "fields": "PrimaryImageAspectRatio",
        ])
        return r.items
    }

    func setFavorite(_ id: String, _ on: Bool) async throws {
        try await fire(on ? "POST" : "DELETE", "UserFavoriteItems/\(id)", query: ["userId": uid])
    }

    func setPlayed(_ id: String, _ on: Bool) async throws {
        try await fire(on ? "POST" : "DELETE", "UserPlayedItems/\(id)", query: ["userId": uid])
    }

    // MARK: Images

    enum ImageType: String { case primary = "Primary", backdrop = "Backdrop", thumb = "Thumb", logo = "Logo" }

    func imageURL(_ itemId: String, _ type: ImageType, tag: String? = nil, maxWidth: Int, index: Int? = nil) -> URL {
        var path = "Items/\(itemId)/Images/\(type.rawValue)"
        if let index { path += "/\(index)" }
        return url(path, query: ["maxWidth": "\(maxWidth)", "quality": "90", "tag": tag])
    }

    func userImageURL(_ userId: String, tag: String?) -> URL {
        url("Users/\(userId)/Images/Primary", query: ["maxWidth": "240", "tag": tag])
    }

    // MARK: Playback

    /// `live`: a TV channel. Tuners (e.g. HDHomeRun) send raw MPEG-TS, which AVPlayer
    /// can't play, so direct play/stream is disabled to force an HLS stream; the server
    /// still copies the video track when it is already H.264.
    /// `profile`: overrides the Mac AVPlayer profile (the watch sends a low-bitrate audio-only one).
    func playbackInfo(itemId: String, startTicks: Int64?, live: Bool = false, profile: DeviceProfile? = nil) async throws -> PlaybackInfoResponse {
        struct Body: Encodable {
            let userId: String?
            let maxStreamingBitrate: Int
            let startTimeTicks: Int64?
            let autoOpenLiveStream: Bool
            let enableDirectPlay: Bool
            let enableDirectStream: Bool
            let enableTranscoding: Bool
            let deviceProfile: DeviceProfile
        }
        let profile = profile ?? .avPlayer(maxBitrate: streamingBitrate)
        let body = Body(userId: uid, maxStreamingBitrate: min(streamingBitrate, profile.maxStreamingBitrate),
                        startTimeTicks: live ? nil : startTicks,
                        autoOpenLiveStream: true, enableDirectPlay: !live, enableDirectStream: !live,
                        enableTranscoding: true, deviceProfile: profile)
        return try await send("POST", "Items/\(itemId)/PlaybackInfo", query: ["userId": uid], body: body)
    }

    func streamURL(for item: BaseItem, source: MediaSourceInfo, playSessionId: String?) -> URL? {
        if source.supportsDirectPlay == true || source.supportsDirectStream == true && source.transcodingUrl == nil {
            let path = item.kind == .audio ? "Audio/\(item.id)/stream" : "Videos/\(item.id)/stream"
            return url(path, query: [
                "static": "true", "mediaSourceId": source.id, "playSessionId": playSessionId,
                "deviceId": Self.deviceId, "tag": source.eTag, "ApiKey": token,
            ])
        }
        if let t = source.transcodingUrl {
            guard var comps = URLComponents(string: baseURL.absoluteString + (t.hasPrefix("/") ? t : "/" + t)) else { return nil }
            // Live TV: some servers answer with a progressive `/stream` transcode of unknown
            // length, which AVPlayer rejects. Ask for the HLS variant of the same session.
            if item.kind != .audio, !comps.path.lowercased().hasSuffix(".m3u8"),
               let r = comps.path.range(of: "/stream", options: [.caseInsensitive, .backwards]) {
                comps.path.replaceSubrange(r, with: "/master.m3u8")
                var q = comps.queryItems ?? []
                func setDefault(_ k: String, _ v: String) {
                    if !q.contains(where: { $0.name.caseInsensitiveCompare(k) == .orderedSame }) { q.append(.init(name: k, value: v)) }
                }
                setDefault("VideoCodec", "h264")
                setDefault("AudioCodec", "aac")
                setDefault("SegmentContainer", "ts")
                setDefault("TranscodingMaxAudioChannels", "2")
                setDefault("BreakOnNonKeyFrames", "true")
                setDefault("MinSegments", "1")
                setDefault("ApiKey", token ?? "")
                comps.queryItems = q
            }
            // Live TV: have the server wait for a couple of segments before it returns the
            // playlist. With just one, AVPlayer starts at the live edge and stalls.
            if item.kind == .tvChannel {
                var q = comps.queryItems ?? []
                q.removeAll { $0.name.caseInsensitiveCompare("MinSegments") == .orderedSame }
                q.append(.init(name: "MinSegments", value: "2"))
                comps.queryItems = q
            }
            return comps.url
        }
        return nil
    }

    struct PlaybackReport: Encodable {
        var itemId: String
        var mediaSourceId: String?
        var playSessionId: String?
        var positionTicks: Int64
        var isPaused: Bool = false
        var canSeek: Bool = true
        var playMethod: String
        var liveStreamId: String?
    }

    // MARK: Live TV

    func liveTvChannels() async throws -> [BaseItem] {
        let r: QueryResult<BaseItem> = try await get("LiveTv/Channels", query: [
            "userId": uid, "addCurrentProgram": "true", "enableUserData": "true",
            "enableImageTypes": "Primary", "fields": "PrimaryImageAspectRatio,ChannelInfo",
            "sortBy": "SortName", "limit": "1000",
        ])
        return r.items
    }

    /// Guide entries overlapping [from, to] for the given channels.
    func liveTvPrograms(channelIds: [String], from: Date, to: Date) async throws -> [ProgramInfo] {
        let r: QueryResult<ProgramInfo> = try await get("LiveTv/Programs", query: [
            "userId": uid, "channelIds": channelIds.isEmpty ? nil : channelIds.joined(separator: ","),
            "minEndDate": LiveDate.encode(from), "maxStartDate": LiveDate.encode(to),
            "sortBy": "StartDate", "fields": "Overview", "enableImageTypes": "Primary", "limit": "5000",
        ])
        return r.items
    }

    func liveTvInfo() async -> (enabled: Bool, services: [String])? {
        struct Service: Decodable { var name: String?; var status: String? }
        struct Info: Decodable { var isEnabled: Bool?; var services: [Service]? }
        guard let i: Info = try? await get("LiveTv/Info", query: [:]) else { return nil }
        return (i.isEnabled ?? false, (i.services ?? []).map { "\($0.name ?? "Tuner"): \($0.status ?? "?")" })
    }

    // MARK: TV guide sources (administrators only)

    func isAdministrator() async throws -> Bool {
        struct Me: Decodable { struct Policy: Decodable { var isAdministrator: Bool? }; var policy: Policy? }
        let me: Me = try await get("Users/Me")
        return me.policy?.isAdministrator ?? false
    }

    func guideSources() async throws -> [GuideSource] {
        struct Config: Decodable { var listingProviders: [GuideSource]? }
        let c: Config = try await get("System/Configuration/livetv")
        return c.listingProviders ?? []
    }

    /// Registers an XMLTV feed (http(s) URL or a file path on the server) and queues a guide refresh.
    /// The server checks that a file exists but not that a URL works; read `guideMatches` to verify it.
    func addXMLTVSource(path: String) async throws -> GuideSource {
        struct Body: Encodable { let type = "xmltv"; let path: String; let enableAllTuners = true }
        return try await send("POST", "LiveTv/ListingProviders", query: ["validateListings": "true"], body: Body(path: path))
    }

    func removeGuideSource(_ id: String) async throws {
        try await fire("DELETE", "LiveTv/ListingProviders", query: ["id": id])
    }

    /// How the tuner's channels pair up with the feed's. The server downloads the feed to answer
    /// this, so it fails for a bad feed and can take minutes for a big one.
    func guideMatches(sourceId: String) async throws -> GuideMatches {
        try await get("LiveTv/ChannelMappingOptions", query: ["providerId": sourceId], timeout: 300)
    }

    /// Pairs a tuner channel with a feed channel; nil goes back to automatic matching.
    /// The server drops a mapping of a channel to itself, and toggles one that is sent twice.
    func setGuideChannel(sourceId: String, tunerChannelId: String, feedChannelId: String?) async throws {
        struct Body: Encodable { let providerId: String; let tunerChannelId: String; let providerChannelId: String }
        let body = try Self.encoder.encode(Body(providerId: sourceId, tunerChannelId: tunerChannelId, providerChannelId: feedChannelId ?? tunerChannelId))
        _ = try await request("POST", "LiveTv/ChannelMappings", body: body, timeout: 300)
    }

    func guideRefreshTask() async throws -> ServerTask? {
        let all: [ServerTask] = try await get("ScheduledTasks")
        return all.first { $0.key == "RefreshGuide" }
    }

    func startTask(_ id: String) async throws {
        try await fire("POST", "ScheduledTasks/Running/\(id)")
    }

    // MARK: Quick Connect (sign in by approving a code from another signed-in device)

    func quickConnectEnabled() async -> Bool {
        (try? await get("QuickConnect/Enabled") as Bool) ?? false
    }

    func quickConnectInitiate() async throws -> QuickConnectResult {
        let data = try await request("POST", "QuickConnect/Initiate")
        do { return try Self.decoder.decode(QuickConnectResult.self, from: data) }
        catch { throw JellyfinError.decoding(error) }
    }

    func quickConnectState(secret: String) async throws -> QuickConnectResult {
        try await get("QuickConnect/Connect", query: ["secret": secret])
    }

    /// Approves another device's Quick Connect code as the signed-in user.
    func quickConnectAuthorize(code: String) async throws {
        try await fire("POST", "QuickConnect/Authorize", query: ["code": code, "userId": uid])
    }

    func authenticate(quickConnectSecret secret: String) async throws -> AuthenticationResult {
        struct Body: Encodable { let secret: String }
        let result: AuthenticationResult = try await send("POST", "Users/AuthenticateWithQuickConnect", body: Body(secret: secret))
        token = result.accessToken
        userId = result.user.id
        return result
    }

    // MARK: Remote control of other sessions

    /// Other clients this user can control, most recently active first (excludes this device).
    func controllableSessions() async throws -> [SessionInfo] {
        let all: [SessionInfo] = try await get("Sessions", query: ["controllableByUserId": uid, "activeWithinSeconds": "960"])
        return all.filter { $0.deviceId != Self.deviceId && $0.supportsRemoteControl != false }
    }

    enum PlaystateCommand: String { case playPause = "PlayPause", stop = "Stop", nextTrack = "NextTrack", previousTrack = "PreviousTrack", seek = "Seek" }

    func sendPlaystate(_ command: PlaystateCommand, session: String, seekTicks: Int64? = nil) async throws {
        try await fire("POST", "Sessions/\(session)/Playing/\(command.rawValue)", query: ["seekPositionTicks": seekTicks.map { "\($0)" }])
    }

    func sendGeneralCommand(_ name: String, session: String) async throws {
        try await fire("POST", "Sessions/\(session)/Command/\(name)")
    }

    func reportStart(_ r: PlaybackReport) async { try? await fire("POST", "Sessions/Playing", body: r) }
    func reportProgress(_ r: PlaybackReport) async { try? await fire("POST", "Sessions/Playing/Progress", body: r) }
    func reportStopped(_ r: PlaybackReport) async { try? await fire("POST", "Sessions/Playing/Stopped", body: r) }

    /// Frees what a PlaybackInfo call opened on the server: kills the session's ffmpeg
    /// transcode (which keeps reading the tuner until it idles out) and closes the live
    /// stream so the tuner (e.g. HDHomeRun) is released immediately. Safe to call twice.
    func releasePlayback(playSessionId: String?, liveStreamId: String?) async {
        if let playSessionId {
            try? await fire("DELETE", "Videos/ActiveEncodings", query: ["deviceId": Self.deviceId, "playSessionId": playSessionId])
        }
        if let liveStreamId {
            try? await fire("POST", "LiveStreams/Close", query: ["liveStreamId": liveStreamId])
        }
    }
}

struct AnyKey: CodingKey {
    var stringValue: String
    var intValue: Int?
    init(_ s: String) { stringValue = s }
    init?(stringValue: String) { self.stringValue = stringValue }
    init?(intValue: Int) { stringValue = "\(intValue)"; self.intValue = intValue }
}
