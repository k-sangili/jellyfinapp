import AVFoundation
import MediaToolbox
import SwiftUI
import os

// MARK: - Presets

struct EQPreset: Identifiable, Hashable {
    let id: String
    let name: String
    let symbol: String
    /// Gain in dB for each of `Equalizer.frequencies`.
    let gains: [Float]

    static let flat = EQPreset(id: "flat", name: "Flat", symbol: "minus", gains: [0, 0, 0, 0, 0, 0, 0, 0, 0, 0])

    static let all: [EQPreset] = [
        flat,
        //                                                         32   64  125  250  500   1k   2k   4k   8k  16k
        .init(id: "rock",       name: "Rock",       symbol: "guitars",           gains: [ 5,   4,   3,   1,  -1,  -1,   1,   3,   4,   5]),
        .init(id: "pop",        name: "Pop",        symbol: "star",              gains: [-1,   0,   2,   4,   5,   4,   2,   0,  -1,  -1]),
        .init(id: "jazz",       name: "Jazz",       symbol: "music.quarternote.3", gains: [ 3,   2,   1,   2,  -2,  -2,   0,   1,   3,   4]),
        .init(id: "classical",  name: "Classical",  symbol: "music.note.list",   gains: [ 4,   3,   2,   1,  -1,  -1,   0,   2,   3,   4]),
        .init(id: "electronic", name: "Electronic", symbol: "waveform",          gains: [ 5,   4,   1,   0,  -2,   2,   1,   2,   4,   5]),
        .init(id: "hiphop",     name: "Hip-Hop",    symbol: "headphones",        gains: [ 6,   5,   2,   3,  -1,  -1,   1,  -1,   2,   3]),
        .init(id: "acoustic",   name: "Acoustic",   symbol: "leaf",              gains: [ 3,   3,   2,   1,   2,   2,   3,   3,   2,   1]),
        .init(id: "vocal",      name: "Vocal",      symbol: "mic",               gains: [-2,  -3,  -2,   1,   4,   5,   4,   2,   0,  -2]),
        .init(id: "bass",       name: "Bass Boost", symbol: "speaker.wave.3",    gains: [ 7,   6,   5,   3,   1,   0,   0,   0,   0,   0]),
        .init(id: "treble",     name: "Treble Boost", symbol: "sparkles",        gains: [ 0,   0,   0,   0,   0,   1,   3,   5,   6,   7]),
        .init(id: "loudness",   name: "Late Night", symbol: "moon",              gains: [ 5,   3,   0,   0,  -1,   0,   0,   0,   3,   4]),
    ]

    static func named(_ id: String) -> EQPreset? { all.first { $0.id == id } }
}

// MARK: - Model (UI side)

/// The app-wide music equalizer. Changes take effect immediately on whatever is playing,
/// and the choice is remembered across launches.
@MainActor
@Observable
final class Equalizer {
    nonisolated static let frequencies: [Float] = [32, 64, 125, 250, 500, 1000, 2000, 4000, 8000, 16000]
    nonisolated static let range: ClosedRange<Float> = -12...12

    var enabled: Bool { didSet { push() } }
    /// Preset id, or "custom" after a band was moved by hand.
    private(set) var presetId: String
    private(set) var gains: [Float]

    /// Shared with the audio thread.
    nonisolated let shared = EQSharedParams()

    private let defaults = UserDefaults.standard

    init() {
        enabled = defaults.object(forKey: "jf.eq.enabled") as? Bool ?? false
        let pid = defaults.string(forKey: "jf.eq.preset") ?? "flat"
        presetId = pid
        let saved = defaults.array(forKey: "jf.eq.gains") as? [Double]
        if let saved, saved.count == Self.frequencies.count {
            gains = saved.map { Float($0) }
        } else {
            gains = EQPreset.named(pid)?.gains ?? EQPreset.flat.gains
        }
        push()
    }

    var preset: EQPreset? { EQPreset.named(presetId) }
    var displayName: String { enabled ? (preset?.name ?? "Custom") : "Off" }

    func select(_ p: EQPreset) {
        presetId = p.id
        gains = p.gains
        if !enabled { enabled = true } else { push() }
    }

    func setGain(_ value: Float, band: Int) {
        guard gains.indices.contains(band) else { return }
        gains[band] = min(max(value, Self.range.lowerBound), Self.range.upperBound)
        if let match = EQPreset.all.first(where: { $0.gains == gains }) { presetId = match.id } else { presetId = "custom" }
        if !enabled { enabled = true } else { push() }
    }

