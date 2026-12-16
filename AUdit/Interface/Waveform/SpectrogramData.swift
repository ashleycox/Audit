import Accelerate
import CoreGraphics
import Foundation

struct SpectrogramFrequencyAxis: Sendable {
    let minimum: Double
    let maximum: Double

    let logarithmic: Bool
    let adjusted: Bool

    init(rate: Double, options: SpectrogramOptions = .init()) {
        let nyquist = rate / 2
        logarithmic = options.logarithmic
        maximum = options.high == 0 ? nyquist : min(nyquist, options.high)
        let lower = logarithmic && options.low == 0 ? min(1, maximum / 4) : options.low
        minimum = lower < maximum ? lower : logarithmic ? min(20, maximum / 4) : 0
        adjusted = options.high > nyquist || minimum != options.low
    }

    func contains(_ frequency: Double) -> Bool {
        (minimum...maximum).contains(frequency)
    }

    func frequency(at fraction: Double) -> Double {
        let position = min(1, max(0, fraction))
        guard logarithmic else { return maximum - position * (maximum - minimum) }
        guard minimum > 0 else { return maximum }
        return maximum * pow(minimum / maximum, position)
    }

    func fraction(at frequency: Double) -> Double {
        guard maximum > minimum else { return 0 }
        guard logarithmic else { return min(1, max(0, (maximum - frequency) / (maximum - minimum))) }
        guard minimum > 0 else { return 0 }
        return log(max(minimum, min(maximum, frequency)) / maximum) / log(minimum / maximum)
    }
}

struct SpectrogramProbe: Equatable, Sendable {
    let frame: Int
    let frequency: Double
}

struct SpectrogramMeasurement: Sendable {
    let frequency: Double
    let level: Double

    @concurrent static func measure(_ probe: SpectrogramProbe, in clip: AudioClip, channel: Int, options: SpectrogramOptions = .init()) async throws -> Self {
        try Task.checkCancellation()
        guard probe.frequency.isFinite, (0...(clip.sampleRate / 2)).contains(probe.frequency) else {
            throw AudioEditError.invalidParameter
        }
        let spectrum = try SpectrogramTransform(rate: clip.sampleRate, options: options)
        try spectrum.read(clip, channel: channel, center: probe.frame)
        try Task.checkCancellation()
        let bin = spectrum.bin(at: probe.frequency)
        return Self(frequency: Double(bin) * spectrum.binWidth, level: SpectrogramTransform.level(spectrum.magnitude(at: bin)))
    }
}

actor SpectrogramCache {
    struct Request: Equatable, Sendable {
        let clip: UUID
        let frames: Range<Int>
        let channel: Int
        let columns: Int
        let options: SpectrogramOptions

        init(clip: AudioClip, frames: Range<Int>, channel: Int, width: CGFloat, options: SpectrogramOptions = .init()) {
            self.options = options
            self.clip = clip.sampleIdentity
            self.frames = frames.clamped(to: 0..<clip.frameCount)
            self.channel = channel
            let displayColumns = width.isFinite ? Int(min(640, max(1, width)).rounded(.up)) : 1
            columns = min(displayColumns, self.frames.count)
        }
    }

    static let shared = SpectrogramCache()
    private let rows = 112
    private var completed: [(Request, CGImage)] = []

    func image(for request: Request, in clip: AudioClip) async throws -> CGImage {
        try Task.checkCancellation()
        // The image cache key includes the sample identity. Reject a mismatched clip rather
        // than associating the wrong source with a reusable image.
        guard request.clip == clip.sampleIdentity, request.columns > 0 else { throw AudioEditError.invalidRange }
        let options = request.options
        if let ready = completed.first(where: { $0.0 == request }) { return ready.1 }

        let spectrum = try SpectrogramTransform(rate: clip.sampleRate, options: options)
        let axis = SpectrogramFrequencyAxis(rate: clip.sampleRate, options: options)
        var bands = [ClosedRange<Int>]()
        bands.reserveCapacity(rows)
        for row in 0..<rows {
            let first = spectrum.bin(at: axis.frequency(at: Double(row + 1) / Double(rows)))
            let last = spectrum.bin(at: axis.frequency(at: Double(row) / Double(rows)))
            bands.append(first...last)
        }
        var pixels = Data(count: request.columns * rows * 4)
        var column = [Double](repeating: 0, count: rows)
        var lastColumn = column
        var lastCenter: Int?
        for x in 0..<request.columns {
            try Task.checkCancellation()
            let left = request.frames.lowerBound + Int(Double(request.frames.count) * Double(x) / Double(request.columns))
            let right = request.frames.lowerBound + Int(Double(request.frames.count) * Double(x + 1) / Double(request.columns))
            let count = max(1, right - left)
            // At wide zooms, sample each column at intervals across its time span. At edit zoom,
            // overlapping windows follow the samples through the full visible range.
            let hop = options.hop(rate: clip.sampleRate)
            let windows = min(3, 1 + (count - 1) / hop)
            column.withUnsafeMutableBufferPointer { $0.baseAddress?.update(repeating: 0, count: rows) }
            for window in 0..<windows {
                let target = left + Int(Double(count) * (Double(window) + 0.5) / Double(windows))
                // In Automatic, preserve the established centred rendering.
                // With a fixed overlap, anchor the grid to sample zero so
                // panning cannot shift the windows. At wide zoom, sample
                // up to three evenly spaced windows in each column.
                let nearest = min((clip.frameCount - 1) / hop, Int((Double(target) / Double(hop)).rounded()))
                let center = options.overlap < 0 ? target : nearest * hop
                if lastCenter != center {
                    try spectrum.read(clip, channel: request.channel, center: center)
                    for row in bands.indices {
                        var maximum = 0.0
                        for bin in bands[row] { maximum = max(maximum, spectrum.magnitude(at: bin)) }
                        lastColumn[row] = maximum
                    }
                    lastCenter = center
                }
                for row in bands.indices { column[row] = max(column[row], lastColumn[row]) }
            }
            pixels.withUnsafeMutableBytes { (bytes: UnsafeMutableRawBufferPointer) in
                for row in bands.indices {
                    let tone = options.colour(SpectrogramTransform.level(column[row]))
                    let index = (row * request.columns + x) * 4
                    bytes[index] = tone.0
                    bytes[index + 1] = tone.1
                    bytes[index + 2] = tone.2
                    bytes[index + 3] = 255
                }
            }
            if x.isMultiple(of: 8) { await Task.yield() }
        }
        try Task.checkCancellation()
        guard let provider = CGDataProvider(data: pixels as CFData),
              let image = CGImage(width: request.columns, height: rows, bitsPerComponent: 8, bitsPerPixel: 32,
                                  bytesPerRow: request.columns * 4, space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                                  provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent) else {
            throw AudioEditError.invalidFormat
        }
        completed.removeAll { $0.0 == request }
        completed.append((request, image))
        if completed.count > 3 { completed.removeFirst() }
        return image
    }
}

