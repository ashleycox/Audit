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
        try await matching(output, to: original, basis: .integrated).audio
    }

    @concurrent static func matching(_ output: AudioClip, to original: AudioClip,
                                     basis: ComparisonOptions.Basis) async throws -> (audio: AudioClip, gain: String) {
        let unchanged = (output, "Match unavailable")
        guard original.frameCount > 0, output.frameCount > 0 else { return unchanged }
        func adjusted(_ gain: Double, peak: Double, by unit: ComparisonOptions.Basis) throws -> (AudioClip, String) {
            guard gain.isFinite, peak.isFinite, peak > 0 else { return unchanged }
            let limited = min(gain, -20 * log10(peak))
            let level = limited.formatted(.number.precision(.fractionLength(1)))
            let suffix = limited < gain ? " dB (peak limit)" : " dB"
            return (try AudioEffects.gain(output, decibels: limited), "\(unit.rawValue) \(level)" + suffix)
        }
        // A BS.1770 reading requires at least one complete 400 ms block above the loudness gate.
        if basis == .integrated && [output, original].allSatisfy({ clip in
            (4_000...768_000).contains(clip.sampleRate) && clip.channelCount <= 8 && Double(clip.frameCount) / clip.sampleRate >= 0.4
        }) {
            let a = try LevelAnalysis.measure(original, loudness: true)
            let b = try LevelAnalysis.measure(output, loudness: true)
            if let target = a.level, let level = b.level, b.peak > 0 {
                return try adjusted(target - level, peak: b.peak, by: .integrated)
            }
        }
        // Ungated RMS works for short selections, quiet microphone inputs and discrete channel layouts.
        func rms(_ audio: AudioClip) async throws -> (level: Double, peak: Double) {
            let channels = try await SoundAnalysis.statistics(audio, range: 0..<audio.frameCount)
            let energy = channels.reduce(0.0) { $0 + $1.rms * $1.rms }
            return (sqrt(energy / Double(channels.count)), channels.map(\.peak).max() ?? 0)
        }
        let a = try await rms(original), b = try await rms(output)
        let left = basis == .peak ? a.peak : a.level
        let right = basis == .peak ? b.peak : b.level
        guard left > 0, right > 0 else { return unchanged }
        return try adjusted(20 * log10(left / right), peak: b.peak, by: basis == .peak ? .peak : .rms)
    }
}

/// Hosts share their transport but keep the existing command identities.
/// An original can still be heard while the processed settings need repair.
struct AuditionComparisonControls: View {
    let scope: String
    let previewID: String
    let mode: EffectAudition.Mode?
    @Binding var options: ComparisonOptions
    let detail: ComparisonStatus
    let available: Bool
    let originalAvailable: Bool
    var fixedLength = false
    var context: String?
    var busy = false
    var measurement: (() -> PreviewMeasurementView.Work)?
    var canMeasure = true
    let play: (Bool) -> Void
    let stop: () -> Void
    @AppStorage(PreviewMeasurements.effectsKey) private var showMeasurements = true
    @State private var work: PreviewMeasurementView.Work?
    @State private var original = false

    private var rack: Bool { scope == "Effects Rack" }
    private var playing: Bool { mode != nil || detail.preparing != nil }
    // Difference and Removed Noise have their own Play/Stop button.
    // Preview must remain a way back to the processed result at the
    // current listening point while that third version is playing.
    private var alternate: Bool { mode == .alternateNoiseOutput }
    private var previewing: Bool { playing && !alternate }
    private var originalID: String {
        switch scope {
        case "Effects Rack": "Play Original"
        case "Selection Plug-in Chain": "plugInChain.previewOriginal"
        case "Effect Chain": "effectChain.previewOriginal"
        default: "effect.previewOriginal"
        }
    }

    private func target(_ id: String, _ label: String) -> ShortcutTarget {
        .init(kind: "control", context: scope, name: id, action: "Activate", label: label)
    }

    private func listen(_ dry: Bool) {
        guard !busy, dry ? originalAvailable : available else { return }
        original = dry
        play(dry)
    }

    private func select(_ dry: Bool) {
        guard !busy, dry ? originalAvailable : available else { return }
        if playing {
            if mode != (dry ? .original : .processed) { listen(dry) }
        } else { original = dry }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 5) {
                Button(previewing ? "Stop" : "Preview", systemImage: previewing ? "stop.fill" : "play.fill") {
                    if previewing { stop() } else { listen(original && !alternate) }
                }
                .accessibilityIdentifier(previewID)
                .disabled(!previewing && (busy || !(original && !alternate ? originalAvailable : available)))
                .fixedSize()
                // Choosing the source before starting is silent. Changing
                // it during playback switches at the configured position.
                Picker("Preview source", selection: Binding<Bool?>(get: {
                    alternate ? nil : mode == nil ? original : mode == .original
                }, set: { if let dry = $0 { select(dry) } })) {
                    Text("Original").tag(true).disabled(!originalAvailable)
                    Text("Processed").tag(false).disabled(!available)
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize().disabled(busy)
                // AppKit exposes each segment as a radio button, but its
                // action cannot always be pressed on an inactive panel.
                .shortcutAction(target("Original", "Original"), enabled: originalAvailable && !busy) { select(true) }
                .shortcutAction(target("Processed", "Processed"), enabled: available && !busy) { select(false) }
                .shortcutAction(target("audition.switchAB", "Switch A/B"), enabled: available && originalAvailable && !busy) {
                    listen(mode == .processed)
                }
                .shortcutAction(target(originalID, "Play Original"), enabled: !busy && (originalAvailable || mode == .original)) {
                    if mode == .original { stop() } else { listen(true) }
                }
                Spacer(minLength: 0)
                Toggle("Match loudness", isOn: $options.match)
                    .accessibilityIdentifier(rack ? "Match loudness" : "audition.matchLoudness")
                    .accessibilityLabel("Match preview loudness")
                    .helpTag("Match the listening level without changing the applied gain.")
                    .disabled(busy)
                ComparisonMenu(options: $options, fixedLength: fixedLength, context: context)
                    .disabled(busy)
                if showMeasurements, let measurement {
                    Button("Measure A/B", systemImage: "chart.bar.xaxis") { work = measurement() }
                        .labelStyle(.iconOnly)
                        .accessibilityIdentifier("audition.measureAB")
                        .helpTag("Compare original and processed levels before loudness matching.")
                        .disabled(!available || !canMeasure || busy)
                }
            }
            .controlSize(.small)
            if let description = detail.text {
                Text(description).font(.callout).monospacedDigit().fixedSize(horizontal: false, vertical: true)
            }
        }
        .sheet(isPresented: Binding(get: { work != nil }, set: { if !$0 { work = nil } })) {
            if let work { PreviewMeasurementView(title: "A/B Measurements", work: work) }
        }
    }
}
