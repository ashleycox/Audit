import AVFAudio
import Speech

enum SpeechLandmarks {
    @concurrent static func transcribe(_ clip: AudioClip, range: Range<Int>, locale: Locale) async throws -> [AudioLandmark] {
        try await recognized(clip, range: range, locale: locale, detector: nil)
    }

    private static func recognized(_ clip: AudioClip, range: Range<Int>, locale: Locale,
                                   detector: SpeechDetector?) async throws -> [AudioLandmark] {
        let clock = try AnalysisFrameClock(clip: clip, range: range)
        try Task.checkCancellation()
        guard SpeechTranscriber.isAvailable,
              let locale = await SpeechTranscriber.supportedLocale(equivalentTo: locale) else {
            if let detector, let supported = await DictationTranscriber.supportedLocale(equivalentTo: locale) {
                let module = DictationTranscriber(locale: supported, contentHints: [], transcriptionOptions: [],
                                                  reportingOptions: [], attributeOptions: [.audioTimeRange, .transcriptionConfidence])
                try await install(module)
                return try await analyze(clip.sliced(range), modules: [module, detector]) {
                    var rows: [AudioLandmark] = []
                    for try await result in module.results {
                        try Task.checkCancellation()
                        if result.isFinal, let row = landmark(result.text, time: result.range, alternatives: result.alternatives,
                                                             locale: supported, clock: clock) { rows.append(row) }
                    }
                    return rows
                }
            }
            return try await SpeechAudio.legacyLandmarks(clip.sliced(range), clock: clock, locale: locale).map { landmark in
                var row = landmark
                row.sourceLanguage = locale.identifier(.bcp47)
                return row
            }
        }
        let module = SpeechTranscriber(locale: locale, transcriptionOptions: [], reportingOptions: [.alternativeTranscriptions],
                                       attributeOptions: [.audioTimeRange, .transcriptionConfidence])
        try await install(module)
        let modules: [any SpeechModule] = detector.map { [module, $0] } ?? [module]
        return try await analyze(clip.sliced(range), modules: modules) {
            var rows: [AudioLandmark] = []
            for try await result in module.results {
                try Task.checkCancellation()
                if result.isFinal, let row = landmark(result.text, time: result.range, alternatives: result.alternatives,
                                                     locale: locale, clock: clock) { rows.append(row) }
            }
            return rows
        }
    }

    private static func install(_ module: any SpeechModule) async throws {
        if let request = try await AssetInventory.assetInstallationRequest(supporting: [module]) {
            try await withTaskCancellationHandler { try await request.downloadAndInstall() } onCancel: { request.progress.cancel() }
        }
    }

    private static func landmark(_ attributed: AttributedString, time: CMTimeRange, alternatives: [AttributedString],
                                 locale: Locale, clock: AnalysisFrameClock) -> AudioLandmark? {
        // Convert recognizer times back into the original source window before deriving caption and
        // word coordinates.
        guard let range = clock.frames(time) else { return nil }
        let text = String(attributed.characters)
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        let words = attributed.runs.compactMap { run -> TranscriptWord? in
            guard let time = run.audioTimeRange, let bounds = clock.frames(time) else { return nil }
            return TranscriptWord(text: String(attributed[run.range].characters), range: bounds, confidence: run.transcriptionConfidence)
        }
        return AudioLandmark(kind: .transcript, range: range, text: text, confidence: words.compactMap(\.confidence).min(), words: words,
                            alternatives: alternatives.map { String($0.characters) }.filter { $0 != text }, sourceLanguage: locale.identifier(.bcp47))
    }

