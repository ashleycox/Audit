import SwiftUI

/// Inspecting the target must not change the selection or commit an edit.
/// The timeline dry run shares the edit's treatment of retained silence,
/// hidden tracks, automation and regions ending inside the cut.
@MainActor struct EditTargetReview {
    let affected: String
    let excluded: String
    let consequence: String
    let resultingFrames: Int?

    init(_ target: SelectionEndsTarget, allTracks: Bool = false) {
        let interval = target.selection
        let length = interval.count.formatted()
        switch target {
        case .waveform(let editor):
            affected = editor.channelSummary
            let chosen = Set(editor.selectedChannels)
            let untouched = (0..<editor.clip.channelCount).filter { !chosen.contains($0) }
            if untouched.isEmpty { excluded = "None" }
            else if editor.clip.channelCount == 2 { excluded = untouched == [0] ? "Left channel" : "Right channel" }
            else { excluded = "Channels " + untouched.map { String($0 + 1) }.joined(separator: ", ") }
            guard !interval.isEmpty, target.canPerform(.deleteSelection) else {
                consequence = interval.isEmpty ? "Select a time range first." : "Delete is unavailable."
                resultingFrames = nil
                return
            }
            let ripple = target.defaults.object(forKey: "closeGapAfterDelete") as? Bool ?? true
            resultingFrames = target.frames - (ripple && untouched.isEmpty ? interval.count : 0)
            if !ripple { consequence = "Replace \(length) frames with silence. Later audio stays in place." }
            else if untouched.isEmpty { consequence = "Remove \(length) frames and close the gap." }
            else { consequence = "Close the gap on the selected channels and add \(length) silent frames at the end. Other channels stay in place." }

        case .project(let session):
            let status = TrackStatus(session)
            let rows = status.rows.filter { allTracks || $0.selected }
            func names(_ rows: [TrackStatus.Row]) -> String {
                guard !rows.isEmpty else { return "None" }
                return rows.map { $0.title + ($0.hidden ? " (hidden)" : "") + ($0.track.locked ? " (locked)" : "") }
                    .joined(separator: ", ")
            }
            let channel = allTracks || session.passageChannel == .both ? "All channels" : session.passageChannel.title
            affected = names(rows) + " · " + channel
            excluded = allTracks ? "None" : names(status.rows.filter { !$0.selected })
            var trial = session.project
            let ids = Set(rows.map(\.id))
            let locked = rows.filter(\.track.locked)
            guard session.canPerform(allTracks ? .deleteAllTracks : .deleteSelection),
                  (try? trial.delete(interval, in: ids, closeGap: session.closesGapAfterDelete)) != nil else {
                if !locked.isEmpty { consequence = "Delete blocked by " + names(locked) + "." }
                else if !allTracks { consequence = status.deletion }
                else { consequence = interval.isEmpty ? "Select a time range first." : "Delete is unavailable." }
                resultingFrames = nil
                return
            }
            resultingFrames = trial.duration
            if !session.closesGapAfterDelete { consequence = "Leave \(length) frames of silence. Later clips stay in place." }
            else if rows.count == status.rows.count {
                consequence = "Close the gap on all tracks. Project markers and named ranges follow the cut."
            } else {
                consequence = "Close the gap only on the selected tracks. Other tracks, project markers and named ranges stay in place."
            }
        }
    }

    static func clipboard(_ reference: AudioClipboard.Reference) -> String {
        if let slot = reference.activeSlot { return "Slot \(slot.id) · \(slot.name) · \(slot.frames.formatted()) frames" }
        if let timeline = reference.timeline {
            return "\(timeline.tracks.count) tracks · \(timeline.frames.formatted()) frames at \(timeline.rate.formatted()) Hz"
        }
        guard let clip = reference.audio, clip.frameCount > 0 else { return "Empty" }
        return "\(clip.channelCount) ch · \(clip.frameCount.formatted()) frames at \(clip.sampleRate.formatted()) Hz"
    }
}

/// Keep the original control scope for saved keyboard layouts. These
/// actions now live in the inspector alongside the selection boundaries.
enum EditTargetSheet {
    static let scope = "Review Edit Target"
    static var targets: Set<ShortcutTarget> {
        var result = Set<ShortcutTarget>()
        func add(_ scope: String, _ name: String, _ title: String) {
            result.insert(ShortcutTarget(kind: "control", context: scope, name: "editTarget." + name, action: "Activate", label: title))
        }
        result.insert(ShortcutTarget(kind: "control", context: "Waveform", name: "waveform.editChannels",
                                     action: "Activate", label: "Edit channels"))
        for context in ["Waveform", "Multitrack"] {
            add(context, "show", "Selection Details")
            add(context, "details", "Document Details")
            add(context, "selection", "Selection")
        }
        for command in [EditorCommand.setSelection, .selectChannels, .audioClipboards, .allChannels, .editLeftChannel, .editRightChannel] {
            add(scope, command.rawValue, command.title)
        }
        add(scope, "all", "Review all tracks")
        add(scope, "tracks", "Track Status")
        add(scope, "ripple", "Close gaps automatically")
        add(scope, "done", "Back to Editor")
        return result
    }

}

