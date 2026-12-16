import Foundation
import Observation

@MainActor
@Observable
final class EffectAudition {
    enum Mode { case original, processed, alternateNoiseOutput }
    var inContext = false
    var matchLoudness = false
    private struct Rendered: Sendable {
        let audio: AudioClip
        let input: AudioClip
        let output: AudioClip
    }
    // Cache renditions by listening mode. Control changes invalidate the cache, and only the
    // active render should replace playing audio.
    @ObservationIgnored private var cache: [Mode: Rendered] = [:]
    func invalidate() { cache.removeAll() }
    private(set) var mode: Mode?
    private(set) var error: String?
    private(set) var channelGains: [Double?] = []
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private let playback: AuditionPlayback
    private var player: any WaveformPlayback { playback.player }
    init(player: any WaveformPlayback = AudioTransport()) { playback = AuditionPlayback(player) }

    func stop() {
        invalidate()
        task?.cancel()
        task = nil
        player.stop()
        mode = nil
        channelGains = []
    }

    // Capture preview inputs before returning measurement work. The measurement view can run
    // its closure after the form's controls change.
    func comparison(editor: EditorSession, needsFullSelection: Bool,
                    render: @escaping @Sendable (AudioClip) async throws -> AudioClip) -> PreviewMeasurementView.Work {
        let clip = editor.clip, selection = editor.selection, channels = editor.selectedChannels
        let options = EffectPreviewOptions(defaults: editor.defaults)
        let offset = (editor.projectTarget?.session?.position ?? editor.position) - selection.lowerBound
        let passage = editor.projectTarget?.passage, context = inContext
        let loudness = editor.defaults.object(forKey: PreviewMeasurements.loudnessKey) as? Bool ?? true
        return {
            let input: AudioClip, output: AudioClip
            if let passage {
                input = try await passage.preview(inContext: context, original: true, name: "Original", options: options, playhead: offset) { $0 }
                output = try await passage.preview(inContext: context, original: false, name: "Preview", options: options, playhead: offset, transform: render)
            } else {
                let portion = options.range(count: selection.count, rate: clip.sampleRate, playhead: offset)
                let reference = clip.sliced((selection.lowerBound + portion.lowerBound)..<(selection.lowerBound + portion.upperBound))
                let original = try await ChannelEditing.selected(reference, channels: channels)
                input = try await ChannelEditing.audition(original, channels: channels, sourceCount: clip.channelCount,
                                                           alongside: context ? reference : nil)
                output = try await Self.waveformPreview(clip, selection: selection, excerpt: portion, channels: channels,
                                                        options: options, playhead: offset, inContext: context,
                                                        needsFullSelection: needsFullSelection, render: render).audio
            }
            return try await PreviewMeasurements.measure(original: input, processed: output, includeLoudness: loudness)
        }
    }

    /// Keep playing the previous result during a short burst of parameter
    /// changes. Only the most recent render may replace it or report an error.
    func play(_ mode: Mode, editor: EditorSession, needsFullSelection: Bool, refreshing: Bool = false, measureGain: Bool = false,
              render: @escaping @Sendable (AudioClip) async throws -> AudioClip) {
        // The effect sheet can be opened during playback. Do not let a
        // preview overlap the document or its originating project.
        if self.mode == nil {
            editor.halt()
            editor.projectTarget?.session?.halt()
        }
        let continuing = self.mode != nil
        let switchTime = playback.position
        if continuing { task?.cancel() } else { stop() }
        if refreshing { invalidate() }
        self.mode = mode
        error = nil
        let clip = editor.clip, selection = editor.selection, channels = editor.selectedChannels, count = clip.channelCount
        let options = EffectPreviewOptions(defaults: editor.defaults)
        let offset = (editor.projectTarget?.session?.position ?? editor.position) - selection.lowerBound
        let portion = options.range(count: selection.count, rate: clip.sampleRate, playhead: offset)
        let sampleRange = (selection.lowerBound + portion.lowerBound)..<(selection.lowerBound + portion.upperBound)
        let passage = editor.projectTarget?.passage, context = inContext
        task = Task {
            do {
                // Debounce a burst of parameter changes while the previous render plays.
                // Cancellation is checked again before publishing cached audio or updating
                // playback.
                if refreshing { try await Task.sleep(for: .milliseconds(160)) }
                let selected: AudioClip, result: AudioClip
                var preview: AudioClip
                if let cached = cache[mode] {
                    preview = cached.audio
                    selected = cached.input
                    result = cached.output
                } else {
                    if let passage {
                        preview = try await passage.preview(inContext: context, original: mode == .original, name: "Preview", options: options, playhead: offset, transform: render)
                        if measureGain {
                            selected = try await ChannelEditing.selected(clip.sliced(needsFullSelection ? selection : sampleRange), channels: channels)
                            result = try await render(selected)
                        } else {
                            selected = .empty
                            result = .empty
                        }
                    } else {
                        let rendered = try await Self.waveformPreview(clip, selection: selection, excerpt: portion, channels: channels,
                                                                      options: options, playhead: offset, inContext: context,
                                                                      needsFullSelection: needsFullSelection, render: render)
                        preview = rendered.audio
                        selected = rendered.input
                        result = rendered.output
                    }
                    // Match only the processed version and use a reference prepared with the
                    // same excerpt and mix context. Removed material remains directly
                    // audible at its own level.
                    if mode == .processed, matchLoudness {
                        let reference: AudioClip
                        if let a = cache[.original] { reference = a.audio }
                        else if let passage {
                            reference = try await passage.preview(inContext: context, original: true, name: "Original", options: options, playhead: offset) { $0 }
                        } else {
                            let portion = clip.sliced(sampleRange)
                            reference = try await ChannelEditing.audition(ChannelEditing.selected(portion, channels: channels), channels: channels,
                                                                         sourceCount: count, alongside: context ? portion : nil)
                        }
                        preview = try await AuditionPlayback.match(preview, to: reference)
                    }
                    try Task.checkCancellation()
                    cache[mode] = Rendered(audio: preview, input: selected, output: result)
                }
                try Task.checkCancellation()
                try playback.start(preview, continuing: continuing, loop: options.loop, fallbackTime: switchTime)
                while player.isRunning {
                    if measureGain {
                        let gains = await Self.measuredGains(input: selected, output: result, frame: player.currentFrame)
                        try Task.checkCancellation()
                        channelGains = gains
                    }
                    try await Task.sleep(for: .milliseconds(80))
                }
                guard !Task.isCancelled else { return }
                self.mode = nil
            } catch {
                guard !Task.isCancelled else { return }
                player.stop()
                self.error = error.localizedDescription
                self.mode = nil
            }
        }
    }