    /// Steps through presets (for the keyboard shortcut).
    func cyclePreset(_ delta: Int = 1) {
        let all = EQPreset.all
        let i = all.firstIndex { $0.id == presetId } ?? 0
        select(all[(i + delta + all.count) % all.count])
    }

    private func push() {
        shared.set(enabled: enabled, gains: gains)
        defaults.set(enabled, forKey: "jf.eq.enabled")
        defaults.set(presetId, forKey: "jf.eq.preset")
        defaults.set(gains.map(Double.init), forKey: "jf.eq.gains")
    }

    // MARK: Attaching to a player item

    /// Installs the EQ on a music item. Returns false when the stream has no tappable
    /// audio track (an HLS transcode), in which case audio plays unequalized.
    func attach(to item: AVPlayerItem, asset: AVURLAsset) async -> Bool {
        guard let track = try? await asset.loadTracks(withMediaType: .audio).first else { return false }
        let context = EQTapContext(shared: shared)
        var callbacks = MTAudioProcessingTapCallbacks(
            version: kMTAudioProcessingTapCallbacksVersion_0,
            clientInfo: UnsafeMutableRawPointer(Unmanaged.passRetained(context).toOpaque()),
            init: { _, clientInfo, storageOut in storageOut.pointee = clientInfo },
            finalize: { tap in
                Unmanaged<EQTapContext>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).release()
            },
            prepare: { tap, _, format in
                Unmanaged<EQTapContext>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).takeUnretainedValue()
                    .prepare(format.pointee)
            },
            unprepare: nil,
            process: { tap, frames, _, buffers, framesOut, flagsOut in
                guard MTAudioProcessingTapGetSourceAudio(tap, frames, buffers, flagsOut, nil, framesOut) == noErr else { return }
                Unmanaged<EQTapContext>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).takeUnretainedValue()
                    .process(buffers, frames: Int(framesOut.pointee))
            })
        var tap: MTAudioProcessingTap?
        let status = MTAudioProcessingTapCreate(kCFAllocatorDefault, &callbacks, kMTAudioProcessingTapCreationFlag_PostEffects, &tap)
        guard status == noErr, let tap else {
            Unmanaged<EQTapContext>.fromOpaque(callbacks.clientInfo!).release()
            playbackLog.error("EQ tap create failed: \(status)")
            return false
        }
        let params = AVMutableAudioMixInputParameters(track: track)
        params.audioTapProcessor = tap
        let mix = AVMutableAudioMix()
        mix.inputParameters = [params]
        item.audioMix = mix
        return true
    }
}

// MARK: - Audio-thread side

/// Target settings, written by the UI and read (without blocking) by the audio thread.
final class EQSharedParams: @unchecked Sendable {
    struct Value { var enabled = false; var gains = [Float](repeating: 0, count: 10); var version = 0 }
    private let lock = OSAllocatedUnfairLock(initialState: Value())

    func set(enabled: Bool, gains: [Float]) {
        lock.withLock { $0.enabled = enabled; $0.gains = gains; $0.version += 1 }
    }

    /// Nil if the lock is busy or nothing changed since `version`.
    func read(ifNewerThan version: Int) -> Value? {
        lock.withLockIfAvailable { $0.version != version ? $0 : nil } ?? nil
    }
}

/// Per-stream filter state: ten peaking biquads per channel. Gains glide toward their
/// targets a few dB per buffer so switching presets is click-free but still quick.
final class EQTapContext: @unchecked Sendable {
    private let shared: EQSharedParams
    private var version = -1
    private var enabled = false
    private var target = [Float](repeating: 0, count: 10)
    private var current = [Float](repeating: 0, count: 10)
    private var mix: Float = 0          // 0 = bypass, 1 = fully equalized (for fading on/off)

    private var sampleRate: Double = 44_100
    private var usable = false
    private var coeffs = [Biquad](repeating: .identity, count: 10)
    private var state: [[BiquadState]] = []   // [channel][band]
    private var preamp: Float = 1

    init(shared: EQSharedParams) { self.shared = shared }

    func prepare(_ f: AudioStreamBasicDescription) {
        sampleRate = f.mSampleRate
        let isFloat = f.mFormatFlags & kAudioFormatFlagIsFloat != 0 && f.mBitsPerChannel == 32
        usable = isFloat && sampleRate > 0
        state = Array(repeating: Array(repeating: BiquadState(), count: 10), count: Int(max(f.mChannelsPerFrame, 1)))
        interleaved = f.mFormatFlags & kAudioFormatFlagIsNonInterleaved == 0
        recompute()
        playbackLog.info("EQ tap ready: \(Int(self.sampleRate)) Hz, \(f.mChannelsPerFrame) ch, float=\(isFloat), interleaved=\(self.interleaved)")
    }
    private var interleaved = false

