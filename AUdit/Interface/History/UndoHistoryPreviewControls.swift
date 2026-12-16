import SwiftUI

struct UndoHistoryPreviewControls: View {
    @Bindable var model: UndoHistoryBrowserModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if model.latestPreviewStart > 0 && !model.passage.isEmpty {
                HStack(spacing: 12) {
                    Slider(value: $model.previewStart, in: 0...model.latestPreviewStart) {
                        Text("Preview Start")
                    }
                    .disabled(!model.documentReady)
                    .accessibilityIdentifier("history.previewStart")
                    .accessibilityValue(model.previewStart.formatted(.number.precision(.fractionLength(0...3))) + " seconds")

                    Text(interval)
                        .font(.callout.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .accessibilityLabel("Preview from \(time(model.passage.lowerBound)) to \(time(model.passage.upperBound))")
                }
            }

            HStack(spacing: 8) {
                Button("Play Selected", systemImage: "play.fill", action: model.playSelected)
                    .disabled(!model.canPlay(.selected))
                    .accessibilityIdentifier("history.playSelected")
                Button("Play Current", systemImage: "play.fill", action: model.playCurrent)
                    .disabled(!model.canPlay(.current))
                    .accessibilityIdentifier("history.playCurrent")
                Button("Stop Preview", systemImage: "stop.fill", action: model.stopPreview)
                    .disabled(model.preview.side == nil)
                    .accessibilityIdentifier("history.stop")
            }

            Text(status)
                .font(.callout)
                .foregroundStyle(.secondary)
                .lineLimit(2, reservesSpace: true)
        }
    }

    // Describe preparation, playback and the interval in text so the waveform cursor is
    // optional feedback.
    private var status: String {
        if let error = model.preview.error { return error }
        if let side = model.preview.side {
            let version = side == .selected ? "selected version" : "current version"
            let position = model.preview.playbackTime.map { " · " + time($0) } ?? ""
            let text = model.preview.isPreparing ? "Preparing \(version)…" : "Playing \(version)" + position
            return [text, model.difference?.missingTail].compactMap { $0 }.joined(separator: ". ")
        }
        if model.passage.isEmpty { return "There’s no audio to preview." }
        if model.isComparing && model.documentReady {
            if !model.canPlay(.selected) { return "The selected version has no audio at this time." }
            if !model.canPlay(.current) { return "The current version has no audio at this time." }
        }
        if let warning = model.difference?.missingTail { return warning }
        if model.latestPreviewStart == 0 { return "Preview \(interval)" }
        return ""
    }

    private var interval: String { "\(time(model.passage.lowerBound)) – \(time(model.passage.upperBound))" }

    private func time(_ seconds: Double) -> String {
        Duration.seconds(seconds).formatted(.time(pattern: .minuteSecond(padMinuteToLength: 1, fractionalSecondsLength: 3)))
    }
}
