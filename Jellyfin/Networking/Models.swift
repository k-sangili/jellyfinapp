import Foundation

// MARK: - Server / Auth

struct PublicSystemInfo: Codable, Hashable {
    var serverName: String?
    var version: String?
    var id: String?
    var productName: String?
}

struct UserDto: Codable, Hashable, Identifiable {
    var id: String
    var name: String?
    var serverId: String?
    var primaryImageTag: String?
    var hasPassword: Bool?
}

struct AuthenticationResult: Codable {
    var user: UserDto
    var accessToken: String
    var serverId: String?
}

// MARK: - Items

struct QueryResult<T: Codable>: Codable {
    var items: [T]
    var totalRecordCount: Int?
}

enum ItemKind: String {
    case movie = "Movie"
    case series = "Series"
    case season = "Season"
    case episode = "Episode"
    case boxSet = "BoxSet"
    case collectionFolder = "CollectionFolder"
    case folder = "Folder"
    case person = "Person"
    case musicAlbum = "MusicAlbum"
    case musicArtist = "MusicArtist"
    case playlist = "Playlist"
    case audio = "Audio"
    case video = "Video"
    case musicVideo = "MusicVideo"
    case tvChannel = "TvChannel"
    case program = "Program"
    case other
}

struct UserItemData: Codable, Hashable {
    var playbackPositionTicks: Int64?
    var playedPercentage: Double?
    var played: Bool?
    var isFavorite: Bool?
    var unplayedItemCount: Int?
    var playCount: Int?
}

struct BaseItemPerson: Codable, Hashable, Identifiable {
    var id: String
    var name: String?
    var role: String?
    var type: String?
    var primaryImageTag: String?
}

struct NameIdPair: Codable, Hashable {
    var name: String?
    var id: String?
}

struct MediaStream: Codable, Hashable {
    var type: String?
    var codec: String?
    var displayTitle: String?
    var language: String?
    var width: Int?
    var height: Int?
    var channels: Int?
    var isDefault: Bool?
    var index: Int?
    var videoRangeType: String?
    var bitRate: Int?
    var sampleRate: Int?
    var bitDepth: Int?
    var channelLayout: String?
    var profile: String?
}

struct BaseItem: Codable, Hashable, Identifiable {
    var id: String
    var name: String?
    var type: String?
    var originalTitle: String?
    var serverId: String?

    var seriesName: String?
    var seriesId: String?
    var seasonId: String?
    var seasonName: String?
    var indexNumber: Int?
    var parentIndexNumber: Int?

    var overview: String?
    var taglines: [String]?
    var genres: [String]?
    var studios: [NameIdPair]?
    var people: [BaseItemPerson]?

    var productionYear: Int?
    var premiereDate: String?
    var endDate: String?
    var status: String?
    var officialRating: String?
    var communityRating: Double?
    var criticRating: Double?
    var runTimeTicks: Int64?

    var collectionType: String?
    var isFolder: Bool?
    var childCount: Int?
    var primaryImageAspectRatio: Double?

    var imageTags: [String: String]?
    var backdropImageTags: [String]?
    var parentBackdropItemId: String?
    var parentBackdropImageTags: [String]?
    var parentLogoItemId: String?
    var parentLogoImageTag: String?
    var parentThumbItemId: String?
    var parentThumbImageTag: String?
    var seriesPrimaryImageTag: String?
    var seriesThumbImageTag: String?

    var userData: UserItemData?
    var mediaStreams: [MediaStream]?
    var mediaType: String?
    var normalizationGain: Double?

    // Live TV
    var channelNumber: String?
    var channelId: String?
    var channelName: String?
    var channelPrimaryImageTag: String?
    var currentProgram: ProgramInfo?
    var startDate: String?
    var episodeTitle: String?
    var isLive: Bool?
    var isNews: Bool?
    var isSports: Bool?
    var isMovie: Bool?
    var isKids: Bool?
    var isSeries: Bool?
    var dateCreated: String?

    var album: String?
    var albumId: String?
    var albumPrimaryImageTag: String?
    var albumArtist: String?
    var artists: [String]?

    var kind: ItemKind { ItemKind(rawValue: type ?? "") ?? .other }

    var isPlayable: Bool {
        switch kind {
        case .movie, .episode, .video, .musicVideo, .audio, .tvChannel: return true
        default: return false
        }
    }

    var runtime: TimeInterval? {
        guard let t = runTimeTicks, t > 0 else { return nil }
        return TimeInterval(t) / 10_000_000
    }

    var progress: Double? {
        guard let pct = userData?.playedPercentage, pct > 0, pct < 100 else { return nil }
        return pct / 100
    }

    var resumeTicks: Int64? {
        guard let t = userData?.playbackPositionTicks, t > 0 else { return nil }
        return t
    }

    var episodeLabel: String? {
        guard kind == .episode else { return nil }
        switch (parentIndexNumber, indexNumber) {
        case let (s?, e?): return "S\(s) · E\(e)"
        case let (nil, e?): return "Episode \(e)"
        default: return nil
        }
    }
}

// MARK: - Playback

struct MediaSourceInfo: Codable, Hashable {
    var id: String?
    var container: String?
    var supportsDirectPlay: Bool?
    var supportsDirectStream: Bool?
    var supportsTranscoding: Bool?
    var transcodingUrl: String?
    var eTag: String?
    var bitrate: Int?
    var size: Int64?
    var liveStreamId: String?
    var isInfiniteStream: Bool?
    var mediaStreams: [MediaStream]?
}

