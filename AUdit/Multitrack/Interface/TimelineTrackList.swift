import AppKit
import SwiftUI

struct TimelineTrackList: View {
    let session: TimelineSession
    var highlight: AnalysisHighlight?
    var compact = false
    var findingsLane: AnalysisWorkspace?
    var audibleFindingTracks: Set<UUID> = []
    let headerWidth: CGFloat
    let interaction: TimelineLaneInteraction
    @AppStorage("showMeter") private var showMeter = true
    private var display = EditorDisplay()
    private var headerDisplay = TrackHeaderDisplay()
    private var trackFont: Font { display.enlarged ? display.font : .body }
    static let collapsedHeaderWidth: CGFloat = 64
    // Plain lists provide eight points of horizontal margin on each side.
    // Keep the twelve-point inset of the ruler and the viewport slider.
    private let rowInset: CGFloat = 4

    var body: some View {
        ScrollViewReader { reader in
            // Let AppKit provide an outline with real rows. A lazy stack
            // adds an opaque provider between the scroll area and the
            // controls, and can recycle the row under an accessibility cursor.
            List {
                let states = Dictionary(uniqueKeysWithValues: TrackStatus(session).rows.map { ($0.id, $0) })
                lanes(in: nil, states: states)
                ForEach(session.folderRows(visibleOnly: true)) { row in
                    folderHeader(row)
                    if !session.collapsedFolders.contains(row.id) {
                        lanes(in: row.id, depth: row.depth + 1, states: states)
                    }
                }
            }
            .listStyle(.plain)
            .onChange(of: session.keyboardFocusRequest, initial: true) {
                // Scroll the requested track into view so keyboard focus can reach a lane outside
                // the visible area.
                if let request = session.keyboardFocusRequest { reader.scrollTo(request.track) }
            }
            .accessibilityLabel("Tracks")
            .accessibilityIdentifier("timeline.trackList")
        }
    }

    private func folderHeader(_ row: TimelineSession.FolderRow) -> some View {
        let folder = row.folder
        let descendants = session.descendantFolderIDs(folder.id)
        let count = session.project.tracks.filter { $0.folderID.map(descendants.contains) == true }.count
        let expanded = !session.collapsedFolders.contains(folder.id)
        return HStack(spacing: 8) {
            Button {
                if expanded {
                    session.collapsedFolders.insert(folder.id)
                    if let request = session.keyboardFocusRequest, !session.visibleTrackIDs.contains(request.track) {
                        _ = session.consumeTrackFocus(request)
                    }
                } else { session.collapsedFolders.remove(folder.id) }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: expanded ? "chevron.down" : "chevron.right").font(.caption)
                    Label(folder.name, systemImage: "folder").font(trackFont.weight(.medium))
                    Text(count.formatted()).font(display.timeFont).foregroundStyle(.secondary)
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel((expanded ? "Collapse " : "Expand ") + folder.name)
            .accessibilityValue(count == 1 ? "1 track" : "\(count.formatted()) tracks")
            .accessibilityIdentifier("folder.disclosure.\(folder.id)")
            Spacer()
            Menu {
                TimelineFolderMenuItems(session: session, folderID: folder.id)
            } label: { Image(systemName: "ellipsis.circle").accessibilityLabel("Folder Actions") }
            .menuStyle(.borderlessButton).fixedSize().labelStyle(.iconOnly)
            .accessibilityLabel("Actions for \(folder.name)")
            .accessibilityIdentifier("folder.actions.\(folder.id)")
            .helpTag("Open commands for the \(folder.name) folder.")
        }
        .padding(.leading, CGFloat(min(row.depth, 6)) * 12 + rowInset)
        .padding(.trailing, rowInset).padding(.vertical, 8)
        .background(Color(nsColor: .controlBackgroundColor))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(folder.name + " folder")
        .accessibilityIdentifier("timeline.folderControls.\(folder.id)")
        .listRowInsets(EdgeInsets())
    }

