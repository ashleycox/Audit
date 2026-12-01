import CoreAudio
import SwiftUI

struct RecordingLeadInView: View {
    let schedule: RecordingLeadIn.Schedule?
    var preparing = "Preparing recording…"
    @AppStorage(RecordingLeadIn.countdownKey) private var showCountdown = true

    var body: some View {
        if showCountdown, let schedule {
            SwiftUI.TimelineView(.periodic(from: .now, by: 0.1)) { _ in
                // Use the audio host clock for countdown text. The SwiftUI timer only refreshes the
                // view, while the capture gate controls when punch-in occurs.
                let phase = phaseText(schedule.phase(at: AudioGetCurrentHostTime()))
                Text(phase)
                    .font(.headline.monospacedDigit()).fixedSize(horizontal: false, vertical: true)
                    .accessibilityLabel("Recording countdown").accessibilityValue(phase)
            }
            .accessibilityIdentifier("recording.countdown")
            .helpTag("Shows the countdown and pre-roll before the input starts recording.")
        } else { Text(preparing).foregroundStyle(.secondary) }
    }

    private func phaseText(_ phase: RecordingLeadIn.Schedule.Phase) -> String {
        switch phase {
        case .preparing: preparing
        case .countIn(let beats): beats == 1 ? "Count-in: 1 beat" : "Count-in: \(beats) beats"
        case .preRoll(let seconds): seconds == 1 ? "Pre-roll: 1 second" : "Pre-roll: \(seconds) seconds"
        case .awaitingInput: "Waiting for recorded audio…"
        }
    }
}

struct RecordingInputWarningsView: View {
    let warnings: [String]
    @AppStorage(RecordingWarningOptions.showLiveKey) private var showWarnings = true

    var body: some View {
        if showWarnings, !warnings.isEmpty {
            ScrollView {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(warnings, id: \.self) { warning in
                        Label(warning, systemImage: "exclamationmark.triangle")
                            .font(.callout.weight(.semibold))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.frame(idealHeight: min(96, CGFloat(warnings.count) * 24), maxHeight: 96)
                .accessibilityLabel("Recording input warnings")
                .helpTag("Warnings stay visible for this take. Review their times after stopping.")
        }
    }
}

struct RecordingInputPeakView: View {
    let peak: Float

    var body: some View {
        let level = ChannelLevels.label(peak) + " dBFS"
        LabeledContent("Recording input peak", value: level)
            .monospacedDigit().helpTag("Read the highest input peak since the last meter update.")
        // The accessible level is already expressed in dBFS above. Hide the visual gauge from the
        // accessibility tree to avoid a second reading in different units.
        ProgressView(value: Double(min(1, max(0, peak)))).accessibilityHidden(true)
    }
}
