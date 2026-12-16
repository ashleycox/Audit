import SwiftUI

struct SoundSearchSheet: View {
    let session: EditorSession
    let mode: NavigationDialog
    @State private var silence: SignalGeneratorValues
    @Environment(\.dismiss) private var dismiss

    init(session: EditorSession, mode: NavigationDialog) {
        self.session = session
        self.mode = mode
        _silence = State(initialValue: SignalGeneratorValues(.silence, defaults: session.defaults, sampleRate: session.clip.sampleRate))
    }

    var body: some View {
        if mode == .silence {
            VStack(alignment: .leading, spacing: 12) {
                Text("Insert Silence at Playhead").font(.headline)
                let followsSelection = silence.usesSelection(session.selection)
                let validation = silence.validationError(sampleRate: session.clip.sampleRate, checkDuration: !followsSelection)
                GeneratorPresetBar(signal: $silence, rate: session.clip.sampleRate, usesSelection: followsSelection,
                                   defaults: session.defaults, openingPreset: session.navigation.generatorPreset)
                    .disabled(session.isBusy)
                Form {
                    if followsSelection { LabeledContent("Selection length", value: "\(session.selection.count.formatted()) frames") }
                    SignalGeneratorFields(values: $silence, sampleRate: session.clip.sampleRate, showsDuration: !followsSelection)
                }
                ProcessingActions(cancel: { dismiss() }, leading: { EmptyView() }) {
                    Button("Insert") {
                        guard !session.isBusy, validation == nil else { return }
                        session.insertSilence(frames: silence.insertionFrames(rate: session.clip.sampleRate, selection: session.selection))
                        dismiss()
                    }.disabled(session.isBusy || validation != nil)
                }
            }.padding(20).frame(minWidth: 410).shortcutScope("Insert Silence at Playhead")
        } else {
            PassageSearchView(session: session, tool: mode == .autoCues ? .markers : .find)
        }
    }
}

@MainActor @Observable final class PassageReview {
    let session: EditorSession
    let tool: DetectionTool
    let audition: RowAudition
    var settings: DetectionOptions
    var quiet = false
    private let origin: Int
    private let revision: UInt64
    private let range: Range<Int>
    private let selected: [Int]
    private(set) var task: Task<Void, Never>?
    private(set) var results: PassageIndex?
    private(set) var index = 0
    private(set) var notice: String?

    init(session: EditorSession, tool: DetectionTool, player: (any WaveformPlayback)? = nil) {
        self.session = session
        self.tool = tool
        settings = tool.options(session.defaults)
        origin = session.position
        range = tool == .markers ? session.selection : 0..<session.clip.frameCount
        revision = session.waveformRevision
        selected = session.selectedChannels
        audition = RowAudition(defaults: session.defaults, player: player)
        if !selected.contains(settings.channel - 1), let channel = selected.first {
            settings.channel = channel + 1
        }
        if tool == .find { quiet = session.defaults.bool(forKey: "detection.find.quiet") }
    }

    var channels: [Int] { settings.indices(in: selected) }
    private var query: PassageQuery {
        PassageQuery(range: range, channels: selected, options: settings, quiet: quiet)
    }
    var count: Int { results?.count ?? 0 }
    var current: Range<Int>? { results?.match(at: index) }
    var valid: Bool {
        revision == session.waveformRevision && !session.isBusy && settings.isValid(for: tool) && !range.isEmpty && !channels.isEmpty
    }
    private var ready: Bool { valid && task == nil && results?.query == query }
    var canListen: Bool { audition.playing || (ready && current != nil) }
    var canApply: Bool { ready && current != nil && (tool == .find || (results?.newMarkers ?? 0) > 0) }

    /// Previous can return from the end-of-search notice, where there is
    /// no current match to hear or apply.
    func canStep(_ delta: Int) -> Bool {
        (delta == 1 || delta == -1) && ready && (0..<count).contains(index + delta)
    }

