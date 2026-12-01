import AVFAudio
import Foundation

enum RecordingPreferences {
    static func route(dictation: Bool = false, in defaults: UserDefaults = .standard) -> RecordingRoute? {
        defaults.data(forKey: dictation ? "dictationInput" : "recordingInput").flatMap { try? JSONDecoder().decode(RecordingRoute.self, from: $0) }
    }

    static func offset(for route: RecordingRoute, rate: Double, defaults: UserDefaults = .standard) -> Int {
        // Timing corrections are keyed to hardware device UIDs. App and Mac audio taps have no
        // device correction in this preference.
        guard case .device(let id) = route.source else { return 0 }
        let offsets = defaults.dictionary(forKey: "recordingOffsets") as? [String: Int] ?? [:]
        return min(768_000, max(-768_000, offsets["\(id)/\(Int(rate.rounded()))"] ?? 0))
    }

    static func applyDefault(to track: inout TimelineTrack, defaults: UserDefaults = .standard) {
        track.input = route(in: defaults)
        if case .device = track.input?.source { track.monitorsInput = defaults.bool(forKey: "monitorNewTracks") }
        else { track.monitorsInput = false }
    }

    static func takeName(in defaults: UserDefaults = .standard, now: Date = Date(), id: UUID = UUID()) -> String {
        let prefix = (defaults.string(forKey: "takeName") ?? "Take").components(separatedBy: CharacterSet(charactersIn: "/:").union(.controlCharacters)).joined(separator: "-")
        let stamp = now.ISO8601Format().replacingOccurrences(of: ":", with: "-")
        return "\(String(prefix.prefix(60)))-\(stamp)-\(id.uuidString)"
    }
}

struct RecordingLeadIn: Sendable {
    static let countdownKey = "showRecordingCountdown"
    typealias Preparation = @Sendable (RecordingLeadIn, AudioClip?) async throws -> AudioClip?
    typealias CueStarted = @MainActor @Sendable (Schedule) -> Void
    static let preparation: Preparation = { lead, clip in try await lead.cue(before: clip) }
    let seconds: Double
    let beats: Int
    let bpm: Int

    struct Schedule: Sendable {
        let audibleStart: UInt64
        let punch: UInt64
        let beats: Int
        let bpm: Int

        enum Phase: Equatable {
            case preparing, countIn(Int), preRoll(Int), awaitingInput
        }

        func phase(at time: UInt64) -> Phase {
            guard time >= audibleStart else { return .preparing }
            guard time < punch else { return .awaitingInput }
            let elapsed = AVAudioTime.seconds(forHostTime: time - audibleStart)
            if elapsed < Double(beats) * 60 / Double(bpm) {
                return .countIn(beats - Int(elapsed * Double(bpm) / 60))
            }
            return .preRoll(max(1, Int(AVAudioTime.seconds(forHostTime: punch - time).rounded(.up))))
        }
    }
    init(defaults: UserDefaults = .standard) {
        seconds = min(30, max(0, defaults.double(forKey: "recordPreRoll")))
        beats = min(16, max(0, defaults.integer(forKey: "recordCountIn")))
        bpm = min(300, max(20, defaults.object(forKey: "recordTempo") as? Int ?? 120))
    }
    func range(before frame: Int, rate: Double) -> Range<Int> {
        (frame - min(frame, Int(seconds * rate)))..<frame
    }

    @concurrent static func clickTrack(beats: Int, bpm: Int) async throws -> AudioClip {
        let interval = 48_000.0 * 60 / Double(bpm)
        return try AudioClip.make(frames: Int(interval * Double(beats)), sampleRate: 48_000, channels: 1) { range in
            var samples = [Float]()
            samples.reserveCapacity(range.count)
            for frame in range {
                let offset = Double(frame).truncatingRemainder(dividingBy: interval)
                let phase = offset * (Double.pi * 2 * 880 / 48_000)
                let envelope = max(0, 1 - offset / 1_440)
                samples.append(Float(0.12 * sin(phase) * envelope))
            }
            return [samples]
        }
    }
    @concurrent func cue(before recording: AudioClip?) async throws -> AudioClip? {
        try Task.checkCancellation()
        let audio: AudioClip?
        if let recording, recording.frameCount > 0 {
            audio = recording.channelCount > 2 ? try recording.convertedTrackAudio(from: .stereo, to: .stereo) : recording
        } else { audio = nil }
        guard beats > 0 else { return audio }
        let clicks = try await Self.clickTrack(beats: beats, bpm: bpm)
        guard let audio else { return clicks }
        let prefix = try clicks.converted(toSampleRate: audio.sampleRate, channels: audio.channelCount)
        return try prefix.replacing(prefix.frameCount..<prefix.frameCount, with: audio)
    }
}
