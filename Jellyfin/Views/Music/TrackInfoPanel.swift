import SwiftUI

/// Technical and library details about the playing track, derived from the
/// server's chosen media source plus the full item record.
struct AudioQuality {
    var format: String?          // FLAC, MP3, AAC…
    var bitrate: Int?            // bits/s
    var sampleRate: Int?         // Hz
    var bitDepth: Int?
    var channels: Int?
    var channelLayout: String?
    var size: Int64?
    var isTranscoding = false
    var deliveredCodec: String?
    var deliveredBitrate: Int?

    init(source: MediaSourceInfo?, transcoding: Bool) {
        let stream = source?.mediaStreams?.first { $0.type == "Audio" }
        format = (stream?.codec ?? source?.container).map(Self.formatName)
        bitrate = stream?.bitRate ?? source?.bitrate
        sampleRate = stream?.sampleRate
        bitDepth = stream?.bitDepth
        channels = stream?.channels
        channelLayout = stream?.channelLayout
        size = source?.size
        isTranscoding = transcoding
        if transcoding, let t = source?.transcodingUrl, let comps = URLComponents(string: t) {
            let q = Dictionary((comps.queryItems ?? []).map { ($0.name.lowercased(), $0.value ?? "") }, uniquingKeysWith: { a, _ in a })
            deliveredCodec = (q["audiocodec"]?.split(separator: ",").first).map { Self.formatName(String($0)) }
            deliveredBitrate = (q["audiobitrate"] ?? q["maxstreamingbitrate"]).flatMap { Int($0) }
        }
    }

    static let losslessCodecs: Set<String> = ["flac", "alac", "wav", "pcm", "aiff", "ape", "wavpack", "dsd", "truehd"]

    var isLossless: Bool {
        guard let f = format?.lowercased() else { return false }
        return Self.losslessCodecs.contains(where: { f.hasPrefix($0) })
    }

    /// Hi-Res: lossless above CD quality (more than 16-bit or above 48 kHz).
    var isHiRes: Bool { isLossless && ((bitDepth ?? 0) > 16 || (sampleRate ?? 0) > 48_000) }

    var badge: String? {
        if isHiRes { return "Hi-Res Lossless" }
        if isLossless { return "Lossless" }
        return nil
    }

    var sampleRateText: String? {
        sampleRate.map { r in
            let k = Double(r) / 1000
            return k == k.rounded() ? "\(Int(k)) kHz" : String(format: "%.1f kHz", k)
        }
    }

    var channelsText: String? {
        if let l = channelLayout, !l.isEmpty { return l.capitalized }
        switch channels {
        case 1: return "Mono"
        case 2: return "Stereo"
        case let n?: return "\(n) channels"
        default: return nil
        }
    }

    /// One-line summary, e.g. "FLAC · 24-bit · 96 kHz · 2,304 kbps".
    var summary: String {
        [format, bitDepth.map { "\($0)-bit" }, sampleRateText, bitrate.map(Self.kbps)].compactMap { $0 }.joined(separator: " · ")
    }

    static func kbps(_ bps: Int) -> String { "\((bps / 1000).formatted()) kbps" }

    static func formatName(_ codec: String) -> String {
        switch codec.lowercased() {
        case "mp3": "MP3"
        case "aac": "AAC"
        case "flac": "FLAC"
        case "alac": "ALAC"
        case "opus": "Opus"
        case "vorbis", "ogg": "Ogg Vorbis"
        case "wav": "WAV"
        case "ac3": "Dolby Digital"
        case "eac3": "Dolby Digital+"
        case "truehd": "Dolby TrueHD"
        case "dts": "DTS"
        case "m4a": "AAC"
        case let c where c.hasPrefix("pcm"): "PCM"
        case let c where c.hasPrefix("dsd"): "DSD"
        default: codec.uppercased()
        }
    }
}

struct TrackInfoPanel: View {
    @Environment(AppModel.self) private var app
    let engine: PlayerEngine
    @State private var details: BaseItem?

    var body: some View {
        let track = engine.current
        let q = AudioQuality(source: engine.currentSource, transcoding: engine.isTranscoding)
        let item = details?.id == track?.id ? details : nil

        VStack(alignment: .leading, spacing: 16) {
            Text("Track Info").font(.system(size: 18, weight: .bold))

            if engine.currentSource == nil {
                ProgressView().controlSize(.small).frame(maxWidth: .infinity, alignment: .leading)
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    if let badge = q.badge {
                        Label(badge, systemImage: "waveform.badge.magnifyingglass")
                            .font(.system(size: 11, weight: .bold))
                            .padding(.horizontal, 8).padding(.vertical, 4)
                            .background(Capsule().fill(Theme.accent.opacity(0.25)))
                            .foregroundStyle(Theme.accent)
                    }
                    if let f = q.format {
                        Text(f).font(.system(size: 30, weight: .heavy, design: .rounded))
                    }
                }

                section("Audio") {
                    row("Bit rate", q.bitrate.map(AudioQuality.kbps))
                    row("Sample rate", q.sampleRateText)
                    row("Bit depth", q.bitDepth.map { "\($0)-bit" })
                    row("Channels", q.channelsText)
                    row("File size", q.size.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) })
                }

                section("Streaming") {
                    row("Playback", q.isTranscoding ? "Transcoding" : "Direct Play",
                        tint: q.isTranscoding ? .orange : .green)
                    if q.isTranscoding {
                        row("Delivered", [q.deliveredCodec, q.deliveredBitrate.map(AudioQuality.kbps)]
                            .compactMap { $0 }.joined(separator: " · "))
                    }
                }
            }

            if let t = track {
                section("Track") {
                    row("Track", trackNumber(t))
                    row("Year", (item?.productionYear ?? t.productionYear).map(String.init))
                    row("Genre", item?.genres?.prefix(2).joined(separator: ", "))
                    row("Plays", (item?.userData?.playCount ?? t.userData?.playCount).map { "\($0)" })
                    row("Volume level", item?.normalizationGain.map { String(format: "%+.1f dB", $0) })
                }
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassEffect(.regular, in: .rect(cornerRadius: 22))
        .task(id: track?.id) {
            guard let id = track?.id, let client = app.client else { return }
            details = try? await client.item(id)
        }
    }

    private func trackNumber(_ t: BaseItem) -> String? {
        guard let n = t.indexNumber else { return nil }
        if let d = t.parentIndexNumber, d > 1 { return "Disc \(d) · \(n)" }
        return "\(n)"
    }

    @ViewBuilder
    private func section(_ title: String, @ViewBuilder _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title.uppercased()).font(.system(size: 10, weight: .bold)).foregroundStyle(.tertiary).tracking(0.8)
            content()
        }
    }

    @ViewBuilder
    private func row(_ label: String, _ value: String?, tint: Color? = nil) -> some View {
        if let value, !value.isEmpty {
            HStack(alignment: .firstTextBaseline) {
                Text(label).foregroundStyle(.secondary)
                Spacer(minLength: 8)
                HStack(spacing: 5) {
                    if let tint { Circle().fill(tint).frame(width: 6, height: 6) }
                    Text(value).fontWeight(.medium).monospacedDigit().lineLimit(1)
                }
            }
            .font(.system(size: 12.5))
        }
    }
}
