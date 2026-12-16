import SwiftUI

/// Use AppKit's selectable text so keyboard navigation, VoiceOver text
/// ranges, copy and the native Find bar all use the same UTF-16 positions.
struct TranscriptText: NSViewRepresentable {
    let text: String
    let selection: NSRange
    let selected: (NSRange) -> Void

    @MainActor final class Coordinator: NSObject, NSTextViewDelegate {
        var updating = false
        var changed: ((NSRange) -> Void)?
        func textViewDidChangeSelection(_ notification: Notification) {
            guard !updating, let text = notification.object as? NSTextView else { return }
            changed?(text.selectedRange())
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        guard let view = scroll.documentView as? NSTextView else { return scroll }
        view.delegate = context.coordinator
        view.isEditable = false
        view.isSelectable = true
        view.isRichText = false
        view.usesFindBar = true
        view.font = .preferredFont(forTextStyle: .body)
        view.textContainerInset = .init(width: 8, height: 8)
        view.setAccessibilityLabel("Continuous transcript")
        view.setAccessibilityIdentifier("transcript.text")
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let view = scroll.documentView as? NSTextView else { return }
        context.coordinator.changed = selected
        context.coordinator.updating = true
        defer { context.coordinator.updating = false }
        if view.string != text { view.string = text }
        if view.selectedRange() != selection, selection.location != NSNotFound,
           NSMaxRange(selection) <= text.utf16.count {
            view.setSelectedRange(selection)
            view.scrollRangeToVisible(selection)
        }
    }
}

struct ContinuousTranscript: View {
    let model: AnalysisWorkspace
    @State private var passage = TranscriptPassage([])
    @State private var selected = NSRange(location: 0, length: 0)
    @State private var spelling = ""
    @State private var linkSelection = true

    private var audioTargets: String {
        guard let timeline = model.source.timeline else {
            return model.channel.map { "Channel " + String($0 + 1) } ?? "Waveform"
        }
        let names = timeline.project.tracks.filter { activeTracks.contains($0.id) }.map { timeline.trackNames[$0] }
        return names.isEmpty ? "No tracks selected" : names.joined(separator: ", ")
    }
    @State private var destination = ""
    @State private var takes = [AnalysisFinding]()
    @State private var takeID: UUID?
    @State private var reading = ""

