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
                Form {
                    if followsSelection { LabeledContent("Selection length", value: "\(session.selection.count.formatted()) frames") }
                    SignalGeneratorFields(values: $silence, sampleRate: session.clip.sampleRate, showsDuration: !followsSelection)
                }
                if let validation { Text(validation).font(.callout).foregroundStyle(.secondary) }
                HStack {
                    Spacer()
                    Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                    Button("Insert") {
                        session.insertSilence(frames: silence.insertionFrames(rate: session.clip.sampleRate, selection: session.selection))
                        dismiss()
                    }.keyboardShortcut(.defaultAction).disabled(session.isBusy || validation != nil)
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
    private(set) var matches = [Range<Int>]()
    private(set) var newMarkers = [Int]()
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
    var current: Range<Int>? { matches.indices.contains(index) ? matches[index] : nil }
    var valid: Bool {
        revision == session.waveformRevision && !session.isBusy && settings.isValid(for: tool) && !range.isEmpty && !channels.isEmpty
    }
    var canApply: Bool { valid && current != nil && (tool == .find || !newMarkers.isEmpty) }

    var criteria: String {
        let comparison = quiet ? "at or below" : "at or above"
        let length = settings.minimum > 0 ? settings.minimum.formatted(.number.precision(.fractionLength(0...9))) + " s" : "one frame"
        let names = channels.map { ($0 + 1).formatted() }.joined(separator: ", ")
        if channels.isEmpty { return "Choose one of the selected channels in this sound." }
        if !settings.isValid(for: tool) { return "Enter a threshold from −150 to 0 dBFS, times from 0 to 3600 s and hysteresis from 0 to 60 dB." }
        let rule = settings.channels == .combined ? "Combined RMS" : "Sample level"
        return "\(rule) \(comparison) \(settings.threshold.formatted()) dBFS for at least \(length). Channels: \(names)."
    }

    func clear() {
        task?.cancel()
        task = nil
        audition.stop()
        matches = []
        newMarkers = []
        notice = nil
        index = 0
    }

    func search() {
        clear()
        guard valid else { return }
        let source = session.clip, channels = channels, settings = settings, quiet = quiet
        task = Task { [weak self, range] in
            defer { if !Task.isCancelled { self?.task = nil } }
            do {
                let found = try await SoundSearch.matches(in: source, range: range, channels: channels, options: settings, quiet: quiet)
                try Task.checkCancellation()
                guard let self, self.valid else { return }
                self.matches = found
                if self.tool == .markers {
                    self.newMarkers = Set(found.map(\.lowerBound)).subtracting(self.session.cues).sorted()
                    if !found.isEmpty { self.notice = "New markers: \(self.newMarkers.count.formatted()). Existing markers stay in place." }
                } else {
                    // Include earlier runs in the index so Previous also
                    // works after searching from the middle or end.
                    let repeated = self.session.navigation.lastMatch?.revision == self.revision &&
                        self.session.navigation.lastMatch?.frame == self.origin
                    self.index = found.firstIndex { repeated ? $0.lowerBound > self.origin : $0.upperBound > self.origin } ?? found.count
                    if self.index == found.count, !found.isEmpty { self.notice = "No match after the playhead. Choose Previous to search back." }
                }
                if found.isEmpty { self.notice = "No \(quiet ? "silence" : "audio") met this level and duration on the searched channels." }
            } catch {
                guard !Task.isCancelled else { return }
                self?.notice = error.localizedDescription
            }
        }
    }

    func step(_ delta: Int) {
        guard matches.indices.contains(index + delta) else { return }
        audition.stop()
        index += delta
        if tool == .find { notice = nil }
    }

    func listen() {
        if audition.playing { audition.stop(); return }
        guard valid, let current else { return }
        session.halt()
        audition.play(session.clip, range: current, channels: IndexSet(channels))
    }

    func apply(select: Bool = false) {
        guard canApply, let current else { return }
        audition.stop()
        if tool == .markers {
            session.setCues((session.cues + newMarkers).sorted())
        } else {
            if select { session.select(current) }
            session.navigation.lastMatch = (revision, current.lowerBound)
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
                    if review.task == nil { review.search() } else { review.clear() }
                }.accessibilityIdentifier(markers ? "waveform.find.count" : "Find")
                    .disabled(!review.valid && review.task == nil)
                    .keyboardShortcut(.defaultAction)
                Spacer()
                Button("Previous") { review.step(-1) }.disabled(review.index == 0)
                Button("Next") { review.step(1) }.disabled(review.index + 1 >= review.matches.count)
                Button(review.audition.playing ? "Stop" : "Listen") { review.listen() }
                    .accessibilityIdentifier("waveform.find.listen").disabled(review.current == nil || !review.valid)
            }
            if let current = review.current {
                let rate = review.session.clip.sampleRate
                Text("Match \(review.index + 1) of \(review.matches.count)  ·  \(EditorTime.string(frame: current.lowerBound, rate: rate)) – \(EditorTime.string(frame: current.upperBound, rate: rate))")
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
