import SwiftUI

/// Use project order for identifiers. Folder visibility and the current mix can
/// change independently of selection, including during playback.
@MainActor struct TrackStatus {
    struct Row: Identifiable {
        let track: TimelineTrack
        let number: Int
        let selected, hidden, excluded: Bool
        let input: String?
        var id: UUID { track.id }
        var title: String { "\(number). \(track.name)" }

        var state: String {
            var words = [selected ? "Selected" : "Unselected"]
            if track.locked { words.append("locked") }
            if hidden { words.append("hidden") }
            if track.muted { words.append("muted") }
            if track.solo { words.append("solo") }
            if track.editGroup != nil { words.append("linked") }
            if excluded && !track.muted { words.append("silent due to solo") }
            if track.armed { words.append("armed") }
            if let input { words.append(input) }
            if track.monitorsInput { words.append("monitoring") }
            return words.joined(separator: ", ")
        }
    }

    let rows: [Row]
    let counts, armed, deletion: String

    init(_ session: TimelineSession) {
        let visible = Set(session.visibleTrackIDs)
        let audible = Set(session.project.audibleTracks.map(\.id))
        rows = session.project.tracks.enumerated().map { index, track in
            var input: String?
            if let route = track.input {
                let source = session.availableInputs.first { $0.id == route.source }?.name
                let channels = route.channels == 1 ? "\(route.firstChannel + 1)" : "\(route.firstChannel + 1)–\(route.firstChannel + route.channels)"
                input = "\(source ?? "Input") \(channels)"
            }
            return Row(track: track, number: index + 1, selected: session.selectedTracks.contains(track.id),
                       hidden: !visible.contains(track.id), excluded: !audible.contains(track.id), input: input)
        }
        let selected = rows.filter(\.selected)
        let ready = rows.filter(\.track.armed)
        counts = "\(selected.count) selected · \(rows.count(where: \.track.locked)) locked · \(rows.count(where: \.hidden)) hidden · \(ready.count) armed · \(rows.count(where: \.excluded)) excluded from mix"
        armed = ready.isEmpty ? "No tracks armed" : "Armed for recording on " + ready.map {
            $0.title + ($0.hidden ? " (hidden)" : "") + ($0.input.map { " · " + $0 } ?? " · No input")
        }.joined(separator: ", ")
        let locked = selected.filter(\.track.locked)
        if selected.isEmpty { deletion = "Select tracks to delete a passage." }
        else if !locked.isEmpty { deletion = "Delete blocked by locked tracks " + locked.map(\.title).joined(separator: ", ") }
        else if session.passageChannel != .both { deletion = "Choose both channels to delete a passage." }
        else if session.selection.isEmpty { deletion = "Select a time range to delete a passage." }
        else if !session.canPerform(.deleteSelection) { deletion = "Delete unavailable" }
        else {
            deletion = (session.closesGapAfterDelete ? "Delete closes the gap on " : "Delete leaves silence on ") +
                selected.map { $0.title + ($0.hidden ? " (hidden)" : "") }.joined(separator: ", ")
        }
    }
}

@MainActor enum TrackShortcutCatalogue {
    static func controls(_ context: String, _ buttons: [String: String], focus: [String: String] = [:]) -> Set<ShortcutTarget> {
        Set(buttons.map { ShortcutTarget(kind: "control", context: context, name: $0.key, action: "Activate", label: $0.value) })
            .union(focus.map { ShortcutTarget(kind: "control", context: context, name: $0.key, action: "Focus", label: $0.value) })
    }
    /// Direct actions are restricted to the pane containing the control.
    /// “Show” commands are registered separately by the settings search.
    private static var settingControls: Set<ShortcutTarget> {
        var actions = [String: String]()
        let direct = [PreviewMeasurements.effectsKey, PreviewMeasurements.loudnessKey]
        for entry in SettingEntry.catalogue(in: .standard) {
            let key = entry.key
            if (entry.pane == .templates && key != "newTrack.prefix" && key != "newSoundChannels"
                && key != TimelineBrowserState.cueSecondsKey) || key.hasPrefix("compare.") || direct.contains(key) {
                actions[key] = entry.label
            }
        }
        var items = controls("Project Settings", actions.filter { !ProjectPreferenceSchema.shared.contains($0.key) },
                             focus: ["templates.name": "Template name"])
        for title in ["Remove Selected Template", "Rescan Plug-ins", "Add VST3 Folder…"] { actions[title] = title }
        items.formUnion(controls("AUdit Settings", actions, focus: ["templates.name": "Template name"]))
        return items
    }

