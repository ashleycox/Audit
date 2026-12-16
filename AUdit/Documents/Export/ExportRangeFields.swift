import SwiftUI

struct ExportRangeFields: View {
    static let namedRangeShortcutTargets: Set<ShortcutTarget> = Set([
        ("export.selectAllRanges", "Select All Ranges"), ("export.clearRanges", "Clear Range Selection")
    ].map { ShortcutTarget(kind: "control", context: "Export Audio", name: $0.0, action: "Activate", label: $0.1) })

    @Bindable var options: MultipleExportOptions
    var compact = false

    var body: some View {
        Picker("Range", selection: $options.interval.time) {
            ForEach(compact ? [.entire, .brackets] : ExportTimeRange.allCases, id: \.self) { choice in
                Text(choice.title(for: options.scope)).tag(choice)
                    .disabled(choice == .brackets && options.source.brackets.isEmpty ||
                              choice == .cues && options.cueBoundaries.count < 2 ||
                              choice == .namedRanges && options.source.namedRanges.isEmpty)
            }
        }.accessibilityIdentifier("export.timeRange")
        switch options.interval.time {
        case .entire:
            if options.scope == .stems {
                Toggle("End all files at the project end frame", isOn: $options.interval.padStems)
                    .accessibilityIdentifier("export.padStems")
                if options.interval.padStems {
                    Text("Shorter tracks gain trailing silence. Effect tails are trimmed at the project end.")
                        .font(.callout).foregroundStyle(.secondary)
                }
            }
        case .brackets:
            let range = options.source.brackets
            Text("Frames \(range.lowerBound.formatted()) to \(range.upperBound.formatted())").foregroundStyle(.secondary)
        case .cues:
            Toggle("Export each consecutive marker interval", isOn: $options.interval.eachInterval)
                .accessibilityIdentifier("export.eachCueInterval")
            if !options.interval.eachInterval {
                // Marker choices refer to source boundaries. The export plan resolves those choices
                // into frame ranges for the selected scope.
                let boundaries = options.cueBoundaries
                if let first = boundaries.first, let last = boundaries.last {
                    Picker("Starting marker", selection: Binding(get: { options.interval.firstCue ?? first.frame }, set: { options.interval.firstCue = $0 })) {
                        ForEach(boundaries.dropLast()) { cue in Text(label(cue)).tag(cue.frame) }
                    }.accessibilityIdentifier("export.startCue")
                    Picker("Ending marker", selection: Binding(get: { options.interval.lastCue ?? last.frame }, set: { options.interval.lastCue = $0 })) {
                        ForEach(boundaries.dropFirst()) { cue in Text(label(cue)).tag(cue.frame) }
                    }.accessibilityIdentifier("export.endCue")
                }
            }
        case .namedRanges:
            let ranges = options.source.namedRanges
            let all = Set(ranges.map(\.id))
            HStack {
                Button("Select All Ranges") { options.interval.rangeIDs = nil }
                    .accessibilityIdentifier("export.selectAllRanges")
                Button("Clear Range Selection") { options.interval.rangeIDs = [] }
                    .accessibilityIdentifier("export.clearRanges")
            }
            VStack(alignment: .leading, spacing: 4) {
                ForEach(ranges) { range in
                    Toggle(range.name, isOn: Binding(get: { options.interval.rangeIDs?.contains(range.id) ?? true }, set: { included in
                        var ids = options.interval.rangeIDs ?? all
                        if included { ids.insert(range.id) } else { ids.remove(range.id) }
                        options.interval.rangeIDs = ids
                    }))
                    .accessibilityLabel("Export \(range.name), \(range.frames.lowerBound.formatted()) to \(range.frames.upperBound.formatted()) frames")
                    .accessibilityIdentifier("export.range." + range.id.uuidString)
                }
            }
        }
    }

    private func label(_ cue: ExportSource.Boundary) -> String {
        cue.name + " · " + EditorTime.string(frame: cue.frame, rate: options.source.rate)
    }
}