    var criteria: String {
        let comparison = quiet ? "at or below" : "at or above"
        let length = settings.minimum > 0 ? settings.minimum.formatted(.number.precision(.fractionLength(0...9))) + " s" : "one frame"
        let names = channels.map { ($0 + 1).formatted() }.joined(separator: ", ")
        if channels.isEmpty { return "Choose one of the selected channels in this sound." }
        if !settings.isValid(for: tool) { return "Enter a threshold from −150 to 0 dBFS, times from 0 to 3600 s and hysteresis from 0 to 60 dB." }
        let rule = settings.channels == .combined ? "Combined RMS" : "Sample level"
        return "\(rule) \(comparison) \(settings.threshold.formatted()) dBFS for at least \(length). Channels: \(names)."
    }

    /// Stopping a page load keeps the match that was already on screen.
    /// Changing the criteria discards the old index as well.
    func stop() {
        task?.cancel()
        task = nil
        audition.stop()
    }

    func clear() {
        stop()
        results = nil
        notice = nil
        index = 0
    }

    func search() {
        clear()
        guard valid else { return }
        let source = session.clip, query = query, start = tool == .markers ? range.lowerBound : origin
        let last = session.navigation.lastMatch
        let repeated = tool == .find && last?.revision == revision && last?.frame == origin && last?.query == query
        let after = repeated ? last?.index : nil
        task = Task { [weak self] in
            defer { if !Task.isCancelled { self?.task = nil } }
            do {
                let found = try await query.search(source, from: start, after: after)
                try Task.checkCancellation()
                guard let self, self.valid, self.query == query else { return }
                self.results = found
                self.index = found.initialIndex
                if found.count == 0 {
                    self.notice = "No \(query.quiet ? "silence" : "audio") met this level and duration on the searched channels."
                } else if self.tool == .markers {
                    self.notice = "New markers: \(found.newMarkers.formatted()). Existing markers stay in place."
                } else if self.index == found.count {
                    self.notice = "No match after the playhead. Choose Previous to search back."
                }
            } catch {
                guard !Task.isCancelled else { return }
                self?.notice = error.localizedDescription
            }
        }
    }

    func step(_ delta: Int) {
        guard canStep(delta), let results else { return }
        audition.stop()
        if tool == .find { notice = nil }
        let target = index + delta
        if results.match(at: target) != nil {
            index = target
            return
        }
        let source = session.clip
        task = Task { [weak self] in
            defer { if !Task.isCancelled { self?.task = nil } }
            do {
                let page = try await results.loading(target, in: source)
                try Task.checkCancellation()
                guard let self, self.valid, self.query == page.query else { return }
                self.results = page
                self.index = target
            } catch {
                if !Task.isCancelled { self?.notice = error.localizedDescription }
            }
        }
    }

    func listen() {
        if audition.playing { audition.stop(); return }
        guard canListen, let current else { return }
        session.halt()
        audition.play(session.clip, range: current, channels: IndexSet(channels))
    }

    func apply(select: Bool = false) {
        guard canApply, let results, let current else { return }
        audition.stop()
        if tool == .markers {
            let source = session.clip
            session.runSelectionJob(title: "Add Markers", kind: .analysis) { [weak session, revision] in
                let markers = try await results.addingMarkers(to: source)
                try Task.checkCancellation()
                guard let session, session.waveformRevision == revision, session.clip.cuePoints == source.cuePoints else {
                    throw AudioEditError.invalidRange
                }
                session.setCuePoints(markers, action: "Add Markers")
            }
        } else {
            if select { session.select(current) }
            session.navigation.lastMatch = .init(revision: revision, query: query, frame: current.lowerBound, index: index)
            session.seek(to: current.lowerBound)
        }
    }
}

struct PassageSearchView: View {
    @State private var review: PassageReview
    @Environment(\.dismiss) private var dismiss

    init(review: PassageReview) { _review = State(initialValue: review) }

    init(session: EditorSession, tool: DetectionTool) {
        _review = State(initialValue: PassageReview(session: session, tool: tool))
    }