    /// Legacy recognition returns one string for a whole file. Keep its punctuation and
    /// spacing while dividing long takes into timed, individually editable captions.
    static func legacyPhrases(text: String, words: [(TranscriptWord, NSRange)], sampleRate: Double) -> [AudioLandmark] {
        guard let first = words.first, let last = words.last else { return [] }
        let original = text as NSString
        var rows: [AudioLandmark] = []
        var start = 0, stringStart = 0, previousTextEnd = 0
        func phrase(_ end: Int, _ textEnd: Int) -> AudioLandmark {
            let tokens = words[start..<end].map { $0.0 }
            let part = original.substring(with: NSRange(location: stringStart, length: textEnd - stringStart))
            return AudioLandmark(kind: .transcript, range: tokens[0].range.lowerBound..<tokens[tokens.count - 1].range.upperBound,
                                 text: part, confidence: tokens.compactMap(\.confidence).min(), words: tokens)
        }
        for index in words.indices {
            let (word, positions) = words[index]
            guard positions.location >= previousTextEnd, positions.location <= original.length,
                  positions.length >= 0, positions.length <= original.length - positions.location, index == 0 || words[index - 1].0.range.lowerBound <= word.range.lowerBound else {
                guard last.0.range.upperBound > first.0.range.lowerBound else { return [] }
                return [AudioLandmark(kind: .transcript, range: first.0.range.lowerBound..<last.0.range.upperBound, text: text, words: words.map { $0.0 })]
            }
            if index > start {
                let gap = word.range.lowerBound - words[index - 1].0.range.upperBound
                if Double(gap) / sampleRate >= 0.6 || Double(word.range.upperBound - words[start].0.range.lowerBound) / sampleRate > 6 ||
                    NSMaxRange(positions) - stringStart > 80 {
                    rows.append(phrase(index, positions.location))
                    start = index
                    stringStart = positions.location
                }
            }
            previousTextEnd = NSMaxRange(positions)
        }
        rows.append(phrase(words.count, original.length))
        return rows
    }

    @concurrent static func detectSpeech(_ clip: AudioClip, range: Range<Int>,
                                         sensitivity: SpeechDetector.SensitivityLevel = .medium,
                                         locale: Locale = .current, roomToneCeilingDB: Double = -35) async throws -> [AudioLandmark] {
        guard roomToneCeilingDB.isFinite, (-90...0).contains(roomToneCeilingDB) else { throw AudioEditError.invalidParameter }
        // SpeechDetector gates a transcriber. Apple's result stream currently reports errors only.
        // Use the gated transcription's actual word timings to delimit recognized speech.
        let detector = SpeechDetector(detectionOptions: .init(sensitivityLevel: sensitivity), reportResults: false)
        let transcript = try await recognized(clip, range: range, locale: locale, detector: detector)
        let speech = transcript.flatMap { row in row.words.isEmpty ? [row.range] : row.words.map(\.range) }
        let candidates = try regions(in: clip, range: range, speech: speech, roomToneCeilingDB: roomToneCeilingDB)
        guard candidates.contains(where: { $0.kind == .roomTone }) else { return candidates }
        // Quiet music and distant foreground events can pass an RMS threshold.
        // Keep steady environmental classes available as possible background beds.
        let ambient = Set(["silence", "mechanical fan", "air conditioner", "wind", "wind rustling leaves", "wind noise microphone",
                           "rain", "ocean", "sea waves", "stream burbling", "traffic noise", "engine idling", "insect", "cricket chirp"])
        let labels = try await SoundLandmarks.classify(clip, range: range, minimumConfidence: 0.8)
        let foreground = labels.filter { !ambient.contains($0.text) }.map(\.range)
        return excludingForeground(foreground, from: candidates, minimumFrames: max(1, Int(ceil(clip.sampleRate / 2))))
    }

    static func excludingForeground(_ spans: [Range<Int>], from rows: [AudioLandmark], minimumFrames: Int) -> [AudioLandmark] {
        guard !spans.isEmpty else { return rows }
        let ordered = spans.sorted { $0.lowerBound < $1.lowerBound }
        var first = 0
        var result: [AudioLandmark] = []
        for row in rows {
            guard row.kind == .roomTone else { result.append(row); continue }
            while first < ordered.count, ordered[first].upperBound <= row.range.lowerBound { first += 1 }
            var start = row.range.lowerBound
            func append(until end: Int) {
                if end - start >= minimumFrames {
                    result.append(AudioLandmark(kind: .roomTone, range: start..<end, text: row.text))
                }
            }
            for span in ordered[first...] {
                if span.lowerBound >= row.range.upperBound { break }
                append(until: span.lowerBound)
                start = max(start, span.upperBound)
                if start >= row.range.upperBound { break }
            }
            append(until: row.range.upperBound)
        }
        return result
    }

