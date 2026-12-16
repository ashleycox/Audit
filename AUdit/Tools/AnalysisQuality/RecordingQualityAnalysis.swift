import Foundation

struct QualityAnalysisSettings: Sendable, Codable, Equatable {
    let checks: Set<AnalysisKind>
    let pauses: DetectionOptions
    let pauseSeconds: Double
    let quietLevelDB: Double
    let dropoutMinimumMS: Double
    let overloadMinimumFrames: Int
    let roomToneCeilingDB: Double
    let transitionDecibels: Double
    let imbalanceDecibels: Double

    init(defaults: UserDefaults = .standard) {
        func setting(_ key: String, _ fallback: Double, _ limits: ClosedRange<Double>) -> Double {
            guard let value = defaults.object(forKey: "analysis." + key) as? NSNumber,
                  limits.contains(value.doubleValue) else { return fallback }
            return value.doubleValue
        }
        checks = Set(AnalysisRecipe.qualityChecks.filter { defaults.object(forKey: AnalysisRecipe.key($0)) as? Bool ?? true })
        pauses = DetectionTool.pauses.options(defaults)
        pauseSeconds = setting("pauseSeconds", 2, 0.1...60)
        quietLevelDB = setting("quietLevelDB", -50, -90 ... -12)
        dropoutMinimumMS = setting("dropoutMinimumMS", 5, 1...500)
        overloadMinimumFrames = Int(setting("overloadMinimumFrames", 1, 1...128).rounded())
        roomToneCeilingDB = setting("roomToneCeiling", -35, -90...0)
        transitionDecibels = setting("transitionDecibels", 9, 1...60)
        imbalanceDecibels = setting("imbalanceDecibels", 6, 1...60)
    }
}

struct RecordingLevelPoint: Codable, Sendable {
    let range: Range<Int>
    let rms: Double
    let peak: Double
}

struct RecordingQualityReport: Codable, Sendable {
    let summary: String
    let findings: [AnalysisFinding]
    let envelope: [RecordingLevelPoint]
    let sampleRate: Double
    var detectedPauses: Int?
    var pauseCount: Int { detectedPauses ?? findings.count { $0.kind == .pause } }
}