    private var markers: Bool { review.tool == .markers }
    private var scope: String { markers ? "Add Cues at Audio Onsets in Selection" : "Find Audio from Playhead" }

    var body: some View {
        @Bindable var model = review
        VStack(alignment: .leading, spacing: 12) {
            Text(markers ? "Add Markers at Audio Onsets in Selection" : scope).font(.headline)
            Form {
                if !markers {
                    Picker("Find", selection: $model.quiet) {
                        Text("Audio").tag(false)
                        Text("Silence").tag(true)
                    }.pickerStyle(.segmented).accessibilityIdentifier("waveform.find.condition")
                }
                Picker("Channel rule", selection: $model.settings.channels) {
                    ForEach(DetectionOptions.Channels.allCases, id: \.self) { Text($0.rawValue) }
                }.accessibilityIdentifier("waveform.find.channels")
                if review.settings.channels == .one {
                    Picker("Channel number", selection: $model.settings.channel) {
                        ForEach(review.session.selectedChannels, id: \.self) { Text(($0 + 1).formatted()).tag($0 + 1) }
                    }.accessibilityIdentifier("waveform.find.channel")
                }
                ForEach(DetectionOptions.numbers, id: \.name) { field in
                    TextField(review.tool.label(field), value: $model.settings[dynamicMember: field.path],
                              format: .number.grouping(.never).precision(.fractionLength(0...9)))
                        .accessibilityIdentifier(identifier(field))
                }
            }
            Text(review.criteria).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Divider()
            HStack {
                Button(review.task == nil ? (markers ? "Count Markers" : "Find") : "Stop Search") {
                    if review.task == nil { review.search() } else { review.stop() }
                }.accessibilityIdentifier(markers ? "waveform.find.count" : "Find")
                    .disabled(!review.valid && review.task == nil)
                    .keyboardShortcut(.defaultAction)
                Spacer()
                Button("Previous") { review.step(-1) }.disabled(!review.canStep(-1))
                Button("Next") { review.step(1) }.disabled(!review.canStep(1))
                Button(review.audition.playing ? "Stop" : "Listen") { review.listen() }
                    .accessibilityIdentifier("waveform.find.listen").disabled(!review.canListen)
            }
            if let current = review.current {
                let rate = review.session.clip.sampleRate
                Text("Match \(review.index + 1) of \(review.count)  ·  \(EditorTime.string(frame: current.lowerBound, rate: rate)) – \(EditorTime.string(frame: current.upperBound, rate: rate))")
                    .monospacedDigit()
                Text("Start frame \(current.lowerBound)   Finish frame \(current.upperBound)   Length \(current.count) frames")
                    .font(.callout).foregroundStyle(.secondary).monospacedDigit()
            }
            if let message = review.audition.message ?? review.notice { Text(message).font(.callout) }
            HStack {
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                if !markers {
                    Button("Select Match") { review.apply(select: true); dismiss() }.disabled(!review.canApply)
                }
                Button(markers ? "Add Markers" : "Go to Match") { review.apply(); dismiss() }
                    .accessibilityIdentifier(markers ? "Add Cues" : "waveform.find.go")
                    .disabled(!review.canApply)
            }
        }
        .padding(20).frame(width: 514)
        .shortcutScope(scope)
        .onChange(of: review.settings) { old, current in
            review.clear()
            if current.isValid(for: review.tool) {
                review.tool.store(current, in: review.session.defaults, replacing: old)
            }
        }
        .onChange(of: review.quiet) {
            review.clear()
            review.session.defaults.set(review.quiet, forKey: "detection.find.quiet")
        }
        .onDisappear { review.clear() }
    }

    private func identifier(_ field: DetectionOptions.Field) -> String {
        if field.name == "gap", markers { return "Minimum silence between cues (seconds)" }
        if field.name == "threshold" { return "Audio threshold (dBFS)" }
        return "waveform.find." + field.name
    }
}
