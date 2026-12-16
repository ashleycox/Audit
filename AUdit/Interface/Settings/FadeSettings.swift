import SwiftUI

struct FadeSettings: View {
    var body: some View {
        SettingsSection(.fades) {
            FadeRow("Fade in", key: "fade.in", seconds: 0, curve: "fade.logIn", initial: false)
            FadeRow("Fade out", key: "fade.out", seconds: 0, curve: "fade.logOut", initial: false)
            Text("Zero uses the whole waveform selection for Fade In or Fade Out and leaves new clips unfaded. A named effect preset supplies its own values.")
                .font(.callout).foregroundStyle(.secondary)
            FadeRow("Crossfade Clipboard", key: "fade.clipboardOverlap", seconds: 1,
                    curve: "fade.clipboardPower", initial: true, overlap: true)
            FadeRow("Blend at Bracket", key: "fade.bracketOverlap", seconds: 0.01,
                    curve: "fade.bracketPower", initial: true, overlap: true)
            FadeRow("Crossfade at Cut", key: "fade.timelineOverlap", seconds: 0.01,
                    curve: "fade.timelinePower", initial: false, overlap: true)
            Picker("If the overlap is too short", selection: $shorten) {
                Text("Use available audio").tag(true)
                Text("Require a shorter value").tag(false)
            }.settingIdentifier("fade.shorten")
            Text("Cut and Delete never add a fade.")
                .font(.callout).foregroundStyle(.secondary)
        }
    }

    @AppStorage("fade.shorten") private var shorten = true
}

private struct FadeRow: View {
    let title, key, curve: String
    let overlap: Bool
    @AppStorage private var seconds: Double
    @AppStorage private var shaped: Bool

    init(_ title: String, key: String, seconds: Double, curve: String, initial: Bool, overlap: Bool = false) {
        self.title = title
        self.key = key
        self.curve = curve
        self.overlap = overlap
        _seconds = AppStorage(wrappedValue: seconds, key)
        _shaped = AppStorage(wrappedValue: initial, curve)
    }

    var body: some View {
        // Each hidden control label already supplies the parameter and
        // unit to assistive technology, separately from the row title.
        LabeledContent(title) {
            HStack(spacing: 4) {
                TextField(title + " (seconds)", value: $seconds, format: .number.grouping(.never).precision(.fractionLength(0...9)))
                    .frame(width: 82)
                    .labelsHidden()
                    .accessibilityIdentifier(key)
                    .onSubmit { seconds = min(3_600, max(overlap && key != "fade.clipboardOverlap" ? 0.000001 : 0, seconds)) }
                Text("s").foregroundStyle(.secondary)
            }.projectSetting(key)
            Picker(title + " curve", selection: $shaped) {
                Text(overlap ? "Equal gain" : "Linear amplitude").tag(false)
                Text(overlap ? "Equal power" : "Linear decibels").tag(true)
            }
            .labelsHidden().frame(width: 158)
            .settingIdentifier(curve)
        }
    }
}
