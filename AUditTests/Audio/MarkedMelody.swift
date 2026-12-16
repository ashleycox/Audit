import Foundation
@testable import AUdit

/// One second per note keeps the markers, named ranges and cut boundaries
/// at known frames in workflow tests and the manual’s waveform examples.
enum MarkedMelody {
    @concurrent static func sound() async throws -> AudioClip {
        let rate = 48_000
        let pitches = [220.0, 277.18, 329.63, 440.0, 329.63, 277.18, 246.94, 220.0]
        var notes = [Float]()
        notes.reserveCapacity(rate * pitches.count)
        for pitch in pitches {
            try Task.checkCancellation()
            for frame in 0..<rate {
                let time = Double(frame) / Double(rate)
                let phase = 2 * Double.pi * pitch * time
                let envelope = min(1, time * 200) * max(0, 1 - time * 1.25)
                notes.append(Float(0.25 * envelope * sin(phase + 1.8 * envelope * sin(phase * 2))))
            }
        }
        var clip = try AudioClip(samples: [notes, notes], sampleRate: Double(rate))
        clip.cuePoints = pitches.indices.map { .init(frame: $0 * rate, name: "Note " + String($0 + 1)) }
        clip.namedRanges = [2, 5].compactMap { .init(name: "Note " + String($0 + 1), frames: ($0 * rate)..<(($0 + 1) * rate)) }
        return clip
    }
}
