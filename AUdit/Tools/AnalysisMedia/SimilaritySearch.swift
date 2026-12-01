import Accelerate
import CoreML
import Foundation
import NaturalLanguage

enum SoundFeatureProcessor: String, CaseIterable, Sendable {
    case automatic = "Automatic", neural = "CPU and Neural Engine", graphics = "CPU and GPU", cpu = "CPU only"
    var units: MLComputeUnits {
        switch self {
        case .automatic: .all
        case .neural: .cpuAndNeuralEngine
        case .graphics: .cpuAndGPU
        case .cpu: .cpuOnly
        }
    }
}

extension MediaAnalysis {
    @concurrent static func similar(_ clip: AudioClip, example: Range<Int>, limit: Int = 24, minimumSimilarity: Double = 0.65, processor: SoundFeatureProcessor = .automatic) async throws -> [AnalysisFinding] {
        guard example.lowerBound >= 0, example.upperBound <= clip.frameCount, limit > 0, (0...1).contains(minimumSimilarity) else { throw AudioEditError.invalidRange }
        let seconds = Double(example.count) / clip.sampleRate
        guard seconds >= 0.5 else { throw ToolFailure.problem("Select at least half a second of example audio.") }
        let rate = 16_000.0
        let audio = try clip.converted(toSampleRate: rate, channels: 1)
        guard let exampleRange = frames(from: Double(example.lowerBound) / clip.sampleRate,
                                        to: Double(example.upperBound) / clip.sampleRate, in: audio),
              exampleRange.count >= 8_000 else { throw ToolFailure.problem("Select at least half a second of example audio.") }
        let width = min(48_000, exampleRange.count)
        let configuration = MLModelConfiguration()
        configuration.computeUnits = processor.units
        let model = try BuiltInSoundFeatures(configuration: configuration)
        let input = try MLMultiArray(shape: [NSNumber(value: width)], dataType: .float32)
        let provider = BuiltInSoundFeaturesInput(audio: input)

        // The model description selects Apple's system Audio Feature Print v1. Supplying one complete
        // window per prediction also preserves the final short-file result and its exact source bounds.
        func features(_ range: Range<Int>) throws -> [Float] {
            try Task.checkCancellation()
            let signal = audio.interleaved(range)
            input.withUnsafeMutableBufferPointer(ofType: Float.self) { output, _ in
                for i in signal.indices { output[i] = Float(signal[i]) }
            }
            let vector = try model.prediction(input: provider).features
            // The similarity calculation assumes a matching feature space. Reject a tensor that
            // does not match the bundled model's expected output.
            guard vector.dataType == .float32, vector.count == 512 else { throw AudioEditError.invalidFormat }
            return vector.withUnsafeBufferPointer(ofType: Float.self) { Array($0) }
        }

        func windows(in interval: Range<Int>, _ visit: (Range<Int>) throws -> Void) rethrows {
            var start = interval.lowerBound
            let last = interval.upperBound - width
            while start <= last {
                try visit(start..<(start + width))
                if start == last { break }
                start = min(start + width / 2, last)
            }
        }

        var profile = [Float](repeating: 0, count: 512)
        try windows(in: exampleRange) { range in
            let vector = try features(range)
            vDSP.add(profile, vector, result: &profile)
        }
        let norm = sqrt(vDSP.sumOfSquares(profile))
        guard norm.isFinite, norm > 0 else { throw ToolFailure.problem("The selection has no usable sound features.") }
        var top: [(range: Range<Int>, score: Float)] = []
        try windows(in: 0..<audio.frameCount) { time in
            try Task.checkCancellation()
            guard let range = frames(from: Double(time.lowerBound) / rate, to: Double(time.upperBound) / rate, in: clip),
                  !range.overlaps(example) else { return }
            let candidate = try features(time)
            let denominator = norm * sqrt(vDSP.sumOfSquares(candidate))
            guard denominator > 0 else { return }
            let score = vDSP.dot(candidate, profile) / denominator
            guard score.isFinite, score >= Float(minimumSimilarity) else { return }
            // Suppress overlapping hits so one sound cannot consume all available result slots.
            if top.contains(where: { $0.range.overlaps(range) && $0.score >= score }) { return }
            top.removeAll { $0.range.overlaps(range) }
            if top.count == limit, let last = top.last, score <= last.score { return }
            let insert = top.firstIndex { $0.score < score } ?? top.count
            top.insert((range, score), at: insert)
            if top.count > limit { top.removeLast() }
        }
        return top.enumerated().map { rank, item in
            .init(kind: .similar, range: item.range, title: "Similar sound \(rank + 1)",
                  detail: "Feature similarity " + Double(min(1, item.score)).formatted(.percent.precision(.fractionLength(0))))
        }
    }

    @concurrent static func topics(_ query: String, transcript: [AnalysisFinding], language: String, limit: Int = 24, minimumSimilarity: Double = 0.45) async throws -> [AnalysisFinding] {
        let phrase = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !phrase.isEmpty, limit > 0, (0...1).contains(minimumSimilarity) else { throw ToolFailure.problem("Enter a word, phrase or topic to search for.") }
        let code = Locale(identifier: language).language.languageCode?.identifier ?? language
        let embedding = NLEmbedding.sentenceEmbedding(for: .init(rawValue: code))
        let queryVector = embedding?.vector(for: phrase)
        let queryNorm = queryVector.map { sqrt(vDSP.sumOfSquares($0)) } ?? 0
        let rows = transcript.filter { $0.kind == .transcript }
        var hits: [(row: AnalysisFinding, score: Double)] = []
        for row in rows {
            try Task.checkCancellation()
            let exact = row.title.range(of: phrase, options: [.caseInsensitive, .diacriticInsensitive]) != nil
            var score = exact ? 1.0 : 0.0
            if !exact, let queryVector, let candidate = embedding?.vector(for: row.title), queryNorm > 0, candidate.count == queryVector.count {
                let denominator = queryNorm * sqrt(vDSP.sumOfSquares(candidate))
                if denominator > 0 { score = vDSP.dot(queryVector, candidate) / denominator }
            }
            guard (exact || queryVector != nil), score.isFinite, score > 0, score >= minimumSimilarity else { continue }
            let result = AnalysisFinding(kind: .topic, range: row.range, title: row.title,
                                         detail: [row.trackID == nil ? "" : row.detail, exact ? "Contains the search text" : "Topic similarity " + min(1, score).formatted(.percent.precision(.fractionLength(0)))].filter { !$0.isEmpty }.joined(separator: " · "), trackID: row.trackID)
            let index = hits.firstIndex { $0.score < score } ?? hits.count
            if index < limit {
                hits.insert((result, score), at: index)
                if hits.count > limit { hits.removeLast() }
            }
        }
        return hits.map(\.row)
    }
}
