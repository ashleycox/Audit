import AudioToolbox
import Foundation

/// Ranges refer to a captured, unmodified source. Sequence order, inserted
/// silence, gain and transfer-speed compensation live only in this draft.
struct AlbumSequence: Sendable {
    struct Track: Identifiable, Sendable {
        var id = UUID()
        var title: String
        var range: Range<Int>
        var gap = 0
        var gain = 0.0
        var filename = ""
        var isrc = ""
    }

    struct Side: Sendable {
        var audio: AudioClip
        var titles: [TimelineNamedRange]
        var codes: [String] = []
    }

    let source: AudioClip
    var tracks: [Track]
    var speedRatio = 1.0
    var measurement: String?

    init(source: AudioClip, tracks: [Track]) {
        self.source = source
        self.tracks = tracks
    }

    init(source: AudioClip, ranges: [TimelineNamedRange]) {
        self.source = source
        if !ranges.isEmpty {
            tracks = ranges.sorted { $0.frames.lowerBound < $1.frames.lowerBound }.map { .init(title: $0.name, range: $0.frames) }
        } else {
            let ranges = SoundFileTools.sections(frames: source.frameCount, cues: source.cueFrames)
            tracks = ranges.enumerated().map { i, range in
                let name = source.cuePoints.first { $0.frame == range.lowerBound }?.name ?? ""
                return .init(title: name.isEmpty ? "Track \(i + 1)" : name, range: range)
            }
        }
    }

    func validate() throws {
        guard !tracks.isEmpty, (0.5...2).contains(speedRatio) else { throw AudioEditError.invalidParameter }
        var count = 0
        for (i, track) in tracks.enumerated() {
            let title = track.title.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty, title.rangeOfCharacter(from: .controlCharacters) == nil,
                  !track.range.isEmpty, track.range.lowerBound >= 0, track.range.upperBound <= source.frameCount,
                  track.gap >= 0, Double(track.gap) <= source.sampleRate * 600, (-96...24).contains(track.gain),
                  count <= Int.max - track.range.count - track.gap else {
                throw ToolFailure.problem("Check the title, source frames, gain and gap for track \(i + 1).")
            }
            count += track.range.count + track.gap
        }
    }

    /// Split at the midpoint of sustained quiet between programme passages.
    /// Every source frame remains in exactly one track, including run-in,
    /// trailing ambience and the two halves of each inter-track gap.
    @concurrent func detect(threshold: Double, seconds: Double) async throws -> [Track] {
        guard (-100 ... -6).contains(threshold), (0.1...60).contains(seconds) else { throw AudioEditError.invalidParameter }
        let floor = pow(10, threshold / 20)
        let minimum = Int(ceil(source.sampleRate * seconds))
        var lastSound: Int?, boundaries = [0]
        for start in stride(from: 0, to: source.frameCount, by: 32768) {
            try Task.checkCancellation()
            let end = min(source.frameCount, start + 32768)
            let block = source.interleaved(start..<end)
            let channels = source.channelCount
            for frame in start..<end {
                let base = (frame - start) * channels
                var audible = false
                for channel in 0..<channels where abs(block[base + channel]) > floor { audible = true; break }
                guard audible else { continue }
                if let lastSound, frame - lastSound - 1 >= minimum {
                    boundaries.append(lastSound + 1 + (frame - lastSound - 1) / 2)
                }
                lastSound = frame
            }
        }
        guard lastSound != nil else { throw ToolFailure.problem("No signal above the threshold. Lower the threshold and try again.") }
        boundaries.append(source.frameCount)
        return boundaries.indices.dropLast().map { i in
            Track(title: "Track \(i + 1)", range: boundaries[i]..<boundaries[i + 1])
        }
    }

    @concurrent func measure(_ interval: Range<Int>, reference: Double, channel: Int) async throws -> (Double, String) {
        guard !interval.isEmpty, interval.lowerBound >= 0, interval.upperBound <= source.frameCount,
              (0..<source.channelCount).contains(channel), Double(interval.count) <= source.sampleRate * 120 else {
            throw ToolFailure.problem("Mark 1 to 120 seconds of the test tone in the editor.")
        }
        let report = try SpeedMeasurement.analyze(samples: source.samples(channel: channel, in: interval),
                                                  sampleRate: source.sampleRate, referenceFrequency: reference, weighting: .standard)
        func value(_ x: Double) -> String { x.formatted(.number.precision(.fractionLength(4))) }
        return (report.frequency / reference,
                "Reference \(value(reference)) Hz. Measured \(value(report.frequency)) Hz. Speed error \(value(report.speedErrorPercent))%. " +
                "Wow \(value(report.wowRMSPercent))% RMS. Flutter \(value(report.flutterRMSPercent))% RMS. " +
                "Weighted \(value(report.weightedRMSPercent))% RMS. Clipped samples \(report.clippedSampleCount).")
    }

