import SwiftUI
import Translation
import UniformTypeIdentifiers

struct CaptionEditorView: View {
    @Binding var landmarks: [AudioLandmark]
    let sampleRate: Double
    var captionFrameCount: ((AudioLandmark) -> Int)? = nil
    let position: Int
    let audition: (Range<Int>) -> Void
    var auditionLandmark: ((AudioLandmark) -> Void)? = nil
    @AppStorage(SpeechAnalysisPreferences.Key.follow) private var follow = true
    @AppStorage(SpeechAnalysisPreferences.Key.language) private var source = Locale.current.identifier
    @AppStorage(SpeechAnalysisPreferences.Key.target) private var target = "en"
    @State private var selection: UUID?
    @State private var exportLanguage = CaptionFile.Language.original
    @State private var translation: TranslationSession.Configuration?
    @State private var translating = false
    @State private var remainingLanguages: [Locale.Language] = []
    @State private var fallbackLanguage = Locale.current.identifier
    @State private var status = ""

    private var captions: [AudioLandmark] { landmarks.filter(\.isTimedCaption) }
    private var selected: AudioLandmark? {
        guard let selection else { return nil }
        // Look up the current row by ID because translation and corrections can update the list
        // while the editor remains visible.
        return landmarks.first { $0.id == selection && $0.isTimedCaption }
    }
    private var playbackCaption: String {
        captions.filter { $0.range.contains(position) }.map { row in
            row.attributedToSource(row.kind == .sound ? "[\(row.text)]" : row.translation ?? row.text)
        }.joined(separator: " ")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Toggle("Follow playback", isOn: $follow)
                .accessibilityIdentifier("caption.follow")
            if follow {
                CaptionDisplay(text: playbackCaption.isEmpty ? "No caption at playhead" : playbackCaption)
                    .accessibilityLabel("Caption at playhead").accessibilityValue(playbackCaption.isEmpty ? "None" : playbackCaption)
            }
            List(captions, selection: $selection) { row in
                HStack(alignment: .firstTextBaseline) {
                    Text(EditorTime.string(frame: row.range.lowerBound, rate: sampleRate))
                        .monospacedDigit().foregroundStyle(.secondary)
                    Text(row.attributedToSource(row.kind == .sound ? "[\(row.text)]" : row.text)).lineLimit(2)
                }.tag(row.id)
            }.frame(minHeight: 96).accessibilityLabel("Timed captions")
            if let row = selected {
                if let source = row.sourceLabel { LabeledContent("Source", value: source) }
                CaptionBoundsEditor(row: row, sampleRate: sampleRate, frameCount: captionFrameCount?(row) ?? (captions.map { $0.range.upperBound }.max() ?? 0)) { bounds in
                    update(row.id) { $0.range = bounds; $0.words.removeAll { !bounds.contains($0.range.lowerBound) || $0.range.upperBound > bounds.upperBound } }
                }.id(row.id)
                LabeledContent("Original") {
                    TextField("Original caption", text: Binding(get: { selected?.text ?? "" }, set: { text in
                        update(row.id) { $0.correct(text) }
                    }), axis: .vertical).lineLimit(1...4).textFieldStyle(.roundedBorder)
                    .shortcutField("caption.original")
                }
                if !row.alternatives.isEmpty {
                    Menu("Alternative wording") {
                        ForEach(Array(row.alternatives.enumerated()), id: \.offset) { _, alternative in
                            Button(alternative) { update(row.id) { $0.correct(alternative) } }
                        }
                    }.accessibilityIdentifier("caption.alternatives")
                }
                if row.kind == .transcript {
                    LabeledContent("Translation") {
                        TextField("Translation", text: Binding(get: { selected?.translation ?? "" }, set: { text in
                            update(row.id) { $0.translation = text; $0.translationLanguage = target }
                        }), axis: .vertical).lineLimit(1...4).textFieldStyle(.roundedBorder)
                        .shortcutField("caption.translation")
                    }
                }
            }
            ViewThatFits(in: .horizontal) {
                HStack { actions }
                VStack(alignment: .leading) { actions }
            }
            Picker("Export language", selection: $exportLanguage) {
                Text("Original").tag(CaptionFile.Language.original)
                Text("Translation").tag(CaptionFile.Language.translated)
                Text("Original and translation").tag(CaptionFile.Language.bilingual)
            }.accessibilityIdentifier("caption.exportLanguage")
            if !status.isEmpty { Text(status).font(.callout).textSelection(.enabled) }
        }
        .padding(16).frame(minWidth: 300, minHeight: 280)
        .onChange(of: selected?.id ?? landmarks.first(where: \.isTimedCaption)?.id, initial: true) { _, id in
            if selection != id { selection = id }
        }
        .translationTask(translation, action: translate)
    }

    @concurrent private func translate(_ session: TranslationSession) async {
        guard let sourceLanguage = session.sourceLanguage, let targetLanguage = session.targetLanguage else { return }
        let source = CaptionTranslation.language(sourceLanguage.minimalIdentifier)
        let snapshot = await MainActor.run { () -> [AudioLandmark]? in
            guard translating else { return nil }
            return captions.filter { $0.kind == .transcript && CaptionTranslation.language($0.sourceLanguage ?? fallbackLanguage) == source }
        }
        guard let snapshot else { return }
        do {
            let translated = try await CaptionTranslation.translate(snapshot, using: session)
            let language = targetLanguage.minimalIdentifier
            try Task.checkCancellation()
            await MainActor.run {
                let original = Dictionary(uniqueKeysWithValues: snapshot.map { ($0.id, $0) })
                var updated = landmarks
                for index in updated.indices {
                    let row = updated[index]
                    guard let initial = original[row.id], row.text == initial.text, row.translation == initial.translation,
                          let result = translated[row.id] else { continue }
                    updated[index].translation = result
                    updated[index].translationLanguage = language
                }
                landmarks = updated
                translateNext(into: targetLanguage)
            }
        } catch {
            await MainActor.run {
                if !(error is CancellationError) { status = error.localizedDescription }
                translating = false
            }
        }
    }

    @ViewBuilder private var actions: some View {
        Button("Audition Caption") {
            if let selected {
                if let auditionLandmark { auditionLandmark(selected) } else { audition(selected.range) }
            }
        }
            .disabled(selected == nil).accessibilityIdentifier("caption.audition")
        Button("Translate Captions") { startTranslation() }
            .disabled(translating || !captions.contains { $0.kind == .transcript })
            .accessibilityIdentifier("caption.translate")
        Menu("Export Captions") {
            Button("SubRip (.srt)…") { export(.srt) }.accessibilityIdentifier("caption.exportSRT")
            Button("WebVTT (.vtt)…") { export(.vtt) }.accessibilityIdentifier("caption.exportVTT")
        }.disabled(captions.isEmpty).accessibilityIdentifier("caption.export")
    }

    private func update(_ id: UUID, _ edit: (inout AudioLandmark) -> Void) {
        guard let index = landmarks.firstIndex(where: { $0.id == id }) else { return }
        var row = landmarks[index]
        edit(&row)
        landmarks[index] = row
    }

    private func startTranslation() {
        fallbackLanguage = source
        let output = CaptionTranslation.language(target)
        let languages = Set(captions.filter { $0.kind == .transcript }.map { CaptionTranslation.language($0.sourceLanguage ?? fallbackLanguage) })
        remainingLanguages = languages.filter { $0 != output }.sorted { $0.minimalIdentifier < $1.minimalIdentifier }
        guard !remainingLanguages.isEmpty else {
            status = "Choose a different translation language in Analysis settings."
            return
        }
        if languages.contains(output) {
            var updated = landmarks
            for index in updated.indices where updated[index].kind == .transcript && CaptionTranslation.language(updated[index].sourceLanguage ?? fallbackLanguage) == output {
                updated[index].translation = updated[index].text
                updated[index].translationLanguage = output.minimalIdentifier
            }
            landmarks = updated
        }
        translating = true
        translateNext(into: output)
    }

    private func translateNext(into output: Locale.Language) {
        guard !remainingLanguages.isEmpty else {
            status = "Caption translation complete."
            translating = false
            return
        }
        let input = remainingLanguages.removeFirst()
        status = "Translating captions…"
        if translation?.source == input, translation?.target == output { translation?.invalidate() }
        else { translation = .init(source: input, target: output) }
    }

    private func export(_ format: CaptionFile.Format) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType(filenameExtension: format.rawValue) ?? .plainText]
        panel.nameFieldStringValue = "Captions." + format.rawValue
        let snapshot = captions, language = exportLanguage
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            Task {
                do {
                    try await CaptionFile.write(snapshot, rate: sampleRate, format: format, language: language, to: url)
                    status = "Saved \(url.lastPathComponent)."
                } catch { status = error.localizedDescription }
            }
        }
    }
}

