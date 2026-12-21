import Foundation

/// What the iPhone tells the watch about its Jellyfin sign-in (no credentials).
struct WatchSetup: Codable, Equatable {
    var signedIn: Bool
    var addresses: [URL] = []
    var serverName: String?
    var userName: String?
    var userId: String?
}
