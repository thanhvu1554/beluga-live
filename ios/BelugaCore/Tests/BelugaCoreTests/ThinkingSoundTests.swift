import Foundation
import Testing
@testable import BelugaCore

/// The thinking sound (PROTOCOL section 21): the decision machine on a fake clock, and the two synthesized sounds.
@Suite struct ThinkingBedTests {
    func at(_ s: TimeInterval) -> Date { Date(timeIntervalSinceReferenceDate: s) }

    @Test func startsWithATingOnce() {
        var m = ThinkingBed()
        #expect(m.handle(.thinkingStarted, now: at(0)) == [.start(ting: true)])
        #expect(m.phase == .playing(since: at(0)))
        // A second "thinking" while the bed breathes does not ting again or restart it.
        #expect(m.handle(.thinkingStarted, now: at(1)) == [])
        #expect(m.phase == .playing(since: at(0)))
    }

    @Test func firstSayFadesTheBedOverTwoFiftyMilliseconds() {
        var m = ThinkingBed()
        _ = m.handle(.thinkingStarted, now: at(0))
        #expect(m.handle(.sayReady, now: at(5)) == [.level(gain: 0, seconds: 0.25)])
        #expect(m.phase == .fading(until: at(5.25)))
        #expect(m.handle(.tick, now: at(5.2)) == [])
        #expect(m.handle(.tick, now: at(5.25)) == [.stop])
        #expect(m.phase == .idle)
        // The next say of the turn finds nothing to fade.
        #expect(m.handle(.sayReady, now: at(6)) == [])
    }

    @Test func sayWithoutThinkingDoesNothing() {
        var m = ThinkingBed()
        #expect(m.handle(.sayReady, now: at(0)) == [])
        #expect(m.handle(.turnEnded, now: at(0)) == [])
        #expect(m.handle(.stop, now: at(0)) == [])
        #expect(m.handle(.tick, now: at(1)) == [])
    }

    @Test func turnEndWithNothingSaidFadesTheSameWay() {
        var m = ThinkingBed()
        _ = m.handle(.thinkingStarted, now: at(0))
        #expect(m.handle(.turnEnded, now: at(2)) == [.level(gain: 0, seconds: 0.25)])
    }

    @Test func stopIsImmediateFromPlayingAndFromFading() {
        var m = ThinkingBed()
        _ = m.handle(.thinkingStarted, now: at(0))
        #expect(m.handle(.stop, now: at(1)) == [.stop])
        #expect(m.phase == .idle)
        #expect(m.handle(.stop, now: at(1.1)) == [])

        _ = m.handle(.thinkingStarted, now: at(2))
        _ = m.handle(.sayReady, now: at(3))
        // Barge-in during the fade: silence now instead of waiting out the tail.
        #expect(m.handle(.stop, now: at(3.1)) == [.stop])
        #expect(m.phase == .idle)
        // The fade's own end no longer fires anything.
        #expect(m.handle(.tick, now: at(3.3)) == [])
    }

    @Test func aWaitClipMakesRoomAndGivesItBack() {
        var m = ThinkingBed()
        _ = m.handle(.thinkingStarted, now: at(0))
        #expect(m.handle(.clip(playing: false), now: at(3)) == [])
        #expect(m.handle(.clip(playing: true), now: at(3.05)) == [.level(gain: 0.5, seconds: 0.3)])
        #expect(m.handle(.clip(playing: true), now: at(3.10)) == [])
        #expect(m.handle(.clip(playing: false), now: at(5)) == [.level(gain: 1, seconds: 0.6)])
        #expect(m.handle(.clip(playing: false), now: at(5.05)) == [])
    }

    @Test func aClipDoesNotTouchABedThatIsFadingOrGone() {
        var m = ThinkingBed()
        #expect(m.handle(.clip(playing: true), now: at(0)) == [])
        _ = m.handle(.thinkingStarted, now: at(1))
        _ = m.handle(.sayReady, now: at(2))
        // The hold for a clip that is finishing its sentence must not bring the bed back up.
        #expect(m.handle(.clip(playing: true), now: at(2.05)) == [])
        #expect(m.handle(.clip(playing: false), now: at(3)) == [])
    }

    @Test func aNewTurnAfterTheFadeStartsAgainWithATing() {
        var m = ThinkingBed()
        _ = m.handle(.thinkingStarted, now: at(0))
        _ = m.handle(.clip(playing: true), now: at(1))
        _ = m.handle(.sayReady, now: at(2))
        _ = m.handle(.tick, now: at(2.3))
        #expect(m.handle(.thinkingStarted, now: at(10)) == [.start(ting: true)])
        // Starting again is not ducked, whatever the last turn left behind.
        #expect(m.ducked == false)
        #expect(m.handle(.clip(playing: true), now: at(10.5)) == [.level(gain: 0.5, seconds: 0.3)])
    }

    @Test func aNewThinkingDuringAFadeRestartsTheBed() {
        var m = ThinkingBed()
        _ = m.handle(.thinkingStarted, now: at(0))
        _ = m.handle(.sayReady, now: at(1))
        #expect(m.handle(.thinkingStarted, now: at(1.1)) == [.start(ting: true)])
        #expect(m.phase == .playing(since: at(1.1)))
        // The old fade's end must not silence the new bed.
        #expect(m.handle(.tick, now: at(1.3)) == [])
    }

