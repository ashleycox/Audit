import SwiftUI

struct EditorView: View {
    let session: EditorSession
    @AppStorage("transportLayout") private var transport = "bottom"
    @AppStorage("overviewHeight") private var overviewHeight = 0
    @AppStorage("showEditorTransport") private var showEditorTransport = true
    @AppStorage("showOverview") private var overview = true
    private var display = EditorDisplay()

    var body: some View {
        DocumentAnalysisLayout(document: session.analysisDocument) { editorContent }
            .editComparison(target: .waveform(session))
    }

    private var editorContent: some View {
        GeometryReader { geometry in
            // At the minimum window height keep the spectrogram and the
            // main plot usable together, even with enlarged timestamps.
            let tight = session.navigation.showSpectrogram && geometry.size.height < 360
            let side = showEditorTransport && transport == "side" && geometry.size.width >= (display.showLabels ? 780 : 680)
            VStack(spacing: 0) {
                HStack(spacing: 12) {
                    if geometry.size.width >= (display.enlarged ? 640 : 470) {
                        Label("Waveform", systemImage: "waveform").font(display.enlarged ? display.font.weight(.semibold) : .headline)
                    }
                    if session.canPerform(.cancelProcessing) {
                        ProgressView().controlSize(.small).accessibilityLabel("Processing audio")
                        Button("Cancel processing", systemImage: "xmark.circle") { session.perform(.cancelProcessing) }
                            .labelStyle(.iconOnly)
                    }
                    Spacer()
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
                        Button {
                            session.perform(.selectChannels)
                        } label: {
                            Label(session.channelSummary, systemImage: "slider.horizontal.3")
                        }.disabled(!session.canPerform(.selectChannels)).controlSize(display.controlSize)
                    }
                    if geometry.size.width >= (display.enlarged ? 950 : 780) {
                        Text("\((session.clip.sampleRate / 1000).formatted()) kHz")
                            .font(display.timeFont).foregroundStyle(.secondary)
                    }
                    WaveformZoomReading(session: session, expanded: geometry.size.width >= (display.enlarged ? 740 : 565))
                    ControlGroup {
                        icon(.zoomOut, "minus.magnifyingglass")
                        icon(.zoomIn, "plus.magnifyingglass")
                        icon(.zoomAll, "arrow.left.and.right")
                    }.controlSize(display.controlSize)
                }.padding(.horizontal, 12).padding(.vertical, tight ? 4 : 8)
                Divider()
                if let group = session.navigation.markGroup, group.revision == session.waveformRevision {
                    WaveformMarkControls(session: session, group: group)
                    Divider()
                }
                HStack(spacing: 0) {
                    VStack(spacing: 0) {
                        waveformContent
                        if overview {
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
                if showEditorTransport && !side && transport != "hidden" {
                    TransportControls(session: session, showsPosition: false, compact: geometry.size.height < 380)
                        .padding(.horizontal, 12).padding(.vertical, geometry.size.height < 360 ? 4 : 8)
                    Divider()
                }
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
                EditorTimeReadout(target: .waveform(session), showsDuration: geometry.size.width >= (display.enlarged ? 1060 : 820))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 12).padding(.vertical, geometry.size.height < 360 ? 4 : 8)
                EditorSelectionControlStrip(target: .waveform(session))
            }
        }
        .frame(minWidth: 300, minHeight: 245)
        .alert("Playback", isPresented: Binding(get: { session.playbackError != nil }, set: { if !$0 { session.playbackError = nil } })) {
            Button("OK") { session.playbackError = nil }
        } message: { Text(session.playbackError ?? "") }
        .alert("Find Audio", isPresented: Binding(get: { session.navigation.searchNotice != nil }, set: { if !$0 { session.navigation.searchNotice = nil } })) {
            Button("OK") { session.navigation.searchNotice = nil }
        } message: { Text(session.navigation.searchNotice ?? "") }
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
                    .background(Color(red: 0.067, green: 0.086, blue: 0.106))
                    .environment(\.colorScheme, .dark)
            }
        }
    }

    private func fields(_ entry: NavigationFields.Entry, focusMarkerName: Bool = false) -> NavigationFields {
        NavigationFields(rate: session.clip.sampleRate, frameCount: session.clip.frameCount, origin: "Waveform", clock: session.programmeClock, entry: entry, focusMarkerName: focusMarkerName)
    }

    private func icon(_ command: EditorCommand, _ systemImage: String) -> some View {
        Button(command.title, systemImage: systemImage) { session.perform(command) }
            .labelStyle(.iconOnly).helpTag(command.title).disabled(!session.canPerform(command))
    }
}
