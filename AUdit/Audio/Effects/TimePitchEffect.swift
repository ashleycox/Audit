import AVFAudio
import Foundation

enum TimePitchEffect {
    static func process(_ clip: AudioClip, semitones: Double, speed: Double) throws -> AudioClip {
        if semitones == 0 && speed == 1 { return clip }
        guard let format = AVAudioFormat(standardFormatWithSampleRate: clip.sampleRate, channels: AVAudioChannelCount(clip.channelCount)),
              let output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 2_048),
              let target = Int(exactly: (Double(clip.frameCount) / speed).rounded()) else { throw AudioEditError.invalidFormat }
        let engine = AVAudioEngine(), player = AVAudioPlayerNode(), effect = AVAudioUnitTimePitch()
        effect.pitch = Float(semitones * 100)
        effect.rate = Float(speed)
        engine.attach(player)
        engine.attach(effect)
        try engine.connectForProcessing(player, to: effect, format: format)
        try engine.connectForProcessing(effect, to: engine.mainMixerNode, format: format)
        try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: output.frameCapacity)
        try engine.start()
        defer { player.stop(); engine.stop() }
        var submitted = 0
        func fill(upTo end: Int) throws {
            while submitted < min(end, clip.frameCount) {
                let range = submitted..<min(clip.frameCount, submitted + 4_096)
                guard let buffer = AudioTransport.buffer(clip: clip, range: range, reverse: false, format: format) else {
                    throw AudioEditError.invalidFormat
                }
                player.scheduleBuffer(buffer, completionHandler: nil)
                submitted = range.upperBound
            }
        }
        try fill(upTo: 16_384)
        if #available(macOS 27, *) { try player.playAudio() } else { player.play() }
        var skip = Int((effect.latency * clip.sampleRate).rounded())
        let spool = try AudioSpool(sampleRate: clip.sampleRate, channels: clip.channelCount)
        var written = 0, retries = 0
        while written < target {
            try Task.checkCancellation()
            // Estimate the consumed input from the output sample clock and playback rate. Keep a
            // fixed amount queued ahead of that estimate.
            let consumed = Double(engine.manualRenderingSampleTime) * speed
            try fill(upTo: min(clip.frameCount, Int(consumed) + 16_384))
            let count = min(Int(output.frameCapacity), target - written + skip)
            switch try engine.renderOffline(UInt32(count), to: output) {
            case .success:
                let frames = Int(output.frameLength), ignore = min(skip, frames)
                guard frames > 0, let channels = output.floatChannelData else { throw AudioEditError.unreadableAudio }
                skip -= ignore
                var block = [Double]()
                block.reserveCapacity((frames - ignore) * clip.channelCount)
                for frame in ignore..<frames {
                    for ch in 0..<clip.channelCount { block.append(Double(channels[ch][frame])) }
                }
                try spool.append(block)
                written += frames - ignore; retries = 0
            case .cannotDoInCurrentContext where retries < 16: retries += 1
            default: throw AudioEditError.unreadableAudio
            }
        }
        var result = try spool.finish()
        result.sourceFormat = clip.sourceFormat
        result.cuePoints = clip.cuePoints.map { $0.moved(to: min(target, Int((Double($0.frame) / speed).rounded()))) }
        return result
    }
}
