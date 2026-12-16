import Accelerate
import Foundation

enum TruePeakAnalysis {
    struct Peak: Sendable, Codable {
        let amplitude: Double
        let frame: Int
        var decibels: Double? { amplitude > 0 ? 20 * log10(amplitude) : nil }
    }

    // ITU-R BS.1770-5 Annex 2, 12 input samples per interpolation phase.
    private static let phases: [[Double]] = [
        [0.001708984375, 0.010986328125, -0.0196533203125, 0.033203125, -0.0594482421875, 0.1373291015625,
         0.97216796875, -0.102294921875, 0.047607421875, -0.026611328125, 0.014892578125, -0.00830078125],
        [-0.0291748046875, 0.029296875, -0.0517578125, 0.089111328125, -0.16650390625, 0.465087890625,
         0.77978515625, -0.2003173828125, 0.1015625, -0.0582275390625, 0.0330810546875, -0.0189208984375],
        [-0.0189208984375, 0.0330810546875, -0.0582275390625, 0.1015625, -0.2003173828125, 0.77978515625,
         0.465087890625, -0.16650390625, 0.089111328125, -0.0517578125, 0.029296875, -0.0291748046875],
        [-0.00830078125, 0.014892578125, -0.026611328125, 0.047607421875, -0.102294921875, 0.97216796875,
         0.1373291015625, -0.0594482421875, 0.033203125, -0.0196533203125, 0.010986328125, 0.001708984375]
    ]

    /// The meters use the same twelve taps and phase convention as offline
    /// analysis. Include neighbouring samples when a meter block abuts a click.
    static func amplitude(_ samples: [Float], within range: Range<Int>) -> Float {
        guard !range.isEmpty else { return 0 }
        let lower = max(0, range.lowerBound - 5)
        let upper = min(samples.count, range.upperBound + 6)
        var input = [Double](repeating: 0, count: range.count + 11)
        for index in lower..<upper { input[5 + index - range.lowerBound] = Double(samples[index]) }
        var value = vDSP.maximumMagnitude(samples[range])
        var result = [Double](repeating: 0, count: range.count)
        for phase in phases {
            vDSP_convD(input, 1, phase, 1, &result, 1, vDSP_Length(range.count), 12)
            value = max(value, Float(vDSP.maximumMagnitude(result)))
        }
        return value
    }

    static func measure(_ clip: AudioClip, range: Range<Int>) throws -> [Peak] {
        guard !range.isEmpty, range.lowerBound >= 0, range.upperBound <= clip.frameCount else { throw AudioEditError.invalidRange }
        let channels = clip.channelCount
        let capacity = min(range.count, max(1, min(8192, 65536 / channels)))
        var input = [Double](repeating: 0, count: (capacity + 11) * channels)
        var output = [Double](repeating: 0, count: capacity)
        var peaks = [Peak](repeating: Peak(amplitude: 0, frame: range.lowerBound), count: channels)
        for start in stride(from: range.lowerBound, to: range.upperBound, by: capacity) {
            try Task.checkCancellation()
            let count = min(capacity, range.upperBound - start)
            // Include surrounding samples on either side of each block for the 12-tap
            // interpolation. At the edges of the whole clip the missing context remains zero.
            let first = max(0, start - 5)
            let end = start + count
            let last = end + min(6, clip.frameCount - end)
            try input.withUnsafeMutableBufferPointer { buffer in
                let base = buffer.baseAddress!
                buffer.update(repeating: 0)
                clip.copyInterleaved(first..<last, to: base + (5 - (start - first)) * channels)
                guard buffer.allSatisfy(\.isFinite) else { throw AudioEditError.unreadableAudio }
                func keep(_ channel: Int, _ samples: UnsafePointer<Double>, _ stride: Int) {
                    var value = 0.0
                    var index: vDSP_Length = 0
                    vDSP_maxmgviD(samples, vDSP_Stride(stride), &value, &index, vDSP_Length(count))
                    let frame = start + Int(index) / stride
                    if value > peaks[channel].amplitude || (value == peaks[channel].amplitude && frame < peaks[channel].frame) {
                        peaks[channel] = Peak(amplitude: value, frame: frame)
                    }
                }
                for channel in 0..<channels {
                    keep(channel, base + 5 * channels + channel, channels)
                    for phase in phases {
                        output.withUnsafeMutableBufferPointer { oversampled in
                            vDSP_convD(base + channel, vDSP_Stride(channels), phase, 1, oversampled.baseAddress!, 1, vDSP_Length(count), 12)
                            keep(channel, oversampled.baseAddress!, 1)
                        }
                    }
                }
            }
        }
        return peaks
    }
}
