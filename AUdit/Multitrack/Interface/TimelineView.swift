import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct TimelineView: View {
    @Bindable var session: TimelineSession
    @AppStorage("showMeter") private var showMeter = true
    @AppStorage(WaveformWindowLayout.toolbar) private var toolbarItems: Data?
    @AppStorage(WaveformWindowLayout.overview) private var overview = false
    @AppStorage(WaveformWindowLayout.inspector) private var inspector = false
    @AppStorage("showEditorTransport") private var showEditorTransport = true
    private var display = EditorDisplay()

    var body: some View {
        DocumentAnalysisLayout(document: session.analysisDocument) {
            TimelineBrowserLayout(session: session) {
                DocumentWorkspace(target: .project(session)) { editorContent }
            }
        }
        .editComparison(target: .project(session))
        .onChange(of: session.project.tracks.isEmpty) { _, empty in
            // Removing the last lane leaves no responder to receive a
            // track request. An attached sheet has its own return path.
            guard empty, let window = session.panels.editor as? DocumentWindow,
                  window.attachedSheet == nil, window.firstResponder === window || window.firstResponder is LaneResponder else { return }
            window.contentView?.layoutSubtreeIfNeeded()
            _ = window.focusRoute.focusEmptyProject()
        }
        .onChange(of: toolbarItems, initial: true) {
            let window = session.analysisDocument?.windowControllers.first?.window
            (window?.toolbar?.delegate as? DocumentToolbar)?.restore(toolbarItems)
        }
        .onChange(of: overview) { session.panels.overview = overview }
        .onChange(of: inspector) { session.panels.present(inspector ? .beside : .closed, in: session) }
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
        .editorNotices(session)
        // The inspector can replace the timeline in a compact window.
        // Keep observing for the mixer and inspector until the document closes.
        .task {
            if session.recordingInventory != nil { await session.refreshInputs() }
            else { await CaptureHardware.watchInputChanges(refresh: session.refreshInputs) }
        }
    }

    private var editorContent: some View {
        GeometryReader { geometry in
            // Choose compact spacing from the available height. Horizontal layouts can adapt
            // independently as the window narrows.
            editorLayout(compact: geometry.size.height < (display.enlarged ? 400 : 360),
                         width: geometry.size.width)
        }
    }

    private func editorLayout(compact: Bool, width: CGFloat) -> some View {
        let narrow = width < (display.enlarged ? 890 : 610)
        return VStack(alignment: .leading, spacing: 0) {
            if session.showsMixSaveNotice {
                // A single static reading above the tracks remains available
                // with the transport hidden and adds no keyboard stop.
                Text("Audio files store the mix. Save Project As… keeps the tracks.")
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 4)
                    .accessibilityIdentifier("timeline.mixSaveNotice")
                Divider()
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
                    Text("Playback skips these effects. The project keeps their settings. Restore or bypass them before exporting.")
                        .font(.callout)
                    Button("Recheck Plug-ins") { session.checkPlugins(force: true) }
                        .disabled(!session.editingAvailable)
                }.padding(.horizontal, 12).padding(.bottom, 8)
            }
            if let track = session.firstRecordingTrack, session.project.tracks.isEmpty {
                // Until the take succeeds the project is still empty.
                // Replace the drop target and editing actions with the
                // destination name and keep a stop control in reach.
                VStack(spacing: 12) {
                    Text(track.name).font(.title3).fontWeight(.semibold)
                    if !showEditorTransport {
                        Button(EditorCommand.stopRecording.title) { session.perform(.stopRecording) }
                            .disabled(!session.canPerform(.stopRecording))
                            .accessibilityIdentifier("recordSetup.stopFirst")
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if session.project.tracks.isEmpty {
                TimelineEmptyDropView(session: session)
            } else {
                TimelineOverview(session: session, compact: compact)
                TimelineLanes(session: session, compact: compact)
            }
            Divider()
            // Record already appears on the empty canvas. Leave the
            // recording menu available, then show Stop during the first take.
            if showEditorTransport && (!session.project.tracks.isEmpty || session.firstRecordingTrack != nil) {
                EditorTransportBar(target: .project(session), compact: compact) {
                    EditorTransportButtons(target: .project(session), layout: .adaptive,
                        showsLabels: display.showsTransportLabels(compact: compact), compact: compact) {
                        recordButton(compact: compact)
                    }
                } options: {
                    recordingMenu(narrow: narrow)
                }
            } else if showEditorTransport || session.recording || session.checkingInputs {
                recordingMenu(narrow: false)
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .padding(.horizontal, 10).padding(.vertical, 4)
            }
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
            recordingLevels.padding(.horizontal, 12)
            EditorTimeReadout(target: .project(session), width: width) {
                masterMeters(horizontal: false)
            }
        }
    }

    private func recordingMenu(narrow: Bool) -> some View {
        Menu {
            ProjectRecordingButton(session: session)
            Button(session.checkingInputs ? "Finish Input Check" : "Check Armed Inputs") {
                if session.checkingInputs { session.endInputCheck() } else { session.startRecording(checking: true) }
            }.disabled(session.recording || !session.checkingInputs && !session.canCheckArmedInputs)
            if session.recording || session.checkingInputs {
                // A skipped input has no live plug-in editor.
                let monitored = session.captureProject.monitoredTracks.filter {
                    session.activeRecordingPlan?.routes[$0.id] != nil
                }
                if session.recording && session.anchor < session.duration || !monitored.isEmpty {
                    ForEach(session.project.masterInserts.filter { !$0.bypassed }) { insert in
                        liveEditorMenu(for: insert, owner: "Master")
                    }
                }
                ForEach(monitored) { track in
                    ForEach(track.inserts.filter { !$0.bypassed }) { insert in
                        liveEditorMenu(for: insert, owner: session.trackNames[track])
                    }
                }
            }
            Button("Refresh Inputs") { Task { await session.refreshInputs() } }
            Button("Show Recorded Takes") { session.showRecordedTakes() }
        } label: {
            Label("Recording", systemImage: "mic")
                .labelStyle(EditorTransportLabel(showTitle: !narrow))
        }
        .accessibilityLabel("Recording")
        .accessibilityIdentifier("Recording")
        .helpTag("Check armed inputs, refresh devices or show recorded takes.")
        .fixedSize()
    }

    private func liveEditorMenu(for insert: PluginInsert, owner: String) -> some View {
        Menu(owner + " · " + insert.descriptor.name) {
            Button("Open Live Editor…") { Task { await session.openLiveEditor(insert, generic: !EffectPreferences.vendorEditor(insert.descriptor, defaults: session.defaults)) } }
            Button("Live Parameters…") { Task { await session.openLiveEditor(insert, generic: true) } }
        }
    }

    @State private var locatingMedia = false

    private var missingMedia: some View {
        ViewThatFits(in: .horizontal) {
            HStack { missingMediaControls }.fixedSize()
            VStack(alignment: .leading, spacing: 4) { missingMediaControls }
        }
        .disabled(session.busy).padding(.horizontal, 12).padding(.vertical, 4)
        .sheet(isPresented: $locatingMedia) { RelinkMediaSheet(session: session) }
    }

    @ViewBuilder private var missingMediaControls: some View {
        Text("Missing project media (\(session.project.missingMedia.count))")
            .font(.headline)
        Button("Locate Project Media…") {
            session.relinkIssue = nil
            locatingMedia = true
        }
        .accessibilityIdentifier("mediaReview.show")
        .helpTag("The project keeps its edits. Locate the recordings to resume editing and saving.")
    }

    @ViewBuilder private func masterMeters(horizontal: Bool) -> some View {
        // Reserve the stereo pair before Play so the first peak and a
        // later reset cannot move the lanes under the pointer.
        if showMeter && (session.duration > 0 || session.masterLevels.count == 2 || !session.playbackPeakHold.master.isEmpty) {
            let layout = horizontal ? AnyLayout(HStackLayout(spacing: 12)) : AnyLayout(VStackLayout(spacing: 2))
            layout {
                ForEach(0..<2, id: \.self) { channel in
                    TimelineMasterMeter(session: session, channel: channel)
                        .frame(width: display.numericMeters ? 190 : 135)
                }
            }
        }
    }

    private func recordButton(compact: Bool) -> some View {
        // Use a stable accessibility identifier for the shared Record command as it changes its
        // title to finish the active take.
        let label = session.recordButtonTitle
        let enabled = session.canPerform(.record)
        return Button { session.perform(.record) } label: {
            Label(compact ? (session.recording ? "Finish" : "Record") : label,
                  systemImage: session.recording ? "stop.circle.fill" : "record.circle")
        }
        .labelStyle(EditorTransportLabel(showTitle: display.showsTransportLabels(compact: compact)))
        .foregroundStyle(enabled ? Color.red : .primary)
        .accessibilityLabel(label)
        .accessibilityValue(session.recordButtonValue)
        .accessibilityIdentifier("Record Armed Tracks")
        .accessibilityInputLabels(["Record", "Finish Recording"])
        .helpTag(session.recordButtonHint)
        .disabled(!enabled)
    }

    @ViewBuilder private var recordingLevels: some View {
        // Keep the clocks present through count-in, recording and input
        // checks. Change only the live indicators, never the selected range.
        VStack(alignment: .leading, spacing: 3) {
            if session.captureStarting && !session.recording && !session.checkingInputs {
                RecordingLeadInView(schedule: session.cueSchedule, preparing: session.status)
            } else if session.recording || session.checkingInputs {
                if let problem = session.monitorStatus { Text(problem).font(.caption).foregroundStyle(.secondary) }
                RecordingInputPeakView(peak: session.inputPeak, meters: session.playbackPeakHold.input, compact: true)
                    .frame(minWidth: 160)
            }
        }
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
            // A full-project view cannot pan. Give those points to the
            // tracks, particularly with both compact panes open.
            if session.visibleRange.count < session.duration {
                TimelineViewportBar(session: session)
                    .padding(.leading, 12 + inset).padding(.trailing, 12)
                    .padding(.vertical, 4)
            }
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
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Track headers")
        .accessibilityIdentifier("timeline.trackDisplay")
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
