import AVFAudio

/// Pulls a bounded block through an Audio Unit while retaining filter history and compensating its latency.
final class NativeEffectReader {
    let source: AudioBlockReader
    let side: Int?
    let channels: Int
    let engine = AVAudioEngine()
    let player = AVAudioPlayerNode()
    let format: AVAudioFormat
    let rendered: AVAudioPCMBuffer
    let tail: Int
    let probe: Int
    let quiet: Int
    var skip: Int
    var received = 0, produced = 0
    var inputEnded = false, finished = false
    var output: PendingAudioSamples
    var trailing: PendingAudioSamples
    var dry = PendingAudioSamples(channels: 1)

    init(_ source: @escaping AudioBlockReader, unit: AVAudioUnit, side: Int?, rate: Double, channels: Int, includeTail: Bool) throws {
        guard channels > 0, let count = UInt32(exactly: channels), side == nil || channels == 2 else { throw AudioEditError.incompatibleFormat }
        self.channels = channels
        output = PendingAudioSamples(channels: channels)
        trailing = PendingAudioSamples(channels: channels)
        self.source = source; self.side = side
        guard let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: count),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4096) else { throw AudioEditError.invalidFormat }
        self.format = format; rendered = buffer
        engine.attach(player); engine.attach(unit)
        try engine.connectForProcessing(player, to: unit, format: format)
        try engine.connectForProcessing(unit, to: engine.mainMixerNode, format: format)
        try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: buffer.frameCapacity)
        try engine.start()
        let seconds = includeTail ? unit.auAudioUnit.tailTime : 0
        let infinite = seconds == .infinity || seconds == .greatestFiniteMagnitude
        guard let latency = Int(exactly: (unit.auAudioUnit.latency * rate).rounded()), latency >= 0,
              let minimum = Int(exactly: ((infinite ? 30 : seconds) * rate).rounded(.up)), minimum >= 0 else {
            throw PluginError.failed("The Audio Unit reported an invalid latency or tail length.")
        }
        skip = latency
        tail = minimum
        probe = includeTail && !infinite ? Int((30 * rate).rounded(.up)) : 0
        quiet = Int(rate.rounded(.up))
    }

    deinit { player.stop(); engine.stop() }

    func read(_ count: Int) throws -> [[Float]] {
        while output.count < count && !finished { try advance() }
        return output.take(count)
    }

    private func advance() throws {
        try Task.checkCancellation()
        let position = Int(engine.manualRenderingSampleTime)
        let chunk = Int(rendered.frameCapacity)
        let lookahead = chunk * 4
        guard position >= 0, position <= Int.max - lookahead else { throw AudioEditError.invalidRange }
        // Schedule beyond the current render quantum to keep the player
        // supplied across consecutive render calls, as in the offline export.
        while !inputEnded && received < position + lookahead {
            let request = min(chunk, position + lookahead - received)
            let input = try source(request)
            guard input.count == channels, let n = input.first?.count, n <= request, input.allSatisfy({ $0.count == n }) else { throw AudioEditError.invalidFormat }
            if n > 0 {
                guard let next = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: UInt32(n)), let data = next.floatChannelData else {
                    throw AudioEditError.invalidFormat
                }
                next.frameLength = UInt32(n)
                for ch in 0..<channels { input[side ?? ch].withUnsafeBufferPointer { data[ch].update(from: $0.baseAddress!, count: n) } }
                if let side { dry.append([input[1 - side]]) }
                player.scheduleBuffer(next, completionHandler: nil)
                received += n
            }
            if n < request { inputEnded = true }
        }
        if inputEnded && received == 0 { finished = true; return }
        if !player.isPlaying {
            if #available(macOS 27, *) { try player.playAudio() } else { player.play() }
        }
        guard received <= Int.max - tail, received + tail <= Int.max - probe else { throw AudioEditError.invalidFormat }
        let minimum = received + tail
        let end = minimum + probe
        let target = inputEnded ? min(chunk, max(0, end - produced)) : chunk
        if target == 0 { finished = true; return }
        let frames = skip > 0 ? min(chunk, max(skip, target)) : target
        var retries = 0
        while true {
            switch try engine.renderOffline(UInt32(frames), to: rendered) {
            case .success: break
            case .cannotDoInCurrentContext where retries < 16: retries += 1; continue
            default: throw PluginError.failed("The Audio Unit could not render this audio block.")
            }
            break
        }
        // Drop the unit's reported startup latency as frames arrive. The remaining samples line up
        // with the source position used by the chain.
        let n = Int(rendered.frameLength), offset = min(n, skip)
        guard n > 0, let data = rendered.floatChannelData else { throw AudioEditError.unreadableAudio }
        skip -= offset
        let length = n - offset
        guard length > 0 else { return }
        var wet = (0..<channels).map { ch in Array(UnsafeBufferPointer(start: data[ch] + offset, count: length)) }
        var keep = length
        // A unit with an unbounded tail can be probed for silence after the minimum output has been
        // rendered. Keep trailing samples separately until the probe knows whether they belong in
        // the result.
        if inputEnded && probe > 0 {
            let required = min(length, max(0, minimum - produced))
            while keep > required && !wet.contains(where: { abs($0[keep - 1]) > 0.000001 }) { keep -= 1 }
        }
        if let side {
            var unprocessed = dry.take(length)[0]
            unprocessed += repeatElement(0, count: length - unprocessed.count)
            wet[1 - side] = unprocessed
        }
        if keep > 0 {
            if trailing.count > 0 {
                let count = trailing.count
                output.append(trailing.take(count), range: 0..<count)
            }
            output.append(wet, range: 0..<keep)
        }
        if keep < length { trailing.append(wet, range: keep..<length) }
        produced += length
        if inputEnded, produced >= end || (probe > 0 && trailing.count >= quiet) { finished = true }
    }
}
