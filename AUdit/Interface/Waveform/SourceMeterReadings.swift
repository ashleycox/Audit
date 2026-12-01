import Foundation
import Observation

@MainActor @Observable final class SourceMeterReadings {
    private(set) var levels = [ChannelLevels]()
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

    func update(_ editor: EditorSession, at frame: Int) {
        let clip = editor.clip
        let length = ChannelLevels.windowSize(for: clip.sampleRate)
        let current = frame / length
        // Reuse the result within a meter block. Seeking or playing into a new block
        // requests a fresh measurement and cancels the previous one.
        guard block != current else { return }
        block = current
        measurement?.cancel()
        let selected = editor.selectedChannels
        let start = min(clip.frameCount, current * length)
        measurement = Task { [weak self, weak editor] in
            let measured = await ChannelLevels.measure(clip, channels: selected,
                                                       range: start..<(start + min(length, clip.frameCount - start)))
            guard let self, let editor, !Task.isCancelled else { return }
            levels = measured
            let now = ProcessInfo.processInfo.systemUptime
            let seconds = editor.defaults.integer(forKey: "meterHoldSeconds")
            let loudest = measured.max { $0.peak < $1.peak }?.channel
            for level in measured {
                held[level.channel, default: MeterHold()].update(level.peak, at: now, seconds: seconds)
                editor.speech.reportMeter(peak: level.peak, name: "Channel \(level.channel + 1)",
                                          state: editor.speechState, includeLevel: level.channel == loudest)
            }
        }
    }
}
