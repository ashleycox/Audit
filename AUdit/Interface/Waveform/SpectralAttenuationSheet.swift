import Observation
import SwiftUI

struct SpectralAttenuationSheet: View {
    static let title = "Attenuate Spectral Selection"
    static let shortcutTargets: Set<ShortcutTarget> = Set([
        ("spectralAttenuation.harmonics", "Harmonics", "Focus"),
        ("spectralAttenuation.follow", "Follow frequency drift", "Activate"),
        ("spectralAttenuation.fill", "Reconstruct from nearby audio", "Activate"),
        ("spectralAttenuation.solo", "Harmonic to audition", "Activate"),
        ("spectralAttenuation.hear", "Hear Harmonic", "Activate"),
        ("spectralAttenuation.amount", "Attenuation (dB)", "Focus"),
        ("spectralAttenuation.band", "Solo Selected", "Activate"),
        ("spectralAttenuation.remainder", "Remainder", "Activate"),
        ("spectralAttenuation.original", "Original", "Activate"),
        ("spectralAttenuation.processed", "Processed", "Activate"),
        ("spectralAttenuation.removed", "Removed Signal", "Activate"),
        ("spectralAttenuation.stop", "Stop", "Activate"),
        ("spectralAttenuation.cancel", "Cancel", "Activate"),
        ("spectralAttenuation.apply", "Apply", "Activate")
    ].map { ShortcutTarget(kind: "control", context: title, name: $0.0, action: $0.2, label: $0.1) })

    private struct Input {
        let source: AudioClip
        let selection: SpectralSelection
        let channel: Int
        let previewFrames: Range<Int>
        let loopPreview: Bool
    }

    let session: EditorSession
    @State private var input: Input
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focusAmount: Bool
    @State private var amount = SpectralSelectionSheet.frequencyText(SpectralAttenuation.defaultDecibels)
    @State private var player = SpectralAuditionPlayer()
    @State private var harmonics = "1"
    @State private var solo = 1
    @State private var follow = false
    @State private var fill = false

    private var orders: [Int] {
        let words = harmonics.split(whereSeparator: { $0.isWhitespace || $0 == "," })
        let values = Set(words.compactMap { Int($0) })
        guard values.count == words.count, values.allSatisfy({ (1...32).contains($0) }) else { return [] }
        return values.sorted()
    }

    init(session: EditorSession, selection: SpectralSelection) {
        self.session = session
        let source = session.clip
        let options = EffectPreviewOptions(defaults: session.defaults)
        let preview = options.range(count: selection.frames.count, rate: source.sampleRate,
                                    playhead: session.position - selection.frames.lowerBound,
                                    maximumSeconds: SpectralAttenuation.maximumPreviewSeconds)
        let previewFrames = (selection.frames.lowerBound + preview.lowerBound)..<(selection.frames.lowerBound + preview.upperBound)
        _input = State(initialValue: Input(source: source, selection: selection, channel: session.spectrogramChannel,
                                          previewFrames: previewFrames, loopPreview: options.loop))
    }

    private var request: SpectralAttenuation? {
        guard let decibels = SpectralSelectionSheet.frequency(amount) else { return nil }
        let work = SpectralAttenuation(selection: input.selection, channel: input.channel, decibels: decibels,
                                       repair: SpectralRepair(reconstruct: fill, follow: follow, harmonics: Set(orders)))
        return work.isValid(in: input.source) ? work : nil
    }

