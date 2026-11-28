import SwiftUI

/// `-mockBedProbe 1` (UI test hook, simulator only): builds a real `AudioHub`, starts the thinking sound, reads the
/// engine's own output meter while the bed plays and after it faded, and says what it saw. Mock runs never open the
/// audio engine otherwise, so this is the one place CI runs the source node, the graph and the fades for real.
@MainActor
enum ThinkingBedProbe {
    static func run() async -> String {
        let hub = AudioHub()
        guard hub.ensureRunning() else { return "bed: engine did not start" }
        hub.startThinkingSound(ting: true)
        try? await Task.sleep(for: .milliseconds(1400))
        let during = hub.outputLevel.value
        hub.setThinkingSound(gain: 0, over: 0.25)
        try? await Task.sleep(for: .milliseconds(700))
        let after = hub.outputLevel.value
        hub.stopThinkingSound()
        hub.suspend()
        return String(format: "bed: engine ok during %.3f after %.3f", during, after)
    }
}

/// Invisible to the eye, readable by the UI test.
struct ThinkingBedProbeText: View {
    @State private var result = "bed: running"

    var body: some View {
        Text(verbatim: result)
            .font(.caption2)
            .opacity(0.02)
            .accessibilityIdentifier("bed.probe")
            .allowsHitTesting(false)
            .task { result = await ThinkingBedProbe.run() }
    }
}