enum RecordingQualityAnalysis {
    @concurrent static func analyse(_ clip: AudioClip, range: Range<Int>, channels: [Int],
                                    settings: QualityAnalysisSettings = .init(), channelLabels: [Int]? = nil) async throws -> RecordingQualityReport {
        guard !range.isEmpty, range.lowerBound >= 0, range.upperBound <= clip.frameCount else { throw AudioEditError.invalidRange }
        try clip.validateChannels(channels)
        let labels = channelLabels ?? channels
        // Require one unique report label per selected channel before accumulating per-channel
        // measurements.
        guard labels.count == channels.count, Set(labels).count == labels.count,
              labels.allSatisfy({ (0..<Int.max).contains($0) }) else { throw AudioEditError.invalidRange }
        let source = try clip.selectingChannels(channels)
        let chunkSize = max(1, min(8192, 65536 / channels.count))
        let windowSize = max(1, Int((clip.sampleRate / 10).rounded()))
        // Keep the graph at a bounded size without subsampling peaks or missing quiet intervals.
        let graphSize = max(windowSize, 1 + (range.count - 1) / 96)
        var result = Scanner(range: range, channels: labels, rate: clip.sampleRate,
                             positiveFullScale: clip.positiveFullScale, settings: settings)
        var window = LevelBucket(), graph = LevelBucket()
        for start in stride(from: range.lowerBound, to: range.upperBound, by: chunkSize) {
            try Task.checkCancellation()
            let end = start + min(chunkSize, range.upperBound - start)
            let input = source.interleaved(start..<end)
            for frame in start..<end {
                let offset = (frame - start) * channels.count
                var power = 0.0, peak = 0.0
                var valid = 0
                for channel in channels.indices {
                    let value = input[offset + channel]
                    result.accept(value, channel: channel, frame: frame)
                    if value.isFinite {
                        power += value * value
                        peak = max(peak, abs(value))
                        valid += 1
                    }
                }
                if channels.count == 2 {
                    let left = input[offset], right = input[offset + 1]
                    if left.isFinite && right.isFinite {
                        result.crossProduct += left * right
                        result.leftPower += left * left
                        result.rightPower += right * right
                    }
                }
                window.add(power: power, valid: valid, peak: peak)
                graph.add(power: power, valid: valid, peak: peak)
                if window.frames == windowSize || frame + 1 == range.upperBound {
                    result.finishWindow(window, end: frame + 1)
                    window = LevelBucket()
                }
                if graph.frames == graphSize || frame + 1 == range.upperBound {
                    result.envelope.append(.init(range: (frame + 1 - graph.frames)..<(frame + 1), rms: graph.rms, peak: graph.peak))
                    graph = LevelBucket()
                }
            }
        }
        // A labelled FFT window supplies a reproducible frequency reading without
        // claiming that a single window characterises a whole recording.
        var frequencyNotes: [String] = []
        if settings.checks.contains(.measurement), range.count >= 32 {
            let window = min(range.count, 2048)
            let start = range.lowerBound + (range.count - window) / 2
            let slice = source.sliced(start..<(start + window))
            for index in channels.indices {
                try Task.checkCancellation()
                let channel = labels[index]
                let single = try slice.selectingChannels([index])
                let samples = single.interleaved(0..<single.frameCount)
                guard samples.allSatisfy(\.isFinite), let lo = samples.min(), let hi = samples.max(), hi > lo else { continue }
                let mean = samples.reduce(0, +) / Double(samples.count)
                let centered = try single.processing { values, _ in
                    for i in values.indices { values[i] -= mean }
                }
                let spectrum: SpectralProcessor.Analysis
                do { spectrum = try await SpectralProcessor.analyze(centered, channel: 0, size: 2048, percent: 0) }
                catch AudioEditError.unreadableAudio { continue }
                if let peak = spectrum.levels.indices.dropFirst().max(by: { spectrum.levels[$0] < spectrum.levels[$1] }),
                   spectrum.levels[peak] > -120 {
                    let hertz = Double(peak) * spectrum.binWidth
                    let detail = "Channel \(channel + 1), strongest non-DC FFT bin in the centre window at \(hertz.formatted(.number.precision(.fractionLength(1)))) Hz, \(spectrum.levels[peak].formatted(.number.precision(.fractionLength(1)))) dBFS."
                    result.add(.measurement, start..<(start + window), "Centre-window frequency", detail, channel: channel)
                    frequencyNotes.append(detail)
                }
            }
        }
        return result.finish(frequencyNotes: frequencyNotes)
    }

    static func level(_ value: Double) -> String {
        value > 0 ? (20 * log10(value)).formatted(.number.precision(.fractionLength(1))) + " dBFS" : "−∞ dBFS"
    }

    private struct LevelBucket {
        var frames = 0, valid = 0
        var energy = 0.0, peak = 0.0
        var rms: Double { valid > 0 ? sqrt(energy / Double(valid)) : 0 }
        mutating func add(power: Double, valid: Int, peak: Double) {
            frames += 1
            self.valid += valid
            energy += power
            self.peak = max(self.peak, peak)
        }
    }

    private struct Channel {
        var totals = ChannelStatistics()
        var zeroStart: Int?
        var beforeZero: Double = 0
        var previous: Double = 0
        var fullScaleStart: Int?
    }

    private struct Scanner {
        let range: Range<Int>
        let channels: [Int]
        let rate: Double
        let positiveFullScale: Double
        var pauses: PassageDetector
        var channelPowers: [Double]
        let toneAmplitude: Double
        let settings: QualityAnalysisSettings
        var channelState: [Channel]
        var envelope: [RecordingLevelPoint] = []
        var findings: [AnalysisFinding] = []
        var crossProduct = 0.0
        var leftPower = 0.0, rightPower = 0.0
        var imbalanceStart: Int?
        var louderSide: Int?
        var previousRMS: Double?
        var previousWindow: Range<Int>?
        var fade: FadeRun?
        var fadeNotes: [String] = []

        struct FadeRun {
            let rising: Bool
            let start: Int
            let initial: Double
            var end: Int
            var final: Double
            var steps: Int
            var largestStep: Double
        }

