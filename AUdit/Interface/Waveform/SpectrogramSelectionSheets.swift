import SwiftUI

struct SpectrogramChannelSheet: View {
    static let title = "Spectrogram Channel"
    static let shortcutTargets: Set<ShortcutTarget> = Set([
        ("spectrogramChannel.channel", "Channel", "Activate"),
        ("spectrogramChannel.cancel", "Cancel", "Activate"),
        ("spectrogramChannel.set", "Set Channel", "Activate")
    ].map { ShortcutTarget(kind: "control", context: title, name: $0.0, action: $0.2, label: $0.1) })

    let session: EditorSession
    private let sampleIdentity: UUID
    private let channelCount: Int
    @Environment(\.dismiss) private var dismiss
    @State private var channel: Int

    init(session: EditorSession) {
        self.session = session
        sampleIdentity = session.clip.sampleIdentity
        channelCount = session.clip.channelCount
        let chosen = session.navigation.spectrogramChannel ?? -1
        _channel = State(initialValue: (0..<channelCount).contains(chosen) ? chosen : -1)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(Self.title).font(.headline).accessibilityAddTraits(.isHeader)
            Picker("Channel", selection: $channel) {
                Text("Follow Edit Channels").tag(-1)
                ForEach(0..<channelCount, id: \.self) { index in
                    Text("Channel \(index + 1)").tag(index)
                }
            }
            .accessibilityIdentifier("spectrogramChannel.channel")
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .accessibilityIdentifier("spectrogramChannel.cancel")
                Button("Set Channel") {
                    // The picker uses a sentinel for automatic channel selection. Convert it
                    // to the session's optional channel value at confirmation.
                    if session.setSpectrogramChannel(channel == -1 ? nil : channel, for: sampleIdentity) { dismiss() }
                }
                .disabled(session.clip.sampleIdentity != sampleIdentity || !session.canPerform(.chooseSpectrogramChannel))
                .keyboardShortcut(.defaultAction)
                .accessibilityIdentifier("spectrogramChannel.set")
            }
        }
        .padding(20)
        .frame(width: 360)
        .shortcutScope(Self.title)
    }
}

struct SpectralSelectionSheet: View {
    static let title = "Set Spectral Selection"
    static let shortcutTargets: Set<ShortcutTarget> = Set([
        ("spectralSelection.band", "Solo Selected", "Activate"),
        ("spectralSelection.remainder", "Remainder", "Activate"),
        ("spectralSelection.stop", "Stop", "Activate"),
        ("spectralSelection.peak", "Find Tone at Playhead", "Activate"),
        ("spectralSelection.start", "Start frame", "Focus"),
        ("spectralSelection.finish", "Finish frame", "Focus"),
        ("spectralSelection.low", "Low frequency (Hz)", "Focus"),
        ("spectralSelection.high", "High frequency (Hz)", "Focus"),
        ("spectralSelection.cancel", "Cancel", "Activate"),
        ("spectralSelection.set", "Set Selection", "Activate")
    ].map { ShortcutTarget(kind: "control", context: title, name: $0.0, action: $0.2, label: $0.1) })

    let session: EditorSession
    let source: AudioClip
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focusStart: Bool
    @State private var start: String
    @State private var finish: String
    @State private var low: String
    @State private var high: String
    @State private var analysis: Task<Void, Never>?
    @State private var reading = ""
    @State private var player = SpectralAuditionPlayer()

    private func findPeak() {
        let frame = session.position
        let channel = session.spectrogramChannel
        let duration = selection?.frames.count
        reading = "Finding tone…"
        analysis = Task {
            defer { analysis = nil }
            do {
                let peak = try await TonalPeak.strongest(in: source, channel: channel, at: frame)
                guard !Task.isCancelled, source.sampleIdentity == session.clip.sampleIdentity,
                      session.spectrogramChannel == channel else { return }
                low = Self.frequencyText((peak.band.lowerBound * 1000).rounded() / 1000)
                high = Self.frequencyText((peak.band.upperBound * 1000).rounded() / 1000)
                let format = FloatingPointFormatStyle<Double>.number.precision(.fractionLength(0...2))
                reading = peak.frequency.formatted(format) + " Hz, " + peak.level.formatted(format)
                    + " dBFS, channel " + String(channel + 1)
                if let duration {
                    reading += ", " + EditorTime.spoken(duration, rate: source.sampleRate, units: "seconds")
                }
            } catch {
                guard !Task.isCancelled else { return }
                reading = error.localizedDescription
            }
            session.speech.speak(reading)
        }
    }