    private func lanes(in folder: UUID?, depth: Int = 0, states: [UUID: TrackStatus.Row]) -> some View {
        ForEach(session.project.tracks.filter { $0.folderID == folder }) { track in
            let height = session.laneHeight(track, compact: compact)
            HStack(alignment: .top, spacing: 0) {
                trackHeader(track, depth: depth, height: height, row: states[track.id])
                    .frame(width: max(Self.collapsedHeaderWidth, headerWidth), height: height, alignment: .topLeading)
                    .background(session.selectedTracks.contains(track.id) ? Color.accentColor.opacity(0.14) : Color(nsColor: .controlBackgroundColor))
                    .overlay(alignment: .leading) {
                        if let colour = track.colour.flatMap(TrackColour.init(rawValue:)) { colour.shade.frame(width: 3) }
                    }
                VStack(spacing: 0) {
                    TimelineLane(track: track, session: session, highlight: highlight, interaction: interaction)
                        .frame(height: height)
                    if let findingsLane {
                        AnalysisFindingsLane(model: findingsLane,
                                             rows: findingsLane.laneRows(for: track.id, includesMix: audibleFindingTracks.contains(track.id)),
                                             visible: session.visibleRange, trackName: session.trackNames[track], compact: compact)
                    }
                    heightGrip(track, height: height)
                    if session.panels.envelopes.contains(track.id) {
                        AutomationLane(session: session, track: track)
                    }
                }
            }
            .padding(.horizontal, rowInset)
            .id(track.id)
            .listRowInsets(EdgeInsets())
        }
    }

    private func trackHeader(_ track: TimelineTrack, depth: Int, height: CGFloat, row: TrackStatus.Row?) -> some View {
        let selected = session.selectedTracks.contains(track.id)
        let expanded = headerWidth > 0
        return VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 4) {
                Toggle(isOn: Binding(get: { selected }, set: { _ in
                    let event = NSApp.currentEvent
                    let click = event?.type == .leftMouseDown || event?.type == .leftMouseUp
                    let extend = click && event?.modifierFlags.contains(.shift) == true
                    session.selectTrackFromHeader(track.id, extending: extend)
                })) {
                    if expanded {
                        Text(row?.title ?? session.trackNames[track])
                            .font(trackFont.weight(.semibold)).lineLimit(1).padding(.leading, 2)
                    }
                }
                .toggleStyle(.checkbox)
                .contextMenu {
                    TimelineTrackMenuItems(session: session, trackID: track.id)
                }
                .accessibilityIdentifier("track.select.\(track.id)")
                .accessibilityLabel("Select \(row?.title ?? session.trackNames[track])")
                .helpTag("Add or remove \(session.trackNames[track]) from the edit target.")
                .disabled(!session.canChangeTrackSelection(track.id))
                .padding(.leading, expanded ? CGFloat(min(depth, 3)) * 4 : 0)
                if expanded, track.locked { Image(systemName: "lock").accessibilityHidden(true) }
                if expanded, height < 82, headerDisplay.hasButtons {
                    // The shortest rows have no separate status line. Keep
                    // arming visible even if the button is hidden or locked.
                    if track.armed { armIndicator(row) }
                    if !headerDisplay.mute, track.muted {
                        Image(systemName: "speaker.slash.fill").accessibilityHidden(true)
                    }
                    if !headerDisplay.solo, track.solo {
                        Image(systemName: "headphones").accessibilityHidden(true)
                    }
                    if row?.excluded == true, !track.muted {
                        Text("S–").font(.caption).accessibilityHidden(true)
                    }
                }
                Spacer(minLength: 0)
                Menu {
                    TimelineTrackMenuItems(session: session, trackID: track.id)
                } label: {
                    Image(systemName: "ellipsis.circle").accessibilityLabel("Track Actions for \(session.trackNames[track])")
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .labelStyle(.iconOnly)
                .fixedSize()
                .accessibilityLabel("Track Actions for \(session.trackNames[track])")
                .accessibilityIdentifier("track.actions.\(track.id)")
                .helpTag("Open selection, mixing and track settings commands for \(session.trackNames[track]).")
            }
            // Keep the buttons still under the pointer when their state
            // changes. The status line belongs below them and its symbols
            // are already described by the header's accessibility value.
            if expanded, headerDisplay.hasButtons {
                HStack(spacing: 3) { trackControls(track) }
            }
            if !expanded || height >= 82 || !headerDisplay.hasButtons {
                HStack(spacing: 3) {
                    if !expanded { Text("\(row?.number ?? 0)").monospacedDigit() }
                    if track.armed { armIndicator(row) }
                    if track.muted { Image(systemName: "speaker.slash.fill") }
                    if track.solo { Image(systemName: "headphones") }
                    if row?.excluded == true && !track.muted {
                        Text(expanded ? "Solo elsewhere" : "S–").lineLimit(1)
                    }
                    if expanded, track.locked { Text("Locked").lineLimit(1) }
                }
                .font(.caption)
                .accessibilityHidden(true)
            }
            if expanded, headerDisplay.meter { trackMeter(track) }
        }
        .padding(.horizontal, expanded ? 8 : 5)
        .padding(.top, height < 82 ? 2 : 5)
        .controlSize(headerWidth >= 184 && height >= 96 ? display.controlSize : headerWidth >= 144 && height >= 82 ? .small : .mini)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(session.trackNames[track]) track controls")
        .accessibilityValue(row?.state ?? "")
        .accessibilityIdentifier("track.header.\(track.id)")
    }

    /// Reserve the red dot for an available recording route. Keep the
    /// warning in the same slot when the track needs setup or will be skipped.
    @ViewBuilder private func armIndicator(_ row: TrackStatus.Row?) -> some View {
        if row?.hasUsableInput == false || row?.omission != nil {
            Image(systemName: "exclamationmark.triangle").accessibilityHidden(true)
        } else {
            Image(systemName: "record.circle.fill").foregroundStyle(.red).accessibilityHidden(true)
        }
    }

    @ViewBuilder private func trackControls(_ track: TimelineTrack) -> some View {
        if headerDisplay.mute { trackToggle(.muteTracks, track, "Mute", active: track.muted, symbol: "speaker.slash") }
        if headerDisplay.solo { trackToggle(.soloTracks, track, "Solo", active: track.solo, symbol: "headphones") }
        if headerDisplay.arm {
            if session.hasRecordingInput(track, available: session.availableInputs) {
                trackToggle(.armTracks, track, "Arm for recording", active: track.armed, symbol: "record.circle")
            } else {
                TrackInputButton(session: session, track: track, id: "track.setupInput.\(track.id)", header: true)
            }
        }
        if headerDisplay.settings {
            Button("Track Settings…", systemImage: "slider.horizontal.3") {
                session.performTrackMenuCommand(.trackSettings, trackID: track.id)
            }
            .labelStyle(.iconOnly)
            .accessibilityIdentifier("track.settings.\(track.id)")
            .accessibilityLabel("Settings for \(session.trackNames[track])")
            .disabled(!session.canPerformTrackMenuCommand(.trackSettings, trackID: track.id))
            .helpTag("Open recording, mixing and clip settings for \(session.trackNames[track]).")
        }
    }

    private func heightGrip(_ track: TimelineTrack, height: CGFloat) -> some View {
        TimelineLaneHeightGrip(session: session, track: track, height: height)
    }

    @ViewBuilder private func trackMeter(_ track: TimelineTrack) -> some View {
        let input = session.recording || session.checkingInputs
        let level = session.trackLevels[track.id]
        let held = session.playbackPeakHold.held(track: track.id, monitoringInput: input)
        if (input || showMeter), level != nil || held != nil {
            TimelineTrackMeter(session: session, track: track, showsBar: !display.numericMeters || headerWidth >= 160)
                .frame(maxWidth: 172, alignment: .leading)
        }
    }

    private func trackToggle(_ command: EditorCommand, _ track: TimelineTrack, _ label: String, active: Bool, symbol: String) -> some View {
        Toggle(isOn: Binding(get: { active }, set: { _ in session.performTrackMenuCommand(command, trackID: track.id) })) {
            Label(label, systemImage: active ? (command == .soloTracks ? "headphones.circle.fill" : symbol + ".fill") : symbol)
        }
        .toggleStyle(.button).labelStyle(.iconOnly)
        .accessibilityLabel(label + " " + session.trackNames[track])
        .accessibilityIdentifier("track.\(command.rawValue).\(track.id)")
        .disabled(!session.canPerformTrackMenuCommand(command, trackID: track.id))
    }
}

