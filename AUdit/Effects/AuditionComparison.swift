import Foundation
import SwiftUI

@MainActor final class AuditionPlayback {
    let player: any WaveformPlayback
    private var rate: Double?
    init(_ player: any WaveformPlayback = AudioTransport()) { self.player = player }

    var position: Double? {
        guard player.isRunning, let rate else { return nil }
        return Double(player.currentFrame) / rate
    }

    // Comparison clips may have different rates or lengths. Preserve elapsed time when
    // switching versions and fall back to a legal playback position when needed.
    func start(_ audio: AudioClip, continuing: Bool, loop: Bool, fallbackTime: Double? = nil, pause: Double = 0) throws {
        let elapsed = continuing ? (position ?? fallbackTime ?? 0) : 0
        let frame = Int(min(Double(Int.max / 2), max(0, elapsed * audio.sampleRate)).rounded())
        let end = audio.frameCount
        guard end > 0 else { throw ToolFailure.problem("There is no audio in this preview.") }
        let start = loop ? frame % end : min(frame, end - 1)
        let sequence = loop ? try PlaybackSequence.repeating([0..<end], count: 0,
            pauseFrames: Int((audio.sampleRate * pause).rounded())).seeking(to: start, after: 0) : nil
        try player.start(audio, at: start, rate: 1, until: end, selectedChannels: nil, sequence: sequence)
        rate = audio.sampleRate
    }

    @concurrent static func match(_ output: AudioClip, to original: AudioClip) async throws -> AudioClip {
        guard original.frameCount > 0, output.frameCount > 0 else { return output }
        // A BS.1770 reading requires at least one complete 400 ms block above the loudness gate.
        if [output, original].allSatisfy({ clip in
            (4_000...768_000).contains(clip.sampleRate) && clip.channelCount <= 8 && Double(clip.frameCount) / clip.sampleRate >= 0.4
        }) {
            let a = try LevelAnalysis.measure(original, loudness: true)
            let b = try LevelAnalysis.measure(output, loudness: true)
            if let target = a.level, let level = b.level, b.peak > 0 {
                return try AudioEffects.gain(output, decibels: min(target - level, -20 * log10(b.peak)))
            }
        }
        // Ungated RMS works for short selections, quiet microphone inputs and discrete channel layouts.
        func rms(_ audio: AudioClip) async throws -> (level: Double, peak: Double) {
            let channels = try await SoundAnalysis.statistics(audio, range: 0..<audio.frameCount)
            let energy = channels.reduce(0.0) { $0 + $1.rms * $1.rms }
            return (sqrt(energy / Double(channels.count)), channels.map(\.peak).max() ?? 0)
        }
        let a = try await rms(original), b = try await rms(output)
        guard a.level > 0, b.level > 0, b.peak > 0 else { return output }
        return try AudioEffects.gain(output, decibels: min(20 * log10(a.level / b.level), -20 * log10(b.peak)))
    }
}

struct AuditionComparisonControls: View {
    let mode: EffectAudition.Mode?
    @Binding var match: Bool
    let available: Bool
    var processedLabel = "Processed"
    var alternateLabel = "Removed Noise"
    var measurement: (() -> PreviewMeasurementView.Work)?
    var canMeasure = true
    let toggle: () -> Void
    @AppStorage(PreviewMeasurements.effectsKey) private var showMeasurements = true
    @State private var work: PreviewMeasurementView.Work?

    private var status: String {
        switch mode {
        case .original: "Original"
        case .processed: processedLabel
        case .alternateNoiseOutput: alternateLabel
        case nil: "Stopped"
        }
    }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack { controls }
            VStack(alignment: .leading) { controls }
        }
        .sheet(isPresented: Binding(get: { work != nil }, set: { if !$0 { work = nil } })) {
            if let work { PreviewMeasurementView(title: "A/B Measurements", work: work) }
        }
    }

    @ViewBuilder private var controls: some View {
            Button("Switch A/B", action: toggle).disabled(!available)
                .accessibilityIdentifier("audition.switchAB")
                .accessibilityValue(status)
                .helpTag("Switch between the original and processed audio at the current playback position.")
            if mode != nil {
                Text(status).font(.callout)
                    .foregroundStyle(.secondary).accessibilityHidden(true)
            }
            Toggle("Match preview loudness", isOn: $match)
                .accessibilityIdentifier("audition.matchLoudness")
                .helpTag("Adjust the listening level for comparison.")
            if showMeasurements, let measurement {
                Button("Measure A/B") { work = measurement() }.disabled(!available || !canMeasure)
                    .accessibilityIdentifier("audition.measureAB")
                    .helpTag("Compare the original and processed levels without adjusting preview loudness.")
            }
    }
}
