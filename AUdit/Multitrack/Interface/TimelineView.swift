import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct TimelineView: View {
    @Bindable var session: TimelineSession
    @AppStorage("showMeter") private var showMeter = true
    @AppStorage("meterFloor") private var meterFloor = -60
    @AppStorage("showEditorTransport") private var showEditorTransport = true
    private var display = EditorDisplay()

    var body: some View {
        DocumentAnalysisLayout(document: session.analysisDocument) {
            TimelineBrowserLayout(session: session) { editorContent }
        }
        .editComparison(target: .project(session))
        // A track dialog can be launched from the timeline browser. Give the dialog's finish
        // handler and the browser a chance to restore their focus after it closes.
        .sheet(item: $session.trackDialog, onDismiss: {
            session.finishTrackPresentation?()
            session.restoreBrowserFocusAfterSheet()
        }) { dialog in
            TrackDialogView(session: session, dialog: dialog)
        }
        .sheet(item: $session.navigationDialog, onDismiss: session.stopNamedRangeAudition) { dialog in
            switch dialog {
            case .position:
                NavigationFields(rate: session.rate, frameCount: session.duration, entry: .position(session.currentPosition()) { session.seek($0) })
            case .selection:
                NavigationFields(rate: session.rate, frameCount: session.duration, entry: .selection(session.selection) { session.selection = $0 })
            case .nameRange(let frames):
                NamedRangeNameSheet(frames: frames, rate: session.rate, renaming: false,
                                    apply: { session.saveNamedRange($0, frames: frames) }, name: "")
            case .namedRanges:
                NamedRangesView(session: session)
            case .selectionEnds:
                SelectionEndsView(target: .project(session))
            case .cutMeasurements:
                if let work = session.cutMeasurement {
                    PreviewMeasurementView(title: "Preview Cut Measurements", work: work)
                        .onDisappear { session.cutMeasurement = nil }
                }
            }
        }
        .alert("Timeline", isPresented: Binding(get: { session.errorMessage != nil }, set: { if !$0 { session.errorMessage = nil; session.finishTrackPresentation?() } })) {
            Button("OK") { session.errorMessage = nil }
        } message: { Text(session.errorMessage ?? "") }
    }

    private var editorContent: some View {
        GeometryReader { geometry in
            // Choose compact spacing from the available height. Horizontal layouts can adapt
            // independently as the window narrows.
            editorLayout(compact: geometry.size.height < (display.enlarged ? 400 : 360))
        }
    }

    private func editorLayout(compact: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ViewThatFits(in: .horizontal) {
                HStack {
                    projectMenus(compact: compact)
                    Spacer(minLength: 12)
                    masterMeters(horizontal: false)
                }
                VStack(alignment: .leading, spacing: 6) {
                    projectMenus(compact: compact)
                    masterMeters(horizontal: compact)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 12)
            .padding(.vertical, compact ? 6 : 12)
            // An incomplete project remains open for recovery. Surface the missing-media state
            // alongside the editor so the user can relink it.
            if !session.project.missingMedia.isEmpty {
                missingMedia
            }
            let unavailable = session.project.unavailableInsertNames(session.unavailablePlugins)
            if !unavailable.isEmpty {
                DisclosureGroup("Unavailable plug-ins (\(unavailable.count))") {
                    ScrollView {
                        Text(unavailable.joined(separator: "\n"))
                            .frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled)
                    }.frame(maxHeight: 80)
                    Text("Playback skips these effects. Restore them or bypass the affected inserts before exporting their tracks.")
                        .font(.callout)
                    Button("Recheck Plug-ins") { session.checkPlugins(force: true) }
                        .disabled(!session.editingAvailable)
                }.padding(.horizontal, 12).padding(.bottom, 8)
            }
            Divider()
            if session.project.tracks.isEmpty {
                TimelineEmptyDropView(session: session)
            } else {
                TimelineLanes(session: session, compact: compact)
            }
            Divider()
            EditorSelectionControlStrip(target: .project(session))
            Group {
                if showEditorTransport {
                    ViewThatFits(in: .horizontal) {
                        HStack {
                            accessibleTransport(compact: compact)
                            Spacer(minLength: 12)
                            readout(compact: compact)
                        }.fixedSize(horizontal: true, vertical: false)
                        VStack(alignment: .leading, spacing: compact ? 4 : 8) {
                            accessibleTransport(compact: compact)
                            readout(compact: compact)
                        }
                    }
                } else {
                    readout(compact: compact)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, compact ? 6 : 12)
            if session.recording || session.checkingInputs {
                RecordingInputWarningsView(warnings: session.liveWarnings).padding(.horizontal, 12)
                if session.recording, let caption = session.liveCaption {
                    LiveRecordingCaptionView(text: caption) { Task { await session.recorder.markCaptionCue() } }
                        .padding(.horizontal, 12)
                }
            } else if !session.busy, let recent = session.recentRecordingWarnings {
                // Keep the latest take's warnings available after editing, while restricting their
                // jump targets to the revision where the take was placed.
                ReviewRecordingWarningsButton(review: recent.review, canGo: recent.revision == session.revision) { frame in
                    if !session.busy, recent.revision == session.revision { session.seek(frame) }
                }.padding(.horizontal, 12)
            }
            HStack {
                Menu {
                    command(.readEditTarget)
                    command(.allChannels)
                    command(.editLeftChannel)
                    command(.editRightChannel)
                    if session.project.tracks.count > 1 {
                        Divider()
                        command(.previousTrack)
                        command(.nextTrack)
                        command(.extendTrackUp)
                        command(.extendTrackDown)
                        command(.toggleFocusedTrack)
                        command(.selectOnlyFocusedTrack)
                        command(.selectAllTracks)
                    }
                } label: {
                    Label(targetLabel, systemImage: "scope").lineLimit(1)
                }
                .helpTag(session.passageTargetSummary)
                .accessibilityLabel("Edit target")
                .accessibilityValue(session.passageTargetSummary)
                .accessibilityIdentifier("timeline.editTarget")
                Menu("Selection") {
                    Button("Set Start") { session.perform(.markStart) }.disabled(!session.canPerform(.markStart))
                    Button("Set Finish") { session.perform(.markFinish) }.disabled(!session.canPerform(.markFinish))
                    Button("Select All") { session.perform(.selectAll) }.disabled(!session.canPerform(.selectAll))
                    command(.moveSelectionCloseGap)
                    command(.moveSelectionLeaveSilence)
                    Button("Go to Position…") { session.perform(.goToTime) }.disabled(!session.canPerform(.goToTime))
                    Button("Set Selection…") { session.perform(.setSelection) }.disabled(!session.canPerform(.setSelection))
                    command(.splitAtPlayhead)
                    Button("Trim to Selection") { session.trimToSelection() }.disabled(!session.canPerform(.trim))
                }.fixedSize()
                Spacer()
                Menu("Recording") {
                    Button(session.checkingInputs ? "Finish Input Check" : "Check Armed Inputs") {
                        if session.checkingInputs { session.endInputCheck() } else { session.startRecording(checking: true) }
                    }.disabled(session.recording || !session.checkingInputs && !session.canPerform(.record))
                    if session.recording || session.checkingInputs {
                        if session.recording && session.anchor < session.duration || !session.project.monitoredTracks.isEmpty {
                            ForEach(session.project.masterInserts.filter { !$0.bypassed }) { insert in
                                liveEditorMenu(for: insert, owner: "Master")
                            }
                        }
                        ForEach(session.project.monitoredTracks) { track in
                            ForEach(track.inserts.filter { !$0.bypassed }) { insert in
                                liveEditorMenu(for: insert, owner: track.name)
                            }
                        }
                    }
                    Button("Refresh Inputs") { Task { await session.refreshInputs() } }
                    Button("Show Recorded Takes") { session.showRecordedTakes() }
                }.fixedSize()
            }
            .padding(.horizontal, 12).padding(.bottom, compact ? 8 : 12)
        }
        .task { await session.refreshInputs() }

    }

    private func liveEditorMenu(for insert: PluginInsert, owner: String) -> some View {
        Menu(owner + " · " + insert.descriptor.name) {
            Button("Open Live Editor…") { Task { await session.openLiveEditor(insert, generic: !EffectPreferences.vendorEditor(insert.descriptor)) } }
            Button("Live Parameters…") { Task { await session.openLiveEditor(insert, generic: true) } }
        }
    }

    private var missingMedia: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Missing project media").font(.headline)
            Text("Locate each source to resume editing. Save the project to collect the replacements.")
            ScrollView {
                VStack(alignment: .leading) {
                    ForEach(session.project.missingMedia.keys.sorted { $0.uuidString < $1.uuidString }, id: \.self) { id in
                        let names = Set(session.project.mediaTracks.flatMap(\.regions).filter { $0.asset == id }.map(\.name))
                        Button("Locate " + names.sorted().joined(separator: ", ") + "…") {
                            let panel = NSOpenPanel()
                            panel.allowedContentTypes = [.audio]
                            panel.message = "Locate the source for " + id.uuidString + ".caf"
                            if panel.runModal() == .OK, let url = panel.url { session.relink(id, to: url) }
                        }
                        .accessibilityIdentifier("timeline.relink." + id.uuidString)
                        if let problem = session.project.missingMedia[id]?.problem {
                            Text(problem).font(.callout)
                        }
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.frame(maxHeight: 90)
        }.disabled(session.busy).padding(.horizontal, 12)
    }

    private func projectMenus(compact: Bool) -> some View {
        HStack {
            Menu("Tracks", systemImage: "waveform") {
                command(.addMonoTrack)
                command(.addStereoTrack)
                Divider()
                command(.trackSettings)
                command(.trackEffects)
                command(.exportTracks)
                command(.renameTrack)
                Menu("Organise") {
                    command(.newTrackFolder)
                    command(.newTrackSubfolder)
                    command(.renameTrackFolder)
                    command(.moveTrackFolder)
                    command(.moveTracksToFolder)
                    command(.selectFolderTracks)
                }
                Menu("Channels") {
                    command(.convertTrackToMono)
                    command(.convertTrackToStereo)
                    command(.splitTrackToMono)
                    command(.splitTrackToStereo)
                }
                command(.combineTracks)
                command(.restoreCombinedTracks)
            }
            Menu("Import", systemImage: "waveform.badge.plus") {
                command(.importCreate)
                command(.importReplace)
                command(.importAudioIntoTrack)
            }.disabled(!session.editingAvailable)
            Menu("Mix") {
                Button("Master Effects…") {
                    PluginWindows.shared.edit(session.masterInsertChain, title: "Master Effects", master: true, commit: session.setMasterInsertChain)
                }.disabled(!session.editingAvailable)
                Menu("Master Gain") {
                    ForEach([-12, -6, -3, 0, 3, 6], id: \.self) { value in
                        Button("\(value) dB") { session.setMasterGain(Double(value)) }
                    }
                }.disabled(!session.editingAvailable)
                Button("Recheck Project Plug-ins") { session.checkPlugins(force: true) }
                    .disabled(session.project.pluginDescriptors.isEmpty)
                Button("Export Mix…") { session.showAudioExport(.project) }.disabled(!session.canPerform(.exportSound))
            }
        }
        .disabled(!session.editingAvailable && !session.canPerform(.exportSound))
        .controlSize(compact ? .regular : display.controlSize)
    }

    @ViewBuilder private func masterMeters(horizontal: Bool) -> some View {
        if showMeter && (session.masterLevels.count == 2 || !session.playbackPeakHold.master.isEmpty) {
            let layout = horizontal ? AnyLayout(HStackLayout(spacing: 12)) : AnyLayout(VStackLayout(spacing: 2))
            layout {
                ForEach(0..<2, id: \.self) { channel in
                    let peak = session.masterLevels.indices.contains(channel) ? session.masterLevels[channel] : 0
                    EditorPeakMeter(name: channel == 0 ? "Master left" : "Master right",
                                    shortName: channel == 0 ? "L" : "R", current: peak,
                                    held: session.playbackPeakHold.master[channel]?.peak ?? peak,
                                    floor: meterFloor)
                        .frame(width: display.numericMeters ? 172 : 128)
                }
            }
            .contextMenu {
                Button("Reset Peak Hold") { session.perform(.resetMeterPeaks) }
                    .disabled(!session.canPerform(.resetMeterPeaks))
                    .helpTag(EditorCommand.resetMeterPeaks.helpTagText)
            }
        }
    }

    private func transport(compact: Bool) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 4) {
                // Preserve command order and membership when wrapping the transport into rows.
                // Every layout provides independent winding and selection marking controls.
                transportButtons([.rewind, .playPause, .stop, .fastForward, .markStart, .markFinish], compact: compact)
                recordButton(compact: compact)
            }.fixedSize()
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 4) { transportButtons([.rewind, .playPause, .stop], compact: compact) }
                HStack(spacing: 4) {
                    transportButtons([.fastForward, .markStart, .markFinish], compact: compact)
                    recordButton(compact: compact)
                }
            }.fixedSize()
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 4) { transportButtons([.rewind, .playPause, .stop], compact: compact) }
                HStack(spacing: 4) { transportButtons([.fastForward, .markStart, .markFinish], compact: compact) }
                recordButton(compact: compact)
            }
        }
        .controlSize(compact ? .regular : display.controlSize)
    }

    private func accessibleTransport(compact: Bool) -> some View {
        transport(compact: compact)
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Transport controls")
            .accessibilityIdentifier("editor.transportControls")
    }

    private func transportButtons(_ commands: [EditorCommand], compact: Bool) -> some View {
        ForEach(commands, id: \.self) { command in
            if command == .rewind || command == .fastForward {
                // Wind controls use the press event to distinguish a paused step from a held
                // action. Other transport buttons dispatch a single command.
                WindingButton(command, paused: session.status == "Paused", winding: session.pausedWinding,
                              showsTitle: display.showsTransportLabels(compact: compact),
                              perform: { _ = session.perform(command, at: nil, inputEvent: $0) })
                    .disabled(!session.canPerform(command))
            } else {
                Button { session.perform(command) } label: {
                    if command == .markStart || command == .markFinish {
                        let glyph = command == .markStart ? "[" : "]"
                        if display.showsTransportLabels(compact: compact) {
                            Label {
                                let label = command == .markStart ? "Start" : "Finish"
                                Text(compact ? label : "Set " + label)
                            } icon: {
                                Text(glyph).font(.body.monospaced())
                            }
                        } else {
                            Text(glyph).font(.body.monospaced())
                        }
                    } else {
                        Label(command.title, systemImage: symbol(command))
                            .labelStyle(EditorTransportLabel(showTitle: display.showsTransportLabels(compact: compact)))
                    }
                }
                .accessibilityLabel(command.title)
                .accessibilityIdentifier(command.title)
                .accessibilityInputLabels(command == .playPause ? ["Play or Pause", "Play", "Pause"] : [command.title])
                .helpTag(command.helpTagText)
                .disabled(!session.canPerform(command))
            }
        }
    }

    private func recordButton(compact: Bool) -> some View {
        // Use a stable accessibility identifier for the shared Record command as it changes its
        // title to finish the active take.
        let label = session.recording ? "Finish Recording" : "Record Armed Tracks"
        let enabled = session.canPerform(.record)
        return Button { session.perform(.record) } label: {
            Label(compact ? (session.recording ? "Finish" : "Record") : label,
                  systemImage: session.recording ? "stop.circle.fill" : "record.circle")
        }
        .labelStyle(EditorTransportLabel(showTitle: display.showsTransportLabels(compact: compact)))
        .foregroundStyle(enabled ? Color.red : .primary)
        .accessibilityLabel(label)
        .accessibilityIdentifier("Record Armed Tracks")
        .accessibilityInputLabels(["Record", "Finish Recording"])
        .helpTag("Start recording on the armed tracks, or finish the current take.")
        .disabled(!enabled)
    }

    @ViewBuilder private func readout(compact: Bool) -> some View {
        if compact && !session.captureStarting && !session.recording && !session.checkingInputs {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) { positionReadout; selectionReadout }.fixedSize()
                VStack(alignment: .leading, spacing: 2) { positionReadout; selectionReadout }
            }
        } else {
            detailedReadout
        }
    }

    private var detailedReadout: some View {
        VStack(alignment: .trailing, spacing: 2) {
            if session.captureStarting && !session.recording && !session.checkingInputs {
                RecordingLeadInView(schedule: session.cueSchedule, preparing: session.status)
            } else {
                positionReadout
            }
            if session.recording || session.checkingInputs {
                if let problem = session.monitorStatus { Text(problem).font(.caption).foregroundStyle(.secondary) }
                RecordingInputPeakView(peak: session.inputPeak).frame(minWidth: 160)
            } else if !session.captureStarting {
                selectionReadout
            }
        }
    }

    private var positionReadout: some View {
        let text = session.recording ? "Recording" : session.status
        let time = EditorTime.string(frame: session.position, rate: session.rate)
        return Text("\(text)  \(time)")
            .font(display.timeFont.weight(.semibold))
            .accessibilityLabel("Transport")
            .accessibilityValue("\(text), \(time)")
    }

    private var selectionReadout: some View {
        let start = EditorTime.string(frame: session.selection.lowerBound, rate: session.rate)
        let end = EditorTime.string(frame: session.selection.upperBound, rate: session.rate)
        return Button {
            session.perform(.setSelection)
        } label: {
            Text("\(start) – \(end)").font(display.timeFont)
        }
        .buttonStyle(.borderless)
        .disabled(!session.canPerform(.setSelection))
        .accessibilityLabel("Edit selected time range")
        .accessibilityValue("\(session.selection.lowerBound) to \(session.selection.upperBound) frames")
    }

    private func symbol(_ command: EditorCommand) -> String {
        switch command {
        case .stop: "stop.fill"
        default: "playpause.fill"
        }
    }

    private var targetLabel: String {
        guard !session.selectedTracks.isEmpty else { return "No tracks selected" }
        if session.passageChannel == .both {
            return session.selectedTracks.count == 1 ? session.selectedTrack?.name ?? "Track" : "\(session.selectedTracks.count) tracks"
        }
        let side = session.passageChannel == .right ? "Right only" : "Left only"
        return session.selectedTracks.count == 1 ? side + " · " + (session.selectedTrack?.name ?? "Track") : "\(side) · \(session.selectedTracks.count) tracks"
    }

    private func command(_ command: EditorCommand) -> some View {
        TimelineCommandMenuItem(command: command, enabled: session.canPerform(command)) { session.perform(command) }
    }

}