private struct TimelineLaneHeightGrip: View {
    let session: TimelineSession
    let track: TimelineTrack
    let height: CGFloat
    @State private var originalHeight: CGFloat?
    @GestureState private var resizing = false

    var body: some View {
        ZStack {
            Rectangle().fill(.clear)
            Capsule().fill(.secondary).frame(width: 24, height: 2)
        }
        .frame(height: 10)
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 2, coordinateSpace: .global)
            .updating($resizing) { _, active, _ in active = true }
            .onChanged { drag in
                guard session.timelineNavigationAvailable else { return }
                if originalHeight == nil { originalHeight = height }
                if let originalHeight { session.setTrackHeight(track.id, points: originalHeight + drag.translation.height) }
            })
        .onChange(of: resizing) { if !resizing { originalHeight = nil } }
        .contextMenu {
            TimelineTrackHeightMenuItems(session: session, trackID: track.id)
        }
        .accessibilityRepresentation {
            // Native slider semantics expose both the current height and the
            // available range without adding a second focusable grip.
            Slider(value: Binding(get: { height }, set: { points in
                guard session.timelineNavigationAvailable else { return }
                session.setTrackHeight(track.id, points: points)
            }), in: TimelineSession.trackHeightRange, step: 24) {
                Text("Height of \(session.trackNames[track])")
            }
            .accessibilityValue(Int(height.rounded()).formatted() + " points")
            .disabled(!session.timelineNavigationAvailable)
        }
        .helpTag("Drag to change track height.")
    }
}
