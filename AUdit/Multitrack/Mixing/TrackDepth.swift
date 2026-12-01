import Foundation

/// Each instance belongs to one serial audio stream. The live graph allocates
/// the delay lines before starting the device, and releases them after it stops.
final class TrackDepth: @unchecked Sendable {
    private let smoothing: Float
    private let distance: Float
    private let level: Float
    private let width: Float
    private let reflections: Float
    private let nearLeft: Int
    private let nearRight: Int
    private let farLeft: Int
    private let farRight: Int
    private let capacity: Int
    private let leftLine: UnsafeMutablePointer<Float>
    private let rightLine: UnsafeMutablePointer<Float>
    private var cursor = 0
    private var lowLeft: Float = 0
    private var lowRight: Float = 0
    let tailFrames: Int

    init(distance: Double, rate: Double) {
        self.distance = Float(distance)
        let cutoff = min(18_000, rate * 0.45) * pow(0.16, distance)
        let decay = 2 * Double.pi * cutoff / rate
        smoothing = Float(1 - exp(-decay))
        level = Float(pow(10, -6 * distance / 20))
        width = Float(1 - 0.55 * distance)
        reflections = Float(0.25 * distance)
        nearLeft = max(1, Int((rate * 0.009).rounded()))
        nearRight = max(1, Int((rate * 0.012).rounded()))
        farLeft = max(1, Int((rate * 0.018).rounded()))
        farRight = max(1, Int((rate * 0.022).rounded()))
        capacity = farRight + 1
        leftLine = .allocate(capacity: capacity)
        rightLine = .allocate(capacity: capacity)
        leftLine.initialize(repeating: 0, count: capacity)
        rightLine.initialize(repeating: 0, count: capacity)
        // Continue the direct filter for 24 time constants after the final
        // reflection. Audible tails are trimmed below -140 dBFS when rendered.
        tailFrames = distance == 0 ? 0 : farRight + Int(ceil(24 / decay))
    }

    deinit {
        leftLine.deallocate()
        rightLine.deallocate()
    }

    @inline(__always) private func delayed(_ amount: Int) -> Int {
        let index = cursor - amount
        return index < 0 ? index + capacity : index
    }

    func apply(left: inout Float, right: inout Float) {
        guard reflections != 0 else { return }
        lowLeft += smoothing * (left - lowLeft)
        lowRight += smoothing * (right - lowRight)
        let directLeft = left + distance * (lowLeft - left)
        let directRight = right + distance * (lowRight - right)
        let side = (directLeft - directRight) * 0.5 * width
        let mid = (directLeft + directRight) * 0.5
        let reflectedLeft = 0.6 * leftLine[delayed(nearLeft)] + 0.4 * rightLine[delayed(farLeft)]
        let reflectedRight = 0.6 * rightLine[delayed(nearRight)] + 0.4 * leftLine[delayed(farRight)]
        left = (mid + side) * level + reflectedLeft * reflections
        right = (mid - side) * level + reflectedRight * reflections
        leftLine[cursor] = lowLeft
        rightLine[cursor] = lowRight
        cursor += 1
        // Wrap the delay-line cursor after committing the current frame. The preallocated storage
        // is reused for each subsequent block.
        if cursor == capacity { cursor = 0 }
    }

    func apply(_ left: UnsafeMutablePointer<Float>, _ right: UnsafeMutablePointer<Float>, frames: Int) {
        for frame in 0..<frames { apply(left: &left[frame], right: &right[frame]) }
    }

    func render(_ audio: AudioClip) throws -> AudioClip {
        guard tailFrames > 0 else { return audio }
        guard audio.channelCount == 2, audio.frameCount <= Int.max - tailFrames else { throw AudioEditError.invalidFormat }
        var end = audio.frameCount
        let rendered = try AudioClip.make(frames: audio.frameCount + tailFrames, sampleRate: audio.sampleRate, channels: 2) { block in
            var left = audio.samples(channel: 0, in: block), right = audio.samples(channel: 1, in: block)
            left.append(contentsOf: repeatElement(0, count: block.count - left.count))
            right.append(contentsOf: repeatElement(0, count: block.count - right.count))
            for index in left.indices {
                apply(left: &left[index], right: &right[index])
                let frame = block.lowerBound + index
                if frame >= audio.frameCount, max(abs(left[index]), abs(right[index])) >= 0.0000001 {
                    end = frame + 1
                }
            }
            return [left, right]
        }
        return rendered.sliced(0..<end)
    }
}