private struct TimelineLanes: View {
    let session: TimelineSession
    var compact = false
    @AppStorage("analysis.highlightFinding") private var highlightFinding = true
    @State private var interaction = TimelineLaneInteraction()
    private var display = EditorDisplay()

    var body: some View {
        GeometryReader { geometry in
            lanes(width: geometry.size.width)
        }
    }

    private func lanes(width: CGFloat) -> some View {
        let highlight = highlightFinding ? AnalysisHighlight(model: AnalysisWindows.highlightModel(session.analysisDocument)) : nil
        let lane = AnalysisWindows.findingsLaneModel(session.analysisDocument)
        let audible = lane == nil ? [] : Set(session.project.audibleTracks.map(\.id))
        let multitrack = session.project.tracks.count > 1
        let headerLimit = max(124, width - 252)
        let preferredWidth: CGFloat = compact ? 148 : (display.enlarged ? 208 : 176)
        let headerWidth = multitrack && session.trackHeadersVisible ? min(headerLimit, preferredWidth) : 0
        // Keep the ruler and viewport bar aligned with waveform time. Collapsed track headers still
        // occupy their disclosure column.
        let inset = multitrack ? max(TimelineTrackList.collapsedHeaderWidth, headerWidth) : 0
        return VStack(spacing: 0) {
            HStack(spacing: 0) {
                if multitrack {
                    headerBar(expanded: headerWidth > 0)
                        .frame(width: inset)
                        .padding(.leading, 12)
                }
                TimelineRuler(session: session, compact: compact)
                    .padding(.leading, multitrack ? 0 : 12).padding(.trailing, 12)
            }
            Divider()
            if let track = session.project.tracks.first, session.project.tracks.count == 1 {
                singleLane(track, highlight: highlight, findings: lane, audible: audible)
            } else {
                TimelineTrackList(session: session, highlight: highlight, compact: compact, findingsLane: lane,
                                  audibleFindingTracks: audible, headerWidth: headerWidth, interaction: interaction)
            }
            TimelineViewportBar(session: session)
                .padding(.leading, 12 + inset).padding(.trailing, 12)
                .padding(.vertical, 4)
        }
    }

