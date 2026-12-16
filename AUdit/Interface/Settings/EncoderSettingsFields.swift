import SwiftUI

/// Used by both Settings and export windows. Each export edits its own copy.
struct EncoderSettingsFields: View {
    @Binding var settings: EncoderSettings
    let compact: Bool
    var prerequisite: (id: String, message: String)?
    var reveal: EncoderReveal?
    var scrollTo: ((String) -> Void)?

    init(settings: Binding<EncoderSettings>, compact: Bool = false, prerequisite: (id: String, message: String)? = nil,
         reveal: EncoderReveal? = nil, scrollTo: ((String) -> Void)? = nil) {
        _settings = settings
        self.compact = compact
        self.prerequisite = prerequisite
        self.reveal = reveal
        self.scrollTo = scrollTo
    }

    var body: some View {
        Group { fields }
            // A reveal may be waiting when these fields are mounted. Scroll on the first
            // update as well as on later requests.
            .onChange(of: reveal, initial: true) {
                guard let reveal else { return }
                let id = prerequisite?.id ?? reveal.field
                scrollTo?(id)
            }
    }

    /// In Export Audio the initial view edits only the most common output
    /// quality controls. Both presentations bind to the same encoder draft.
    @ViewBuilder private var fields: some View {
        if !compact { conversion }
        quality
        if !compact { metadata }
    }

