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
    @AppStorage("meterFloor") private var meterFloor = -60
    private var display = EditorDisplay()
    private var headerDisplay = TrackHeaderDisplay()
    private var trackFont: Font { display.enlarged ? display.font : .body }
    static let collapsedHeaderWidth: CGFloat = 64

    var body: some View {
        ScrollViewReader { reader in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    lanes(in: nil)
                    ForEach(session.folderRows(visibleOnly: true)) { row in
                        let folder = row.folder
                        let descendants = session.descendantFolderIDs(folder.id)
                        let count = session.project.tracks.filter { $0.folderID.map(descendants.contains) == true }.count
                        let expanded = !session.collapsedFolders.contains(folder.id)
                        HStack(spacing: 8) {
                            Button {
                                if expanded { session.collapsedFolders.insert(folder.id) }
                                else { session.collapsedFolders.remove(folder.id) }
                            } label: {
                                HStack(spacing: 8) {
                                    Image(systemName: expanded ? "chevron.down" : "chevron.right").font(.caption)
                                    Label(folder.name, systemImage: "folder").font(trackFont.weight(.medium))
                                    Text(count.formatted()).font(display.timeFont).foregroundStyle(.secondary)
                                }
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(folder.name + " folder")
                            .accessibilityValue((expanded ? "Expanded" : "Collapsed") + ", \(count) tracks")
                            .accessibilityIdentifier("folder.disclosure.\(folder.id)")
                            Spacer()
                            Menu {
                                TimelineFolderMenuItems(session: session, folderID: folder.id)
                            } label: { Label("Folder Actions", systemImage: "ellipsis.circle") }
                            .menuStyle(.borderlessButton).fixedSize().labelStyle(.iconOnly)
                            .accessibilityLabel("Actions for \(folder.name)")
                            .accessibilityIdentifier("folder.actions.\(folder.id)")
                            .helpTag("Open commands for the \(folder.name) folder.")
                        }
                        .padding(.leading, CGFloat(min(row.depth, 6)) * 12 + 12)
                        .padding(.trailing, 12).padding(.vertical, 8)
                        .background(Color(nsColor: .controlBackgroundColor))
                        if expanded { lanes(in: folder.id, depth: row.depth + 1) }
                    }
                }
            }
            .onChange(of: session.keyboardFocusRequest, initial: true) {
                // Scroll the requested track into view so keyboard focus can reach a lane outside
                // the visible area.
                if let request = session.keyboardFocusRequest { reader.scrollTo(request.track) }
            }
            .accessibilityLabel("Tracks")
        }
    }

    private func lanes(in folder: UUID?, depth: Int = 0) -> some View {
        ForEach(session.project.tracks.filter { $0.folderID == folder }) { track in
            let height = session.trackLaneHeights[track.id] ?? (compact ? 72 : TimelineSession.defaultTrackHeight)
            HStack(alignment: .top, spacing: 0) {
                trackHeader(track, depth: depth, height: height)
                    .frame(width: max(Self.collapsedHeaderWidth, headerWidth), height: height, alignment: .topLeading)
                    .background(session.selectedTracks.contains(track.id) ? Color.accentColor.opacity(0.14) : Color(nsColor: .controlBackgroundColor))
                VStack(spacing: 0) {
                    TimelineLane(track: track, session: session, highlight: highlight, interaction: interaction)
                        .frame(height: height)
                    if let findingsLane {
                        AnalysisFindingsLane(model: findingsLane,
                                             rows: findingsLane.laneRows(for: track.id, includesMix: audibleFindingTracks.contains(track.id)),
                                             visible: session.visibleRange, trackName: track.name, compact: compact)
                    }
                    heightGrip(track, height: height)
                }
            }
            .padding(.horizontal, 12)
            .id(track.id)
            Divider()
        }
    }

    private func trackHeader(_ track: TimelineTrack, depth: Int, height: CGFloat) -> some View {
        let selected = session.selectedTracks.contains(track.id)
        let expanded = headerWidth > 0
        return VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 4) {
                Button {
                    let event = NSApp.currentEvent
                    let extend = event?.type == .leftMouseUp && event?.modifierFlags.contains(.shift) == true
                    session.selectTrackFromHeader(track.id, extending: extend)
                } label: {
                    Label(track.name, systemImage: selected ? "checkmark.circle.fill" : "circle")
                        .labelStyle(EditorTransportLabel(showTitle: expanded))
                        .font(trackFont.weight(.semibold)).lineLimit(1)
                }
                .buttonStyle(.borderless)
                .contextMenu {
                    TimelineTrackMenuItems(session: session, trackID: track.id)
                }
                .accessibilityIdentifier("track.select.\(track.id)")
                .accessibilityLabel("Select \(track.name)")
                .accessibilityValue((selected ? "Selected" : "Unselected") + (track.locked ? ", locked" : ""))
                .helpTag("Add or remove \(track.name) from the edit target.")
                .disabled(!session.canChangeTrackSelection(track.id))
                .padding(.leading, expanded ? CGFloat(min(depth, 3)) * 4 : 0)
                if expanded, track.locked { Image(systemName: "lock").accessibilityHidden(true) }
                Spacer(minLength: 0)
                Menu {
                    TimelineTrackMenuItems(session: session, trackID: track.id)
                } label: {
                    Label("Track Actions", systemImage: "ellipsis.circle")
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .labelStyle(.iconOnly)
                .fixedSize()
                .accessibilityLabel("Track Actions for \(track.name)")
                .accessibilityIdentifier("track.actions.\(track.id)")
                .helpTag("Open selection, mixing and track settings commands for \(track.name).")
            }
            if expanded, headerDisplay.hasButtons {
                HStack(spacing: 3) { trackControls(track) }
            }
            if expanded, headerDisplay.meter { trackMeter(track) }
        }
        .padding(.horizontal, expanded ? 8 : 5)
        .padding(.top, 6)
        .controlSize(headerWidth >= 184 && height >= 80 ? display.controlSize : headerWidth >= 144 ? .small : .mini)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(track.name) track controls")
        .accessibilityIdentifier("track.header.\(track.id)")
    }

    @ViewBuilder private func trackControls(_ track: TimelineTrack) -> some View {
        if headerDisplay.mute { trackToggle(.muteTracks, track, "Mute", active: track.muted, symbol: "speaker.slash") }
        if headerDisplay.solo { trackToggle(.soloTracks, track, "Solo", active: track.solo, symbol: "headphones") }
        if headerDisplay.arm { trackToggle(.armTracks, track, "Arm for recording", active: track.armed, symbol: "record.circle") }
        if headerDisplay.settings {
            Button("Track Settings…", systemImage: "slider.horizontal.3") {
                session.performTrackMenuCommand(.trackSettings, trackID: track.id)
            }
            .labelStyle(.iconOnly)
            .accessibilityIdentifier("track.settings.\(track.id)")
            .accessibilityLabel("Settings for \(track.name)")
            .disabled(!session.canPerformTrackMenuCommand(.trackSettings, trackID: track.id))
            .helpTag("Open recording, mixing and clip settings for \(track.name).")
        }
    }

    private func heightGrip(_ track: TimelineTrack, height: CGFloat) -> some View {
        TimelineLaneHeightGrip(session: session, track: track, height: height)
    }

    @ViewBuilder private func trackMeter(_ track: TimelineTrack) -> some View {
        let input = session.recording || session.checkingInputs
        let level = session.trackLevels[track.id]
        let held = input ? level : session.playbackPeakHold.tracks[track.id]?.peak
        if (input || showMeter), level != nil || held != nil {
            EditorPeakMeter(name: track.name + (input ? " input peak" : " playback peak"), current: level ?? 0,
                            held: held ?? level ?? 0, floor: meterFloor,
                            showsBar: !display.numericMeters || headerWidth >= 160)
                .frame(maxWidth: 172, alignment: .leading)
        }
    }

    private func trackToggle(_ command: EditorCommand, _ track: TimelineTrack, _ label: String, active: Bool, symbol: String) -> some View {
        Toggle(isOn: Binding(get: { active }, set: { _ in session.performTrackMenuCommand(command, trackID: track.id) })) {
            Label(label, systemImage: active ? (command == .soloTracks ? "headphones.circle.fill" : symbol + ".fill") : symbol)
        }
        .toggleStyle(.button).labelStyle(.iconOnly)
        .helpTag(label + " · " + track.name)
        .accessibilityLabel(label + " " + track.name)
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
        .accessibilityElement()
        .accessibilityLabel("Height of \(track.name)")
        .accessibilityValue(Int(height.rounded()).formatted() + " points")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: session.performTrackMenuCommand(.increaseTimelineTrackHeight, trackID: track.id)
            case .decrement: session.performTrackMenuCommand(.decreaseTimelineTrackHeight, trackID: track.id)
            @unknown default: break
            }
        }
        .helpTag("Drag to change track height, or use the context menu.")
    }
}
