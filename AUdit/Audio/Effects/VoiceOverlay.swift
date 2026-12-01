import Foundation

enum VoiceOverlay {
    static func render(_ background: AudioClip, foreground: AudioClip, settings: [String: Double]) throws -> AudioClip {
        let voice = try foreground.converted(toSampleRate: background.sampleRate, channels: background.channelCount)
        let rate = background.sampleRate, channels = background.channelCount
        let attack = Int((rate * settings["fadeOut"]!).rounded()), release = Int((rate * settings["fadeIn"]!).rounded())
        let hold = Int((rate * settings["hold"]!).rounded()), threshold = pow(10, settings["threshold"]! / 20)
        let duck = settings["duck"]! <= -100 ? 0 : pow(10, settings["duck"]! / 20)
        let foregroundGain = pow(10, settings["voice"]! / 20)
        var passages = [Range<Int>]()
        var begin: Int?, last = 0
        for start in stride(from: 0, to: voice.frameCount, by: 8_192) {
            try Task.checkCancellation()
            let end = min(start + 8_192, voice.frameCount)
            let values = voice.interleaved(start..<end)
            for i in 0..<(end - start) {
                let offset = i * channels
                if (offset..<(offset + channels)).contains(where: { abs(values[$0]) >= threshold }) {
                    let frame = start + i
                    // Merge nearby crossings when their gain ramps would overlap. Separate passages
                    // then have room to return to unity between them.
                    if let first = begin, frame - last > attack + release + hold {
                        passages.append(first..<last)
                        begin = frame
                    } else if begin == nil { begin = frame }
                    last = frame + 1
                }
            }
        }
        if let first = begin { passages.append(first..<last) }
        var destination = background
        if voice.frameCount > background.frameCount {
            let tail = try AudioClip.silence(frames: voice.frameCount - background.frameCount, sampleRate: rate, channels: channels)
            destination = try background.replacing(background.frameCount..<background.frameCount, with: tail)
        }
        destination.cuePoints = background.cuePoints + voice.cuePoints
        var passage = 0
        return try destination.processing { output, first in
            let frames = output.count / channels
            let voiceSamples = voice.interleaved(first..<(first + frames))
            for i in 0..<frames {
                let frame = first + i
                while passage < passages.count && frame >= passages[passage].upperBound + hold + release { passage += 1 }
                var gain = 1.0
                if passage < passages.count {
                    let active = passages[passage]
                    if frame >= active.lowerBound && frame < active.upperBound + hold {
                        gain = duck
                    } else if frame < active.lowerBound && active.lowerBound - frame <= attack && attack > 0 {
                        gain = duck + (1 - duck) * Double(active.lowerBound - frame) / Double(attack)
                    } else if frame >= active.upperBound + hold && release > 0 {
                        gain = duck + (1 - duck) * Double(frame - active.upperBound - hold) / Double(release)
                    }
                }
                for ch in 0..<channels {
                    let index = i * channels + ch
                    output[index] = output[index] * gain + (index < voiceSamples.count ? voiceSamples[index] * foregroundGain : 0)
                }
            }
        }
    }
}
