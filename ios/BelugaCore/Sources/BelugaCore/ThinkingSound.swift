import Foundation

// The sound of thinking (PROTOCOL section 21, first and fourth rows): when the tutor starts thinking in Live or a
// call, a soft "ting" and a very quiet bed that breathes with the thinking glow; when the first spoken line is
// ready the bed fades away in 250 ms. Everything is synthesized in the app, no audio files.
//
// This file holds what is pure: the two sounds as sample arrays, the breathing curve, and `ThinkingBed`, the little
// machine that decides when the bed starts, ducks under a wait clip, fades and stops. The app (`AudioHub`) plays it.

public enum ThinkingSound {
    /// One breath, in seconds: the same 2.4 s as the glow of the pill and of the call stage
    /// (`sin(t * 2π / 2.4 - π/2)`), so a bed started when thinking begins rises and falls with the light.
    public static let breathPeriod = 2.4
    /// Peak of the bed as rendered (full scale is 1): about -23 dBFS. Earcons peak around 0.1.
    public static let bedPeak: Float = 0.07
    public static let tingPeak: Float = 0.09
    /// How long the bed takes to rise to its level when thinking starts.
    public static let riseSeconds = 0.6

    /// 0 at the start of a breath (the glow's lowest point), 1 half a breath later.
    public static func breath(at t: Double) -> Double {
        0.5 - 0.5 * cos(2 * .pi * t / breathPeriod)
    }

    /// The bed sinks a little the longer the tutor thinks: a 20 second wait must not wear the ear. 1 at the start,
    /// about 0.7 after ten seconds, 0.55 for good.
    public static func taper(after seconds: Double) -> Double {
        0.55 + 0.45 * exp(-max(0, seconds) / 9)
    }

    // MARK: The bed

    /// One seamless loop of exactly one breath: a quiet open fifth (G3, D4, G4), each note shadowed by a weaker
    /// partner a hair higher and upside down, so the pair beats once per breath, thinnest at the start and fullest in
    /// the middle (a slow shimmer that follows the glow), over a breath of low-passed air. Every partial has a whole
    /// number of cycles in the loop and the air is filtered around the loop's seam, so the end meets the start
    /// without a click. The swell is 0.5 -> 1 -> 0.5 over the loop: the glow's shape, the glow's depth.
    public static func renderBed(sampleRate: Double = 44_100, peak: Float = ThinkingSound.bedPeak) -> [Float] {
        let n = Int((breathPeriod * sampleRate).rounded())
        guard n > 0 else { return [] }
        // (cycles in the loop, weight, phase): cycles / 2.4 s = 195.8, 196.3 / 293.8, 294.2 / 392.1, 392.5 Hz.
        let partials: [(Double, Double, Double)] = [
            (470, 1.0, 0), (471, 0.30, .pi), (705, 0.7, 0), (706, 0.21, .pi), (941, 0.35, 0), (942, 0.11, .pi),
        ]
        var pad = [Double](repeating: 0, count: n)
        for (cycles, weight, phase) in partials {
            let w = 2 * Double.pi * cycles / Double(n)
            for i in 0..<n { pad[i] += weight * sin(w * Double(i) + phase) }
        }

        // Air: seeded white noise, one-pole low-pass at about 900 Hz run twice around the loop (the second pass
        // starts from where the first ended, so the seam is continuous), mean removed, unit deviation.
        var state: UInt64 = 0x5EED_B3D5
        func white() -> Double {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Double(state >> 11) / Double(1 << 53) * 2 - 1
        }
        let raw = (0..<n).map { _ in white() }
        let a = 1 - exp(-2 * Double.pi * 900 / sampleRate)
        var y = 0.0
        var air = [Double](repeating: 0, count: n)
        for pass in 0..<2 {
            for i in 0..<n {
                y += a * (raw[i] - y)
                if pass == 1 { air[i] = y }
            }
        }
        let mean = air.reduce(0, +) / Double(n)
        let variance = air.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Double(n)
        let scale = variance > 0 ? 1 / variance.squareRoot() : 0

        var out = [Double](repeating: 0, count: n)
        for i in 0..<n {
            let t = Double(i) / sampleRate
            let swell = 0.5 + 0.5 * breath(at: t)
            let breathOfAir: Double = (air[i] - mean) * scale * 0.5 * swell * swell
            out[i] = pad[i] * swell + breathOfAir
        }
        return normalized(out, peak: peak)
    }

    // MARK: The ting