    private func headerBar(expanded: Bool) -> some View {
        HStack(spacing: 4) {
            Button(session.trackHeadersVisible ? "Hide Track Headers" : "Show Track Headers", systemImage: "sidebar.left") {
                session.perform(.toggleTimelineTrackHeaders)
            }
            .helpTag("Collapse or expand track headers. The track selection and Track Actions buttons stay available.")
            .accessibilityIdentifier(EditorCommand.toggleTimelineTrackHeaders.rawValue)
            if expanded {
                Text("Tracks").font(.callout.weight(.semibold)).accessibilityHidden(true)
            }
            Spacer(minLength: 0)
            let configure = EditorCommand.configureTimelineTrackHeaders
            Button(configure.title, systemImage: "gearshape") { session.perform(configure) }
                .disabled(!session.canPerform(configure))
                .accessibilityIdentifier(configure.rawValue)
                .helpTag(configure.helpTagText)
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.borderless)
        .controlSize(.small)
        .padding(.horizontal, 5)
    }

    private func singleLane(_ track: TimelineTrack, highlight: AnalysisHighlight?, findings: AnalysisWorkspace?,
                            audible: Set<UUID>) -> some View {
        VStack(spacing: 0) {
            TimelineLane(track: track, session: session, highlight: highlight, interaction: interaction)
            if let findings {
                AnalysisFindingsLane(model: findings, rows: findings.laneRows(for: track.id, includesMix: audible.contains(track.id)),
                                     visible: session.visibleRange, trackName: track.name)
            }
        }.padding(.horizontal, 12).padding(.vertical, 4)
    }
}