    static func regions(in clip: AudioClip, range: Range<Int>, speech: [Range<Int>], roomToneCeilingDB: Double) throws -> [AudioLandmark] {
        _ = try AnalysisFrameClock(clip: clip, range: range)
        var merged: [Range<Int>] = []
        let tolerance = max(1, Int(clip.sampleRate * 0.25))
        for span in speech.sorted(by: { $0.lowerBound < $1.lowerBound }) {
            let bounds = span.clamped(to: range)
            guard !bounds.isEmpty else { continue }
            if let last = merged.last, bounds.lowerBound - last.upperBound <= tolerance {
                merged[merged.count - 1] = last.lowerBound..<max(last.upperBound, bounds.upperBound)
            } else { merged.append(bounds) }
        }
        var rows: [AudioLandmark] = []
        let limit = pow(10, roomToneCeilingDB / 20), floor = 0.000_01
        func scan(_ gap: Range<Int>) throws {
            let size = max(1, Int(clip.sampleRate / 4))
            var candidate: Int?
            func finish(at end: Int) {
                if let candidate, end - candidate >= max(1, Int(ceil(clip.sampleRate / 2))) {
                    rows.append(AudioLandmark(kind: .roomTone, range: candidate..<end, text: "Possible room tone"))
                }
                candidate = nil
            }
            for start in stride(from: gap.lowerBound, to: gap.upperBound, by: size) {
                try Task.checkCancellation()
                let end = start + min(size, gap.upperBound - start)
                var power = 0.0, peak = 0.0, count = 0
                for block in stride(from: start, to: end, by: 4096) {
                    let values = clip.interleaved(block..<(block + min(4096, end - block)))
                    for value in values { power += value * value; peak = max(peak, abs(value)) }
                    count += values.count
                }
                let rms = sqrt(power / Double(count))
                if rms >= floor, rms <= limit, peak <= limit * 4 {
                    if candidate == nil { candidate = start }
                } else { finish(at: start) }
            }
            finish(at: gap.upperBound)
        }
        var previous = range.lowerBound
        for span in merged {
            try scan(previous..<span.lowerBound)
            rows.append(AudioLandmark(kind: .speech, range: span, text: "Speech"))
            previous = span.upperBound
        }
        try scan(previous..<range.upperBound)
        return rows
    }

    private static func analyze(_ clip: AudioClip, modules: [any SpeechModule],
                                collect: @escaping @Sendable () async throws -> [AudioLandmark]) async throws -> [AudioLandmark] {
        let analyzer = SpeechAnalyzer(modules: modules)
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: modules) else { throw AudioEditError.invalidFormat }
        let input = try SpeechPCMInput(clip: clip, format: format)
        let buffers = AsyncThrowingStream(unfolding: { try await input.next() })
        return try await withTaskCancellationHandler {
            try await withThrowingTaskGroup(of: [AudioLandmark]?.self) { group in
                group.addTask {
                    if let last = try await analyzer.analyzeSequence(buffers) {
                        try await analyzer.finalizeAndFinish(through: last)
                    } else { await analyzer.cancelAndFinishNow() }
                    return nil
                }
                group.addTask { try await collect() }
                do {
                    var rows: [AudioLandmark] = []
                    for try await value in group { if let value { rows = value } }
                    try Task.checkCancellation()
                    return rows
                } catch {
                    group.cancelAll()
                    await analyzer.cancelAndFinishNow()
                    throw error
                }
            }
        } onCancel: { Task { await analyzer.cancelAndFinishNow() } }
    }
}