/// A reusable, forward-only transform for centred windows. Each request owns the scratch space.
private final class SpectrogramTransform {
    let size: Int
    let binWidth: Double
    private let setup: vDSP_DFT_Setup
    private let window: [Float]
    private let zero: [Float]
    private var samples: [Float]
    private var real: [Float]
    private var imaginary: [Float]
    private let windowGain: Double

    init(rate: Double, options: SpectrogramOptions) throws {
        guard rate.isFinite, rate > 0 else { throw AudioEditError.invalidFormat }
        size = options.size(rate: rate)
        binWidth = rate / Double(size)
        guard binWidth > 0, let setup = vDSP_DFT_zop_CreateSetup(nil, vDSP_Length(size), .FORWARD) else {
            throw AudioEditError.invalidFormat
        }
        self.setup = setup
        let windowLength = Double(size - 1)
        window = (0..<size).map { options.window.value(2 * .pi * Double($0) / windowLength) }
        windowGain = window.reduce(0) { $0 + Double($1) }
        zero = Array(repeating: 0, count: size)
        samples = zero
        real = zero
        imaginary = zero
    }

    deinit { vDSP_DFT_DestroySetup(setup) }

    func read(_ clip: AudioClip, channel: Int, center: Int) throws {
        guard clip.frameCount > 0, (0..<clip.channelCount).contains(channel),
              (0..<clip.frameCount).contains(center) else { throw AudioEditError.invalidParameter }
        let start = center - size / 2
        let range = max(0, start)..<min(clip.frameCount, start + size)
        let offset = range.lowerBound - start
        samples.withUnsafeMutableBufferPointer { scratch in
            // The request owns its scratch buffers. Use the audio under the centered window
            // and zero-pad any frames outside the source.
            guard let pointer = scratch.baseAddress else { return }
            pointer.update(repeating: 0, count: size)
            clip.copySamples(channel: channel, in: range, to: pointer + offset)
            for index in offset..<(offset + range.count) {
                let sample = pointer[index]
                pointer[index] = sample.isFinite ? max(-1e10, min(1e10, sample)) * window[index] : 0
            }
        }
        vDSP_DFT_Execute(setup, samples, zero, &real, &imaginary)
    }

    func bin(at frequency: Double) -> Int {
        Int(min(Double(size / 2), max(0, (frequency / binWidth).rounded())))
    }

    func magnitude(at bin: Int) -> Double {
        let scale = bin == 0 || bin == size / 2 ? 1.0 : 2.0
        return Double(hypot(real[bin], imaginary[bin])) * scale / windowGain
    }

    static func level(_ magnitude: Double) -> Double {
        20 * log10(max(1e-8, magnitude))
    }
}
