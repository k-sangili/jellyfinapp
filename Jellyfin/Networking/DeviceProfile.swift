import Foundation

/// Describes what AVPlayer on macOS can play natively, so the server
/// direct-plays when possible and transcodes to HLS otherwise.
struct DeviceProfile: Encodable {
    struct DirectPlay: Encodable { var container: String; var type: String; var videoCodec: String?; var audioCodec: String? }
    struct Transcoding: Encodable {
        var container: String
        var type: String
        var `protocol`: String
        var videoCodec: String?
        var audioCodec: String
        var context = "Streaming"
        var maxAudioChannels = "6"
        var breakOnNonKeyFrames = true
        var minSegments = 2
    }
    struct Subtitle: Encodable { var format: String; var method: String }

    static let maxBitrate = 120_000_000

    var name = JellyfinClient.clientName
    var maxStreamingBitrate = maxBitrate
    var maxStaticBitrate = maxBitrate
    var musicStreamingTranscodingBitrate = 384_000
    var directPlayProfiles: [DirectPlay]
    var transcodingProfiles: [Transcoding]
    var subtitleProfiles: [Subtitle]
    var codecProfiles: [String] = []
    var containerProfiles: [String] = []

    static func avPlayer(maxBitrate: Int) -> DeviceProfile {
        var p = avPlayer
        p.maxStreamingBitrate = maxBitrate
        p.maxStaticBitrate = maxBitrate
        return p
    }

    /// Apple Watch: audio only, small bitrate. MP3/AAC play as-is; anything else
    /// (FLAC, ALAC, Opus...) is transcoded to 256 kbps AAC over HLS.
    static let watch = DeviceProfile(
        name: JellyfinClient.clientName,
        maxStreamingBitrate: 400_000,
        maxStaticBitrate: 400_000,
        musicStreamingTranscodingBitrate: 256_000,
        directPlayProfiles: [
            .init(container: "mp3", type: "Audio", videoCodec: nil, audioCodec: "mp3"),
            .init(container: "aac,m4a,m4b", type: "Audio", videoCodec: nil, audioCodec: "aac"),
        ],
        transcodingProfiles: [
            .init(container: "aac", type: "Audio", protocol: "hls", videoCodec: nil, audioCodec: "aac", maxAudioChannels: "2"),
        ],
        subtitleProfiles: []
    )

    static let avPlayer = DeviceProfile(
        directPlayProfiles: [
            .init(container: "mp4,m4v,mov", type: "Video", videoCodec: "h264,hevc", audioCodec: "aac,mp3,ac3,eac3,alac,flac"),
            .init(container: "mp3", type: "Audio", videoCodec: nil, audioCodec: "mp3"),
            .init(container: "aac,m4a,m4b", type: "Audio", videoCodec: nil, audioCodec: "aac,alac"),
            .init(container: "flac", type: "Audio", videoCodec: nil, audioCodec: "flac"),
            .init(container: "wav", type: "Audio", videoCodec: nil, audioCodec: "pcm_s16le,pcm_s24le"),
        ],
        transcodingProfiles: [
            .init(container: "mp4", type: "Video", protocol: "hls", videoCodec: "h264,hevc", audioCodec: "aac,ac3,eac3"),
            .init(container: "aac", type: "Audio", protocol: "hls", videoCodec: nil, audioCodec: "aac"),
        ],
        subtitleProfiles: [
            .init(format: "vtt", method: "Hls"),
            .init(format: "mov_text", method: "Embed"),
        ]
    )
}
