import Foundation

/// A peak is measured on one channel, in dBFS relative to a full-scale
/// sinusoid. Reject broad peaks, DC and silence rather than selecting noise
/// just because it has a largest bin.
struct TonalPeak: Sendable {
    let frequency: Double
    let level: Double
    let band: ClosedRange<Double>

    @concurrent static func strongest(in source: AudioClip, channel: Int, at frame: Int) async throws -> Self {
        guard (0...source.frameCount).contains(frame), source.frameCount >= 32 else {
            throw AudioEditError.invalidRange
        }
        let size = SpectralRepair.size(for: source.sampleRate)
        let count = min(size, source.frameCount)
        let start = min(max(0, frame - count / 2), source.frameCount - count)
        let result = try await SpectralProcessor.analyze(source.sliced(start..<(start + count)),
                                                        channel: channel, size: size, percent: 0)
        let resolution = source.sampleRate / Double(count)
        let radius = max(3, Int(ceil(3 * resolution / result.binWidth)))
        let lower = max(radius, Int(ceil(15 / result.binWidth)))
        let upper = result.levels.count - radius
        var peak: Int?
        if lower < upper {
            let levels = result.levels
            for i in lower..<upper where levels[i] > -110 && levels[i] >= levels[i - 1] && levels[i] > levels[i + 1] {
                guard levels[i] - max(levels[i - radius], levels[i + radius]) > 14 else { continue }
                if levels[i] > (peak.map { levels[$0] } ?? -.infinity) { peak = i }
            }
        }
        guard let i = peak else { throw TimelineFailure.invalid("No distinct narrow tone was found at the playhead.") }
        let offset = Self.offset(result.levels[i - 1], result.levels[i], result.levels[i + 1])
        let frequency = (Double(i) + offset) * result.binWidth
        let db = result.levels[i] - 0.25 * (result.levels[i - 1] - result.levels[i + 1]) * offset
        return Self(frequency: frequency, level: db, band: (frequency - resolution * 2)...(frequency + resolution * 2))
    }

    /// Interpolate a peak between neighbouring log magnitudes.
    static func offset(_ left: Double, _ centre: Double, _ right: Double) -> Double {
        let curvature = left - 2 * centre + right
        return curvature < -1e-12 ? min(0.5, max(-0.5, 0.5 * (left - right) / curvature)) : 0
    }
}

struct SpectralRepair: Equatable, Sendable {
    var reconstruct = false
    var follow = false
    var harmonics = Set([1])

    static func size(for rate: Double) -> Int {
        1 << min(14, max(10, Int(ceil(log2(max(1, rate / 2))))))
    }

    func valid(_ selection: SpectralSelection, in source: AudioClip) -> Bool {
        let band = selection.frequencies
        let centre = (band.upperBound + band.lowerBound) / 2
        let half = (band.upperBound - band.lowerBound) / 2
        guard !harmonics.isEmpty, harmonics.allSatisfy({
            (1...32).contains($0) && ($0 == 1 || centre * Double($0) + half <= source.sampleRate / 2)
        }) else { return false }
        if reconstruct {
            let context = Self.size(for: source.sampleRate)
            return selection.frames.lowerBound >= context || source.frameCount - selection.frames.upperBound >= context
        }
        return true
    }
}

extension SpectralRepair {
    private struct Neighbour {
        let start: Int
        let real: [Double]
        let imaginary: [Double]

        /// Rotate the complex component by the source-to-destination hop. A
        /// stationary bin-centred sinusoid remains phase continuous.
        func projected(_ bin: Int, at frame: Int) -> (Double, Double) {
            let n = real.count
            let angle = 2 * Double.pi * Double(((frame - start) % n) * bin) / Double(n)
            let c = cos(angle), s = sin(angle)
            return (real[bin] * c - imaginary[bin] * s, imaginary[bin] * c + real[bin] * s)
        }
    }

    func render(_ input: AudioClip, source: AudioClip, first: Int, request: SpectralAttenuation,
                processor: SpectralProcessor) throws -> AudioClip {
        let size = Self.size(for: source.sampleRate)
        let nyquist = size / 2
        let width = source.sampleRate / Double(size)
        let frames = request.selection.frames
        let band = request.selection.frequencies
        let seed = (band.lowerBound + band.upperBound) / (2 * width)
        let radius = (band.upperBound - band.lowerBound) / (2 * width)
        let orders = harmonics.sorted()
        let depth = 1 - pow(10, -request.decibels / 20)
        func reference(_ at: Int) throws -> Neighbour? {
            guard reconstruct, at >= 0, at <= source.frameCount - size else { return nil }
            let spectrum = try processor.components(source, channel: request.channel, start: at)
            return Neighbour(start: at, real: spectrum.real, imaginary: spectrum.imaginary)
        }
        let before = try reference(frames.lowerBound - size)
        let after = try reference(frames.upperBound)
        // Start tracking at the selection, even for a preview in the middle.
        // Replaying only a few seconds must use exactly the same path as Apply.
        var previous = seed
        var weights = [Double](repeating: 0, count: nyquist + 1)
        return try processor.repairFrames(input) { centre, real, imaginary in
            let frame = first + centre
            if follow, frames.contains(frame) {
                let search = min(8.0, max(2.0, radius))
                let lo = max(1, Int((previous - search).rounded(.up)))
                let hi = min(nyquist - 1, Int((previous + search).rounded(.down)))
                func level(_ i: Int) -> Double { log(max(1e-12, hypot(real[i], imaginary[i]))) }
                if lo <= hi, let i = (lo...hi).max(by: { level($0) < level($1) }),
                   level(i) > -8, level(i) >= level(i - 1), level(i) > level(i + 1) {
                    previous = Double(i) + TonalPeak.offset(level(i - 1), level(i), level(i + 1))
                }
            }
            let fraction = min(1, max(0, Double(frame - frames.lowerBound) / Double(frames.count)))
            let mix = before == nil ? 1 : after == nil ? 0 : 0.5 - 0.5 * cos(.pi * fraction)
            // Blend overlapping harmonic skirts by their maximum. A bin
            // shared by two bands must never receive the cut twice.
            var firstBin = nyquist, lastBin = 0
            for order in orders {
                let middle = previous * Double(order)
                let lo = max(0, Int(floor(middle - radius - 2)))
                let hi = min(nyquist, Int(ceil(middle + radius + 2)))
                guard lo <= hi else { continue }
                firstBin = min(firstBin, lo)
                lastBin = max(lastBin, hi)
                for bin in lo...hi {
                    let skirt = min(1, max(0, (abs(Double(bin) - middle) - radius) / 2))
                    weights[bin] = max(weights[bin], depth * (0.5 + 0.5 * cos(.pi * skirt)))
                }
            }
            guard firstBin <= lastBin else { return }
            for bin in firstBin...lastBin where weights[bin] > 0 {
                let weight = weights[bin]
                weights[bin] = 0
                let start = frame - size / 2
                let a = before?.projected(bin, at: start) ?? (0, 0)
                let b = after?.projected(bin, at: start) ?? (0, 0)
                real[bin] += weight * ((1 - mix) * a.0 + mix * b.0 - real[bin])
                imaginary[bin] += weight * ((1 - mix) * a.1 + mix * b.1 - imaginary[bin])
                if bin > 0 && bin < nyquist {
                    real[size - bin] = real[bin]
                    imaginary[size - bin] = -imaginary[bin]
                } else { imaginary[bin] = 0 }
            }
        }
    }
}
