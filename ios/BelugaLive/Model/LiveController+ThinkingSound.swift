import Foundation
import BelugaCore

// The sound of thinking (PROTOCOL section 21): a soft "ting" and a very quiet bed that breathes with the glow while
// the tutor thinks in Live or a call. Never in chat. `ThinkingBed` (BelugaCore) decides; `AudioHub` plays. It rides on
// the same moments as the wait clips (`waitClip(_:)`), so the two never disagree about when a turn begins or ends.
extension LiveController {

    /// Whether this app can make the sound right now (a real engine, Live or a call).
    var thinkingSoundWanted: Bool { !isMock && mode == .live && audio != nil }

    func thinkingSound(_ input: ThinkingBed.Input) {
        runThinkingSound(thinkingBed.handle(input, now: Date()))
    }

    /// Every 50 ms with the ticker: the bed makes room while a wait clip talks, and a fade runs out.
    func tickThinkingSound(_ now: Date) {
        guard thinkingBed.isActive else { return }
        runThinkingSound(thinkingBed.handle(.clip(playing: waitClips.playingId != nil), now: now))
        runThinkingSound(thinkingBed.handle(.tick, now: now))
    }

    private func runThinkingSound(_ actions: [ThinkingBed.Action]) {
        guard let audio else { return }
        for action in actions {
            switch action {
            case .start(let ting):
                guard thinkingSoundWanted else { _ = thinkingBed.handle(.stop, now: Date()); continue }
                audio.startThinkingSound(ting: ting)
            case let .level(gain, seconds):
                audio.setThinkingSound(gain: gain, over: seconds)
            case .stop:
                audio.stopThinkingSound()
            }
        }
    }
}
