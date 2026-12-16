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
    var defaults: UserDefaults = .standard
    var marked: Range<Int>?
    var typing: ((UUID?) -> Void)?
    var selecting: ((UUID?) -> Void)?
    @FocusState private var field: String?
    var selectAudio: ((AudioLandmark, Range<Int>) -> Void)?
    @State private var review: CaptionCheck?
    @State private var pendingSave: CaptionCheck?
    @State private var checkTask: Task<Void, Never>?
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
        VStack(alignment: .leading, spacing: 8) {
            Toggle("Follow playback", isOn: $follow)
                .accessibilityIdentifier("caption.follow")
            if follow {
                CaptionDisplay(text: playbackCaption.isEmpty ? "No caption at playhead" : playbackCaption)
                    .accessibilityLabel("Caption at playhead").accessibilityValue(playbackCaption.isEmpty ? "None" : playbackCaption)
            }
            ScrollViewReader { reader in
                captionList.onChange(of: selection) { _, id in if let id { reader.scrollTo(id) } }
            }
            if let row = selected {
                if let selectAudio {
                    CaptionSelectionLinks(row: row, marked: marked, captions: captions,
                                          frameCount: captionFrameCount?(row) ?? 0, rate: sampleRate,
                                          select: selectAudio, locate: { selection = $0 }, apply: { setBounds($0, for: row) })
                }
                Text("Timing · Set Bounds changes the caption and drops words outside the new range. Audio stays in place.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                boundsEditor(row)
                Text("Text · Changing the original clears its word timings and translation. Caption times and audio stay in place.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                textEditor(row)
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
        .padding(12).frame(minWidth: 300, minHeight: 280)
        .onChange(of: selected?.id ?? landmarks.first(where: \.isTimedCaption)?.id, initial: true) { _, id in
            if selection != id { selection = id }
        }
        .translationTask(translation, action: translate)
        .onChange(of: field) { _, name in typing?(name == nil ? nil : UUID()) }
        .onChange(of: selection, initial: true) { _, id in
            typing?(field == nil ? nil : UUID())
            selecting?(id)
        }
        .onDisappear { checkTask?.cancel(); checkTask = nil; typing?(nil) }
        .sheet(item: $review, onDismiss: {
            if let pendingSave { save(pendingSave); self.pendingSave = nil }
        }) { check in
            CaptionCheckView(check: check, current: check.rows == captions && check.rate == sampleRate,
                             play: play, locate: { selection = $0; review = nil },
                             export: { pendingSave = check; review = nil })
        }
    }

    private var captionList: some View {
        List(captions, selection: $selection) { row in
            HStack(alignment: .firstTextBaseline) {
                Text(EditorTime.string(frame: row.range.lowerBound, rate: sampleRate))
                    .monospacedDigit().foregroundStyle(.secondary)
                Text(row.attributedToSource(row.kind == .sound ? "[\(row.text)]" : row.text)).lineLimit(2)
            }.tag(row.id)
        }.frame(minHeight: 96).accessibilityLabel("Timed captions")
    }

    private func setBounds(_ bounds: Range<Int>, for row: AudioLandmark) {
        update(row.id) {
            $0.range = bounds
            $0.words.removeAll { !bounds.contains($0.range.lowerBound) || $0.range.upperBound > bounds.upperBound }
        }
    }

    private func boundsEditor(_ row: AudioLandmark) -> some View {
        CaptionBoundsEditor(row: row, sampleRate: sampleRate,
                            frameCount: captionFrameCount?(row) ?? (captions.map { $0.range.upperBound }.max() ?? 0)) {
            setBounds($0, for: row)
        }.id(row.id)
    }

    @ViewBuilder private func textEditor(_ row: AudioLandmark) -> some View {
        LabeledContent("Original") {
            TextField("Original caption", text: Binding(get: { selected?.text ?? "" }, set: { text in
                update(row.id) { $0.correct(text) }
            }), axis: .vertical).lineLimit(1...4).textFieldStyle(.roundedBorder)
            .focused($field, equals: "original").shortcutField("caption.original")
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
                .focused($field, equals: "translation").shortcutField("caption.translation")
            }
        }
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
        Button("Audition Caption") { if let selected { play(selected) } }
            .disabled(selected == nil).accessibilityIdentifier("caption.audition")
        Button("Translate Captions") { startTranslation() }
            .disabled(translating || !captions.contains { $0.kind == .transcript })
            .accessibilityIdentifier("caption.translate")
        Menu("Export Captions") {
            let format = CaptionDelivery(defaults: defaults).format
            Button("Preferred (.\(format.rawValue))…") { check(format) }.accessibilityIdentifier("caption.preferred")
            Divider()
            Button("SubRip (.srt)…") { check(.srt) }.accessibilityIdentifier("caption.exportSRT")
            Button("WebVTT (.vtt)…") { check(.vtt) }.accessibilityIdentifier("caption.exportVTT")
        }.disabled(captions.isEmpty || checkTask != nil || translating).accessibilityIdentifier("caption.export")
        Button(checkTask == nil ? "Check Captions…" : "Cancel Check") {
            if let checkTask { checkTask.cancel(); self.checkTask = nil; status = "Check cancelled." }
            else { check(nil) }
        }.disabled(captions.isEmpty || translating).accessibilityIdentifier("caption.check")
    }

    private func play(_ row: AudioLandmark) {
        if let auditionLandmark { auditionLandmark(row) } else { audition(row.range) }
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

    private func check(_ format: CaptionFile.Format?) {
        let rows = captions, delivery = CaptionDelivery(defaults: defaults)
        let language = exportLanguage, rate = sampleRate
        let ends = rows.reduce(into: [UUID: Int]()) { $0[$1.id] = captionFrameCount?($1) }
        status = "Checking captions…"
        checkTask = Task {
            defer { if !Task.isCancelled { checkTask = nil } }
            do {
                let issues = try await delivery.check(rows, rate: rate, language: language, ends: ends)
                try Task.checkCancellation()
                guard rows == captions, rate == sampleRate, language == exportLanguage else {
                    status = "Captions or language changed. Check again."
                    return
                }
                let result = CaptionCheck(rows: rows, rate: rate, language: language, format: format, delivery: delivery, issues: issues)
                status = issues.isEmpty ? "No delivery issues found." : "\(issues.count) delivery issues."
                if !issues.isEmpty { review = result }
                else if format != nil { save(result) }
            } catch is CancellationError { return }
            catch { status = error.localizedDescription }
        }
    }

    private func save(_ check: CaptionCheck) {
        guard let format = check.format, check.rows == captions, check.rate == sampleRate else {
            status = "Captions changed. Check again before export."
            return
        }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType(filenameExtension: format.rawValue) ?? .plainText]
        panel.nameFieldStringValue = "Captions." + format.rawValue
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            Task {
                do {
                    try await CaptionFile.write(check.rows, rate: check.rate, format: format, language: check.language,
                                                speakers: check.delivery.speakers, to: url)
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

/// Linking is deliberate. Choosing a row for spelling or translation does
/// not move a track selection, change the playhead or mark a different word.
private struct CaptionSelectionLinks: View {
    let row: AudioLandmark
    let marked: Range<Int>?
    let captions: [AudioLandmark]
    let frameCount: Int
    let rate: Double
    let select: (AudioLandmark, Range<Int>) -> Void
    let locate: (UUID) -> Void
    let apply: (Range<Int>) -> Void

    private var matching: AudioLandmark? {
        guard let marked, !marked.isEmpty else { return nil }
        let hits = captions.filter { $0.range.overlaps(marked) }
        return hits.first { $0.range == marked && $0.sourceTrack == row.sourceTrack }
            ?? hits.first { $0.range == marked }
            ?? hits.first { $0.sourceTrack == row.sourceTrack }
            ?? hits.first
    }

    private var available: Range<Int>? {
        guard let marked, !marked.isEmpty, marked != row.range,
              marked.lowerBound >= 0, marked.upperBound <= frameCount else { return nil }
        return marked
    }

    var body: some View {
        HStack {
            Text(row.sourceLabel ?? "Caption").font(.headline).lineLimit(1)
            Spacer()
            Button("Select Caption Audio") { select(row, row.range) }
                .accessibilityIdentifier("caption.selectAudio")
            Menu("Selection") {
                Menu("Select Word Audio") {
                    ForEach(Array(row.words.enumerated()), id: \.offset) { _, word in
                        Button(word.text + " · " + EditorTime.string(frame: word.range.lowerBound, rate: rate)) {
                            select(row, word.range)
                        }
                    }
                }.disabled(row.words.isEmpty).accessibilityIdentifier("caption.word")
                Button("Find Marked Caption") { if let matching { locate(matching.id) } }
                    .disabled(matching == nil).accessibilityIdentifier("caption.marked")
                Button("Set Bounds to Marked Range") { if let available { apply(available) } }
                    .disabled(available == nil).accessibilityIdentifier("caption.applyMarked")
            }.fixedSize().accessibilityIdentifier("caption.link")
        }
    }
}