        var toneStart: Int?
        var tonePeak = 0.0
        var bestTone: (range: Range<Int>, peak: Double)?
        var omitted = 0
        // Prevent a clipped or corrupt file from creating millions of interface rows.
        var counts: [AnalysisKind: Int] = [:]
        var detectedPauses = 0

        init(range: Range<Int>, channels: [Int], rate: Double, positiveFullScale: Double, settings: QualityAnalysisSettings) {
            self.range = range; self.channels = channels; self.rate = rate; self.positiveFullScale = positiveFullScale; self.settings = settings
            pauses = PassageDetector(settings.pauses, rate: rate, bounds: range, quiet: true)
            channelPowers = Array(repeating: 0, count: channels.count)
            toneAmplitude = pow(10, settings.roomToneCeilingDB / 20)
            channelState = Array(repeating: Channel(), count: channels.count)
        }

        mutating func add(_ kind: AnalysisKind, _ interval: Range<Int>, _ title: String, _ detail: String, channel: Int? = nil) {
            guard settings.checks.contains(kind) else { return }
            guard counts[kind, default: 0] < 500 else { omitted += 1; return }
            counts[kind, default: 0] += 1
            findings.append(.init(kind: kind, range: interval, title: title, detail: detail, channel: channel))
        }

        mutating func accept(_ value: Double, channel: Int, frame: Int) {
            channelState[channel].totals.accept(value, frame: frame)
            if value.isFinite { channelPowers[channel] += value * value }
            if value.isFinite && (value >= positiveFullScale || value <= -1) {
                if channelState[channel].fullScaleStart == nil { channelState[channel].fullScaleStart = frame }
            } else { finishOverload(channel, end: frame) }
            if value == 0 {
                if channelState[channel].zeroStart == nil {
                    channelState[channel].zeroStart = frame
                    channelState[channel].beforeZero = abs(channelState[channel].previous)
                }
            // Report a short exact-zero run only when it is surrounded by nonzero audio. Edge
            // silence is not evidence of a dropout.
            } else if let start = channelState[channel].zeroStart {
                let duration = Double(frame - start) / rate
                if start > range.lowerBound, duration >= settings.dropoutMinimumMS / 1000, duration <= 0.5, value.isFinite,
                   channelState[channel].beforeZero > 0.001, abs(value) > 0.001 {
                    add(.dropout, start..<frame, "Possible dropout", "Digital silence between nonzero samples on channel \(channels[channel] + 1).", channel: channels[channel])
                }
                channelState[channel].zeroStart = nil
            }
            channelState[channel].previous = value
        }

        mutating func finishOverload(_ index: Int, end: Int) {
            guard let start = channelState[index].fullScaleStart else { return }
            channelState[index].fullScaleStart = nil
            guard end - start >= settings.overloadMinimumFrames else { return }
            add(.overload, start..<end, "Full-scale samples", "\((end - start).formatted()) sample frames reaching or exceeding a full-scale sample limit on channel \(channels[index] + 1).", channel: channels[index])
        }

