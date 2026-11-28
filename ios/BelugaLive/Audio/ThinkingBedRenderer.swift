import AVFoundation
import Synchronization
import BelugaCore

/// The thinking bed (PROTOCOL section 21), played by an `AVAudioSourceNode`: one seamless loop of exactly one breath
/// (`ThinkingSound.renderBed`, made once) read in a circle, with the gain moved a sample at a time on the audio
/// thread. That is what keeps it smooth: a fade is a one-pole glide per sample (never a stepped volume), a stop is a
/// 20 ms glide, and the loop's phase never jumps, so the bed keeps breathing with the glow while its level changes.
///
/// The main actor only writes three atomics (target gain, glide time, epoch). The render block touches nothing else
/// shared and never allocates or locks.
///
/// - `begin` starts a breath from its quiet point (the glow's lowest point) and glides up.
/// - `set` moves the target (a fade, a duck).
/// - `silence` glides to zero in 20 ms.
/// - `reset` is for an engine that stopped or is gone: the next render starts from nothing, no glide.
final class ThinkingBedRenderer: @unchecked Sendable {
    private let loop: UnsafeMutablePointer<Float>
    private let count: Int
    private let sampleRate: Double

    // Main actor -> render thread.
    private let targetBits = Atomic<UInt32>(0)
    private let secondsBits = Atomic<UInt32>(Float(0.02).bitPattern)
    private let epoch = Atomic<Int>(0)

    // Render thread only.
    private var seenEpoch = 0
    private var position = 0
    private var gain: Float = 0
    private var elapsed: Double = 0

    init(sampleRate: Double) {
        self.sampleRate = sampleRate
        let samples = ThinkingSound.renderBed(sampleRate: sampleRate)
        count = max(1, samples.count)
        loop = .allocate(capacity: count)
        loop.initialize(repeating: 0, count: count)
        samples.withUnsafeBufferPointer { src in
            if let base = src.baseAddress { loop.update(from: base, count: src.count) }
        }
    }

    deinit { loop.deallocate() }

    func begin(rise seconds: Double) {
        set(target: 1, seconds: seconds)
        _ = epoch.wrappingAdd(1, ordering: .sequentiallyConsistent)
    }

    func set(target: Double, seconds: Double) {
        targetBits.store(Float(max(0, min(1, target))).bitPattern, ordering: .relaxed)
        secondsBits.store(Float(max(0, seconds)).bitPattern, ordering: .relaxed)
    }

    func silence() { set(target: 0, seconds: 0.02) }

    func reset() {
        set(target: 0, seconds: 0)
        _ = epoch.wrappingAdd(1, ordering: .sequentiallyConsistent)
    }

    /// The node: built in a nonisolated context so the closure carries no actor, whatever thread the engine calls it on.
    nonisolated static func makeNode(_ renderer: ThinkingBedRenderer, format: AVAudioFormat) -> AVAudioSourceNode {
        AVAudioSourceNode(format: format) { isSilence, _, frames, output in
            renderer.render(isSilence: isSilence, frames: Int(frames), output: output)
        }
    }

    private func render(isSilence: UnsafeMutablePointer<ObjCBool>, frames: Int, output: UnsafeMutablePointer<AudioBufferList>) -> OSStatus {
        let list = UnsafeMutableAudioBufferListPointer(output)
        let target = Float(bitPattern: targetBits.load(ordering: .relaxed))
        let seconds = Float(bitPattern: secondsBits.load(ordering: .relaxed))
        let e = epoch.load(ordering: .sequentiallyConsistent)
        if e != seenEpoch {
            seenEpoch = e
            position = 0
            elapsed = 0
            if target == 0 { gain = 0 }
        }
        let goal = target * Float(ThinkingSound.taper(after: elapsed))

        guard let first = list.first, let out = first.mData?.assumingMemoryBound(to: Float.self) else { return noErr }
        let n = min(frames, Int(first.mDataByteSize) / MemoryLayout<Float>.size)

        if gain == 0, goal == 0 {
            isSilence.pointee = true
            for buffer in list { if let data = buffer.mData { memset(data, 0, Int(buffer.mDataByteSize)) } }
            return noErr
        }

        // One-pole glide: 98 % of the way in `seconds` (time constant seconds / 4). 0 s is a jump.
        let k: Float = seconds < 0.0005 ? 1 : Float(1 - exp(-4 / (Double(seconds) * sampleRate)))
        var g = gain
        var p = position
        for i in 0..<n {
            g += (goal - g) * k
            out[i] = loop[p] * g
            p += 1
            if p == count { p = 0 }
        }
        // Below a ten-thousandth of a bed that peaks near -23 dBFS there is nothing left to hear: land on zero.
        if goal == 0, g < 0.0001 { g = 0 }
        gain = g
        position = p
        elapsed += Double(n) / sampleRate
        // Any further channel gets the same signal.
        if list.count > 1 {
            for j in 1..<list.count {
                if let data = list[j].mData { memcpy(data, out, min(n, Int(list[j].mDataByteSize) / MemoryLayout<Float>.size) * MemoryLayout<Float>.size) }
            }
        }
        return noErr
    }
}