    static var targets: Set<ShortcutTarget> {
        controls("Multitrack", ["timeline.trackStatus": TrackStatusView.title])
            .union(TrackStatusView.targets)
            .union(ProjectInspector.targets)
            .union(TimelineWorkspaceButtons.targets)
            .union(MixerView.targets)
            .union(AutomationLane.targets)
            .union(TemplateOptions.targets)
            .union(settingControls)
    }
}

struct TrackStatusButton: View {
    let session: TimelineSession
    @State private var open = false

    var body: some View {
        let status = TrackStatus(session)
        Button { open = true } label: {
            ViewThatFits(in: .horizontal) {
                Label(status.counts, systemImage: "list.bullet.rectangle").fixedSize()
                Label(TrackStatusView.title, systemImage: "list.bullet.rectangle").fixedSize()
                Image(systemName: "list.bullet.rectangle")
            }
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(TrackStatusView.title)
        .accessibilityIdentifier("timeline.trackStatus")
        .accessibilityValue([status.counts, status.armed, status.deletion].joined(separator: ". "))
        .helpTag("Show track states, recording destinations and the effect of Delete.")
        .disabled(session.project.tracks.isEmpty || session.busy)
        .sheet(isPresented: $open) { TrackStatusView(session: session) }
    }
}

struct TrackStatusView: View {
    static let title = "Track Status"
    static let targets = TrackShortcutCatalogue.controls(title, [
        "status.reveal": "Show in Timeline", "status.only": "Select Only", "status.toggle": "Toggle Selection",
        "status.mute": "Mute", "status.solo": "Solo", "status.arm": "Arm", "status.done": "Done"
    ], focus: ["status.tracks": "Tracks"])
    let session: TimelineSession
    @State private var selected: UUID?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let status = TrackStatus(session)
        VStack(alignment: .leading, spacing: 10) {
            Text(Self.title).font(.headline).accessibilityAddTraits(.isHeader)
            Text(status.counts)
            ScrollView {
                VStack(alignment: .leading, spacing: 4) {
                    Text(status.armed)
                    Text(status.deletion)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
            }.frame(maxHeight: 74)
            List(status.rows, selection: $selected) { row in
                VStack(alignment: .leading, spacing: 2) {
                    Text(row.title).fontWeight(.medium)
                    Text(row.state).font(.callout)
                }.accessibilityElement(children: .combine)
            }.accessibilityLabel("Tracks").accessibilityIdentifier("status.tracks")
            if let row = status.rows.first(where: { $0.id == selected }) {
                actions(row)
            }
            HStack {
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction).accessibilityIdentifier("status.done")
            }
        }
        .padding(18)
        .frame(width: 530, height: 410)
        .onAppear { selected = session.preferredTimelineLane ?? status.rows.first?.id }
        .onExitCommand { dismiss() }
        .shortcutScope(Self.title)
    }

    /// Revealing a hidden track should never silently add it to an edit.
    private func actions(_ row: TrackStatus.Row) -> some View {
        VStack(alignment: .leading) {
            HStack {
                Button("Show in Timeline") {
                    session.revealFolder(row.track.folderID)
                    session.requestTrackFocus(row.id)
                    dismiss()
                }.accessibilityIdentifier("status.reveal")
                Button("Select Only") {
                    session.revealFolder(row.track.folderID)
                    session.selectOnlyTrackFromHeader(row.id)
                }.disabled(session.project.tracks.count == 1 || session.selectedTracks == [row.id])
                    .accessibilityIdentifier("status.only")
                Button(row.selected ? "Remove from Selection" : "Add to Selection") {
                    session.revealFolder(row.track.folderID)
                    session.selectTrackFromHeader(row.id)
                }.disabled(session.project.tracks.count == 1).accessibilityIdentifier("status.toggle")
            }
            HStack {
                toggle("mute", .muteTracks, row, row.track.muted ? "Unmute" : "Mute")
                toggle("solo", .soloTracks, row, row.track.solo ? "Unsolo" : "Solo")
                toggle("arm", .armTracks, row, row.track.armed ? "Disarm" : "Arm").disabled(row.track.input == nil)
                if row.track.input == nil { Text("Choose an input in Track Settings to arm.").font(.caption) }
            }
        }.disabled(!session.timelineNavigationAvailable || !session.documentAllowsEdits())
    }

    private func toggle(_ id: String, _ command: EditorCommand, _ row: TrackStatus.Row, _ label: String) -> some View {
        Button(label) { session.performTrackMenuCommand(command, trackID: row.id) }
            .accessibilityIdentifier("status." + id)
            .disabled(!session.canPerformTrackMenuCommand(command, trackID: row.id))
    }
}