        mutating func finishWindow(_ window: LevelBucket, end: Int) {
            let start = end - window.frames, rms = window.rms
            let valid = window.valid == window.frames * channels.count && rms.isFinite
            if channels.count == 2 {
                let quiet = min(leftPower, rightPower), loud = max(leftPower, rightPower)
                let significant = valid && loud / Double(window.frames) > 0.00001 &&
                    (quiet == 0 || 10 * log10(loud / quiet) >= settings.imbalanceDecibels)
                let side: Int? = significant ? (leftPower > rightPower ? 0 : 1) : nil
                // Close the previous imbalance span when the louder side changes. A sustained
                // result represents the same channel across consecutive windows.
                if side != louderSide {
                    finishImbalance(end: start)
                    louderSide = side
                    imbalanceStart = side == nil ? nil : start
                }
                leftPower = 0; rightPower = 0
            }
            // Keep the existing summed RMS path bit-for-bit for the
            // standard analysis. Other channel policies use per-channel RMS.
            let quietLevel: Double
            if settings.pauses.channels == .combined {
                quietLevel = rms
            } else {
                let levels = channels.indices.compactMap { index -> Double? in
                    if settings.pauses.channels == .one && channels[index] != settings.pauses.channel - 1 { return nil }
                    return sqrt(channelPowers[index] / Double(window.frames))
                }
                quietLevel = pauses.magnitude(levels)
            }
            for index in channels.indices { channelPowers[index] = 0 }
            if let run = pauses.consume(valid ? quietLevel : .nan, range: start..<end) { addPause(run) }
            if valid, rms > 0.00001, rms <= toneAmplitude, window.peak <= min(1, toneAmplitude * sqrt(10)) {
                if toneStart == nil { toneStart = start }
                tonePeak = max(tonePeak, window.peak)
                // Collect half a second of eligible quiet audio for a room-tone candidate, keeping
                // the candidate with the lowest peak.
                if let beginning = toneStart, Double(end - beginning) >= rate * 0.5 {
                    if tonePeak < (bestTone?.peak ?? .infinity) { bestTone = (beginning..<end, tonePeak) }
                    toneStart = nil; tonePeak = 0
                }
            } else { toneStart = nil; tonePeak = 0 }
            if let previousRMS, valid, rms > 0.0001, previousRMS > 0.0001,
               max(rms, previousRMS) >= 0.01585, window.frames >= max(1, Int(rate * 0.09)) {
                let delta = 20 * log10(rms / previousRMS)
                if abs(delta) >= settings.transitionDecibels {
                    let change = abs(delta).formatted(.number.precision(.fractionLength(1)))
                    add(.levelChange, start..<end, delta > 0 ? "Level rises" : "Level falls",
                        "Window RMS changes by \(change) dB, from \(level(previousRMS)) to \(level(rms)).")
                }
            }
            let windowRange = start..<end
            trackFade(rms: valid ? rms : nil, window: windowRange)
            previousRMS = valid ? rms : nil
            previousWindow = valid ? windowRange : nil
        }

        mutating func trackFade(rms: Double?, window: Range<Int>) {
            guard let previousRMS, let previousWindow, let rms, rms > 0.00001, previousRMS > 0.00001,
                  window.count >= max(1, Int(rate * 0.09)) else { finishFade(); return }
            let delta = 20 * log10(rms / previousRMS)
            // Ignore negligible ripple on a stationary tone. A single level jump is reported separately.
            guard abs(delta) >= 0.08 else { finishFade(); return }
            let rising = delta > 0
            if fade?.rising != rising {
                finishFade()
                fade = FadeRun(rising: rising, start: previousWindow.lowerBound, initial: previousRMS,
                               end: window.upperBound, final: rms, steps: 1, largestStep: abs(delta))
            } else {
                fade?.end = window.upperBound
                fade?.final = rms
                fade?.steps += 1
                if let largest = fade?.largestStep, abs(delta) > largest { fade?.largestStep = abs(delta) }
            }
        }

        mutating func finishFade() {
            guard let candidate = fade else { return }
            fade = nil
            let change = abs(20 * log10(candidate.final / candidate.initial))
            // Require several changes in the same direction. A single jump that accounts for most
            // of the total is handled by the level-change detector.
            guard candidate.steps >= 4, change >= settings.transitionDecibels,
                  candidate.largestStep < change * 0.7 else { return }
            let title = candidate.rising ? "Possible fade in" : "Possible fade out"
            let interval = candidate.start..<candidate.end
            let detail = "Successive 100 ms windows change from \(level(candidate.initial)) to \(level(candidate.final)) RMS. The boundaries are estimates."
            add(.levelChange, interval, title, detail)
            if fadeNotes.count < 3 {
                let start = EditorTime.string(frame: interval.lowerBound, rate: rate)
                let end = EditorTime.string(frame: interval.upperBound, rate: rate)
                fadeNotes.append("\(title) from \(start) to \(end).")
            }
        }

        mutating func finishImbalance(end: Int) {
            if let start = imbalanceStart, let louderSide, Double(end - start) >= rate * 0.5 {
                let channel = channels[louderSide]
                add(.imbalance, start..<end, "Sustained channel imbalance",
                    "Channel \(channel + 1) is at least \(settings.imbalanceDecibels.formatted()) dB louder in successive RMS windows.",
                    channel: channel)
            }
            imbalanceStart = nil
            louderSide = nil
        }