struct InspectorSelection: View {
    let target: SelectionEndsTarget
    @State private var all = false
    @AppStorage private var ripple: Bool

    init(target: SelectionEndsTarget) {
        self.target = target
        _ripple = AppStorage(wrappedValue: true, "closeGapAfterDelete", store: target.defaults)
    }

    var body: some View {
        let result = EditTargetReview(target, allTracks: all)
        let selection = target.selection
        Text("Selection").font(.headline).accessibilityAddTraits(.isHeader)
        position("Start (frames)", "start", value: selection.lowerBound)
        position("Finish (frames)", "finish", value: selection.upperBound)
        LabeledContent("Length", value: "\(selection.count.formatted()) frames")
        action(.setSelection)
        Divider()
        switch target {
        case .project:
            Toggle("Review all tracks", isOn: $all).accessibilityIdentifier("editTarget.all")
            Button("Track Status") { target.perform(.showTrackStatus) }
                .accessibilityIdentifier("editTarget.tracks")
                .disabled(!target.canPerform(.showTrackStatus))
            HStack {
                action(.allChannels)
                action(.editLeftChannel)
                action(.editRightChannel)
            }.disabled(all)
        case .waveform(let session):
            action(.selectChannels)
            if !selection.isEmpty { InspectorLevels(session: session) }
        }
        Text(result.affected).textSelection(.enabled)
        if result.excluded != "None" {
            Text("Excluded · " + result.excluded).textSelection(.enabled)
        }
        Divider()
        Text(all ? "Cut or delete on all tracks" : "Cut or delete selection")
            .font(.headline).accessibilityAddTraits(.isHeader)
        Toggle("Close gaps automatically", isOn: $ripple)
            .accessibilityIdentifier("editTarget.ripple")
            .helpTag("Apply this setting to subsequent cuts and deletions.")
        Text(result.consequence)
        if let after = result.resultingFrames {
            LabeledContent("New duration", value: EditorTime.string(frame: after, rate: target.rate))
                .helpTag("\(after.formatted()) frames")
        }
        if !selection.isEmpty {
            InspectorTool(target: target, command: all ? .measureCutAllTracks : .measureCut)
        }
        Divider()
        Text("Clipboard · " + EditTargetReview.clipboard(AudioClipboard.shared.reference))
        action(.audioClipboards)
    }

    private func action(_ command: EditorCommand) -> some View {
        Button(command.title) { target.perform(command) }
            .disabled(!target.canPerform(command))
            .accessibilityIdentifier("editTarget." + command.rawValue)
    }

    private func position(_ title: String, _ field: String, value: Int) -> some View {
        let span = target.selection
        return InspectorField(title, field, value: String(value),
                              invalid: "Check the start and finish against the document duration.") { text in
            guard target.canAdjust, target.selection == span,
                  let frame = FramePosition(value, rate: target.rate, clock: target.programmeClock).parse(text),
                  (0...target.frames).contains(frame) else { return false }
            let start = field == "start" ? frame : span.lowerBound
            let finish = field == "finish" ? frame : span.upperBound
            guard start <= finish else { return false }
            switch target {
            case .waveform(let session): session.select(start..<finish)
            case .project(let session): session.selection = start..<finish
            }
            return true
        }.disabled(!target.canAdjust)
    }
}

private struct InspectorLevels: View {
    let session: EditorSession
    private struct Request: Equatable {
        let source: UUID
        let range: Range<Int>
    }
    @State private var measurement: (Request, [ChannelStatistics])?
    @State private var failed: Request?

    var body: some View {
        let request = Request(source: session.clip.sampleIdentity, range: session.selection)
        VStack(alignment: .leading, spacing: 4) {
            if let (key, levels) = measurement, key == request {
                ForEach(session.selectedChannels, id: \.self) { channel in
                    if levels.indices.contains(channel) {
                        let result = levels[channel]
                        let label = "Channel \(channel + 1)"
                        if result.valid == 0 { Text(label + " · No finite samples") }
                        else {
                            LabeledContent(label, value: "Peak \(db(result.peak)) · RMS \(db(result.rms))")
                                .accessibilityIdentifier("inspector.levels.\(channel)")
                                .helpTag("Levels in dBFS")
                        }
                        if result.invalid > 0 { Text("\(result.invalid.formatted()) invalid samples excluded") }
                    }
                }
            } else if failed == request {
                Text("This range could not be measured.")
            } else {
                Text("Measuring levels…").foregroundStyle(.secondary)
            }
        }
        .monospacedDigit()
        .task(id: request) {
            // Cancellation is checked once per block by the audio routine.
            // A rapid drag must not leave old results against new brackets.
            do {
                let result = try await SoundAnalysis.statistics(session.clip, range: request.range)
                try Task.checkCancellation()
                measurement = (request, result)
            } catch is CancellationError { }
            catch { failed = request }
        }
    }

    private func db(_ value: Double) -> String {
        value > 0 ? (20 * log10(value)).formatted(.number.precision(.fractionLength(1))) : "−∞"
    }
}
