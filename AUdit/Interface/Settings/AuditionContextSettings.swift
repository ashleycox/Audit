import SwiftUI

struct AuditionContextSettings: View {
    var body: some View {
        SettingsSection(.auditions) {
            Text("Use the tool’s own duration, follow bracket or cut previews, or set the time on each side separately. Pauses apply only when looping.")
                .font(.callout).foregroundStyle(.secondary)
            ForEach(AuditionContext.Tool.allCases, id: \.self) { ContextRow($0) }
        }
    }
}

private struct ContextRow: View {
    let tool: AuditionContext.Tool
    @AppStorage private var source: AuditionContext.Source
    @AppStorage private var leadIn: Double
    @AppStorage private var leadOut: Double
    @AppStorage private var loop: Bool
    @AppStorage private var pause: Double

    init(_ tool: AuditionContext.Tool) {
        self.tool = tool
        _source = AppStorage(wrappedValue: .standard, tool.key("source"))
        _leadIn = AppStorage(wrappedValue: tool.standard, tool.key("in"))
        _leadOut = AppStorage(wrappedValue: tool.standard, tool.key("out"))
        _loop = AppStorage(wrappedValue: false, tool.key("loop"))
        _pause = AppStorage(wrappedValue: 0, tool.key("pause"))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Picker(tool.rawValue, selection: $source) {
                ForEach(AuditionContext.Source.allCases, id: \.self) { Text($0.rawValue) }
            }.settingIdentifier(tool.key("source"))
            // Separate the two pairs if all four fields and their pins
            // cannot fit at the minimum window width.
            ViewThatFits(in: .horizontal) {
                HStack {
                    durations
                    Spacer()
                    repetition
                }
                VStack(alignment: .trailing, spacing: 8) {
                    HStack {
                        Spacer()
                        durations
                    }
                    repetition
                }
            }
        }
    }

    @ViewBuilder private var durations: some View {
        if source == .custom {
            number("Before", $leadIn, "in")
            number("After", $leadOut, "out")
        }
    }

    private var repetition: some View {
        HStack {
            Toggle("Loop", isOn: $loop).toggleStyle(.checkbox)
                .accessibilityLabel(tool.rawValue + " loop")
                .settingIdentifier(tool.key("loop"))
            number("Pause", $pause, "pause")
        }
    }

    private func number(_ label: String, _ value: Binding<Double>, _ key: String) -> some View {
        HStack(spacing: 4) {
            Text(label).font(.callout)
            TextField(label, value: value, format: .number.grouping(.never).precision(.fractionLength(0...6)))
                .labelsHidden().frame(width: 58)
                .accessibilityLabel(tool.rawValue + " " + label.lowercased() + " (seconds)")
                .accessibilityIdentifier(tool.key(key))
                .onSubmit { value.wrappedValue = min(key == "pause" ? 60 : 3_600, max(0, value.wrappedValue)) }
            Text("s").foregroundStyle(.secondary)
        }.projectSetting(tool.key(key))
    }
}