    private var canUseSource: Bool {
        session.clip.sampleIdentity == input.source.sampleIdentity && session.spectrogramChannel == input.channel
            && session.spectralSelection == input.selection && session.canPerform(.attenuateSpectralSelection)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(Self.title).font(.headline).accessibilityAddTraits(.isHeader)
            Text(summary)
            SpectralLimitsView(limits: SpectralLimits(selection: input.selection, rate: input.source.sampleRate,
                channel: input.channel, options: SpectrogramOptions(session.defaults)))
            Form {
                TextField("Attenuation (dB)", text: $amount)
                    .focused($focusAmount)
                    .accessibilityIdentifier("spectralAttenuation.amount")
                TextField("Harmonics", text: $harmonics)
                    .accessibilityIdentifier("spectralAttenuation.harmonics")
                    .helpTag("Enter harmonic numbers from 1 to 32 separated by spaces. 1 is the selected band.")
                Toggle("Follow frequency drift", isOn: $follow)
                    .accessibilityIdentifier("spectralAttenuation.follow")
                Toggle("Reconstruct from nearby audio", isOn: $fill)
                    .accessibilityIdentifier("spectralAttenuation.fill")
            }
            HStack {
                Picker("Harmonic to audition", selection: $solo) {
                    ForEach(orders.isEmpty ? [solo] : orders, id: \.self) { order in
                        Text(String(order)).tag(order)
                    }
                }.accessibilityIdentifier("spectralAttenuation.solo")
                Button("Hear Harmonic") {
                    guard var one = request, orders.contains(solo), canUseSource else { return }
                    one.repair.harmonics = [solo]
                    one.repair.reconstruct = false
                    one = SpectralAttenuation(selection: one.selection, channel: one.channel, decibels: 60, repair: one.repair)
                    session.halt()
                    player.play(.removed, request: one, clip: input.source, frames: input.previewFrames, loop: input.loopPreview)
                }
                .disabled(request == nil || !canUseSource || !orders.contains(solo))
                .accessibilityIdentifier("spectralAttenuation.hear")
            }
            if request == nil {
                Text(validation).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                forAudition(.solo, identifier: "spectralAttenuation.band")
                forAudition(.remainder, identifier: "spectralAttenuation.remainder")
            }
            HStack {
                forAudition(.original, identifier: "spectralAttenuation.original")
                forAudition(.processed, identifier: "spectralAttenuation.processed")
                forAudition(.removed, identifier: "spectralAttenuation.removed")
                Button("Stop") { player.stop() }
                    .accessibilityIdentifier("spectralAttenuation.stop")
                    .disabled(player.mode == nil)
            }
            if let error = player.error {
                Text(error).font(.callout).foregroundStyle(.secondary)
            } else if let mode = player.mode {
                Text(player.isPreparing ? "Preparing \(mode.rawValue)…" : "Playing \(mode.rawValue)")
                    .font(.callout).foregroundStyle(.secondary)
            }
            HStack {
                Spacer()
                Button("Cancel") { player.stop(); dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .accessibilityIdentifier("spectralAttenuation.cancel")
                Button("Apply") {
                    guard let request else { return }
                    player.stop()
                    // Pass the source identity with the request, since the sheet still holds
                    // the audio used to select the band.
                    if session.applySpectralAttenuation(request, for: input.source.sampleIdentity) { dismiss() }
                }
                .disabled(request == nil || !canUseSource)
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("spectralAttenuation.apply")
            }
        }
        .padding(20)
        .frame(width: 460)
        .shortcutScope(Self.title)
        .onAppear { focusAmount = true }
        .onDisappear { player.stop() }
        // A new amount or unavailable source invalidates the current audition. Stop it so
        // the sound cannot be mistaken for the new settings.
        .onChange(of: amount) { player.stop() }
        .onChange(of: follow) { player.stop() }
        .onChange(of: fill) { player.stop() }
        .onChange(of: orders) {
            if !orders.contains(solo) { solo = orders.first ?? 1 }
            player.stop()
        }
        .onChange(of: solo) { player.stop() }
        .onChange(of: canUseSource) { _, available in if !available { player.stop() } }
    }

    private func forAudition(_ mode: SpectralAttenuation.Audition, identifier: String) -> some View {
        Button(mode.rawValue) {
            guard let request, canUseSource else { return }
            if session.transportLabel != "Stopped" && session.transportLabel != "Paused" { session.halt() }
            player.play(mode, request: request, clip: input.source, frames: input.previewFrames, loop: input.loopPreview)
        }
        .disabled(request == nil || !canUseSource)
        .accessibilityIdentifier(identifier)
    }

    private var validation: String {
        guard let value = SpectralSelectionSheet.frequency(amount), SpectralAttenuation.decibelLimits.contains(value) else {
            return "Enter an attenuation from 0.1 to 60 dB."
        }
        guard SpectralRepair(harmonics: Set(orders)).valid(input.selection, in: input.source) else {
            return "Enter distinct harmonics from 1 to 32 below half the sample rate. Separate them with spaces."
        }
        return "Reconstruction needs at least " + String(SpectralRepair.size(for: input.source.sampleRate))
            + " clean frames before or after the selection."
    }

    private var summary: String {
        let bounds = input.selection.frequencies
        let frequencyFormat = FloatingPointFormatStyle<Double>.number.precision(.fractionLength(0...3))
        let start = input.selection.frames.lowerBound.formatted()
        let finish = input.selection.frames.upperBound.formatted()
        let low = bounds.lowerBound.formatted(frequencyFormat)
        let high = bounds.upperBound.formatted(frequencyFormat)
        return "Channel \(input.channel + 1), frames \(start) to \(finish), \(low) to \(high) Hz"
    }
}

@MainActor @Observable final class SpectralAuditionPlayer {
    private let playback: AuditionPlayback
    @ObservationIgnored private var task: Task<Void, Never>?
    private(set) var mode: SpectralAttenuation.Audition?
    private(set) var isPreparing = false
    private(set) var error: String?

    init(player: any WaveformPlayback = AudioTransport()) { playback = AuditionPlayback(player) }

    // Render the chosen listening mode before starting the separate audition transport. Only
    // the active task may publish an error or stop a replacement audition.
    func play(_ mode: SpectralAttenuation.Audition, request: SpectralAttenuation, clip: AudioClip, frames: Range<Int>, loop: Bool) {
        task?.cancel()
        let switchTime = playback.position
        self.mode = mode
        error = nil
        isPreparing = true
        task = Task { [weak self] in
            do {
                let audio = try await request.audition(mode, in: clip, frames: frames)
                try Task.checkCancellation()
                guard let self else { return }
                try playback.start(audio, continuing: switchTime != nil, loop: loop, fallbackTime: switchTime)
                isPreparing = false
                while playback.player.isRunning { try await Task.sleep(for: .milliseconds(80)) }
                try Task.checkCancellation()
                self.mode = nil
                task = nil
            } catch is CancellationError {
            } catch {
                guard !Task.isCancelled, let self else { return }
                stop()
                self.error = error.localizedDescription
            }
        }
    }

    func stop() {
        task?.cancel()
        task = nil
        playback.player.stop()
        mode = nil
        isPreparing = false
        error = nil
    }
}