    @Test func aBedNeverDronesOnPastFortyFiveSeconds() {
        var m = ThinkingBed()
        _ = m.handle(.thinkingStarted, now: at(0))
        #expect(m.handle(.tick, now: at(44.9)) == [])
        #expect(m.handle(.tick, now: at(45)) == [.level(gain: 0, seconds: 1.5)])
        #expect(m.handle(.tick, now: at(46)) == [])
        #expect(m.handle(.tick, now: at(46.5)) == [.stop])
        #expect(m.phase == .idle)
    }
}

@Suite struct ThinkingSoundSynthTests {
    @Test func breathMatchesTheGlow() {
        // The glow is (sin(t * 2π / 2.4 - π/2) + 1) / 2.
        for t in stride(from: 0.0, through: 4.8, by: 0.17) {
            let glow = (sin(t * 2 * .pi / 2.4 - .pi / 2) + 1) / 2
            #expect(abs(ThinkingSound.breath(at: t) - glow) < 1e-12)
        }
        #expect(ThinkingSound.breath(at: 0) == 0)
        #expect(abs(ThinkingSound.breath(at: 1.2) - 1) < 1e-12)
    }

    @Test func taperSinksAndSettles() {
        #expect(ThinkingSound.taper(after: 0) == 1)
        #expect(ThinkingSound.taper(after: 10) < 0.75)
        #expect(ThinkingSound.taper(after: 10) > 0.65)
        #expect(ThinkingSound.taper(after: 600) >= 0.55)
        #expect(ThinkingSound.taper(after: 600) < 0.56)
        #expect(ThinkingSound.taper(after: -3) == 1)
    }

    @Test func bedIsOneBreathLongAndQuiet() {
        let bed = ThinkingSound.renderBed(sampleRate: 44_100)
        #expect(bed.count == 105_840)
        #expect(bed.allSatisfy { $0.isFinite })
        let peak = bed.map { abs($0) }.max() ?? 0
        #expect(abs(peak - ThinkingSound.bedPeak) < 1e-6)
        #expect(peak < 0.08)
        // Not a hiss and not silence: the average level is a clear fraction of the peak.
        let rms = (bed.reduce(0) { $0 + $1 * $1 } / Float(bed.count)).squareRoot()
        #expect(rms > peak * 0.15)
        #expect(rms < peak * 0.7)
    }

    @Test func bedLoopsWithoutAClick() {
        for rate in [44_100.0, 48_000.0] {
            let bed = ThinkingSound.renderBed(sampleRate: rate)
            // The step from the last sample back to the first is no bigger than the steps inside the loop.
            var biggest: Float = 0
            for i in 1..<bed.count { biggest = max(biggest, abs(bed[i] - bed[i - 1])) }
            let seam = abs(bed[0] - bed[bed.count - 1])
            #expect(seam <= biggest * 1.05, "seam \(seam) vs \(biggest) at \(rate)")
            // And it starts and ends at the quiet point of the swell.
            #expect(abs(bed[0]) < ThinkingSound.bedPeak * 0.2)
        }
    }

    @Test func bedBreathesWithTheGlow() {
        let sr = 44_100.0
        let bed = ThinkingSound.renderBed(sampleRate: sr)
        func rms(_ from: Double, _ to: Double) -> Float {
            let a = Int(from * sr), b = Int(to * sr)
            return (bed[a..<b].reduce(0) { $0 + $1 * $1 } / Float(b - a)).squareRoot()
        }
        let low = rms(0, 0.2), high = rms(1.1, 1.3), lowAgain = rms(2.2, 2.4)
        #expect(high > low * 2)
        #expect(high > lowAgain * 2)
    }

    @Test func bedHasNoDCOffset() {
        let bed = ThinkingSound.renderBed()
        let mean = bed.reduce(0, +) / Float(bed.count)
        #expect(abs(mean) < ThinkingSound.bedPeak * 0.02)
    }

    @Test func tingStartsAndEndsAtZero() {
        let ting = ThinkingSound.renderTing(sampleRate: 44_100)
        #expect(ting.count == 24_255)
        #expect(ting.first == 0)
        #expect(ting.last == 0)
        #expect(ting.allSatisfy { $0.isFinite })
        let peak = ting.map { abs($0) }.max() ?? 0
        #expect(abs(peak - ThinkingSound.tingPeak) < 1e-6)
        // No sample-to-sample jump anywhere: the biggest step is a small part of the peak.
        var biggest: Float = 0
        for i in 1..<ting.count { biggest = max(biggest, abs(ting[i] - ting[i - 1])) }
        #expect(biggest < peak * 0.35)
    }

    @Test func tingRingsOutAndIsShort() {
        let sr = 44_100.0
        let ting = ThinkingSound.renderTing(sampleRate: sr)
        func peak(_ from: Double, _ to: Double) -> Float {
            ting[Int(from * sr)..<Int(to * sr)].map { abs($0) }.max() ?? 0
        }
        // The body is in the first moments and the tail is nearly gone before the end.
        #expect(peak(0, 0.05) > peak(0.3, 0.4) * 4)
        #expect(peak(0.5, 0.55) < ThinkingSound.tingPeak * 0.02)
        #expect(Double(ting.count) / sr < 0.6)
    }
}
