import Foundation

enum ModulationEffect {
    static func render(_ clip: AudioClip, censor: Bool, settings: [String: Double], clipboard: AudioClip?) throws -> AudioClip {
        let mode = Int(settings[censor ? "censorSource" : "modulator"]!)
        let usesClipboard = censor ? mode == 5 : mode == 3
        let frequency = settings["frequency"]!, rate = clip.sampleRate, channels = clip.channelCount
        if mode <= 2 && frequency >= rate / 2 { throw AudioEditError.invalidParameter }
        var reference: AudioClip?
        if usesClipboard {
            guard let clipboard, clipboard.frameCount > 0 else { throw AudioEditError.unsupportedEncoding("Copy the audio to use as the source for this effect.") }
            reference = try clipboard.converted(toSampleRate: rate, channels: channels)
            guard (reference?.frameCount ?? 0) > 0 else { throw AudioEditError.invalidRange }
        }
        // Keep phase in radians per frame. Multiplying by the selection-relative frame number keeps
        // periodic carriers continuous across processed blocks.
        let phaseStep = 2 * Double.pi * frequency / rate, wet = (settings["mix"] ?? 100) / 100
        let level = amplitude(settings["level"] ?? 0), dry = amplitude(settings["dryLevel"] ?? -160)
        let transition = min(clip.frameCount / 2, Int((rate * (settings["crossfade"] ?? 0) / 1000).rounded()))
        let grain = max(1, Int(rate * 0.06))
        var noise: UInt64 = 0x2545f4914f6cdd1d
        return try clip.processing { samples, start in
            let frames = samples.count / channels
            var modulation: [Double] = []
            if let reference {
                // Reuse short clipboard periods without materialising repeated clips.
                let period = reference.frameCount
                if period <= frames { modulation = reference.interleaved(0..<period) }
                else {
                    let offset = start % period, head = min(frames, period - offset)
                    modulation = reference.interleaved(offset..<(offset + head))
                    if head < frames { modulation += reference.interleaved(0..<(frames - head)) }
                }
            }
            var scramble: [Double] = [], group = -1, groupFrames = 0
            for j in 0..<frames {
                let frame = start + j, phase = phaseStep * Double(frame)
                let carrier: Double
                if censor && mode == 3 {
                    noise ^= noise >> 12; noise ^= noise << 25; noise ^= noise >> 27
                    carrier = Double((noise &* 0x2545f4914f6cdd1d) >> 11) / 4_503_599_627_370_496 - 1
                } else if censor && (mode == 6 || mode == 7) {
                    let time = Double(frame) / rate, tick = time.truncatingRemainder(dividingBy: mode == 6 ? 0.9 : 1.4)
                    let second = mode == 7 && tick >= 0.36, t = second ? tick - 0.36 : tick
                    let angle = 2 * Double.pi * (second ? 587.33 : 783.99) * t
                    let envelope = min(1, t * 220) * exp(-5.8 * t)
                    carrier = envelope * (0.75 * sin(angle) + 0.18 * sin(2.71 * angle) + 0.07 * sin(4.15 * angle))
                } else if mode == 1 {
                    carrier = censor ? (sin(phase) > 0 ? 1 : -1) : (2 / Double.pi) * asin(sin(phase))
                } else if mode == 2 {
                    carrier = censor ? sin(phase + 0.25 * frequency * sin(2 * .pi * Double(frame) / rate)) : (sin(phase) >= 0 ? 1 : 0)
                } else { carrier = sin(phase) }
                var replacementIndex = 0
                if censor && mode == 4 {
                    let next = (frame / (grain * 4)) * grain * 4
                    if next != group {
                        group = next
                        groupFrames = min(grain * 4, clip.frameCount - group)
                        scramble = clip.interleaved(group..<(group + groupFrames))
                    }
                    let local = frame - group, grainStart = local / grain * grain
                    let reversed = grainStart + min(grain, groupFrames - grainStart) - 1 - (local - grainStart)
                    replacementIndex = ((reversed + groupFrames / 2) % groupFrames) * channels
                } else if let reference {
                    let index = reference.frameCount <= frames ? frame % reference.frameCount : j
                    replacementIndex = index * channels
                }
                let blend = transition == 0 ? 1 : min(1, Double(min(frame, clip.frameCount - 1 - frame)) / Double(transition))
                for channel in 0..<channels {
                    let index = j * channels + channel, original = samples[index]
                    let signal: Double
                    if reference != nil { signal = modulation[replacementIndex + channel] }
                    else if censor && mode == 4 { signal = scramble[replacementIndex + channel] }
                    else { signal = carrier }
                    samples[index] = censor ? original * (1 - blend + blend * dry) + signal * (blend * level)
                        : original * (1 - wet + wet * signal)
                }
            }
        }
    }

    private static func amplitude(_ db: Double) -> Double { db <= -160 ? 0 : pow(10, db / 20) }
}