    /// Correct steady speed once, before slicing. Resampling each item
    /// separately could put an extra frame or a filter transient at a join.
    @concurrent func assemble() async throws -> Side {
        try validate()
        let rate = source.sampleRate
        let prepared = speedRatio == 1 ? source : try source.reinterpretingSampleRate(rate / speedRatio)
            .converted(toSampleRate: rate, channels: source.channelCount)
        func frame(_ x: Int) -> Int {
            if x == source.frameCount { return prepared.frameCount }
            return min(Int(exactly: (Double(x) * speedRatio).rounded()) ?? prepared.frameCount, prepared.frameCount)
        }
        var slices = [AudioClip](), names = [TimelineNamedRange](), cursor = 0
        for track in tracks {
            try Task.checkCancellation()
            let interval = frame(track.range.lowerBound)..<frame(track.range.upperBound)
            guard !interval.isEmpty, cursor <= Int.max - interval.count - track.gap,
                  let name = TimelineNamedRange(name: track.title, frames: cursor..<(cursor + interval.count)) else {
                throw AudioEditError.invalidRange
            }
            var clip = prepared.sliced(interval)
            if track.gain != 0 { clip = try AudioEffects.gain(clip, decibels: track.gain) }
            slices.append(clip)
            names.append(name)
            cursor += interval.count
            if track.gap > 0 {
                slices.append(try AudioClip.silence(frames: track.gap, sampleRate: rate, channels: source.channelCount))
                cursor += track.gap
            }
        }
        var master = try AudioClip.joining(slices, sampleRate: rate, channels: source.channelCount)
        // The reordered master starts a new timeline. Preserve technical
        // speaker roles but leave origin timing and source tags on the archive.
        master.sourceFormat = .init(fileExtension: "wav", formatID: kAudioFormatLinearPCM, bits: 64,
                                    floatingPoint: true, metadata: [:], channelLayout: source.sourceFormat?.channelLayout)
        master.cuePoints = names.map { .init(frame: $0.frames.lowerBound, name: $0.name) }
        master.namedRanges = names
        return Side(audio: master, titles: names, codes: tracks.map(\.normalizedISRC))
    }
}

extension AlbumSequence.Side {
    /// Include the actual intervening gap once, even when the passages
    /// on both sides are shorter than the listening context.
    @concurrent func transitions(seconds: Double) async throws -> AudioClip {
        guard titles.count > 1, (0.1...30).contains(seconds) else { throw AudioEditError.invalidRange }
        let context = Int((seconds * audio.sampleRate).rounded())
        let spans = try zip(titles, titles.dropFirst()).map { left, right in
            try Task.checkCancellation()
            let a = max(left.frames.lowerBound, left.frames.upperBound - context)
            let b = min(right.frames.upperBound, right.frames.lowerBound + context)
            return audio.sliced(a..<b)
        }
        return try AudioClip.joining(spans, sampleRate: audio.sampleRate, channels: audio.channelCount)
    }

    @concurrent func referencePair(_ url: URL, index: Int, start: Int) async throws -> [AudioClip] {
        guard titles.indices.contains(index), start >= 0 else { throw AudioEditError.invalidRange }
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        let reference = try AudioFiles.read(url).converted(toSampleRate: audio.sampleRate, channels: audio.channelCount)
        let span = titles[index].frames
        let length = min(span.count, reference.frameCount - start)
        guard length > 0 else { throw ToolFailure.problem("Choose a reference start within the reference sound.") }
        let left = audio.sliced(span.lowerBound..<(span.lowerBound + length))
        let right = reference.sliced(start..<(start + length))
        // One common target keeps the louder of the pair below full scale.
        // Nothing in this listening pass changes the export gain.
        let readings = try [left, right].map { try LevelAnalysis.measure($0, loudness: Double(length) >= audio.sampleRate * 0.4) }
        guard let a = readings[0].level, let b = readings[1].level, readings.allSatisfy({ $0.peak > 0 }) else {
            throw ToolFailure.problem("Choose audible material on both sides of the comparison.")
        }
        let target = min(a, b, a - 20 * log10(readings[0].peak) - 1, b - 20 * log10(readings[1].peak) - 1)
        return [try AudioEffects.gain(left, decibels: target - a), try AudioEffects.gain(right, decibels: target - b)]
    }
}