    init(session: EditorSession) {
        self.session = session
        source = session.clip
        let nyquist = source.sampleRate / 2
        let target = session.spectrogramProbe?.frequency ?? min(60, nyquist / 2)
        let highFrequency = min(nyquist, target + max(10, target / 10))
        let lowFrequency = max(0, target - max(10, target / 10))
        let current = session.spectralSelection
        let frames = current?.frames ?? (session.selection.isEmpty ? session.visibleRange : session.selection)
        _start = State(initialValue: String(frames.lowerBound))
        _finish = State(initialValue: String(frames.upperBound))
        _low = State(initialValue: Self.frequencyText(current?.frequencies.lowerBound ?? lowFrequency))
        _high = State(initialValue: Self.frequencyText(current?.frequencies.upperBound ?? highFrequency))
    }

    private var selection: SpectralSelection? {
        guard let start = Int(start), let finish = Int(finish), start < finish,
              let low = Self.frequency(low), let high = Self.frequency(high), low < high else { return nil }
        let selected = SpectralSelection(frames: start..<finish, frequencies: low...high)
        return selected.isValid(in: source) ? selected : nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(Self.title).font(.headline).accessibilityAddTraits(.isHeader)
            Form {
                TextField("Start frame", text: $start)
                    .focused($focusStart)
                    .accessibilityIdentifier("spectralSelection.start")
                TextField("Finish frame", text: $finish)
                    .accessibilityIdentifier("spectralSelection.finish")
                    .helpTag("Enter the first frame outside the selection.")
                TextField("Low frequency (Hz)", text: $low)
                    .accessibilityIdentifier("spectralSelection.low")
                TextField("High frequency (Hz)", text: $high)
                    .accessibilityIdentifier("spectralSelection.high")
            }
            Button("Find Tone at Playhead", action: findPeak)
                .disabled(analysis != nil || session.clip.sampleIdentity != source.sampleIdentity || source.frameCount < 32)
                .accessibilityIdentifier("spectralSelection.peak")
            if !reading.isEmpty {
                Text(reading).font(.callout).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                bandButton(.solo, id: "spectralSelection.band")
                bandButton(.remainder, id: "spectralSelection.remainder")
                Button("Stop") { player.stop() }
                    .accessibilityIdentifier("spectralSelection.stop").disabled(player.mode == nil)
            }
            if let error = player.error { Text(error).foregroundStyle(.red) }
            if let selection {
                SpectralLimitsView(limits: SpectralLimits(selection: selection, rate: source.sampleRate,
                    channel: session.spectrogramChannel, options: SpectrogramOptions(session.defaults)))
            } else {
                Text("Enter increasing frame and frequency bounds within the sound. The highest frequency is \((source.sampleRate / 2).formatted()) Hz.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .accessibilityIdentifier("spectralSelection.cancel")
                Button("Set Selection") {
                    // The selection belongs to the audio snapshot shown when the sheet
                    // opened. Require the same sample identity before applying it.
                    guard let selection, session.selectSpectrum(selection, for: source.sampleIdentity) else { return }
                    dismiss()
                }
                .disabled(analysis != nil || selection == nil || session.clip.sampleIdentity != source.sampleIdentity || !session.canPerform(.setSpectralSelection))
                .keyboardShortcut(.defaultAction)
                .accessibilityIdentifier("spectralSelection.set")
            }
        }
        .padding(20)
        .frame(width: 390)
        .shortcutScope(Self.title)
        .onAppear { focusStart = true }
        .onChange(of: selection) { player.stop() }
        .onChange(of: session.spectrogramChannel) { player.stop() }
        .onDisappear { analysis?.cancel(); player.stop() }
    }

    private func bandButton(_ mode: SpectralAttenuation.Audition, id: String) -> some View {
        Button(mode.rawValue) {
            guard let selection, source.sampleIdentity == session.clip.sampleIdentity, !session.isBusy else { return }
            let options = EffectPreviewOptions(defaults: session.defaults)
            let preview = options.range(count: selection.frames.count, rate: source.sampleRate,
                                        playhead: session.position - selection.frames.lowerBound,
                                        maximumSeconds: SpectralAttenuation.maximumPreviewSeconds)
            let start = selection.frames.lowerBound
            let request = SpectralAttenuation(selection: selection, channel: session.spectrogramChannel,
                                               decibels: SpectralAttenuation.defaultDecibels)
            session.halt()
            player.play(mode, request: request, clip: source, frames: (start + preview.lowerBound)..<(start + preview.upperBound), loop: options.loop)
        }
        .accessibilityIdentifier(id)
        .disabled(selection == nil || source.sampleIdentity != session.clip.sampleIdentity || session.isBusy)
    }

    static func frequencyText(_ value: Double) -> String {
        value.formatted(.number.grouping(.never).precision(.significantDigits(1...17)))
    }

    // Parse using the same localized number representation displayed in the fields. Reject
    // non-finite input before creating a frequency band.
    static func frequency(_ text: String) -> Double? {
        guard let value = try? Double(text, format: .number.grouping(.never), lenient: false), value.isFinite else { return nil }
        return value
    }
}