    private var words: [TranscriptPassage.Span] { passage.selected(selected) }
    private var frames: Range<Int>? { TranscriptPassage.bounds(words) }
    private var tracks: Set<UUID> { Set(words.compactMap(\.track)) }
    private var canAct: Bool { model.current && !model.busy && frames != nil }
    private var activeTracks: Set<UUID> { model.source.timeline?.selectedTracks ?? [] }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle("Link words and audio selection", isOn: $linkSelection)
                .accessibilityIdentifier("transcript.link")
                .onChange(of: linkSelection) { _, linked in if linked { followBrackets() } }
            TranscriptText(text: passage.text, selection: selected, selected: selectText)
                .border(.separator).frame(minHeight: 80)
            Text(reading.isEmpty ? "Select words or mark a passage in the editor." : reading)
                .font(.callout).foregroundStyle(.secondary)
            Text("Audio · Stage edits for review on \(audioTargets).")
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                Button("Play Words") { if let frames { model.playPhrases([(frames, tracks.count == 1 ? tracks.first : nil)]) } }
                    .disabled(!canAct).accessibilityIdentifier("transcript.play")
                Button("Stop") { model.stopPreview() }.disabled(!model.previewing).accessibilityIdentifier("transcript.stop")
                Button("Stage Cut") { stage(.stageMarkedCut) }
                    .disabled(!canStage(.stageMarkedCut)).accessibilityIdentifier("transcript.cut")
                Button("Stage Gain") { stage(.stageMarkedGain) }
                    .disabled(!canStage(.stageMarkedGain)).accessibilityIdentifier("transcript.gain")
                Button("Find Takes") { findTakes() }
                    .disabled(!canAct || tracks.count > 1).accessibilityIdentifier("transcript.findTakes")
            }
            HStack {
                TextField("Correct spelling", text: $spelling)
                    .accessibilityIdentifier("transcript.spelling")
                Button("Correct Text Only") { correct() }
                    .disabled(spelling.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .accessibilityIdentifier("transcript.correct")
            }.disabled(!canAct || words.count != 1)
            if let timeline = model.source.timeline {
                Text("Move Passage immediately moves audio on \(audioTargets), including any gaps.")
                    .font(.caption).foregroundStyle(.secondary)
                HStack {
                    Text("Insert before frame")
                    TextField("Insert before frame", text: $destination)
                        .accessibilityIdentifier("transcript.destination")
                    Button("Use Playhead") { destination = String(timeline.currentPosition()) }
                        .accessibilityIdentifier("transcript.playhead")
                    Button("Move Passage") {
                        guard let move else { return }
                        do {
                            try model.movePassage(move)
                            reading = model.status
                        } catch { reading = error.localizedDescription }
                    }.disabled(move == nil).accessibilityIdentifier("transcript.move")
                }.disabled(!canAct)
            }
            if !takes.isEmpty {
                HStack {
                    Picker("Takes", selection: $takeID) {
                        ForEach(takes) { take in
                            Text(take.detail + " " + EditorTime.string(frame: take.range.lowerBound, rate: model.source.rate))
                                .tag(Optional(take.id))
                        }
                    }.accessibilityIdentifier("transcript.takes")
                    Button("Select Take") { selectTake() }
                        .accessibilityIdentifier("transcript.choose")
                    Button("Compare at Matched Level") { model.playPhrases(takes.map { ($0.range, $0.trackID) }) }
                        .disabled(takes.count < 2).accessibilityIdentifier("transcript.compare")
                }.disabled(!model.current || model.busy)
            }
        }
        .task(id: model.results.captions) {
            let next = await Self.index(model.results.captions)
            guard !Task.isCancelled else { return }
            passage = next
            takes = []
            if linkSelection { followBrackets() }
            else { selected = NSRange(location: 0, length: 0); describe() }
        }
        .onChange(of: words.first?.caption, initial: true) { _, id in model.captionSelection = id }
        .onChange(of: model.source.selection) { if linkSelection { followBrackets() } }
        .onChange(of: activeTracks) { if linkSelection { followBrackets() } }
    }

    @concurrent private static func index(_ rows: [AudioLandmark]) async -> TranscriptPassage { TranscriptPassage(rows) }

    private func describe() {
        guard let frames else { reading = ""; return }
        reading = "Frames " + String(frames.lowerBound) + "–" + String(frames.upperBound) +
            " · " + EditorTime.string(frame: frames.count, rate: model.source.rate)
    }

    private func followBrackets() {
        let range = model.source.selection
        guard !passage.text.isEmpty else { selected = NSRange(location: 0, length: 0); describe(); return }
        guard frames != range || (!tracks.isEmpty && !tracks.isSubset(of: activeTracks)) else { return }
        selected = passage.textRange(for: range, tracks: activeTracks) ?? NSRange(location: 0, length: 0)
        spelling = ""
        describe()
    }

    private func selectText(_ range: NSRange) {
        selected = range
        spelling = ""
        describe()
        guard linkSelection, let frames, canAct else { return }
        // Preserve a linked microphone selection when the speaker is already
        // a member. Changing a text selection never deletes audio by itself.
        if let timeline = model.source.timeline, !tracks.isEmpty, !tracks.isSubset(of: activeTracks) {
            timeline.selectedTracks = tracks
        }
        model.source.setSelection(frames, track: nil, channel: model.channel)
    }

    private var move: TimelinePassageMove? {
        guard canAct, let timeline = model.source.timeline, let frames, frames == model.source.selection,
              let frame = Int(destination), tracks.isSubset(of: activeTracks), timeline.passageChannel == .both else { return nil }
        return try? TimelinePassageMove(project: timeline.project, range: frames, before: frame, tracks: activeTracks)
    }

    private func canStage(_ command: EditorCommand) -> Bool {
        canAct && model.source.selection == frames && !model.source.manualEdits(command, gain: model.stagedEdits.gainDB).isEmpty
    }

    private func stage(_ command: EditorCommand) {
        guard canStage(command) else { return }
        model.collectMarkedAudio(command)
        reading = model.status
    }

    private func correct() {
        guard canAct, words.count == 1, let word = words.first else { return }
        do {
            model.editCaptions(try passage.corrected(word, with: spelling, in: model.results.captions))
            selected = NSRange(location: 0, length: 0)
            spelling = ""
        } catch { reading = error.localizedDescription }
    }

    private func findTakes() {
        guard canAct else { return }
        let text = words.map { (passage.text as NSString).substring(with: $0.text) }.joined(separator: " ")
        let captions = model.results.captions
        model.work("Finding takes") {
            let matches = await Self.matches(text, in: captions)
            try model.validateOperation()
            takes = matches
            takeID = matches.first?.id
            reading = String(matches.count) + " matching passages"
            model.status = reading
        }
    }

    @concurrent private static func matches(_ text: String, in captions: [AudioLandmark]) async -> [AnalysisFinding] {
        TranscriptSearch.phrases(text, in: captions)
    }

    private func selectTake() {
        guard let row = takes.first(where: { $0.id == takeID }) else { return }
        model.source.setSelection(row.range, track: row.trackID, channel: model.channel)
        followBrackets()
    }
}

extension AnalysisWorkspace {
    /// A phrase audition is exact and has no lead-in. Prepare each stem once,
    /// then splice lightweight slices and normalise only the preview copies.
    func playPhrases(_ phrases: [(Range<Int>, UUID?)]) {
        guard !phrases.isEmpty else { return }
        work("Preparing words") { [self] in
            var sources = [UUID?: AudioClip]()
            var clips = [AudioClip]()
            for (range, id) in phrases {
                try validateOperation()
                let scope = id ?? track
                if sources[scope] == nil {
                    sources[scope] = try await source.snapshot(track: scope, channel: channel)
                }
                guard let audio = sources[scope], !range.isEmpty, range.lowerBound >= 0,
                      range.upperBound <= audio.frameCount else { throw AudioEditError.invalidRange }
                clips.append(audio.sliced(range))
            }
            let preview = clips.count == 1 ? clips[0] : try await TranscriptPassage.matched(clips)
            try validateOperation()
            try startAnalysisPlayback(preview, range: 0..<preview.frameCount, origin: phrases[0].0.lowerBound,
                                      sequence: nil, sourceClock: PlaybackSequence(phrases.map { $0.0 }),
                                      message: clips.count == 1 ? "Playing words" : "Comparing takes")
        }
    }
}