struct PlaybackInfoResponse: Codable {
    var mediaSources: [MediaSourceInfo]
    var playSessionId: String?
}

/// A request to play an item by id, optionally from a position.
struct PlayRequest: Codable, Hashable {
    var itemId: String
    var startTicks: Int64?
}


/// A guide entry (Jellyfin "Program"). Kept separate from BaseItem so a channel
/// can embed its current program without a recursive value type.
struct ProgramInfo: Codable, Hashable, Identifiable {
    var id: String
    var name: String?
    var episodeTitle: String?
    var overview: String?
    var channelId: String?
    var startDate: String?
    var endDate: String?
    var imageTags: [String: String]?
    var officialRating: String?
    var isLive: Bool?
    var isNews: Bool?
    var isSports: Bool?
    var isMovie: Bool?
    var isKids: Bool?
    var isSeries: Bool?
    var isPremiere: Bool?

    var start: Date? { LiveDate.parse(startDate) }
    var end: Date? { LiveDate.parse(endDate) }

    func progress(at now: Date = .now) -> Double? {
        guard let s = start, let e = end, e > s else { return nil }
        return min(max(now.timeIntervalSince(s) / e.timeIntervalSince(s), 0), 1)
    }

    func isAiring(at now: Date = .now) -> Bool {
        guard let s = start, let e = end else { return false }
        return s <= now && now < e
    }

    /// Short genre-ish tag for the guide.
    var tag: String? {
        if isLive == true { return "LIVE" }
        if isPremiere == true { return "NEW" }
        if isSports == true { return "Sports" }
        if isNews == true { return "News" }
        if isMovie == true { return "Movie" }
        if isKids == true { return "Kids" }
        return nil
    }
}

extension BaseItem {
    /// Numeric channel order ("2.1" < "4.1" < "13.1"), falling back to name.
    static func channelOrder(_ a: BaseItem, _ b: BaseItem) -> Bool {
        func key(_ c: BaseItem) -> [Double] {
            (c.channelNumber ?? "").split(whereSeparator: { $0 == "." || $0 == "-" }).compactMap { Double($0) }
        }
        let ka = key(a), kb = key(b)
        if ka.isEmpty != kb.isEmpty { return !ka.isEmpty }
        if ka != kb { return ka.lexicographicallyPrecedes(kb) }
        return (a.name ?? "") < (b.name ?? "")
    }
}

enum LiveDate {
    /// Jellyfin dates carry 7 fractional digits ("2026-12-11T19:30:00.0000000Z"),
    /// which ISO8601DateFormatter rejects, so drop the fraction first.
    static func parse(_ s: String?) -> Date? {
        guard var s else { return nil }
        if let dot = s.firstIndex(of: ".") {
            let tail = s[dot...].drop(while: { $0 == "." || $0.isNumber })
            s = String(s[..<dot]) + tail
        }
        if !s.hasSuffix("Z") && !s.contains("+") && s.count == 19 { s += "Z" }
        return formatter.date(from: s)
    }
    nonisolated(unsafe) private static let formatter = ISO8601DateFormatter()

    static func encode(_ d: Date) -> String { formatter.string(from: d) }
}

// MARK: - TV guide sources

/// A guide provider configured on the server (Jellyfin "ListingsProviderInfo").
struct GuideSource: Codable, Hashable, Identifiable {
    var id: String
    var type: String?
    var path: String?

    var isXMLTV: Bool { type?.lowercased() == "xmltv" }

    /// The feed address without its query or login, which often hold an account token.
    var displayName: String {
        guard isXMLTV else { return type?.lowercased() == "schedulesdirect" ? "Schedules Direct" : type ?? "Guide provider" }
        guard let path, path.lowercased().hasPrefix("http"), let c = URLComponents(string: path), let host = c.host else { return path ?? "XMLTV" }
        return host + c.path
    }
}

/// Tuner channels and the feed channels they are paired with.
struct GuideMatches: Codable, Hashable {
    struct TunerChannel: Codable, Hashable, Identifiable {
        var id: String
        var name: String?
        var providerChannelId: String?
        var providerChannelName: String?
    }
    var tunerChannels: [TunerChannel]
    var providerChannels: [NameIdPair]

    var matched: Int { tunerChannels.count { $0.providerChannelId != nil } }
}

struct ServerTask: Codable, Hashable, Identifiable {
    struct Result: Codable, Hashable { var endTimeUtc: String?; var status: String? }
    var id: String
    var key: String?
    var state: String?
    var currentProgressPercentage: Double?
    var lastExecutionResult: Result?
}

// MARK: - Quick Connect / Sessions

struct QuickConnectResult: Codable, Hashable {
    var authenticated: Bool?
    var secret: String
    var code: String
}

struct PlayerStateInfo: Codable, Hashable {
    var positionTicks: Int64?
    var canSeek: Bool?
    var isPaused: Bool?
    var isMuted: Bool?
    var volumeLevel: Int?
}

struct SessionInfo: Codable, Hashable, Identifiable {
    var id: String
    var userName: String?
    var client: String?
    var deviceName: String?
    var deviceId: String?
    var lastActivityDate: String?
    var supportsRemoteControl: Bool?
    var nowPlayingItem: BaseItem?
    var playState: PlayerStateInfo?
}
