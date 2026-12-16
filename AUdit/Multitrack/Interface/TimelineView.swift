import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct TimelineView: View {
    @Bindable var session: TimelineSession
    @AppStorage("showMeter") private var showMeter = true
    @AppStorage("layout.projectControls") private var showProjectControls = true
    @AppStorage(WaveformWindowLayout.overview) private var overview = false
    @AppStorage(WaveformWindowLayout.inspector) private var inspector = false
    @AppStorage(WaveformWindowLayout.analysis) private var analysis = false
    @AppStorage("showEditorTransport") private var showEditorTransport = true
    private var display = EditorDisplay()

    var body: some View {
        DocumentAnalysisLayout(document: session.analysisDocument) {
            TimelineBrowserLayout(session: session) {
                TimelineWorkspace(session: session) { editorContent }
            }
        }
        .editComparison(target: .project(session))
        .onChange(of: overview) { session.panels.overview = overview }
        .onChange(of: inspector) { session.panels.present(inspector ? .beside : .closed, in: session) }
        .onChange(of: analysis) {
            if let document = session.analysisDocument, AnalysisWindows.paneIsOpen(document) != analysis {
                if analysis { document.analysisPresentation?.pane = AnalysisWindows.model(document) }
                else { AnalysisWindows.perform(.toggleAnalysisPane, document: document) }
            }
        }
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
                NavigationFields(rate: session.rate, frameCount: session.duration, origin: "Project", clock: session.project.programmeClock, entry: .position(session.currentPosition()) { session.seek($0) })
            case .selection:
                NavigationFields(rate: session.rate, frameCount: session.duration, origin: "Project", clock: session.project.programmeClock, entry: .selection(session.selection) { session.selection = $0 })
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
            if showProjectControls {
                projectControls(compact: compact)
            } else {
                Button("Show Project Controls", systemImage: "chevron.down") { showProjectControls = true }
                    .accessibilityIdentifier("layout.expandProject").padding(.horizontal, 12).padding(.vertical, 4)
            }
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
                TimelineOverview(session: session)
                TimelineLanes(session: session, compact: compact)
            }
            Divider()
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
            EditorSelectionControlStrip(target: .project(session))
            TimelineRecordingPath(session: session).padding(.horizontal, 12)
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
                if !session.project.tracks.isEmpty {
                    TrackStatusButton(session: session)
                }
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
            .controlSize(compact ? .small : display.controlSize)
            .padding(.horizontal, 10).padding(.bottom, compact ? 5 : 12)
        }
        .task { await session.refreshInputs() }

    }

    private func projectControls(compact: Bool) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                collapse
                projectMenus(compact: compact, overflow: false)
                masterMeters(horizontal: false)
            }.fixedSize(horizontal: true, vertical: false)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    collapse
                    projectMenus(compact: true, overflow: true)
                }
                masterMeters(horizontal: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 10)
        .padding(.vertical, compact ? 4 : 8)
    }

    private var collapse: some View {
        Button("Hide Project Controls", systemImage: "chevron.up") { showProjectControls = false }
            .labelStyle(.iconOnly).accessibilityIdentifier("layout.collapseProject")
            .helpTag("Collapse the project menus and master meters.")
    }

    private func liveEditorMenu(for insert: PluginInsert, owner: String) -> some View {
        Menu(owner + " · " + insert.descriptor.name) {
            Button("Open Live Editor…") { Task { await session.openLiveEditor(insert, generic: !EffectPreferences.vendorEditor(insert.descriptor, defaults: session.defaults)) } }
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

    private func projectMenus(compact: Bool, overflow: Bool) -> some View {
        HStack {
            Menu("Tracks", systemImage: "waveform") {
                Button("Add Track (\(session.newTrackFormat == .mono ? "Mono" : "Stereo"))") { session.addTrack() }
                    .accessibilityIdentifier("timeline.addDefaultTrack")
                    .disabled(!session.canPerform(.addMonoTrack))
                command(.addMonoTrack)
                command(.addStereoTrack)
                Divider()
                command(.trackSettings)
                command(.trackEffects)
                command(.exportTracks)
                command(.renameTrack)
                Menu("Organise") {
                    Button("Link Track Moves") { session.groupSelection(true) }
                        .accessibilityIdentifier("timeline.linkMoves").disabled(!session.canGroupSelection)
                    Button("Unlink Track Moves") { session.groupSelection(false) }
                        .accessibilityIdentifier("timeline.unlinkMoves").disabled(!session.canUngroupSelection)
                    Divider()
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
                    PluginWindows.shared.edit(session.masterInsertChain, title: "Master Effects", master: true, defaults: session.defaults, commit: session.setMasterInsertChain)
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
            if overflow {
                Menu("More") { TimelineWorkspaceButtons(session: session).actions }
                    .accessibilityIdentifier("layout.projectMore")
            } else {
                TimelineWorkspaceButtons(session: session)
            }
        }
        .disabled(!session.editingAvailable && !session.canPerform(.exportSound))
        .controlSize(overflow ? .small : compact ? .regular : display.controlSize)
        .labelStyle(ProjectMenuLabel(icons: !overflow))
    }

    @ViewBuilder private func masterMeters(horizontal: Bool) -> some View {
        if showMeter && (session.masterLevels.count == 2 || !session.playbackPeakHold.master.isEmpty) {
            let layout = horizontal ? AnyLayout(HStackLayout(spacing: 12)) : AnyLayout(VStackLayout(spacing: 2))
            layout {
                ForEach(0..<2, id: \.self) { channel in
                    TimelineMasterMeter(session: session, channel: channel)
                        .frame(width: display.numericMeters ? 190 : 135)
                }
            }
        }
    }

    private func accessibleTransport(compact: Bool) -> some View {
        EditorTransportButtons(target: .project(session), layout: .adaptive,
                               showsLabels: display.showsTransportLabels(compact: compact),
                               compact: compact) { recordButton(compact: compact) }
            .controlSize(compact ? .regular : display.controlSize)
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Transport controls")
            .accessibilityIdentifier("editor.transportControls")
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
        if session.captureStarting && !session.recording && !session.checkingInputs {
            RecordingLeadInView(schedule: session.cueSchedule, preparing: session.status)
        } else if session.recording || session.checkingInputs {
            VStack(alignment: .trailing, spacing: 2) {
                let text = session.recording ? "Recording" : session.status
                let time = EditorTime.string(frame: session.position, rate: session.rate)
                Text("\(text)  \(time)").font(display.timeFont.weight(.semibold))
                    .accessibilityLabel("Transport").accessibilityValue("\(text), \(time)")
                if let problem = session.monitorStatus { Text(problem).font(.caption).foregroundStyle(.secondary) }
                RecordingInputPeakView(peak: session.inputPeak, meters: session.playbackPeakHold.input, compact: true).frame(minWidth: 160)
            }
        } else {
            EditorTimeReadout(target: .project(session), showsDuration: !compact)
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
        let expanded = session.panels.envelopes.contains(track.id)
        let content = VStack(spacing: 0) {
            TimelineLane(track: track, session: session, highlight: highlight, interaction: interaction)
                .frame(minHeight: expanded ? 84 : 0)
            if expanded { AutomationLane(session: session, track: track) }
            if let findings {
                AnalysisFindingsLane(model: findings, rows: findings.laneRows(for: track.id, includesMix: audible.contains(track.id)),
                                     visible: session.visibleRange, trackName: track.name)
            }
        }.padding(.horizontal, 12).padding(.vertical, 4)
        return Group {
            if expanded {
                GeometryReader { geometry in
                    ScrollView { content.frame(minHeight: geometry.size.height) }
                }
            } else { content }
        }
    }
}

private struct ProjectMenuLabel: LabelStyle {
    let icons: Bool
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 5) {
            if icons { configuration.icon }
            configuration.title
        }.fixedSize()
    }
}