    @concurrent private static func waveformPreview(_ clip: AudioClip, selection: Range<Int>, excerpt: Range<Int>, channels: [Int],
                                                    options: EffectPreviewOptions, playhead: Int, inContext: Bool, needsFullSelection: Bool,
                                                    render: @Sendable (AudioClip) async throws -> AudioClip) async throws -> Rendered {
        // Render the whole target if the DSP depends on selection-relative behavior.
        // Otherwise render the excerpt directly, then bound the result to the requested
        // listening length.
        let processedStart = selection.lowerBound + (needsFullSelection ? 0 : excerpt.lowerBound)
        let processedEnd = needsFullSelection ? selection.upperBound : selection.lowerBound + excerpt.upperBound
        let input = try clip.sliced(processedStart..<processedEnd).selectingChannels(channels)
        let result = try await render(input)
        try Task.checkCancellation()
        var outputPlayhead = playhead
        if input.sampleRate != result.sampleRate && input.frameCount != result.frameCount {
            // Resample changes the frame count at the same time position. Playback Rate keeps the frame indices.
            let position = (Double(max(0, playhead)) / input.sampleRate * result.sampleRate).rounded()
            outputPlayhead = Int(exactly: position) ?? result.frameCount
        }
        let range = needsFullSelection ? options.range(count: result.frameCount, rate: result.sampleRate, playhead: outputPlayhead)
            : options.limit(count: result.frameCount, rate: result.sampleRate)
        let output = result.sliced(range)
        var bed: AudioClip?
        if inContext && channels.count < clip.channelCount {
            // An untouched channel keeps its original document position through cuts and tails.
            let available = clip.frameCount - processedStart
            let start = processedStart + min(available, range.lowerBound)
            let end = processedStart + min(available, range.upperBound)
            bed = clip.sliced(start..<end)
        }
        let audio = try await ChannelEditing.audition(output, channels: channels, sourceCount: clip.channelCount, alongside: bed)
        return Rendered(audio: audio, input: input.sliced(range), output: output)
    }

    @concurrent private static func measuredGains(input: AudioClip, output: AudioClip, frame: Int) async -> [Double?] {
        let end = min(min(input.frameCount, output.frameCount), max(0, frame) + 1), channels = input.channelCount
        guard end > 0, channels == output.channelCount else { return [] }
        let start = max(0, end - 256), before = input.interleaved(start..<end), after = output.interleaved(start..<end)
        var source = [Double](repeating: 0, count: channels), processed = source
        for i in before.indices {
            let ch = i % channels
            source[ch] += before[i] * before[i]; processed[ch] += after[i] * after[i]
        }
        return zip(source, processed).map { $0 > 1e-30 ? sqrt($1 / $0) : nil }
    }

}

extension EffectDefinition {
    func needsFullSelectionForPreview(_ values: [String: Double]) -> Bool {
        switch self {
        case .basic(.reverse), .basic(.fadeIn), .basic(.fadeOut), .basic(.normalize), .basic(.pan): true
        case .basic(.offset): (values["tracking"] ?? 0) == 0
        case .basic(.lowpass), .basic(.highpass): values["sweep"] == 1
        case .catalog(.bandpass), .catalog(.bandstop): values["rangeMode"] == 1 && values["sweep"] == 1
        // Noise tracking, delay and prediction depend on the audio leading
        // up to the preview range. Preview the same result as Apply.
        case .catalog(.adaptiveDenoise), .catalog(.reduceReverb), .catalog(.humRemoval),
             .catalog(.mouthClicks), .catalog(.restoreGaps): true
        case .catalog(.spectrum): values["dynamicSpectrum"] == 1
        case .catalog(.censor): values["censorSource"] == 4 || values["censorSource"] == 5 || (values["crossfade"] ?? 0) > 0
        case .catalog(.pitch): values["preserveTempo"] == 0
        case .basic(.noise): values["profile"] == 1
        case .basic(.echo), .basic(.reverb): values["tail"] == 1
        case .basic: false
        case .catalog(.shapeVolume), .catalog(.doppler), .catalog(.matchVolume), .catalog(.loudness), .catalog(.maxMatch),
             .catalog(.interpolate), .catalog(.trimSilence), .catalog(.silenceReduction), .catalog(.time),
             .catalog(.playbackRate), .catalog(.resample), .catalog(.voiceOver): true
        default: false
        }
    }
}