    @ViewBuilder private var conversion: some View {
        if settings.encoding != .opus {
            Picker("Sample rate", selection: $settings.sampleRate) {
                Text("Match sound").tag(0)
                ForEach(settings.sampleRates, id: \.self) { rate in Text("\(rate) Hz").tag(rate) }
            }
            .encoderField("encoder.sampleRate")
            if settings.sampleRate != 0 {
                Picker("Resampling quality", selection: Binding(
                    get: { settings.conversionQuality ?? .maximum },
                    set: { settings.conversionQuality = $0 == .maximum ? nil : $0 }
                )) {
                    ForEach(EncoderSettings.ConversionQuality.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }.encoderField("encoder.resampling")
            }
        } else {
            LabeledContent("Decoded sample rate", value: "48,000 Hz")
        }
        Picker("Channels", selection: $settings.channels) {
            Text("Match sound").tag(0)
            Text("Mono").tag(1)
            Text("Stereo").tag(2)
        }
        .encoderField("encoder.channels")
    }

    @ViewBuilder private var quality: some View {
        if !settings.sampleTypes.isEmpty {
            Picker("Sample format", selection: $settings.sampleType) {
                ForEach(settings.sampleTypes, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .encoderField("encoder.sampleFormat")
                .accessibilityHint(prerequisite?.id == "encoder.sampleFormat" ? prerequisite?.message ?? "" : "")
            if !compact, settings.sampleType != .float32 && settings.sampleType != .float64 {
                Toggle("Dither when reducing integer precision", isOn: $settings.dither)
                    .toggleStyle(.checkbox)
                    .accessibilityLabel("Dither when reducing integer precision").encoderField("encoder.dither")
            }
        }
        switch settings.encoding {
        case .wave, .aiff, .alac: EmptyView()
        case .flac:
            Picker("Compression level", selection: $settings.flacCompression) {
                Text("0 (fastest)").tag(0)
                ForEach(1..<8, id: \.self) { Text($0.formatted()).tag($0) }
                Text("8 (smallest)").tag(8)
            }.encoderField("encoder.flac.compression")
        case .mp3:
            Picker("MP3 mode", selection: $settings.mp3Mode) {
                ForEach(EncoderSettings.MP3Mode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.encoderField("encoder.mp3.mode")
                .accessibilityHint(prerequisite?.id == "encoder.mp3.mode" ? prerequisite?.message ?? "" : "")
            if settings.mp3Mode == .variable {
                Picker("Variable quality", selection: $settings.mp3Quality) {
                    Text("0 (highest)").tag(0)
                    ForEach(1..<9, id: \.self) { Text($0.formatted()).tag($0) }
                    Text("9 (smallest)").tag(9)
                }.encoderField("encoder.mp3.quality")
            } else { bitrateField }
        case .aac:
            bitrateField
            Picker("Encoder quality", selection: $settings.aacQuality) {
                Text("Minimum").tag(0)
                Text("Low").tag(32)
                Text("Medium").tag(64)
                Text("High").tag(96)
                Text("Maximum").tag(127)
            }.encoderField("encoder.aac.quality")
        case .opus: bitrateField
        case .vorbis:
            bitrateField
            if settings.bitrate == 0 {
                Picker("Vorbis quality", selection: $settings.vorbisQuality) {
                    ForEach(Array(stride(from: -10, through: 100, by: 5)), id: \.self) {
                        Text((Double($0) / 10).formatted()).tag($0)
                    }
                }.encoderField("encoder.vorbis.quality")
            }
        }
    }

    @ViewBuilder private var metadata: some View {
        Toggle("Include text tags", isOn: $settings.includeTags)
            .toggleStyle(.checkbox)
            .accessibilityLabel("Include text tags").encoderField("encoder.includeTags")
        if settings.encoding == .wave, settings.includeTags {
            Picker("Broadcast WAV clock", selection: Binding(
                get: { settings.broadcastMode ?? .source },
                set: { settings.broadcastMode = $0 == .source ? nil : $0 }
            )) {
                ForEach(EncoderSettings.BroadcastMode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.accessibilityLabel("Broadcast WAV clock").encoderField("encoder.broadcastClock")
            if settings.broadcastMode == .custom {
                TextField("Start frame at output rate", value: Binding(
                    get: { settings.broadcastStart ?? 0 },
                    set: { settings.broadcastStart = $0 }
                ), format: .number.grouping(.never))
                .accessibilityLabel("Start frame at output rate").encoderField("encoder.broadcastStart")
            }
        }
        Toggle("Include cover artwork", isOn: $settings.includeArtwork)
            .toggleStyle(.checkbox)
            .accessibilityLabel("Include cover artwork").encoderField("encoder.includeArtwork")
        if [.wave, .aiff, .flac, .aac, .alac, .mp3].contains(settings.encoding) {
            Toggle("Include markers", isOn: $settings.includeCues)
                .toggleStyle(.checkbox)
                .accessibilityLabel("Include markers").encoderField("encoder.includeCues")
        }
    }

    // Use the bitrate and mode supported by the current format to determine the selectable
    // encoder values.
    private var bitrateField: some View {
        let common = [8, 16, 24, 32, 40, 48, 56, 64, 80, 96, 112, 128, 144, 160, 192, 224, 256, 320]
        let rates = settings.encoding == .mp3 ? common : common + [384, 448, 512]
        return Picker("Target bitrate", selection: $settings.bitrate) {
            Text(settings.encoding == .vorbis ? "Use quality setting" : "Automatic").tag(0)
            ForEach(rates, id: \.self) { rate in Text("\(rate) kbps").tag(rate * 1000) }
        }
        .encoderField("encoder.bitrate")
                .accessibilityHint(prerequisite?.id == "encoder.bitrate" ? prerequisite?.message ?? "" : "")
    }
}

struct EncoderReveal: Equatable {
    let field: String
    let request = UUID()
}

extension EnvironmentValues {
    @Entry var exportCorrection: ExportCorrection? = nil
    // Each format stores independent overrides for these shared fields.
    @Entry var settingsEncoding: AudioEncoding? = nil
}

private struct EncoderField: ViewModifier {
    let id: String
    @Environment(\.exportCorrection) private var correction
    @Environment(\.settingsEncoding) private var format
    @FocusState private var focused: Bool

    func body(content: Content) -> some View {
        let field = content.accessibilityIdentifier(id).focused($focused)
            .onAppear { if correction?.field == id { focused = true } }
        if let format {
            field.frame(maxWidth: .infinity, alignment: .leading)
                .projectSetting(EncoderSettings.key(format) + "." + id).id(id)
        } else {
            field.id(id)
        }
    }
}

private extension View {
    func encoderField(_ id: String) -> some View { modifier(EncoderField(id: id)) }
}