        mutating func addPause(_ run: Range<Int>) {
            guard settings.checks.contains(.pause) else { return }
            detectedPauses += 1
            let duration = (Double(run.count) / rate).formatted(.number.precision(.fractionLength(2)))
            let rule = settings.pauses.channels == .one ? "Channel \(settings.pauses.channel)" : settings.pauses.channels.rawValue
            add(.pause, pauses.padded(run), "Quiet passage",
                "\(rule). Window RMS threshold \(settings.quietLevelDB.formatted()) dBFS. Detected duration \(duration) seconds.")
        }

        mutating func finish(frequencyNotes: [String]) -> RecordingQualityReport {
            finishFade()
            if let run = pauses.finish() { addPause(run) }
            finishImbalance(end: range.upperBound)
            for i in channels.indices { finishOverload(i, end: range.upperBound) }
            if let tone = bestTone {
                add(.roomTone, tone.range, "Possible room tone", "Contiguous low-level audio with a sample peak of \(level(tone.peak)). Audition before using it as a noise profile.")
            }
            var sections: [String] = []
            for (index, state) in channelState.enumerated() {
                let stats = state.totals
                if settings.checks.contains(.measurement), stats.valid > 0 {
                    let detail = "RMS \(level(stats.rms)), peak \(level(stats.peak)) at frame \(stats.peakFrame.formatted())."
                    sections.append("Channel \(channels[index] + 1), " + detail)
                    add(.measurement, stats.peakFrame..<(stats.peakFrame + 1), "Channel \(channels[index] + 1) peak", detail, channel: channels[index])
                }
                if stats.invalid > 0 { sections.append("Channel \(channels[index] + 1) contains \(stats.invalid.formatted()) nonfinite samples.") }
            }
            if settings.checks.contains(.imbalance), channels.count == 2 {
                let a = channelState[0].totals, b = channelState[1].totals
                if max(a.rms, b.rms) > 0 && a.valid > 0 && b.valid > 0 {
                    let louder = a.rms >= b.rms ? 0 : 1
                    let difference = min(a.rms, b.rms) == 0 ? Double.infinity : 20 * log10(max(a.rms, b.rms) / min(a.rms, b.rms))
                    if difference >= settings.imbalanceDecibels {
                        let detail = difference.isFinite ? "Channel \(channels[louder] + 1) is \(difference.formatted(.number.precision(.fractionLength(1)))) dB louder in RMS." : "Only channel \(channels[louder] + 1) contains nonzero samples."
                        add(.imbalance, range, "Channel imbalance", detail, channel: channels[louder])
                        sections.append(detail)
                    }
                    if a.rms > 0, b.rms > 0, a.invalid == 0, b.invalid == 0 {
                        let similarity = min(1, max(-1, crossProduct / Double(range.count) / a.rms / b.rms))
                        sections.append("Channel polarity similarity \(similarity.formatted(.number.precision(.fractionLength(2)))) on a scale from −1 to 1.")
                        if similarity < -0.65 {
                            add(.imbalance, range, "Opposing channels", "The channels may cancel when combined to mono.")
                        }
                    }
                }
            }
            if settings.checks.contains(.measurement), envelope.count >= 2, let first = envelope.first, let last = envelope.last {
                sections.append("The first plotted interval measures \(level(first.rms)) RMS and the last measures \(level(last.rms)) RMS.")
            }
            if settings.checks.contains(.levelChange) { sections += fadeNotes }
            sections += frequencyNotes
            if omitted > 0 { sections.append("\(omitted.formatted()) additional events exceed the limit of 500 per category.") }
            findings.sort { ($0.range.lowerBound, $0.range.upperBound, $0.title) < ($1.range.lowerBound, $1.range.upperBound, $1.title) }
            return RecordingQualityReport(summary: sections.joined(separator: " "), findings: findings, envelope: envelope,
                                          sampleRate: rate, detectedPauses: detectedPauses)
        }
    }
}