private struct CaptionBoundsEditor: View {
    let row: AudioLandmark
    let sampleRate: Double
    let frameCount: Int
    let apply: (Range<Int>) -> Void
    @State private var start: String
    @State private var end: String
    init(row: AudioLandmark, sampleRate: Double, frameCount: Int, apply: @escaping (Range<Int>) -> Void) {
        self.row = row
        self.sampleRate = sampleRate
        self.frameCount = frameCount
        self.apply = apply
        _start = State(initialValue: String(row.range.lowerBound))
        _end = State(initialValue: String(row.range.upperBound))
    }
    private var bounds: Range<Int>? {
        guard let first = FramePosition(row.range.lowerBound, rate: sampleRate).parse(start),
              let last = FramePosition(row.range.upperBound, rate: sampleRate).parse(end),
              first < last, last <= frameCount else { return nil }
        return first..<last
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("From audio start at " + sampleRate.formatted() + " Hz. End excluded. Enter frames, time, seconds (1s) or an offset (+ or −).")
                .font(.caption).foregroundStyle(.secondary)
            HStack(alignment: .bottom) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Start frame").font(.caption)
                    LiteralTextField(label: "Start frame", identifier: "caption.startFrame", text: $start)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("End frame").font(.caption)
                    LiteralTextField(label: "End frame", identifier: "caption.endFrame", text: $end)
                        .helpTag("Enter the end after the start, up to frame \(frameCount.formatted()).")
                }
                Button("Set Bounds") { if let bounds { apply(bounds) } }.disabled(bounds == nil || bounds == row.range)
                    .accessibilityIdentifier("caption.setBounds")
            }.textFieldStyle(.roundedBorder)
            if let bounds {
                let field = FramePosition(0, rate: sampleRate)
                Text(field.display(bounds.lowerBound, in: .time) + " – " + field.display(bounds.upperBound, in: .time))
                    .font(.caption.monospacedDigit())
            } else {
                Text("Enter a range within the recording, with the end after the start.").font(.caption).foregroundStyle(.red)
            }
        }
        .onChange(of: row.range) { _, range in start = String(range.lowerBound); end = String(range.upperBound) }
    }
}
