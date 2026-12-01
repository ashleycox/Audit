import AVFoundation
import CoreMedia
import Foundation
import MusicUnderstanding

enum MediaAnalysis {
    /// Some system analysers need a local asset. Snapshot the edited samples, including unsaved audio.
    static func withAsset<Result>(_ clip: AudioClip, perform: (URL) async throws -> Result) async throws -> Result {
        guard clip.frameCount > 0 else { throw AudioEditError.invalidRange }
        let url = WorkingFolders.scratch().appending(path: UUID().uuidString).appendingPathExtension("caf")
        defer { try? FileManager.default.removeItem(at: url) }
        try TimelinePCM.write(clip, to: url)
        try Task.checkCancellation()
        return try await perform(url)
    }

    static func frames(from start: Double, to end: Double, in clip: AudioClip) -> Range<Int>? {
        guard start.isFinite, end.isFinite, end > start, end > 0, start < Double(clip.frameCount) / clip.sampleRate else { return nil }
        // System analysis APIs report time in seconds. Clamp the converted frame endpoints to the
        // available clip before returning a finding.
        func bounded(_ seconds: Double) -> Int {
            let value = (max(0, seconds) * clip.sampleRate).rounded()
            return min(clip.frameCount, Int(exactly: value) ?? clip.frameCount)
        }
        let lower = bounded(start), upper = bounded(end)
        return lower < upper ? lower..<upper : nil
    }

    @concurrent static func music(_ clip: AudioClip) async throws -> [AnalysisFinding] {
        guard #available(macOS 27, *) else { throw ToolFailure.problem("Music analysis requires macOS 27 or later.") }
        return try await withAsset(clip) { url in
            let asset = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
            let session = try await MusicUnderstandingSession(asset: asset)
            let analysis = try await withTaskCancellationHandler {
                try Task.checkCancellation()
                return try await session.analyze()
            } onCancel: { Task { await session.cancel() } }
            try Task.checkCancellation()
            return try musicFindings(analysis, clip: clip)
        }
    }

    @available(macOS 27, *)
    private static func musicFindings(_ result: MusicUnderstandingSession.SessionResult, clip: AudioClip) throws -> [AnalysisFinding] {
        var findings: [AnalysisFinding] = []
        let duration = Double(clip.frameCount) / clip.sampleRate
        func append(_ kind: AnalysisKind, _ start: Double, _ end: Double, _ title: String, _ detail: String = "", isCompleteBar: Bool? = nil) {
            if let range = frames(from: start, to: end, in: clip) {
                findings.append(.init(kind: kind, range: range, title: title, detail: detail, isCompleteBar: isCompleteBar))
            }
        }
        func timed(_ points: [CMTime], _ kind: AnalysisKind, detail: String = "") throws {
            for (index, point) in points.enumerated() {
                try Task.checkCancellation()
                let next = index + 1 < points.count ? points[index + 1].seconds : duration
                append(kind, point.seconds, next, "\(kind.label) \(index + 1)", detail)
            }
        }
        func ranged(_ ranges: [CMTimeRange], _ kind: AnalysisKind) throws {
            for (index, interval) in ranges.enumerated() {
                try Task.checkCancellation()
                append(kind, interval.start.seconds, interval.end.seconds, "\(kind.label) \(index + 1)")
            }
        }
        if let rhythm = result.rhythm {
            let tempo = rhythm.beatsPerMinute.map { $0.formatted(.number.precision(.fractionLength(0...1))) + " BPM" } ?? ""
            try timed(rhythm.beats, .beat, detail: tempo)
            let bars = rhythm.bars.map(\.seconds)
            let beats = rhythm.beats.map(\.seconds)
            for (index, start) in bars.enumerated() {
                try Task.checkCancellation()
                let end: Double?
                if index + 1 < bars.count { end = bars[index + 1] }
                else { end = terminalBarEnd(bars: bars, beats: beats, duration: duration, sampleRate: clip.sampleRate) }
                let label = "Bar \(index + 1)" + (end == nil ? " (end unconfirmed)" : "")
                append(.bar, start, end ?? duration, label, tempo, isCompleteBar: end != nil)
            }
        }
        if let structure = result.structure {
            try ranged(structure.sections, .section)
            try ranged(structure.segments, .segment)
            try ranged(structure.phrases, .phrase)
        }
        for entry in result.key?.ranges ?? [] {
            let tonic = entry.value.tonic.rawValue.replacingOccurrences(of: "Sharp", with: " sharp").replacingOccurrences(of: "Flat", with: " flat")
            append(.key, entry.range.start.seconds, entry.range.end.seconds, tonic.prefix(1).uppercased() + tonic.dropFirst() + " " + entry.value.mode.rawValue)
        }
        for entry in result.pace?.ranges ?? [] {
            append(.pace, entry.range.start.seconds, entry.range.end.seconds,
                   "Musical pace " + entry.value.formatted(.number.precision(.fractionLength(0...2))))
        }
        for (instrument, ranges) in result.instrumentActivity?.ranges ?? [:] {
            for interval in ranges {
                try Task.checkCancellation()
                append(.instrument, interval.start.seconds, interval.end.seconds, instrument.rawValue.capitalized)
            }
        }
        if let loudness = result.loudness {
            func reading(_ value: Float) -> String { value.formatted(.number.precision(.fractionLength(1))) }
            if loudness.integrated.value.isFinite {
                append(.loudness, 0, duration, "Integrated loudness " + reading(loudness.integrated.value) + " LUFS")
            }
            let peak = loudness.peak
            if peak.value.isFinite {
                append(.loudness, peak.time.seconds, peak.time.seconds + 1 / clip.sampleRate,
                       "Peak " + reading(peak.value) + " dB")
            }
        }
        return findings.sorted { ($0.range.lowerBound, $0.kind.rawValue, $0.title) < ($1.range.lowerBound, $1.kind.rawValue, $1.title) }
    }

    /// At EOF there may be no next downbeat. The preceding bar supplies the meter, and the final beats supply the tempo.
    static func terminalBarEnd(bars: [Double], beats: [Double], duration: Double, sampleRate: Double) -> Double? {
        guard bars.count >= 2, let start = bars.last, start < duration else { return nil }
        let previous = bars[bars.count - 2]
        let priorBeats = beats.filter { $0 >= previous && $0 < start }
        guard let priorLast = priorBeats.last else { return nil }
        let lastBeats = beats.lazy.filter { $0 >= start }.prefix(priorBeats.count)
        guard lastBeats.count == priorBeats.count, let finalBeat = lastBeats.last else { return nil }
        let beatLength = lastBeats.dropLast().last.map { finalBeat - $0 } ?? (start - priorLast)
        let end = finalBeat + beatLength
        guard beatLength > 0, end <= duration + 0.5 / sampleRate else { return nil }
        return min(duration, end)
    }
}
