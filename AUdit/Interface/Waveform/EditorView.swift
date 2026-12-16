import SwiftUI

struct EditorView: View {
    let session: EditorSession
    @AppStorage("recordButtonDictation") private var recordDictation = false
    @AppStorage("transportLayout") private var transport = "bottom"
    @AppStorage("overviewHeight") private var overviewHeight = 0
    @AppStorage("showEditorTransport") private var showEditorTransport = true
    @AppStorage(WaveformWindowLayout.inspector) private var inspector = false
    @AppStorage("showOverview") private var overview = true
    private var display = EditorDisplay()

    var body: some View {
        DocumentAnalysisLayout(document: session.analysisDocument) {
            DocumentWorkspace(target: .waveform(session)) { editorContent }
        }
        .editComparison(target: .waveform(session))
        .onChange(of: inspector) {
            session.panels.present(inspector ? .beside : .closed, for: .waveform(session))
        }
    }

    private var editorContent: some View {
        GeometryReader { geometry in
            // At the minimum window height keep the spectrogram and the
            // main plot usable together, even with enlarged timestamps.
            let tight = session.navigation.showSpectrogram && geometry.size.height < 360
            // The empty canvas already offers Record. Keep the transport
            // when it has a distinct job, including starting dictation.
            let hasAudio = session.clip.frameCount > 0
            let showsTransport = showEditorTransport && (hasAudio || session.dictation.active || recordDictation)
            let side = showsTransport && transport == "side" && geometry.size.width >= (display.showLabels ? 780 : 680)
            let narrow = geometry.size.width < (display.enlarged ? 970 : 760)
            VStack(spacing: 0) {
                if session.canPerform(.cancelProcessing) {
                    HStack {
                        ProgressView().controlSize(.small).accessibilityLabel("Processing audio")
                        Button("Cancel processing", systemImage: "xmark.circle") { session.perform(.cancelProcessing) }
                    }.padding(5)
                }
                if let group = session.navigation.markGroup, group.revision == session.waveformRevision {
                    WaveformMarkControls(session: session, group: group)
                    Divider()
                }
                HStack(spacing: 0) {
                    VStack(spacing: 0) {
                        waveformContent
                        if overview && hasAudio {
                            Divider()
                            WaveformPlot(session: session, overview: true)
                                .frame(height: tight ? 16 : (overviewHeight > 0 ? min(CGFloat(overviewHeight), geometry.size.height / 4)
                                                             : (geometry.size.height < 360 ? 22 : 36)))
                        }
                    }
                    if side {
                        Divider()
                        TransportControls(session: session, vertical: true, showsPosition: false)
                            .padding(12).frame(width: display.showLabels ? 254 : (display.enlarged ? 196 : 170))
                    }
                }
                Divider()
                if session.dictation.phase == .starting {
                    RecordingLeadInView(schedule: session.dictation.cueSchedule).padding(8)
                }
                if session.dictation.phase == .recording || session.dictation.phase == .paused {
                    RecordingInputWarningsView(warnings: session.dictation.liveWarnings)
                    if let caption = session.dictation.liveCaption {
                        LiveRecordingCaptionView(text: caption) { Task { await session.dictation.markCue() } }
                    }
                // Show completed recording warnings after capture and ongoing work are over.
                // Live recording gives the transport its own progress and cancellation
                // controls.
                } else if !session.dictation.active, !session.isBusy, let recent = session.recentRecordingWarnings {
                    ReviewRecordingWarningsButton(review: recent.review, canGo: recent.revision == session.waveformRevision) { frame in
                        if !session.isBusy, recent.revision == session.waveformRevision { session.seek(to: frame) }
                    }.padding(4)
                }
                let showButtons = showsTransport && !side && transport != "hidden"
                let compact = geometry.size.height < 380
                if showButtons {
                    EditorTransportBar(target: .waveform(session), compact: compact) {
                        TransportControls(session: session, showsPosition: false, compact: compact)
                    } options: {
                        if hasAudio { viewOptions(narrow: narrow) }
                    }
                } else if hasAudio {
                    HStack {
                        SelectionAuditionButtons(target: .waveform(session))
                        Spacer(minLength: 0)
                        viewOptions(narrow: narrow)
                    }
                    .padding(.horizontal, 10).padding(.vertical, 4)
                }
                EditorTimeReadout(target: .waveform(session), width: geometry.size.width) {
                    WaveformMeters(session: session)
                }
            }
        }
        .frame(minWidth: 300, minHeight: 245)
        .editorNotices(session)
        .sheet(item: Binding(get: { session.navigation.dialog }, set: { session.navigation.dialog = $0 }),
               onDismiss: session.stopNamedRangeAudition) { mode in
            switch mode {
            case .textToSpeech: SpeechGeneratorSheet(session: session)
            case .generator(let action): GeneratorSheet(session: session, action: action)
            case .silence, .autoCues, .findAudio: SoundSearchSheet(session: session, mode: mode)
            case .channels: ChannelPicker(session: session)
            case .mixToMono:
                MonoConversionSheet(name: session.displayName, canPreview: session.clip.frameCount > 0,
                                    previewAudio: session.previewMonoConversion,
                                    onConvert: { session.convertWholeSound(to: .mono) })
            case .blend: BlendMarkerSheet(session: session)
            case .crossfade: CrossfadeSheet(session: session)
            case .position:
                fields(.position(session.position) { session.seek(to: $0) })
            case .selection:
                fields(.selection(session.selection, session.select))
            case .nameRange(let frames):
                NamedRangeNameSheet(frames: frames, rate: session.rate, renaming: false,
                                    apply: { session.saveNamedRange($0, frames: frames) }, name: "")
            case .namedRanges: NamedRangesView(session: session)
            case .previewRange:
                let revision = session.waveformRevision
                let range = session.previewRange ?? (session.selection.isEmpty ? session.position..<session.position : session.selection)
                fields(.preview(range, usesFrames: session.defaults.string(forKey: "previewRangeUnits") != "seconds") { newRange in
                    if session.waveformRevision == revision { session.setPreviewRange(newRange) }
                })
            case .cutMeasurements:
                if let work = session.navigation.cutMeasurement {
                    PreviewMeasurementView(title: "Preview Cut Measurements", work: work)
                        .onDisappear { session.navigation.cutMeasurement = nil }
                }
            case .zoom:
                fields(.zoom(Double(session.visibleRange.count) / session.clip.sampleRate,
                             pixels: session.navigation.waveformPixels, anchor: session.zoomCentre,
                             amplitude: session.navigation.amplitudeScale) { seconds in
                    session.defaults.set(seconds, forKey: "customZoomSeconds")
                    session.zoom(seconds: seconds)
                })
            case .cue(let origin), .renameLastMarker(let origin):
                let name = session.clip.cuePoints.first { $0.frame == origin }?.name ?? ""
                fields(.cue(frame: origin, name: name, occupied: Set(session.cues), save: { session.editCue(at: origin, to: $0, name: $1) }),
                       focusMarkerName: mode == .renameLastMarker(origin))
            case .waveformMarkers: WaveformMarkerList(session: session)
            case .markerSelection: MarkerSelectionSheet(session: session)
            case .spectrogramInspector: SpectrogramInspector(session: session)
            case .selectionEnds: SelectionEndsView(target: .waveform(session))
            case .spectrogramChannel: SpectrogramChannelSheet(session: session)
            case .spectralSelection: SpectralSelectionSheet(session: session)
            case .spectralAttenuation:
                if let selection = session.spectralSelection {
                    SpectralAttenuationSheet(session: session, selection: selection)
                }
            }
        }
    }

