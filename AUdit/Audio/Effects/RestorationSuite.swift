import Foundation

/// All five tools use the ordinary effect editor, chain and batch renderer.
/// Difference output is computed against exactly the material being edited,
/// after the wet/dry mix, so the two outputs sum to the original.
enum RestorationSuite {
    static func parameters(for effect: CatalogEffect) -> [EffectParameter] {
        let depth = EffectParameter("depth", "Maximum reduction (dB)", 0...48, 12)
        let specific: [EffectParameter]
        switch effect {
        case .adaptiveDenoise:
            specific = [depth, .init("adapt", "Noise tracking time (s)", 0.1...10, 1.2),
                        .init("sensitivity", "Noise estimate (%)", 10...200, 100)]
        case .reduceReverb:
            specific = [depth, .init("decayMS", "Room decay (ms)", 100...4000, 600),
                        .init("directMS", "Protect early sound (ms)", 10...120, 40)]
        case .humRemoval:
            specific = [.init("fundamental", "Fundamental (Hz)", 20...400, 50),
                        .init("harmonics", "Harmonics including fundamental", 1...20, 6),
                        .init("bandwidth", "Notch width (Hz)", 0.5...20, 3)]
        case .mouthClicks:
            specific = [.init("contrast", "Click to background ratio", 3...30, 8),
                        .init("thresholdDB", "Minimum click level (dBFS)", -90 ... -6, -42),
                        .init("widthMS", "Maximum click length (ms)", 0.1...8, 2)]
        case .restoreGaps:
            specific = [.init("repairType", "Repair", 0...2, 0),
                        .init("widthMS", "Maximum damage length (ms)", 0.1...30, 8),
                        .init("floorDB", "Dropout ceiling (dBFS)", -120 ... -40, -90),
                        .init("peakDB", "Clipping threshold (dBFS)", -12...0, -0.1)]
        default: return []
        }
        return specific + [.init("restorationMix", "Restored audio (%)", 0...100, 100),
                           .init("noiseOnly", "Output difference only", 0...1, 0)]
    }

    static func render(_ effect: CatalogEffect, clip: AudioClip, settings: [String: Double]) throws -> AudioClip {
        let repaired: AudioClip
        switch effect {
        case .adaptiveDenoise, .reduceReverb:
            repaired = try spectral(effect, clip: clip, settings: settings)
        case .humRemoval:
            repaired = try hum(clip, settings: settings)
        case .mouthClicks, .restoreGaps:
            repaired = try PassageRepair.process(clip, clicks: effect == .mouthClicks, settings: settings)
        default: throw AudioEditError.invalidParameter
        }
        let mix = (settings["restorationMix"] ?? 100) / 100
        let difference = settings["noiseOnly"] == 1
        var result = repaired
        if difference || mix < 1 {
            result = try clip.processing { values, start in
                let output = repaired.interleaved(start..<(start + values.count / clip.channelCount))
                for i in values.indices {
                    let removed = mix * (values[i] - output[i])
                    values[i] = difference ? removed : values[i] - removed
                }
            }
        }
        result.namedRanges = clip.namedRanges
        return result
    }

    /// Estimate power independently in each frequency band. The asymmetric
    /// follower tracks a falling floor quickly, but rises slowly under speech.
    /// Late reflections use a delayed, exponentially decaying power envelope
    /// instead, protecting the initial arrival of a note or syllable.
    private static func spectral(_ effect: CatalogEffect, clip: AudioClip, settings: [String: Double]) throws -> AudioClip {
        let size = clip.sampleRate > 64_000 ? 4096 : (clip.sampleRate > 24_000 ? 2048 : 1024)
        let hop = Double(size / 4) / clip.sampleRate
        let bins = size / 2 + 1
        let count = bins * clip.channelCount
        let reverb = effect == .reduceReverb
        let delay = reverb ? max(1, Int(((settings["directMS"] ?? 40) * 0.001 / hop).rounded())) : 1
        guard delay <= 512, count <= 8_388_608 / delay else { throw AudioEditError.invalidFormat }
        let release = exp(-hop * log(1_000_000) / ((settings["decayMS"] ?? 600) / 1000))
        let adapt = 1 - exp(-hop / (settings["adapt"] ?? 1))
        let scale = (settings["sensitivity"] ?? 100) / 100
        let minimum = pow(10, -(settings["depth"] ?? 12) / 20)
        var floor = Array(repeating: 0.0, count: count)
        var power = floor
        var gains = Array(repeating: 1.0, count: count)
        var previous = Array(repeating: 0.0, count: delay * count)
        var slot = 0
        let processor = try SpectralProcessor(size: size, overlap: 4)
        return try processor.transform(clip) { channel, bin, instantaneous in
            let i = channel * bins + bin
            let background: Double
            if reverb {
                let offset = slot * count + i
                floor[i] = max(floor[i] * release, previous[offset])
                previous[offset] = instantaneous
                if i == count - 1 { slot = (slot + 1) % delay }
                background = floor[i] * 0.55
            } else {
                power[i] += 0.25 * (instantaneous - power[i])
                let coefficient = power[i] < floor[i] ? 0.3 : adapt
                floor[i] += coefficient * (power[i] - floor[i])
                background = floor[i] * scale
            }
            let signal = reverb ? instantaneous : max(instantaneous * 0.5, power[i])
            let gain = max(minimum, sqrt(max(0, 1 - background / max(1e-24, signal))))
            // Restore a new transient faster than we suppress a quiet band.
            gains[i] += (gain > gains[i] ? 0.85 : 0.25) * (gain - gains[i])
            return gains[i]
        }
    }

    /// Cascaded, unity-passband biquad notches. Keep the delay elements across
    /// processing blocks and omit harmonics at or above Nyquist.
    private static func hum(_ clip: AudioClip, settings: [String: Double]) throws -> AudioClip {
        let fundamental = settings["fundamental"] ?? 50
        guard fundamental < clip.sampleRate / 2 else { throw AudioEditError.invalidParameter }
        let width = settings["bandwidth"] ?? 3
        let order = Int((settings["harmonics"] ?? 6).rounded())
        let frequencies = (1...order).map { Double($0) * fundamental }.filter { $0 < clip.sampleRate / 2 }
        var z1 = Array(repeating: 0.0, count: frequencies.count * clip.channelCount)
        var z2 = z1
        return try clip.processing { values, _ in
            for (index, hz) in frequencies.enumerated() {
                let angle = 2 * Double.pi * hz / clip.sampleRate
                let alpha = sin(angle) * width / (2 * hz)
                let b = 1 / (1 + alpha), a1 = -2 * cos(angle) * b, a2 = (1 - alpha) * b
                for channel in 0..<clip.channelCount {
                    let state = index * clip.channelCount + channel
                    for i in stride(from: channel, to: values.count, by: clip.channelCount) {
                        let x = values[i], y = b * x + z1[state]
                        z1[state] = a1 * (x - y) + z2[state]
                        z2[state] = b * x - a2 * y
                        values[i] = y
                    }
                }
            }
        }
    }
}
