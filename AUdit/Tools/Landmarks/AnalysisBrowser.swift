import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct AnalysisBrowser: View {
    static let measurementShortcutTargets: Set<ShortcutTarget> = Set([
        ("analysis.measurement", "Measurement"), ("analysis.measureLoudness", "Measure Loudness and True Peak"),
        ("analysis.loudnessOrder", "Sort by"), ("analysis.loudnessMove", "Move Playhead"),
        ("analysis.loudnessExport", "Export CSV…"),
        ("transcript.continuous", "Continuous Transcript"), ("transcript.play", "Play Words"),
        ("transcript.stop", "Stop"), ("transcript.cut", "Stage Cut"), ("transcript.gain", "Stage Gain"),
        ("transcript.findTakes", "Find Takes"), ("transcript.correct", "Correct Text Only"),
        ("transcript.takes", "Takes"), ("transcript.choose", "Select Take"),
        ("transcript.compare", "Compare at Matched Level"),
        ("transcript.move", "Move Passage"), ("transcript.playhead", "Use Playhead")
    ].map { ShortcutTarget(kind: "control", context: "Audio Analysis", name: $0.0, action: "Activate", label: $0.1) })
        .union(["transcript.text": "Continuous transcript", "transcript.spelling": "Correct spelling",
                "transcript.destination": "Insert before frame"].map {
            ShortcutTarget(kind: "control", context: "Audio Analysis", name: $0.key, action: "Focus", label: $0.value)
        })

    // Register even the controls which only appear once captions, tracks
    // or findings exist. Runtime dispatch still checks the actual control.
    static let editingTargets = Set([
        ("analysis.details", "Run Details…"), ("analysis.source", "Source"), ("analysis.channel", "Channels"), ("analysis.file", "Analysis File"),
        ("analysis.method", "Analysis"), ("analysis.markedOnly", "Marked range"),
        ("analysis.run", "Run"), ("analysis.cancel", "Cancel"), ("analysis.stop", "Stop Audition"),
        ("analysis.measureQuality", "Measure Recording Quality"), ("analysis.filter", "Show"),
        ("analysis.nameFinding", "Name Finding…"),
        ("analysis.audition", "Audition"), ("analysis.move", "Move Playhead"),
        ("analysis.selectRange", "Select Range"), ("analysis.brackets", "Edit Range"),
        ("analysis.addCue", "Add Marker"), ("analysis.cues", "Add Markers"), ("analysis.clearFilters", "Clear Filters"),
        ("analysis.captionTranscribe", "Transcribe Speech"), ("analysis.captionRecogniseSounds", "Recognise Sounds"),
        ("analysis.captionTranscribeTracks", "Transcribe Selected Tracks"), ("analysis.generateCaptions", "Generate Captions"),
        ("transcript.link", "Link words and audio selection"), ("caption.selectAudio", "Select Caption Audio"),
        ("caption.link", "More selection options"), ("caption.marked", "Find Marked Caption"),
        ("caption.applyMarked", "Set Bounds to Marked Range"), ("caption.word", "Select Word Audio"),
        ("caption.check", "Check Captions…"), ("caption.preferred", "Export Preferred Caption Format…"),
        ("caption.exportSRT", "SubRip (.srt)…"), ("caption.exportVTT", "WebVTT (.vtt)…"),
        ("analysis.undo", "Undo Analysis Change"), ("analysis.redo", "Redo Analysis Change"),
        ("caption.follow", "Follow playback"), ("caption.alternatives", "Alternative wording"),
        ("caption.exportLanguage", "Export language"), ("caption.audition", "Audition Caption"),
        ("caption.translate", "Translate Captions"), ("caption.export", "Export Captions"), ("caption.setBounds", "Set Bounds")
    ].map { ShortcutTarget(kind: "control", context: "Audio Analysis", name: $0.0, action: "Activate", label: $0.1) })
        .union(["analysis.topic": "Topic to find", "analysis.find": "Find words or filter findings", "analysis.findings": "Analysis findings",
                "caption.original": "Original caption", "caption.translation": "Translation",
                "caption.startFrame": "Start frame", "caption.endFrame": "End frame"].map {
            ShortcutTarget(kind: "control", context: "Audio Analysis", name: $0.key, action: "Focus", label: $0.value)
        })

    @Bindable var model: AnalysisWorkspace
    @State private var naming: AnalysisFinding?
    @State private var newName = ""
    @State private var topic = ""
    @State private var continuous = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            sourceControls
            Picker("Analysis view", selection: $model.tab) {
                ForEach(AnalysisTab.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.labelsHidden().pickerStyle(.segmented).accessibilityIdentifier("analysis.tab")
            if let run = model.displayedRun { AnalysisRunHeader(model: model, run: run) }
            else if let scope = model.unattributedScope { Text(scope).font(.caption).foregroundStyle(.secondary).lineLimit(2).helpTag(scope) }
            switch model.tab {
            case .findings:
                analysisControls
                Divider()
                AnalysisFindingsView(model: model) { row in
                    newName = row.title
                    naming = row
                }
            case .captions: captions
            case .playback:
                // Offer playback-review setup while the event list is empty, before there is
                // anything for the browser to follow.
                if model.playbackEvents.isEmpty { scopeControls(for: .review) }
                AnalysisPlaybackView(model: model)
                    .disabled(model.playbackEvents.isEmpty && prerequisite(for: .review) != nil)
            case .measurements: measurements
            case .commands: requests
            }
            Divider()
            HStack {
                Button(EditorCommand.reviewStagedEdits.title) {
                    model.stagedEdits.isReviewing = true
                }
                .disabled(!model.canStage(.reviewStagedEdits))
                .accessibilityIdentifier(EditorCommand.reviewStagedEdits.rawValue)
                if model.busy {
                    ProgressView().controlSize(.small).accessibilityLabel("Analysis in progress")
                    Button("Cancel") { model.cancel() }.accessibilityIdentifier("analysis.cancel")
                }
                Text(model.status).font(.callout).lineLimit(3).textSelection(.enabled)
                Spacer()
                if model.previewing { Button("Stop Audition") { model.stopPreview() }.accessibilityIdentifier("analysis.stop") }
            }
        }
        .padding(16).frame(minWidth: 580, minHeight: 460)
        .onChange(of: model.key) { _, _ in model.synchronize() }
        .sheet(isPresented: Binding(get: { model.clippingRepair != nil }, set: { if !$0 { model.dismissClippingRepair() } })) {
            if let repair = model.clippingRepair { AnalysisClippingRepairView(model: model, repair: repair) }
        }
        .sheet(isPresented: Binding(get: { model.stagedEdits.isReviewing }, set: { model.stagedEdits.isReviewing = $0 })) {
            StagedEditsView(model: model)
        }
        .confirmationDialog("Add \(model.pendingCues.count) named markers?", isPresented: Binding(get: { !model.pendingCues.isEmpty }, set: { if !$0 { model.pendingCues = [] } }), presenting: model.pendingCues) { group in
            Button("Add Markers") { model.addCues(group); model.pendingCues = [] }
        }
        .sheet(item: $naming) { row in
            VStack(alignment: .leading, spacing: 16) {
                TextField("Finding name", text: $newName).accessibilityIdentifier("analysis.findingName")
                HStack {
                    Button("Cancel") { naming = nil }.keyboardShortcut(.cancelAction)
                    Button("Rename") { model.rename(row, as: newName); naming = nil }
                        .disabled(newName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .keyboardShortcut(.defaultAction)
                }
            }.padding().frame(minWidth: 300).shortcutScope("Rename Finding")
        }
    }

    @ViewBuilder private var sourceControls: some View {
        if let timeline = model.source.timeline {
            ViewThatFits(in: .horizontal) {
                HStack {
                    returnToEditor
                    Spacer()
                    sourcePicker(timeline)
                    channels
                    analysisFile
                }
                VStack(spacing: 8) {
                    HStack {
                        returnToEditor
                        Spacer()
                        analysisFile
                    }
                    HStack {
                        sourcePicker(timeline)
                        channels
                    }
                }
            }
        } else {
            HStack {
                returnToEditor
                Spacer()
                channels
                analysisFile
            }
        }
    }

    private var returnToEditor: some View {
        Button("Return to Editor", systemImage: "arrow.backward") {
            AnalysisWindows.perform(.focusAudioEditor, document: model.source.document)
        }
        .fixedSize().disabled(!AnalysisWindows.can(.focusAudioEditor, document: model.source.document))
        .accessibilityLabel(EditorCommand.focusAudioEditor.title).accessibilityIdentifier("analysis.returnToEditor")
    }

    private func sourcePicker(_ timeline: TimelineSession) -> some View {
        Picker("Source", selection: Binding(get: { model.track }, set: { track in
            // An explicit track change resets its channel choice. The previous channel index may denote a
            // different output or lie outside the new track's channel count.
            if model.track != track { model.channel = nil; model.track = track }
        })) {
            Text("Project mix").tag(nil as UUID?)
            ForEach(timeline.project.tracks) { Text($0.name).tag(Optional($0.id)) }
        }.disabled(model.busy).accessibilityIdentifier("analysis.source")
    }

    private var channels: some View {
        Picker("Channels", selection: $model.channel) {
            Text("All").tag(nil as Int?)
            ForEach(0..<channelCount, id: \.self) { index in
                Text(channelCount == 2 ? (index == 0 ? "Left" : "Right") : "Channel \(index + 1)").tag(Optional(index))
            }
        }.fixedSize().disabled(model.busy).accessibilityIdentifier("analysis.channel")
    }

    private var analysisFile: some View {
        Menu("Analysis File") {
            Button("Save Analysis…") { archive(saving: true) }
                .disabled(model.results.rows.isEmpty && model.results.runs.isEmpty && model.results.quality == nil && model.results.captions.isEmpty)
            Button("Open Analysis…") { archive(saving: false) }
            if let timeline = model.source.timeline {
                Divider()
                Button("Store Analysis in Project") { model.projectAnalysis(saving: true) }
                    .disabled(model.results.rows.isEmpty && model.results.captions.isEmpty && model.results.quality == nil && model.results.runs.isEmpty)
                Button("Open Project Analysis") { model.projectAnalysis(saving: false) }
                    .disabled(timeline.project.attachedAnalysis == nil)
                Button("Remove Project Analysis") {
                    timeline.storeAnalysis(nil)
                    model.status = "Removed the stored analysis. The open results remain available."
                }.disabled(timeline.project.attachedAnalysis == nil)
            }
            Divider()
            Button(model.undoLabel) { model.undoAnalysis() }.disabled(!model.canUndoAnalysis).accessibilityIdentifier("analysis.undo")
            Button(model.redoLabel) { model.redoAnalysis() }.disabled(!model.canRedoAnalysis).accessibilityIdentifier("analysis.redo")
        }.fixedSize().disabled(model.busy || !model.current).accessibilityIdentifier("analysis.file")
    }

    private var channelCount: Int { model.source.channelCount(track: model.track) }

    private var analysisControls: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Picker("Analysis", selection: $model.method) {
                    methodGroup("Speech and captions", [.transcript, .tracks, .speech, .sounds])
                    methodGroup("Recording and music", [.quality, .loudness, .strongest, .review, .music, .similar, .recording])
                    methodGroup("Transcript analysis", [.topic, .takes, .chapters])
                }.accessibilityIdentifier("analysis.method")
                Toggle("Marked range", isOn: $model.markedOnly)
                    .disabled(model.method == .similar).accessibilityIdentifier("analysis.markedOnly")
                Button("Run") { start() }.disabled(!canStart).accessibilityIdentifier("analysis.run")
            }.disabled(model.busy)
            // Run captured the submitted phrase. Keep the field editor and
            // selection alive so AppKit need not synchronously finish text
            // checking on resignation and the user can type the next query.
            if model.method == .topic {
                HStack {
                    Text("Topic").accessibilityHidden(true)
                    LiteralTextField(label: "Topic to find", identifier: "analysis.topic", text: $topic, submit: start)
                }
            }
            if let reason = prerequisite(for: model.method), !model.busy {
                Text(reason).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func methodGroup(_ title: String, _ methods: [AnalysisMethod]) -> some View {
        Section(title) {
            ForEach(methods.filter { AnalysisMethod.supported.contains($0) && ($0 != .tracks || model.source.timeline != nil) }) {
                Text($0.rawValue).tag($0)
            }
        }
    }

    private func prerequisite(for method: AnalysisMethod) -> String? {
        if !model.current { return "Choose an editable source containing audio." }
        let source = model.source
        // Selected-track transcription uses the editor's track selection within the project extent. Other
        // methods check readiness against the browser's current track or mix.
        let track = method == .tracks ? nil : source.timeline?.project.tracks.first { $0.id == model.track }
        let duration = track?.duration ?? source.duration
        guard duration > 0 else { return "Choose a source that contains audio." }
        let selection = source.selection.clamped(to: 0..<duration)
        if method == .similar {
            if Double(selection.count) / source.rate < 0.5 { return "Mark at least half a second of example audio in the editor." }
            if !AnalysisEditorTarget.hasSearchableAudio(outside: selection, duration: duration, rate: source.rate) {
                return "Leave enough audio before or after the example to search for another occurrence."
            }
        }
        if model.markedOnly && selection.isEmpty { return "Mark a passage within this source in the editor." }
        if method == .tracks, let timeline = source.timeline,
           !timeline.project.tracks.contains(where: { timeline.selectedTracks.contains($0.id) && $0.duration > (model.markedOnly ? selection.lowerBound : 0) }) {
            return "Select one or more microphone tracks containing audio in this range."
        }
        if [.takes, .topic, .chapters].contains(method) && !model.results.captions.contains(where: {
            $0.kind == .transcript && (!model.markedOnly || $0.range.overlaps(selection))
        }) { return "Transcribe speech in this range first." }
        if method == .topic && topic.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return "Enter the topic you want to find." }
        if method == .chapters { return AnalysisLanguage.unavailableReason }
        return nil
    }
    private var canStart: Bool { !model.busy && prerequisite(for: model.method) == nil }
    private func start() {
        guard canStart else { return }
        if model.method == .recording {
            // A reference match needs file access before preparing audio. Start that analysis only after the user
            // confirms the selected reference recording.
            let panel = NSOpenPanel()
            panel.allowedContentTypes = [.audio]
            panel.prompt = "Match Recording"
            present(panel) { response in
                if response == .OK, let url = panel.url { model.run(.recording, reference: url) }
            }
        } else { model.run(model.method, topic: topic) }
    }

    private var canAct: Bool { model.current && !model.busy }

    @ViewBuilder private var captions: some View {
        if !model.results.captions.contains(where: \.isTimedCaption) {
            VStack(spacing: 10) {
                Label("No timed captions", systemImage: "captions.bubble")
                HStack {
                    Button("Transcribe Speech") { model.run(.transcript) }
                        .disabled(!canAct || prerequisite(for: .transcript) != nil)
                        .accessibilityIdentifier("analysis.captionTranscribe")
                    Button("Recognise Sounds") { model.run(.sounds) }
                        .disabled(!canAct || prerequisite(for: .sounds) != nil)
                        .accessibilityIdentifier("analysis.captionRecogniseSounds")
                }
                if model.source.timeline != nil {
                    Button("Transcribe Selected Tracks") { model.run(.tracks) }
                        .disabled(!canAct || prerequisite(for: .tracks) != nil)
                        .accessibilityIdentifier("analysis.captionTranscribeTracks")
                }
                scopeControls(for: .transcript)
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            HStack {
                Menu("Generate Captions") {
                    Button("Transcribe Speech") { model.run(.transcript) }
                    Button("Recognise Sounds") { model.run(.sounds) }
                    if model.source.timeline != nil {
                        Button("Transcribe Selected Tracks") { model.run(.tracks) }
                            .disabled(prerequisite(for: .tracks) != nil)
                    }
                }.fixedSize().disabled(!canAct || prerequisite(for: .transcript) != nil)
                    .accessibilityIdentifier("analysis.generateCaptions")
                scopeControls(for: .transcript)
            }
            if model.results.captions.contains(where: { $0.kind == .transcript }) {
                Toggle("Continuous Transcript", isOn: $continuous)
                    .accessibilityIdentifier("transcript.continuous")
            }
            if continuous, model.results.captions.contains(where: { $0.kind == .transcript }) {
                CaptionScrollView { ContinuousTranscript(model: model) }
            } else {
                captionRows
            }
        }
    }

    private var captionRows: some View {
        // Caption edits update derived findings and review state. Audition
        // carries the source track even in the project-wide editor.
        CaptionScrollView {
            CaptionEditorView(landmarks: Binding(get: { model.results.captions }, set: model.editCaptions),
                              sampleRate: model.source.rate, captionFrameCount: model.captionFrameCount,
                              position: model.captionPosition, audition: { model.audition($0) },
                              auditionLandmark: { row in model.audition(row.range, trackID: row.sourceTrack) },
                              defaults: model.defaults, marked: model.source.selection,
                              typing: { model.captionTyping = $0 }, selecting: { model.captionSelection = $0 },
                              selectAudio: { row, range in
                                  guard model.current, !model.busy, range.upperBound <= model.captionFrameCount(for: row) else { return }
                                  model.source.setSelection(range, track: row.sourceTrack ?? model.track, channel: model.channel)
                              })
                .defaultAppStorage(model.defaults)
                .frame(minWidth: 0, maxWidth: .infinity)
                .disabled(!canAct)
        }
    }

    private var measurements: some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker("Measurement", selection: $model.measurement) {
                ForEach(AnalysisMeasurement.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.menu).accessibilityIdentifier("analysis.measurement")
            if model.measurement == .recordingQuality { qualityMeasurements }
            else { loudnessMeasurements }
        }
    }

    @ViewBuilder private var loudnessMeasurements: some View {
        HStack {
            Button("Measure Loudness and True Peak") { model.run(.loudness) }
                .disabled(!canAct || prerequisite(for: .loudness) != nil).accessibilityIdentifier("analysis.measureLoudness")
            Toggle("Marked range", isOn: $model.markedOnly)
                .disabled(model.busy).accessibilityIdentifier("analysis.markedOnly")
        }
        if let reason = prerequisite(for: .loudness), !model.busy {
            Text(reason).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        if let report = model.loudnessReport {
            AnalysisLoudnessView(report: report, channel: model.channel, recipe: model.displayedRun?.recipe) { frame in
                model.source.seek(frame, track: model.track, channel: model.channel)
            } export: {
                exportLoudness(report)
            // A new measurement report gets fresh view identity so selection and row ordering state from earlier
            // measurements cannot remain attached to the replacement.
            }.id(report.id).disabled(!canAct)
        } else {
            Spacer()
        }
    }

    @ViewBuilder private var qualityMeasurements: some View {
        if let report = model.results.quality {
            HStack {
                Button("Measure Again") { model.run(.quality) }
                    .disabled(!canAct || prerequisite(for: .quality) != nil).accessibilityIdentifier("analysis.measureQuality")
                scopeControls(for: .quality)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text(report.summary).textSelection(.enabled)
                    RecordingLevelGraph(report: report)
                    ForEach(report.findings.filter { $0.kind == .measurement }) { row in
                        LabeledContent(row.title, value: row.detail)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
        } else {
            VStack(spacing: 10) {
                Label("No measurements", systemImage: "chart.xyaxis.line")
                Button("Measure Recording Quality") { model.run(.quality) }
                    .disabled(!canAct || prerequisite(for: .quality) != nil).accessibilityIdentifier("analysis.measureQuality")
                scopeControls(for: .quality)
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func scopeControls(for method: AnalysisMethod) -> some View {
        VStack(spacing: 6) {
            Toggle("Marked range", isOn: $model.markedOnly)
                .disabled(model.busy).accessibilityIdentifier("analysis.markedOnly")
            if let reason = prerequisite(for: method), !model.busy {
                Text(reason).font(.callout).foregroundStyle(.secondary)
            }
        }
    }

    private var canInterpret: Bool { canAct && AnalysisLanguage.available && !model.request.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    private var requests: some View {
        VStack(alignment: .leading, spacing: 12) {
            TextField("Describe an editing task", text: $model.request).textFieldStyle(.roundedBorder)
                .onSubmit { if canInterpret { model.interpret() } }
                .accessibilityIdentifier("analysis.request")
            Button("Interpret Request") { model.interpret() }
                .disabled(!canInterpret)
                .accessibilityIdentifier("analysis.interpret")
            if let proposal = model.proposal {
                Text(proposal.title).font(.headline)
                // Keep request interpretation and execution as separate actions. The displayed proposal lets the user
                // review the native command before it changes a selection or starts another analysis.
                Button("Perform Proposed Command") {
                    model.proposal = nil; model.tab = .findings; model.apply(proposal)
                }.disabled(!model.current || model.busy).accessibilityIdentifier("analysis.performRequest")
            } else {
                Text(AnalysisLanguage.unavailableReason ?? "For example, find the loudest passage on the left channel or select four bars.")
                    .foregroundStyle(.secondary)
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func present(_ panel: NSSavePanel, completion: @escaping (NSApplication.ModalResponse) -> Void) {
        if let window = AnalysisWindows.browserWindow(for: model.source.document) {
            panel.beginSheetModal(for: window, completionHandler: completion)
        } else {
            panel.begin(completionHandler: completion)
        }
    }

    private func archive(saving: Bool) {
        let panel: NSSavePanel = saving ? NSSavePanel() : NSOpenPanel()
        panel.allowedContentTypes = [.json]
        if saving { panel.nameFieldStringValue = (model.source.document?.displayName ?? "Sound") + " Analysis.json" }
        present(panel) { response in
            guard response == .OK, let url = panel.url else { return }
            model.archive(to: url, saving: saving)
        }
    }

    private func exportLoudness(_ report: LoudnessReport) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.nameFieldStringValue = (model.source.document?.displayName ?? "Sound") + " Loudness.csv"
        let channel = model.channel
        present(panel) { response in
            guard response == .OK, let url = panel.url else { return }
            model.work("Exporting loudness report") {
                try await report.writeCSV(to: url, channel: channel)
                model.status = "Exported loudness report."
            }
        }
    }
}

/// Keep a single host for the entire editor inside the scrolling document.
/// A nested SwiftUI scroll view can expose only its native list and text
/// fields, dropping buttons from the responder and accessibility trees.
private struct CaptionScrollView<Content: View>: NSViewRepresentable {
    @ViewBuilder let content: Content

    private func editor(_ context: Context) -> some View {
        // The nested host tracks the window's appearance itself. Copying
        // the outer environment wholesale can freeze its previous colour
        // scheme when the window switches between light and dark.
        content
            .disabled(!context.environment.isEnabled)
            .environment(\.accessibilityEnabled, true)
    }

    private typealias Document = NSHostingView<AnyView>

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        let document = Document(rootView: AnyView(editor(context)))
        document.isFlipped = true
        document.translatesAutoresizingMaskIntoConstraints = false
        document.sizingOptions = [.minSize, .intrinsicContentSize]
        scroll.documentView = document
        let viewport = scroll.contentView
        NSLayoutConstraint.activate([
            document.widthAnchor.constraint(equalTo: viewport.widthAnchor),
            document.heightAnchor.constraint(greaterThanOrEqualTo: viewport.heightAnchor)
        ])
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        (scroll.documentView as? Document)?.rootView = AnyView(editor(context))
    }
}
