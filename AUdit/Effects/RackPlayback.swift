import Foundation
import Observation

/// A rack preview owns a listening copy. Keep it separate from the cached
/// materialisation used by playback, freeze, Save Rack and Render to Audio.
@MainActor @Observable final class RackPlayback {
    let transport: AuditionPlayback
    private(set) var status = ComparisonStatus()
    private(set) var original: Bool?
    @ObservationIgnored private var watch: Task<Void, Never>?

    init(player: any WaveformPlayback) { transport = AuditionPlayback(player) }

    func preparing(_ name: String) { status.preparing = name }

    func start(_ audio: AudioClip, label: String, range: Range<Int>, original: Bool, gain: String,
               follow: Bool, fallbackTime: Double?, loop: Bool) throws {
        try transport.start(audio, continuing: follow, loop: loop, fallbackTime: fallbackTime)
        watch?.cancel()
        self.original = original
        status.started(label, range: range, gain: gain, count: audio.frameCount)
        watch = Task { [weak self] in
            while self?.transport.player.isRunning == true {
                do { try await Task.sleep(for: .milliseconds(80)) } catch { return }
            }
            guard !Task.isCancelled else { return }
            self?.status.playing = nil
            self?.original = nil
        }
    }

    func stop() {
        watch?.cancel()
        transport.player.stop()
        original = nil
        status = ComparisonStatus()
    }
}

extension RackEditor {
    var active: Bool {
        guard !plan.bypassed else { return false }
        return plan.steps.contains { step in
            !step.bypassed && step.ranges.contains { $0.overlaps(listeningRange) }
        }
    }
    var renderable: Bool {
        !plan.bypassed && plan.steps.contains { !$0.bypassed } && settingsValid
    }
    var settingsValid: Bool {
        drafts.valid && (plan.bypassed || plan.steps.allSatisfy { $0.bypassed || $0.issue(rate: audio.sampleRate) == nil })
    }
    var contextLabel: String? {
        if target != nil { return "Preview with project mix" }
        if let editor, editor.selectedChannels.count < audio.channelCount { return "Preview with other channels" }
        return nil
    }
    var listeningRange: Range<Int> {
        let position: Int
        if let target { position = target.session.position - target.region.start + bounds.lowerBound }
        else { position = editor?.position ?? selection.lowerBound }
        let excerpt = EffectPreviewOptions(defaults: defaults).range(count: selection.count, rate: audio.sampleRate,
                                                                    playhead: position - selection.lowerBound)
        return (selection.lowerBound + excerpt.lowerBound)..<(selection.lowerBound + excerpt.upperBound)
    }

    var commitTitle: String {
        if plan.steps.isEmpty, audio.rack != nil { return "Restore Original" }
        if plan.frozen && audio.rack?.plan.frozen != true { return "Freeze Rack" }
        if !plan.frozen && audio.rack?.plan.frozen == true { return "Unfreeze Rack" }
        return "Save Rack"
    }

    var canSave: Bool {
        task == nil && settingsValid && plan != (audio.rack?.plan ?? RackPlan())
    }

    func stop() {
        task?.cancel()
        preview.stop()
        message = ""
    }

    /// Avoid a second render on a quick A/B switch, including effects
    /// with state or random elements. Never cache a partially rendered rack.
    func materialized(_ changes: RackPlan) async throws -> AudioClip {
        if let cache, changes == cache.plan { return cache.audio }
        let sound = try await changes.render(audio)
        try Task.checkCancellation()
        cache = (changes, sound)
        return sound
    }

    private func excerpt(_ source: AudioClip, within range: Range<Int>, context: Bool) async throws -> AudioClip {
        if let target, context {
            var mix = target.session.project
            guard target.session.revision == target.revision,
                  let t = mix.tracks.firstIndex(where: { $0.id == target.track }),
                  let r = mix.tracks[t].regions.firstIndex(where: { $0.id == target.region.id }) else {
                throw AudioEditError.invalidRange
            }
            let id = UUID()
            mix.assets[id] = source
            mix.tracks[t].regions[r].asset = id
            let start = target.region.start + (range.lowerBound - bounds.lowerBound)
            return try await TimelineMixer.render(mix, within: start..<(start + range.count))
        }
        let slice = source.sliced(range)
        guard !context, let editor, editor.selectedChannels.count < audio.channelCount else { return slice }
        let channels = editor.selectedChannels
        return try await ChannelEditing.audition(ChannelEditing.selected(slice, channels: channels),
                                                   channels: channels, sourceCount: audio.channelCount)
    }

    /// Measure the same range and channel context as playback, before
    /// applying any listening-only gain compensation.
    func measurement() -> PreviewMeasurementView.Work {
        let changes = plan, range = listeningRange, context = listening.context
        let loudness = defaults.object(forKey: PreviewMeasurements.loudnessKey) as? Bool ?? true
        let dry = audio.rack?.dry ?? audio
        return { [self] in
            let source = try await materialized(changes)
            try Task.checkCancellation()
            let original = try await excerpt(dry, within: range, context: context)
            let processed = try await excerpt(source, within: range, context: context)
            return try await PreviewMeasurements.measure(original: original, processed: processed, includeLoudness: loudness)
        }
    }

    func listen(original: Bool) {
        guard task == nil, original || (active && settingsValid) else { return }
        let range = listeningRange, options = listening, changes = plan
        guard !range.isEmpty else { return }
        editor?.halt()
        target?.session.halt()
        let previous = preview.transport.position
        let label = original ? "Original" : changes.frozen ? "Frozen rack" : "Rack"
        preview.preparing(label)
        message = ""
        task = WorkingFolders.task(in: defaults) { [self] in
            defer { task = nil }
            do {
                let dry = audio.rack?.dry ?? audio
                let source = original ? dry : try await materialized(changes)
                var sound = try await excerpt(source, within: range, context: options.context)
                var gain = original ? "Reference" : "No match"
                if !original && options.match {
                    let reference = try await excerpt(dry, within: range, context: options.context)
                    (sound, gain) = try await AuditionPlayback.matching(sound, to: reference, basis: options.basis)
                }
                try Task.checkCancellation()
                guard changes == plan else { throw AudioEditError.invalidRange }
                try preview.start(sound, label: label, range: range, original: original, gain: gain, follow: options.follow,
                                  fallbackTime: previous, loop: EffectPreviewOptions(defaults: defaults).loop)
            } catch {
                preview.stop()
                if !Task.isCancelled { message = error.localizedDescription }
            }
        }
    }
}
