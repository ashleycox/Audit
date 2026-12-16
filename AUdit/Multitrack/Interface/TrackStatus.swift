import SwiftUI

/// Use project order for identifiers. Folder visibility and the current mix can
/// change independently of selection, including during playback.
@MainActor struct TrackStatus {
    struct Row: Identifiable {
        let track: TimelineTrack
        let number: Int
        let selected, hidden, excluded: Bool
        let input: String?
        let hasUsableInput: Bool
        let omission: String?
        var id: UUID { track.id }
        var title: String { TrackNames.numbered(track, number: number, compact: true) }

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
            if let omission { words.append(omission.lowercased()) }
            else if track.monitorsInput && hasUsableInput { words.append("monitoring") }
            return words.joined(separator: ", ")
        }
    }

    let rows: [Row]
    let counts, summary, armed, deletion: String

    init(_ session: TimelineSession) {
        let visible = Set(session.visibleTrackIDs)
        let audible = Set(session.project.audibleTracks.map(\.id))
        // Headers, mixer and inspector share this row. An unavailable
        // input stays armed even if this take will leave it untouched.
        let plan = session.displayedRecordingPlan
        let skipped = session.recording ? "Skipped in this take" : "Will skip"
        rows = session.project.tracks.enumerated().map { index, track in
            var input: String?
            let usable = session.hasRecordingInput(track, available: session.availableInputs)
            // Validate before forming one-based channel numbers. Even an
            // unusable saved assignment must be safe to show and replace.
            if usable, let route = track.input {
                let source = session.availableInputs.first { $0.id == route.source }?.name
                let channels = route.channels == 1 ? "\(route.firstChannel + 1)" : "\(route.firstChannel + 1)–\(route.firstChannel + route.channels)"
                input = "\(source ?? "Input") \(channels)"
            } else if track.input != nil { input = "Input unavailable" }
            return Row(track: track, number: index + 1, selected: session.selectedTracks.contains(track.id),
                       hidden: !visible.contains(track.id), excluded: !audible.contains(track.id),
                       input: input, hasUsableInput: usable,
                       omission: track.armed && plan.skipsTracks && plan.routes[track.id] == nil ? skipped : nil)
        }
        let selected = rows.filter(\.selected)
        let ready = rows.filter(\.track.armed)
        let states = [
            (rows.count(where: \.track.locked), "locked"),
            (rows.count(where: \.hidden), "hidden"),
            (ready.count, "armed"),
            (rows.count(where: \.excluded), "excluded from mix")
        ]
        // Keep all counts, including zeros, alongside the recording destinations.
        summary = states.compactMap { value, label in value > 0 ? "\(value) \(label)" : nil }.joined(separator: " · ")
        counts = ([(selected.count, "selected")] + states).map { "\($0.0) \($0.1)" }.joined(separator: " · ")
        armed = ready.isEmpty ? "No tracks armed" : "Armed for recording on " + ready.map {
            let source = $0.input ?? "No input"
            let suffix = $0.omission.map { " · " + $0.lowercased() } ?? ""
            return $0.title + ($0.hidden ? " (hidden)" : "") + " · " + source + suffix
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
            if entry.group == .headers || (entry.pane == .templates && key != "newTrack.prefix" && key != "newSoundChannels"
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
        controls("Multitrack", ["timeline.trackStatus": TrackStatusView.title, "inspector.details": "Show Inspector Details"],
                 focus: ["timeline.trackList": "Tracks"])
            .union(TrackStatusView.targets)
            .union(ProjectInspector.targets)
            .union(TimelineWorkspaceButtons.targets)
            .union(MixerView.targets)
            .union(AutomationLane.targets)
            .union(TemplateOptions.targets)
            .union(settingControls)
    }
}

struct TrackStatusView: View {
    static let title = "Track Status"
    static let targets = TrackShortcutCatalogue.controls(title, [
        "status.reveal": "Show in Timeline", "status.only": "Select Only", "status.toggle": "Toggle Selection",
        "status.mute": "Mute", "status.solo": "Solo", "status.arm": "Arm",
        "status.setupInput": "Set Up Input…", "status.done": "Back to Editor"
    ], focus: ["status.tracks": "Tracks"])
    let session: TimelineSession
    let reveal: (UUID) -> Void
    @State private var selected: UUID?

    var body: some View {
        let status = TrackStatus(session)
        GeometryReader { area in
            // Keep at least two rows accessible in the smallest detached
            // panel. The summary and row actions scroll together if needed.
            let compact = area.size.height < 355
            VStack(alignment: .leading, spacing: 8) {
                if !compact {
                    ViewThatFits(in: .vertical) {
                        summary(status)
                        ScrollView {
                            summary(status).frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    .frame(maxHeight: 124, alignment: .top)
                }
                List(status.rows, selection: $selected) { row in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(row.title).fontWeight(.medium)
                        Text(row.state).font(.callout)
                    }
                    .accessibilityElement(children: .combine)
                }
                .frame(minHeight: 64)
                .accessibilityLabel("Tracks")
                .accessibilityIdentifier("status.tracks")
                let selectedRow = status.rows.first(where: { $0.id == selected })
                if compact {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 8) {
                            if let selectedRow { actions(selectedRow).controlSize(.small) }
                            summary(status)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(minHeight: 66, maxHeight: max(66, area.size.height * 0.5))
                } else if let selectedRow { actions(selectedRow) }
            }
        }
        .onChange(of: status.rows.map(\.id), initial: true) { _, ids in
            // Browsing status has its own selection. Deleting a row or
            // undoing an edit must never leave its actions pointing at a
            // different track by row number.
            if selected.map(ids.contains) != true {
                selected = session.preferredTimelineLane.flatMap { ids.contains($0) ? $0 : nil } ?? ids.first
            }
        }
    }

    private func summary(_ status: TrackStatus) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(status.counts).fontWeight(.medium)
            Text(status.armed)
            Text(status.deletion)
        }
        .textSelection(.enabled)
        .fixedSize(horizontal: false, vertical: true)
    }

    /// Revealing a hidden track should never silently add it to an edit.
    private func actions(_ row: TrackStatus.Row) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Button("Show in Timeline") {
                    reveal(row.id)
                }.accessibilityIdentifier("status.reveal")
                Button("Select Only") {
                    session.revealFolder(row.track.folderID)
                    session.selectOnlyTrackFromHeader(row.id)
                }.disabled(session.project.tracks.count == 1 || session.selectedTracks == [row.id])
                    .accessibilityIdentifier("status.only")
            }
            HStack {
                Button(row.selected ? "Remove from Selection" : "Add to Selection") {
                    session.revealFolder(row.track.folderID)
                    session.selectTrackFromHeader(row.id)
                }.disabled(session.project.tracks.count == 1).accessibilityIdentifier("status.toggle")
            }
            HStack {
                toggle("mute", .muteTracks, row, row.track.muted ? "Unmute" : "Mute")
                toggle("solo", .soloTracks, row, row.track.solo ? "Unsolo" : "Solo")
                if row.hasUsableInput {
                    toggle("arm", .armTracks, row, row.track.armed ? "Disarm" : "Arm")
                } else {
                    TrackInputButton(session: session, track: row.track, id: "status.setupInput")
                }
            }
        }.disabled(!session.timelineNavigationAvailable || !session.documentAllowsEdits())
    }

    private func toggle(_ id: String, _ command: EditorCommand, _ row: TrackStatus.Row, _ label: String) -> some View {
        Button(label) { session.performTrackMenuCommand(command, trackID: row.id) }
            .accessibilityIdentifier("status." + id)
            .disabled(!session.canPerformTrackMenuCommand(command, trackID: row.id))
    }
}
