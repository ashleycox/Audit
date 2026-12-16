import SwiftUI

/// A search can open just this detector. Copying its options is a
/// separate, explicit operation that does not depend on disclosure state.
struct DetectionSettings: View {
    let tool: DetectionTool
    @Environment(SettingsNavigation.self) private var navigation: SettingsNavigation?
    @AppStorage("detection.find.quiet") private var quiet = false
    @AppStorage private var channels: DetectionOptions.Channels
    @AppStorage private var channel: Int
    @State private var countMessage: String?
    @State private var countTask: Task<Void, Never>?

    init(_ tool: DetectionTool) {
        self.tool = tool
        _channels = AppStorage(wrappedValue: tool.factory.channels, tool.key("channels"))
        _channel = AppStorage(wrappedValue: 1, tool.key("channel"))
    }

    var body: some View {
        SettingsSection(.detector(tool)) {
            if tool == .find { Toggle("Find silence", isOn: $quiet).settingIdentifier("detection.find.quiet") }
            Picker("Channel rule", selection: $channels) {
                ForEach(DetectionOptions.Channels.allCases, id: \.self) { Text($0.rawValue) }
            }.settingIdentifier(tool.key("channels"))
            Picker("Channel number", selection: $channel) {
                ForEach(1...32, id: \.self) { Text($0.formatted()) }
            }.disabled(channels != .one).settingIdentifier(tool.key("channel"))
            ForEach(DetectionOptions.numbers, id: \.name) { field in
                DetectionField(tool: tool, field: field)
            }
            Text(tool.help).font(.callout).foregroundStyle(.secondary)
            HStack {
                Menu("Copy From") {
                    ForEach(DetectionTool.allCases.filter { $0 != tool }, id: \.self) { other in
                        Button(other.title) { tool.store(other.options(defaults), in: defaults) }
                    }
                }
                .accessibilityLabel("Copy settings for " + tool.title + " from")
                .accessibilityIdentifier(tool.key("copy"))
                .fixedSize()
                if tool == .pauses {
                    Button(countTask == nil ? "Count Pauses" : "Cancel Count") { countPauses() }
                        .accessibilityIdentifier(tool.key("preview"))
                }
            }
            if let countMessage { Text(countMessage).font(.callout) }
        }
        .onDisappear { countTask?.cancel(); countTask = nil }
    }

    private var defaults: UserDefaults { navigation?.defaults ?? .standard }

    private func countPauses() {
        if let task = countTask {
            task.cancel()
            countTask = nil
            countMessage = nil
            return
        }
        // Project Settings stays attached to the document that opened it,
        // even after another window becomes the last active editor.
        let target = navigation?.project == nil ? ApplicationActions.current : navigation?.owner?.analysisDocument
        guard let document = target else { countMessage = "Open a sound or project to count pauses."; return }
        let source = AnalysisSource(document: document)
        let revision = source.revision
        let settings = QualityAnalysisSettings(defaults: defaults)
        let selected = source.waveform?.selectedChannels
        let range = source.selection.isEmpty ? 0..<source.duration : source.selection
        countMessage = "Checking the current selection…"
        countTask = Task {
            defer { if !Task.isCancelled { countTask = nil } }
            do {
                let audio = try await source.snapshot(track: nil, channel: nil)
                let result = try await RecordingQualityAnalysis.analyse(audio, range: range,
                    channels: selected ?? Array(0..<audio.channelCount), settings: settings)
                try Task.checkCancellation()
                guard source.revision == revision, tool.options(defaults) == settings.pauses else {
                    countMessage = "The audio or detection settings changed. Count again."
                    return
                }
                countMessage = "Pauses in the last check: \(result.pauseCount.formatted())."
            } catch {
                if !Task.isCancelled { countMessage = error.localizedDescription }
            }
        }
    }
}

private struct DetectionField: View {
    let tool: DetectionTool
    let field: DetectionOptions.Field
    @AppStorage private var value: Double

    init(tool: DetectionTool, field: DetectionOptions.Field) {
        self.tool = tool
        self.field = field
        _value = AppStorage(wrappedValue: tool.factory[keyPath: field.path], tool.key(field.name))
    }

    var body: some View {
        TextField(tool.label(field), value: $value, format: .number.grouping(.never).precision(.fractionLength(0...9)))
            .accessibilityLabel(tool.label(field))
            .settingIdentifier(tool.key(field.name))
            .onSubmit {
                var options = tool.factory
                options[keyPath: field.path] = value
                options.constrain(for: tool)
                value = options[keyPath: field.path]
            }
    }
}

extension DetectionTool {
    func label(_ field: DetectionOptions.Field) -> String {
        switch (self, field.name) {
        case (.pauses, "threshold"): "Quiet passage ceiling (dBFS)"
        case (.pauses, "minimum"): "Minimum pause (seconds)"
        case (.markers, "gap"): "Minimum silence between markers (seconds)"
        default: field.label
        }
    }

    var help: String {
        switch self {
        case .find: "A minimum duration of zero allows a match as short as one sample."
        case .markers: "Each marker goes at the start of the match, including any leading padding."
        case .pauses: "Count Pauses checks the selection. With no selection it checks the whole sound or project mix."
        case .split: "Padding keeps some quiet audio on either side of a batch cut."
        }
    }
}
