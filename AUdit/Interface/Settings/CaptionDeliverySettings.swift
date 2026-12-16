import SwiftUI

struct CaptionDeliverySettings: View {
    @AppStorage("caption.lines") private var lines = 2
    @AppStorage("caption.characters") private var characters = 42
    @AppStorage("caption.speed") private var speed = 20.0
    @AppStorage("caption.minimum") private var minimum = 1.0
    @AppStorage("caption.maximum") private var maximum = 7.0
    @AppStorage("caption.gap") private var gap = 0.08
    @AppStorage("caption.clock") private var clock = CaptionDelivery.Clock.milliseconds
    @AppStorage("caption.speakers") private var speakers = true
    @AppStorage("caption.format") private var format = CaptionFile.Format.srt

    var body: some View {
        Section("Caption delivery") {
            Stepper("Maximum lines: \(lines)", value: $lines, in: 1...12)
                .accessibilityLabel("Maximum lines").accessibilityIdentifier("caption.lines")
            Stepper("Characters per line: \(characters)", value: $characters, in: 1...240)
                .accessibilityLabel("Characters per line").accessibilityIdentifier("caption.characters")
            number("Reading speed (characters/s)", key: "speed", value: $speed, limits: 1...100)
            number("Minimum duration (seconds)", key: "minimum", value: $minimum, limits: 0...min(60, max(0, maximum)))
            number("Maximum duration (seconds)", key: "maximum", value: $maximum, limits: max(0.1, min(60, minimum))...600)
            number("Minimum gap (seconds)", key: "gap", value: $gap, limits: 0...10)
            Picker("Caption timebase", selection: $clock) {
                ForEach(CaptionDelivery.Clock.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.accessibilityIdentifier("caption.clock")
            Picker("Preferred caption format", selection: $format) {
                Text("SubRip (.srt)").tag(CaptionFile.Format.srt)
                Text("WebVTT (.vtt)").tag(CaptionFile.Format.vtt)
            }.accessibilityIdentifier("caption.format")
            Toggle("Include speaker labels in caption files", isOn: $speakers).accessibilityIdentifier("caption.speakers")
            Text("Check Captions flags outliers without changing the words or moving a boundary. SubRip and WebVTT both use millisecond timestamps.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func number(_ title: String, key: String, value: Binding<Double>, limits: ClosedRange<Double>) -> some View {
        TextField(title, value: Binding(get: { value.wrappedValue }, set: { number in
            if number.isFinite { value.wrappedValue = min(limits.upperBound, max(limits.lowerBound, number)) }
        }), format: .number.precision(.fractionLength(0...4))).accessibilityIdentifier("caption." + key)
    }
}

@MainActor extension SettingEntry {
    static var captionEntries: [Self] {
        func option(_ id: String, _ title: String, _ value: Any) -> Self {
            Self(pane: .analysis, key: "caption." + id, label: title, factory: value, keywords: "delivery captions subtitle check")
        }
        return [
            option("lines", "Maximum lines", 2), option("characters", "Characters per line", 42),
            option("speed", "Reading speed (characters/s)", 20.0),
            option("minimum", "Minimum duration (seconds)", 1.0), option("maximum", "Maximum duration (seconds)", 7.0),
            option("gap", "Minimum gap (seconds)", 0.08), option("clock", "Caption timebase", CaptionDelivery.Clock.milliseconds.rawValue),
            option("speakers", "Include speaker labels in caption files", true),
            option("format", "Preferred caption format", CaptionFile.Format.srt.rawValue)
        ]
    }
}
