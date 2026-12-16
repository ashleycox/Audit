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
    var meters = RecordingMeters()
    var compact = false

    var body: some View {
        let current = meters.current
        let profile = current.profile
        let value = current.values.isEmpty ? peak : current.loudest
        // The live signal can still include a channel whose hold was
        // just cleared. Only the capture history can supply a held value.
        let held = meters.hold
        VStack(alignment: .leading, spacing: 4) {
            if !compact {
                let caption = held.map { "Hold " + profile.label($0) } ?? "No hold"
                LabeledContent("Recording level · " + profile.measurementName, value: caption)
                    .monospacedDigit().font(.callout)
                    .accessibilityElement(children: .ignore).accessibilityHidden(true)
            }
            EditorPeakMeter(name: "Recording level", shortName: compact ? "In" : nil,
                            current: value, held: held, showsNumber: true, profile: profile,
                            liveOverload: peak >= 1 || !current.overloads.isEmpty, heldOverload: meters.clipped)
        }
    }
}

struct RecordingHealthView: View {
    let readings: RecordingReadings

    private func time(_ seconds: Double) -> String {
        Duration.seconds(seconds).formatted(.time(pattern: .hourMinuteSecond))
    }

    var body: some View {
        let times = "Elapsed \(time(readings.elapsed)) · Written \(time(readings.written))"
        VStack(alignment: .leading, spacing: 2) {
            Text(times).monospacedDigit()
            if let free = readings.available, let remaining = readings.remaining {
                Text("\(free.formatted(.byteCount(style: .file))) free · \(time(remaining)) to reserve")
                    .foregroundStyle(.secondary)
            }
            if let reason = readings.interruption {
                Label(reason, systemImage: "exclamationmark.triangle")
            }
        }
        .font(.callout)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
    }
}
