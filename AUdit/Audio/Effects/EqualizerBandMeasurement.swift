import Foundation

/// Compares the same window of input and equalized audio, with the IIR history
/// the renderer would have at that point in the selection.
struct EqualizerBandMeasurement: Sendable {
    struct Band: Identifiable, Sendable {
        let lowerHz: Double
        let upperHz: Double
        let changeDB: Double?
        var id: Double { lowerHz }
    }

    let frames: Range<Int>
    let bands: [Band]

    @concurrent static func measure(_ clip: AudioClip, selection: Range<Int>, channel: Int,
                                    position: Double, effect: CatalogEffect, settings: [String: Double]) async throws -> Self {
        guard effect == .equalizer || effect == .parametric, !selection.isEmpty,
              selection.lowerBound >= 0, selection.upperBound <= clip.frameCount,
              (0...100).contains(position) else { throw AudioEditError.invalidParameter }
        var parameters = settings
        for parameter in effect.parameters + effect.additionalParameters(values: settings) {
            let value = parameters[parameter.id] ?? parameter.initial
            guard parameter.accepts(value) else { throw AudioEditError.invalidParameter }
            parameters[parameter.id] = value
        }
        let rate = clip.sampleRate
        let stages = try FilterEffects.equalizerStages(rate: rate, effect: effect, settings: parameters)
        let gain = parameters["master"] ?? 0
        var filter = FilterEffects.EqualizerChannel(stages: stages, master: pow(10, gain / 20))
        let source = try clip.sliced(selection).selectingChannels([channel])
        let size = 4096, count = min(source.frameCount, size)
        let first = Int((Double(source.frameCount - count) * (position / 100)).rounded(.down))
        let last = first + count
        let dry = source.sliced(first..<last)
        var samples: [Double] = []
        samples.reserveCapacity(count)
        // A gain-only adjustment has no filter history. A biquad cascade needs all earlier samples
        // in the selection to reconstruct the wet window.
        let historyStart = stages.isEmpty ? first : 0
        for start in stride(from: historyStart, to: last, by: 8192) {
            try Task.checkCancellation()
            let block = source.interleaved(start..<min(last, start + 8192))
            for (offset, value) in block.enumerated() {
                let processed = filter.process(value)
                if start + offset >= first { samples.append(processed) }
            }
        }
        let wet = try AudioClip(stored: samples.withUnsafeBytes { Data($0) }, frames: count, rate: rate, channels: 1)
        async let original = SpectralProcessor.analyze(dry, channel: 0, size: size, percent: 0)
        async let processed = SpectralProcessor.analyze(wet, channel: 0, size: size, percent: 0)
        let (a, b) = try await (original, processed)
        let nyquist = rate / 2
        let limits = [0, 80, 250, 500, 2000, 4000, 8000].map(Double.init).filter { $0 < nyquist } + [nyquist]
        let bands = zip(limits, limits.dropFirst()).map { low, high in
            var dryPower = 0.0, wetPower = 0.0, peak = -Double.infinity
            for i in a.levels.indices {
                let hz = Double(i) * a.binWidth
                guard hz >= low, hz < high || (high == nyquist && i == a.levels.count - 1) else { continue }
                let weight = i == 0 || i == a.levels.count - 1 ? 1.0 : 0.5
                dryPower += weight * pow(10, a.levels[i] / 10)
                wetPower += weight * pow(10, b.levels[i] / 10)
                peak = max(peak, a.levels[i], b.levels[i])
            }
            return Band(lowerHz: low, upperHz: high, changeDB: peak >= -90 ? 10 * log10(wetPower / dryPower) : nil)
        }
        return Self(frames: (selection.lowerBound + first)..<(selection.lowerBound + last), bands: bands)
    }
}