    private func viewOptions(narrow: Bool) -> some View {
        HStack(spacing: narrow ? 6 : 10) {
            if session.clip.channelCount == 2 {
                let current = session.selectedChannels == [0] ? StereoEditTarget.left :
                    (session.selectedChannels == [1] ? .right : .both)
                Picker("Edit channels", selection: Binding(get: { current }, set: { session.perform($0.command) })) {
                    ForEach(StereoEditTarget.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .labelsHidden().fixedSize().controlSize(display.controlSize)
                .disabled(!session.canPerform(.selectChannels))
                .accessibilityIdentifier("waveform.editChannels")
                .helpTag("Choose channels for playback and editing")
            } else if session.clip.channelCount > 2 {
                // Long lists of channels can look like a smaller, complete
                // selection if clipped. Give the count and keep the entire
                // list in the help tag and the accessible name.
                let summary = session.channelSummary
                let count = "\(session.selectedChannels.count) of \(session.clip.channelCount)"
                Button { session.perform(.selectChannels) } label: {
                    ViewThatFits(in: .horizontal) {
                        Label(summary, systemImage: "slider.horizontal.3").fixedSize()
                        Label(count, systemImage: "slider.horizontal.3").fixedSize()
                        Image(systemName: "slider.horizontal.3")
                    }
                }
                .accessibilityLabel("Edit channels")
                .accessibilityValue(summary)
                .accessibilityIdentifier("waveform.editChannels")
                .helpTag("Select Channels · " + summary)
                .disabled(!session.canPerform(.selectChannels)).controlSize(display.controlSize)
            }
            WaveformZoomReading(session: session, expanded: !narrow)
        }
        .controlSize(narrow ? .small : display.controlSize)
    }

    // Keep the waveform editor and its optional panels in the same structure. Their
    // presentation follows window preferences while the session owns the underlying editing
    // and playback state.
    private var waveformContent: some View {
        GeometryReader { area in
            let lane = AnalysisWindows.findingsLaneModel(session.analysisDocument)
            let findings = lane?.laneRows(for: nil) ?? []
            let compactLane = area.size.height < 180
            let laneHeight = findings.isEmpty ? 0 : AnalysisFindingsLane.height(compact: compactLane)
            VStack(spacing: 0) {
                soundPlot
                if let lane {
                    AnalysisFindingsLane(model: lane, rows: findings, visible: session.visibleRange,
                                         darkBackground: true, compact: compactLane)
                }
                if session.navigation.showSpectrogram && session.clip.frameCount > 0 {
                    let markerHeight: CGFloat = session.cues.isEmpty ? 0 : (display.enlarged ? 24 : 18)
                    let layout = SpectrogramSplitLayout(height: area.size.height,
                        waveformMinimum: display.textSize.rulerHeight + markerHeight + laneHeight + 48)
                    let height = layout.height(for: session.navigation.spectrogramHeight)
                    SpectrogramDivider(session: session, layout: layout, height: height)
                        .frame(height: SpectrogramSplitLayout.dividerHeight)
                    WaveformSpectrogram(session: session).frame(height: height)
                }
            }
        }
    }

    private var soundPlot: some View {
        ZStack {
            WaveformPlot(session: session).accessibilityIdentifier("waveformPlot")
            if session.clip.frameCount == 0 && !session.dictation.active {
                EmptyEditorActions(context: .waveform(session))
                    .background(.background)
            }
        }
    }

    private func fields(_ entry: NavigationFields.Entry, focusMarkerName: Bool = false) -> NavigationFields {
        NavigationFields(rate: session.clip.sampleRate, frameCount: session.clip.frameCount, origin: "Waveform", clock: session.programmeClock, entry: entry, focusMarkerName: focusMarkerName)
    }
}
