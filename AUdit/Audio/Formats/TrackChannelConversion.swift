import Foundation

extension AudioClip {
    /// Layout conversion writes fresh media so another region referencing the same asset keeps its samples.
    func convertedTrackAudio(from input: TrackFormat, to output: TrackFormat, routing: [StereoRoute]? = nil) throws -> AudioClip {
        let count = output == .mono ? 1 : 2
        let remap = StereoDownmix.needsStereoRemap(self)
        // Also check the channel order and routing before reusing the original clip. A labelled
        // stereo pair can require reordering or a manual matrix.
        if channelCount == count, input == output, routing == nil, !remap { return self }
        let labels = channelCount > 2 || remap ? StereoDownmix.labels(self) : nil
        let matrix = try StereoDownmix(channels: channelCount, labels: labels, manual: routing)
        let spool = try AudioSpool(sampleRate: sampleRate, channels: count)
        for start in stride(from: 0, to: frameCount, by: 8192) {
            try Task.checkCancellation()
            let range = start..<min(frameCount, start + 8192)
            let source = interleaved(range)
            var values = [Double]()
            values.reserveCapacity(range.count * count)
            for frame in 0..<range.count {
                let offset = frame * channelCount
                var (left, right) = matrix.mix(source, at: offset)
                if input == .mono {
                    let mean = labels == nil ? source[offset..<(offset + channelCount)].reduce(0, +) / Double(channelCount) : (left + right) / 2
                    left = mean
                    right = mean
                } else if channelCount == 1 { right = left }
                if output == .mono { values.append(left * 0.5 + right * 0.5) }
                else { values.append(left); values.append(right) }
            }
            try spool.append(values)
        }
        var converted = try spool.finish()
        converted.sourceFormat = sourceFormat
        converted.sourceFormat?.invalidateProgrammeLevels()
        if channelCount != count || routing != nil || remap { converted.sourceFormat?.channelLayout = nil }
        converted.cuePoints = cuePoints
        converted.namedRanges = namedRanges
        return converted
    }
}
