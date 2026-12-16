import SwiftUI

extension MeterProfile.Signal {
    /// Original source keys are unqualified. Use the same resolution in
    /// the picker, the prerequisite check and the comparison sheet.
    static func profile(for key: String) -> Self {
        allCases.first { $0 != .source && key.hasPrefix($0.key("")) } ?? .source
    }
}

extension MeterProfile.Style {
    /// Use the same unit descriptions in the picker and setting summaries.
    func unitsLabel(relative: Bool) -> String {
        guard relative else { return unit }
        return self == .momentary ? "LU relative to reference" : "dB relative to reference"
    }
}

struct MeterProfileSettings: View {
    @Environment(SettingsNavigation.self) private var navigation: SettingsNavigation?
    @State private var localSignal = MeterProfile.Signal.source
    @State private var showsExample: Bool

    init(showsExample: Bool = false) { _showsExample = State(initialValue: showsExample) }

    private var selectedSignal: Binding<MeterProfile.Signal> {
        guard let navigation else { return $localSignal }
        @Bindable var model = navigation
        return $model.meterSignal
    }

    var body: some View {
        SettingsSection(.meters) {
            let signal = selectedSignal.wrappedValue
            Picker("Signal", selection: selectedSignal) {
                ForEach(MeterProfile.Signal.allCases, id: \.self) { signal in
                    Text(signal.rawValue).tag(signal)
                }
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("meter.signal")
            DisclosureGroup("Meter example", isExpanded: $showsExample) {
                MeterPreviewChoice(signal: signal).id(signal)
            }.accessibilityIdentifier("meter.example")
            MeterProfileFields(signal: signal).id(signal)
        }
        .onSettingsReveal { key in
            // Recreate the fields with the right property wrappers before
            // Settings moves focus to a result in another meter profile.
            if key.hasPrefix("meter") {
                selectedSignal.wrappedValue = .profile(for: key)
            }
        }
    }
}

private struct MeterProfileFields: View {
    let signal: MeterProfile.Signal
    private let preview: Bool
    @AppStorage private var linked: Bool
    @AppStorage private var style: MeterProfile.Style
    @AppStorage private var floor: Int
    @AppStorage private var hold: Int
    @AppStorage private var reset: Bool
    @AppStorage private var overload: MeterProfile.ClipReset
    @AppStorage private var average: Int
    @AppStorage private var relative: Bool
    @AppStorage private var reference: Int

    init(signal: MeterProfile.Signal, preview: Bool = false) {
        self.signal = signal
        self.preview = preview
        _linked = AppStorage(wrappedValue: false, signal.key("linked"))
        _style = AppStorage(wrappedValue: .peak, signal.key("meterStyle"))
        _floor = AppStorage(wrappedValue: -60, signal.key("meterFloor"))
        _hold = AppStorage(wrappedValue: 0, signal.key("meterHoldSeconds"))
        _reset = AppStorage(wrappedValue: false, signal.key("meterResetWhenStopped"))
        _overload = AppStorage(wrappedValue: .hold, signal.key("meterClipReset"))
        _average = AppStorage(wrappedValue: 50, signal.key("meterAverageMS"))
        _relative = AppStorage(wrappedValue: false, signal.key("meterRelative"))
        _reference = AppStorage(wrappedValue: -18, signal.key("meterReference"))
    }

    var body: some View {
        if preview {
            example
        } else {
            fields
        }
    }

    /// A silent example expressed on the meter's own scale. The RMS example
    /// combines a 50 ms pulse with a much quieter tail, so different windows
    /// produce different readings without opening an audio device.
    private var example: some View {
        var profile = MeterProfile()
        profile.style = style
        profile.floor = floor
        profile.relative = relative
        profile.reference = reference
        profile.averageMS = average
        let pulse = min(1, 50 / Float(max(1, average)))
        let level: Float = switch style {
        case .peak: 0.125
        case .rms: sqrt(0.125 * 0.125 * pulse + 0.01 * 0.01 * (1 - pulse))
        case .truePeak: 0.125 * sqrt(2)
        case .momentary: 0.05
        }
        let label = profile.measurementName + " · Hold " + profile.label(0.75)
        return VStack(alignment: .leading, spacing: 6) {
            EditorPeakMeter(name: "Example", current: level, held: 0.75, showsNumber: true, profile: profile)
            Text(label).font(.callout).foregroundStyle(.secondary)
            Text("Scale from \(floor) to 0 \(style.unit)").font(.callout).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var fields: some View {
        let name = signal.rawValue
        if signal != .source {
            Toggle("Use source settings for \(name.lowercased()) meters", isOn: $linked)
                .settingIdentifier(signal.key("linked"))
        }
        if signal == .source || !linked {
            Picker(signal == .source ? "Channel meters" : "\(name) meters", selection: $style) {
                ForEach(MeterProfile.Style.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .settingIdentifier(signal.key("meterStyle"))
            if style == .rms {
                Picker("\(name) RMS averaging", selection: $average) {
                    ForEach(MeterProfile.averages, id: \.self) { Text("\($0) ms").tag($0) }
                }
                .settingIdentifier(signal.key("meterAverageMS"))
            }
            Picker("\(name) meter units", selection: $relative) {
                Text(style.unitsLabel(relative: false)).tag(false)
                Text(style.unitsLabel(relative: true)).tag(true)
            }
            .settingIdentifier(signal.key("meterRelative"))
            if relative {
                Picker("\(name) meter reference", selection: $reference) {
                    ForEach(MeterProfile.references, id: \.self) { Text("\($0) \(style.unit)").tag($0) }
                }
                .settingIdentifier(signal.key("meterReference"))
            }
            Picker("\(name) meter floor", selection: $floor) {
                ForEach(MeterProfile.floors, id: \.self) { Text("\($0) \(style.unit)").tag($0) }
            }
            .settingIdentifier(signal.key("meterFloor"))
            Picker("\(name) peak hold", selection: $hold) {
                Text("Until reset").tag(0)
                ForEach(MeterProfile.durations.dropFirst(), id: \.self) { Text($0 == 1 ? "1 second" : "\($0) seconds").tag($0) }
            }
            .settingIdentifier(signal.key("meterHoldSeconds"))
            Picker("\(name) overload reset", selection: $overload) {
                ForEach(MeterProfile.ClipReset.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .settingIdentifier(signal.key("meterClipReset"))
            Toggle(signal == .source ? "Reset source peak hold when playback stops" : "Reset \(name.lowercased()) peak hold when stopped", isOn: $reset)
                .settingIdentifier(signal.key("meterResetWhenStopped"))
        }
        Text(helpText).font(.callout).foregroundStyle(.secondary)
    }

    private var helpText: String {
        switch signal {
        case .source: "Source meters read the selected channels before playback volume, balance and channel mode."
        case .input: "Input meters read the incoming signal before software monitoring. Start a new take or input check to use changed settings."
        case .track: "Track meters read the louder side after track gain and pan. Changes apply on the next playback."
        case .master: "Master meters read each side of the final mix before listening controls. Changes apply on the next playback."
        }
    }
}

private struct MeterPreviewChoice: View {
    let signal: MeterProfile.Signal
    @AppStorage private var linked: Bool

    init(signal: MeterProfile.Signal) {
        self.signal = signal
        _linked = AppStorage(wrappedValue: false, signal.key("linked"))
    }

    var body: some View {
        let selected = signal != .source && linked ? MeterProfile.Signal.source : signal
        MeterProfileFields(signal: selected, preview: true).id(selected)
    }
}
