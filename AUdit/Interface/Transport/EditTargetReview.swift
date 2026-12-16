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

struct EditTargetButton: View {
    let target: SelectionEndsTarget
    let expanded: Bool
    @State private var showing = false
    @State private var next: EditorCommand?

    var body: some View {
        let description = target.targetDescription
        let label = description.count <= 24 ? description : String(description.prefix(23)) + "…"
        Button {
            showing = true
        } label: {
            Label(expanded ? label : "Target", systemImage: "scope")
                .lineLimit(1).truncationMode(.tail)
        }
        .accessibilityLabel("Review Edit Target")
        .accessibilityValue(target.targetDescription)
        .accessibilityIdentifier("editTarget.show")
        .helpTag("Review the selection, channels, clipboard and effect of Delete")
        .sheet(isPresented: $showing, onDismiss: {
            // Hand off only after the original sheet has closed. The owning
            // session rechecks availability before opening another control.
            if let next { self.next = nil; target.perform(next) }
        }) { EditTargetSheet(target: target) { next = $0 } }
    }
}

struct EditTargetSheet: View {
    static let scope = "Review Edit Target"
    static var targets: Set<ShortcutTarget> {
        var result = Set<ShortcutTarget>()
        func add(_ scope: String, _ name: String, _ title: String) {
            result.insert(ShortcutTarget(kind: "control", context: scope, name: "editTarget." + name, action: "Activate", label: title))
        }
        for context in ["Waveform", "Multitrack"] { add(context, "show", scope) }
        for command in [EditorCommand.setSelection, .selectChannels, .audioClipboards, .allChannels, .editLeftChannel, .editRightChannel] {
            add(scope, command.rawValue, command.title)
        }
        add(scope, "all", "Review all tracks")
        add(scope, "tracks", "Track Status")
        add(scope, "ripple", "Close gap after Cut or Delete")
        add(scope, "done", "Done")
        return result
    }

    let target: SelectionEndsTarget
    var follow: (EditorCommand) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var all = false
    @State private var tracks = false
    @AppStorage private var ripple: Bool

    init(target: SelectionEndsTarget, follow: @escaping (EditorCommand) -> Void) {
        self.target = target
        self.follow = follow
        _ripple = AppStorage(wrappedValue: true, "closeGapAfterDelete", store: target.defaults)
    }

    var body: some View {
        let result = EditTargetReview(target, allTracks: all)
        VStack(alignment: .leading, spacing: 12) {
            Text(Self.scope).font(.title2.bold())
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        let selection = target.selection
                        Text("Frames \(selection.lowerBound.formatted())–\(selection.upperBound.formatted()) · \(selection.count.formatted()) selected")
                            .monospacedDigit()
                        Spacer()
                        action(.setSelection)
                    }
                    switch target {
                    case .project(let session):
                        HStack {
                            Toggle("Review all tracks", isOn: $all).accessibilityIdentifier("editTarget.all")
                            Spacer()
                            Button("Track Status…") { tracks = true }
                                .accessibilityIdentifier("editTarget.tracks")
                                .disabled(session.busy || session.project.tracks.isEmpty)
                                .sheet(isPresented: $tracks) { TrackStatusView(session: session) }
                        }
                        HStack {
                            action(.allChannels, immediate: true)
                            action(.editLeftChannel, immediate: true)
                            action(.editRightChannel, immediate: true)
                        }.disabled(all)
                    case .waveform:
                        action(.selectChannels)
                    }
                    Divider()
                    Text("Target").font(.headline)
                    Text(result.affected).textSelection(.enabled)
                    Text("Excluded · " + result.excluded).textSelection(.enabled)
                    Divider()
                    Text(all ? "Cut or delete on all tracks" : "Cut or delete selection").font(.headline)
                    Text(result.consequence)
                    if let after = result.resultingFrames {
                        Text("Duration · \(target.frames.formatted()) → \(after.formatted()) frames (\(EditorTime.string(frame: after, rate: target.rate)))")
                            .monospacedDigit()
                    }
                    Toggle("Close gap after Cut or Delete", isOn: $ripple)
                        .accessibilityIdentifier("editTarget.ripple")
                    Text("Changes the Editing setting for subsequent cuts and deletions.").font(.callout).foregroundStyle(.secondary)
                    Divider()
                    HStack {
                        Text("Clipboard · " + EditTargetReview.clipboard(AudioClipboard.shared.reference))
                        Spacer()
                        action(.audioClipboards)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction).accessibilityIdentifier("editTarget.done")
            }
        }.padding(20).frame(minWidth: 550, minHeight: 558).shortcutScope(Self.scope)
    }

    private func action(_ command: EditorCommand, immediate: Bool = false) -> some View {
        Button(command.title) {
            if immediate { target.perform(command) }
            else { follow(command); dismiss() }
        }.disabled(!target.canPerform(command)).accessibilityIdentifier("editTarget." + command.rawValue)
    }
}