    func process(_ list: UnsafeMutablePointer<AudioBufferList>, frames: Int) {
        guard usable, frames > 0 else { return }
        if let v = shared.read(ifNewerThan: version) {
            version = v.version
            enabled = v.enabled
            target = v.gains
        }
        // Glide gains and the wet mix toward their targets.
        let wantMix: Float = enabled ? 1 : 0
        var changed = false
        for b in 0..<10 {
            let t = enabled ? target[b] : current[b]
            if current[b] != t {
                let step: Float = 3
                current[b] += max(-step, min(step, t - current[b]))
                changed = true
            }
        }
        let prevMix = mix
        mix += max(-0.34, min(0.34, wantMix - mix))
        if changed { recompute() }
        if mix == 0 && prevMix == 0 {
            return   // fully bypassed; turning back on fades in over a few buffers

        }

        let buffers = UnsafeMutableAudioBufferListPointer(list)
        if interleaved {
            guard let buf = buffers.first, let data = buf.mData?.assumingMemoryBound(to: Float.self) else { return }
            let ch = max(Int(buf.mNumberChannels), 1)
            for c in 0..<min(ch, state.count) {
                run(data + c, stride: ch, frames: frames, channel: c, mixFrom: prevMix, mixTo: mix)
            }
        } else {
            for (c, buf) in buffers.enumerated() where c < state.count {
                guard let data = buf.mData?.assumingMemoryBound(to: Float.self) else { continue }
                run(data, stride: 1, frames: min(frames, Int(buf.mDataByteSize) / 4), channel: c, mixFrom: prevMix, mixTo: mix)
            }
        }
    }

    private func run(_ p: UnsafeMutablePointer<Float>, stride: Int, frames: Int, channel c: Int, mixFrom: Float, mixTo: Float) {
        let dm = frames > 1 ? (mixTo - mixFrom) / Float(frames) : 0
        var m = mixFrom
        for i in 0..<frames {
            let dry = p[i * stride]
            var x = dry * preamp
            for b in 0..<10 where !coeffs[b].isIdentity {
                x = coeffs[b].run(x, &state[c][b])
            }
            m += dm
            let y = dry + (x - dry) * m
            p[i * stride] = max(-1, min(1, y))
        }
    }

    private func recompute() {
        let nyquist = Float(sampleRate / 2)
        for b in 0..<10 {
            let f = Equalizer.frequencies[b]
            coeffs[b] = f < nyquist * 0.95 ? .peaking(freq: f, gainDB: current[b], q: 1.2, sampleRate: Float(sampleRate)) : .identity
        }
        // Headroom so boosts don't clip.
        let peak = current.max() ?? 0
        preamp = pow(10, -max(0, peak) * 0.6 / 20)
    }
}

struct BiquadState { var z1: Float = 0; var z2: Float = 0 }

struct Biquad {
    var b0: Float, b1: Float, b2: Float, a1: Float, a2: Float
    var isIdentity: Bool { b0 == 1 && b1 == 0 && b2 == 0 && a1 == 0 && a2 == 0 }
    static let identity = Biquad(b0: 1, b1: 0, b2: 0, a1: 0, a2: 0)

    /// RBJ cookbook peaking filter.
    static func peaking(freq: Float, gainDB: Float, q: Float, sampleRate: Float) -> Biquad {
        if abs(gainDB) < 0.05 { return .identity }
        let a = pow(10, gainDB / 40)
        let w0 = 2 * Float.pi * freq / sampleRate
        let alpha = sin(w0) / (2 * q)
        let cosw = cos(w0)
        let a0 = 1 + alpha / a
        return Biquad(b0: (1 + alpha * a) / a0, b1: (-2 * cosw) / a0, b2: (1 - alpha * a) / a0,
                      a1: (-2 * cosw) / a0, a2: (1 - alpha / a) / a0)
    }

    @inline(__always) func run(_ x: Float, _ s: inout BiquadState) -> Float {
        let y = b0 * x + s.z1
        s.z1 = b1 * x - a1 * y + s.z2
        s.z2 = b2 * x - a2 * y
        return y
    }
}