    /// A short soft bell: D6 with a quiet octave and a trace of the twelfth, a 6 ms raised-cosine attack (it starts
    /// at exactly zero), a 120 ms decay, and the last 30 ms folded down so it ends at exactly zero.
    public static func renderTing(sampleRate: Double = 44_100, peak: Float = ThinkingSound.tingPeak) -> [Float] {
        let n = Int((0.55 * sampleRate).rounded())
        guard n > 1 else { return [] }
        let f = 1174.66
        var out = [Double](repeating: 0, count: n)
        let tail = 0.03 * sampleRate
        for i in 0..<n {
            let t = Double(i) / sampleRate
            let attack = 0.5 - 0.5 * cos(Double.pi * min(1, t / 0.006))
            let release = min(1, Double(n - 1 - i) / tail)
            let fold = 0.5 - 0.5 * cos(Double.pi * release)
            let w = 2 * Double.pi * f * t
            let fundamental: Double = sin(w) * exp(-t / 0.12)
            let octave: Double = 0.28 * sin(2 * w) * exp(-t / 0.055)
            let twelfth: Double = 0.10 * sin(3 * w) * exp(-t / 0.03)
            out[i] = (fundamental + octave + twelfth) * attack * fold
        }
        return normalized(out, peak: peak)
    }

    private static func normalized(_ samples: [Double], peak: Float) -> [Float] {
        let top = samples.reduce(0) { max($0, abs($1)) }
        guard top > 0 else { return samples.map { _ in 0 } }
        let k = Double(peak) / top
        return samples.map { Float($0 * k) }
    }
}

/// When the thinking sound starts, ducks, fades and stops.
///
/// | moment                                      | what happens                                          |
/// |---------------------------------------------|-------------------------------------------------------|
/// | thinking starts (Live / call)               | the ting, and the bed rises over 0.6 s                |
/// | a wait clip starts / ends                   | the bed dips to half under the voice / comes back     |
/// | the first `say` has its audio               | the bed fades out over 250 ms                         |
/// | the turn ends with nothing said             | the same fade                                         |
/// | interrupt, the owner speaks, hang up, leave | stops at once (a 20 ms ramp, never a click)           |
/// | thinking past 45 s                          | the bed fades out slowly (1.5 s) and stays quiet      |
public struct ThinkingBed: Sendable, Equatable {
    public enum Phase: Sendable, Equatable {
        case idle
        case playing(since: Date)
        /// Fading out; silent for good at `until`.
        case fading(until: Date)
    }

    public enum Input: Sendable, Equatable {
        case thinkingStarted
        /// A wait clip is talking (or not): the bed makes room.
        case clip(playing: Bool)
        /// The first spoken line of the turn has its audio.
        case sayReady
        case turnEnded
        /// Interrupt, the owner speaks, hang up, leaving Live, the connection dropped.
        case stop
        case tick
    }

    public enum Action: Sendable, Equatable {
        /// Begin: the ting too when `ting` (a bed that is already breathing is not restarted).
        case start(ting: Bool)
        /// Move the bed to `gain` (0...1) over `seconds`.
        case level(gain: Double, seconds: Double)
        /// Silence now (a few milliseconds of ramp) and let go of the sound.
        case stop
    }

    public var fadeSeconds = 0.25
    public var duckGain = 0.5
    public var duckSeconds = 0.3
    public var unduckSeconds = 0.6
    /// A bed never drones on: past this it fades away and the glow carries the wait.
    public var maxSeconds = 45.0
    public var longFadeSeconds = 1.5

    public private(set) var phase: Phase = .idle
    public private(set) var ducked = false

    public init() {}

    public var isActive: Bool { phase != .idle }

    public mutating func handle(_ input: Input, now: Date) -> [Action] {
        switch input {
        case .thinkingStarted:
            switch phase {
            case .playing: return []
            case .idle, .fading:
                phase = .playing(since: now)
                ducked = false
                return [.start(ting: true)]
            }
        case .clip(let playing):
            guard case .playing = phase, playing != ducked else { return [] }
            ducked = playing
            return [.level(gain: playing ? duckGain : 1, seconds: playing ? duckSeconds : unduckSeconds)]
        case .sayReady, .turnEnded:
            guard case .playing = phase else { return [] }
            phase = .fading(until: now.addingTimeInterval(fadeSeconds))
            return [.level(gain: 0, seconds: fadeSeconds)]
        case .stop:
            guard phase != .idle else { return [] }
            phase = .idle
            ducked = false
            return [.stop]
        case .tick:
            switch phase {
            case .idle:
                return []
            case .fading(let until):
                guard now >= until else { return [] }
                phase = .idle
                ducked = false
                return [.stop]
            case .playing(let since):
                guard now.timeIntervalSince(since) >= maxSeconds else { return [] }
                phase = .fading(until: now.addingTimeInterval(longFadeSeconds))
                return [.level(gain: 0, seconds: longFadeSeconds)]
            }
        }
    }
}
