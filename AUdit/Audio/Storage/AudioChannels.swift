import Foundation

extension AudioClip {
    var positiveFullScale: Double {
        if let sourceFormat, !sourceFormat.floatingPoint, (2...32).contains(sourceFormat.bits) {
            // A signed PCM word has one more negative value than positive values. Express its
            // largest positive sample in the editor's normalized scale.
            return 1 - pow(2, Double(1 - sourceFormat.bits))
        }
        return 1
    }

    func replacingChannels(_ indices: [Int], with replacement: AudioClip) throws -> AudioClip {
        try validateChannels(indices)
        guard replacement.channelCount == indices.count, replacement.frameCount == frameCount,
              replacement.sampleRate == sampleRate else { throw AudioEditError.incompatibleFormat }
        return try processing { output, start in
            let frames = output.count / channelCount
            let input = replacement.interleaved(start..<(start + frames))
            for frame in 0..<frames {
                for (source, destination) in indices.enumerated() {
                    output[frame * channelCount + destination] = input[frame * indices.count + source]
                }
            }
        }
    }

    func validateChannels(_ indices: [Int]) throws {
        guard !indices.isEmpty, indices.count == Set(indices).count,
              indices.allSatisfy({ (0..<channelCount).contains($0) }) else { throw AudioEditError.invalidRange }
    }
}
