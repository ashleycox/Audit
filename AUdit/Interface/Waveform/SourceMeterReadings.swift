import Foundation
import Observation

@MainActor @Observable final class SourceMeterReadings {
    private(set) var levels = [ChannelLevels]()
    private(set) var profile = MeterProfile()
    private(set) var held = [Int: MeterHold]()
    @ObservationIgnored private var block: Int?
    @ObservationIgnored private var measurement: Task<Void, Never>?

    func stop(reset: Bool) {
        measurement?.cancel()
        measurement = nil
        block = nil
        levels = []
        if reset { held = [:] }
    }

    func reset() { held = [:] }
    func reset(channel: Int) { held[channel] = nil }

    func stopped(_ profile: MeterProfile) {
        for channel in held.keys { held[channel]?.stop(profile) }
    }

    func update(_ editor: EditorSession, at frame: Int) {
        let clip = editor.clip
        let length = ChannelLevels.windowSize(for: clip.sampleRate)
        let current = frame / length
        // Reuse the result within a meter block. Seeking or playing into a new block
        // requests a fresh measurement and cancels the previous one.
        let settings = MeterProfile(.source, editor.defaults)
        guard block != current || profile != settings else { return }
        if profile != settings {
            reset()
            profile = settings
        }
        block = current
        measurement?.cancel()
        let selected = editor.selectedChannels
        let range = settings.measuredRange(at: frame, count: clip.frameCount, rate: clip.sampleRate)
        measurement = Task { [weak self, weak editor] in
            let measured = await ChannelLevels.measure(clip, channels: selected, range: range, profile: settings)
            guard let self, let editor, !Task.isCancelled else { return }
            levels = measured
            let now = ProcessInfo.processInfo.systemUptime
            let loudest = measured.max { $0.value < $1.value }?.channel
            for level in measured {
                held[level.channel, default: MeterHold()].update(level.value, overloaded: level.peak >= 1, at: now, profile: settings)
                editor.speech.reportMeter(peak: level.peak, name: "Channel \(level.channel + 1)",
                                          state: editor.speechState, includeLevel: level.channel == loudest,
                                          reading: settings.label(level.value))
            }
        }
    }
}
