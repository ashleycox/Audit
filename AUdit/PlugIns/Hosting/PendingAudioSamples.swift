typealias AudioBlockReader = (_ maximumFrames: Int) throws -> [[Float]]

/// Frames retained between different plug-in block sizes, latency compensation, and tail probing.
struct PendingAudioSamples {
    private var planes: [[Float]]
    private var head = 0
    var count: Int { planes[0].count - head }
    init(channels: Int) { planes = Array(repeating: [], count: channels) }

    mutating func append(_ source: [[Float]], range: Range<Int>? = nil) {
        let range = range ?? 0..<source[0].count
        // Taking frames advances a shared cursor across all planes. Compact only after consuming a
        // substantial prefix to avoid moving the samples on every read.
        if head > 0 && head >= planes[0].count / 2 {
            for ch in planes.indices { planes[ch].removeFirst(head) }
            head = 0
        }
        for ch in planes.indices { planes[ch].append(contentsOf: source[ch][range]) }
    }

    mutating func take(_ maximum: Int) -> [[Float]] {
        let range = head..<(head + min(count, maximum))
        head = range.upperBound
        return planes.map { Array($0[range]) }
    }
}
