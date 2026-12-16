import SwiftUI

/// A single channel choice carries both the offset and the channel count.
/// Projects also support wider channel spans than the waveform recorder.
struct RecordingInputFields: View {
    @Binding var route: RecordingRoute?
    let choices: [InputChoice]
    var width = 1
    var allowsMultichannel = false
    // Settings can show other input pickers at the same time. Distinguish
    // these four without renaming existing controls in the recording sheet.
    var projectDefaults = false

    static func summary(_ route: RecordingRoute?, choices: [InputChoice]) -> String {
        guard let route else { return "No input" }
        guard let choice = choices.first(where: { $0.id == route.source }) else { return "Unavailable input" }
        guard route.isAvailable(in: choice) else { return "Unavailable channels" }
        return choice.name + " · " + channels(route)
    }

    static func channels(_ route: RecordingRoute) -> String {
        let start = route.firstChannel + 1
        if route.channels == 1 { return "Mono \(start)" }
        let span = "\(start)–\(route.firstChannel + route.channels)"
        return route.channels == 2 ? "Stereo \(span)" : "Channels \(span)"
    }

    private var selected: InputChoice? { choices.first { $0.id == route?.source } }

    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 10) {
            GridRow {
                Text("Input").accessibilityHidden(true)
                Picker("Input", selection: Binding(get: { route?.source }, set: { source in
                    let count = choices.first { $0.id == source }?.channels ?? 1
                    route = source.map { RecordingRoute(source: $0, firstChannel: 0, channels: min(count, width)) }
                })) {
                    Text("Choose an input").tag(Optional<CaptureSource>.none)
                    if let current = route, selected == nil { Text("Unavailable input").tag(Optional(current.source)) }
                    ForEach(choices) { Text($0.name).tag(Optional($0.id)) }
                }
                // A hidden picker label remains its accessible name.
                // Reapplying it makes AppKit announce it twice.
                .labelsHidden().accessibilityIdentifier(projectDefaults ? "recordSetup.project.source" : "Input")
            }
            GridRow {
                Text("Channels").accessibilityHidden(true)
                Picker("Channels", selection: $route) {
                    if let selected {
                        if let current = route, !current.isAvailable(in: selected) {
                            Text("Unavailable channels").tag(Optional(current))
                        }
                        ForEach(0..<selected.channels, id: \.self) { start in
                            choice(selected, start: start, count: 1)
                        }
                        if selected.channels > 1 {
                            Divider()
                            ForEach(0..<(selected.channels - 1), id: \.self) { start in
                                choice(selected, start: start, count: 2)
                            }
                        }
                        if allowsMultichannel, selected.channels > 2 {
                            Divider()
                            if let route, route.channels > 2, route.isAvailable(in: selected) {
                                Text(Self.channels(route)).tag(Optional(route))
                            } else {
                                Text("Multiple channels").tag(Optional(RecordingRoute(source: selected.id, firstChannel: 0, channels: 3)))
                            }
                        }
                    } else { Text("Choose an input first").tag(route) }
                }
                .labelsHidden()
                // The original First channel binding still opens this picker.
                .accessibilityIdentifier(projectDefaults ? "recordSetup.project.channels" : "First channel").disabled(selected == nil)
            }
            if allowsMultichannel, let selected, let route, route.channels > 2, route.isAvailable(in: selected) {
                GridRow {
                    Text("First channel").accessibilityHidden(true)
                    Picker("First channel", selection: Binding(get: { route.firstChannel }, set: {
                        self.route = .init(source: selected.id, firstChannel: $0, channels: min(route.channels, selected.channels - $0))
                    })) {
                        ForEach(0..<(selected.channels - 2), id: \.self) { Text(($0 + 1).formatted()).tag($0) }
                    }.labelsHidden().accessibilityIdentifier(projectDefaults ? "recordSetup.project.first" : "recordSetup.first")
                }
                GridRow {
                    Text("Channel count").accessibilityHidden(true)
                    Picker("Channel count", selection: Binding(get: { route.channels }, set: {
                        self.route = .init(source: selected.id, firstChannel: route.firstChannel, channels: $0)
                    })) {
                        ForEach(3...(selected.channels - route.firstChannel), id: \.self) { Text($0.formatted()).tag($0) }
                    }.labelsHidden().accessibilityIdentifier(projectDefaults ? "recordSetup.project.count" : "recordSetup.count")
                }
            }
        }
    }

    private func choice(_ source: InputChoice, start: Int, count: Int) -> some View {
        let value = RecordingRoute(source: source.id, firstChannel: start, channels: count)
        return Text(Self.channels(value)).tag(Optional(value))
    }
}
