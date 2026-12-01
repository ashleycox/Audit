import Foundation

extension EditorSession {
    func openCutMeasurements() {
        let source = clip, range = selection, channels = selectedChannels
        let context = TransportPreferences.cutPreviewFrames(rate: clip.sampleRate, defaults: defaults)
        let ripple = defaults.object(forKey: "closeGapAfterDelete") as? Bool ?? true
        let settings = CutMeasurementSettings(defaults: defaults)
        navigation.cutMeasurement = {
            let start = range.lowerBound - min(range.lowerBound, context.before)
            let end = range.upperBound + min(source.frameCount - range.upperBound, context.after)
            let dry = try await ChannelEditing.selected(source.sliced(start..<end), channels: channels)
            let local = (range.lowerBound - start)..<(range.upperBound - start)
            let gap = try AudioClip.silence(frames: ripple ? 0 : local.count, sampleRate: dry.sampleRate, channels: dry.channelCount)
            let edit = try dry.replacing(local, with: gap)
            let joins = ripple ? [local.lowerBound] : [local.lowerBound, local.upperBound]
            return try await PreviewMeasurements.measure(original: dry, processed: edit, includeLoudness: settings.loudness,
                                                         joins: joins, joinThreshold: settings.threshold, channels: channels.map { $0 + 1 })
        }
        navigation.dialog = .cutMeasurements
    }
}

extension TimelineSession {
    func openCutMeasurements(allTracks: Bool) {
        let project = project
        let selection = selection
        let targets = targets(all: allTracks)
        let ripple = closesGapAfterDelete
        let context = TransportPreferences.cutPreviewFrames(rate: rate, defaults: defaults)
        let settings = CutMeasurementSettings(defaults: defaults)
        let check = pluginCheck
        cutMeasurement = {
            let unavailable = try await check?.value ?? []
            // Compare the current mix with a rendered edit using a playback snapshot, leaving the
            // project and undo stack untouched.
            return try await Self.measureCut(project.playbackSnapshot(omitting: unavailable), selection: selection, tracks: targets,
                                             ripple: ripple, context: context, settings: settings)
        }
        navigationDialog = .cutMeasurements
    }

    @concurrent private static func measureCut(_ original: TimelineProject, selection: Range<Int>, tracks: Set<UUID>,
                                               ripple: Bool, context: (before: Int, after: Int),
                                               settings: CutMeasurementSettings) async throws -> PreviewMeasurements {
        var edited = original
        try edited.delete(selection, in: tracks, closeGap: ripple)
        let start = selection.lowerBound - min(selection.lowerBound, context.before)
        let end = selection.upperBound + min(Int.max - selection.upperBound, context.after)
        let join = min(selection.lowerBound, edited.duration)
        let editFinish = ripple ? join : min(selection.upperBound, edited.duration)
        let editEnd = editFinish + min(Int.max - editFinish, context.after)
        let editedStart = join - min(join, context.before)
        let dry = try await TimelineMixer.renderPreview(original, within: start..<end)
        let processed = try await TimelineMixer.renderPreview(edited, within: editedStart..<editEnd)
        let joins = ripple ? [join - editedStart] : [join - editedStart, editFinish - editedStart]
        return try await PreviewMeasurements.measure(original: dry, processed: processed, includeLoudness: settings.loudness,
                                                     joins: joins, joinThreshold: settings.threshold)
    }
}

private struct CutMeasurementSettings: Sendable {
    let loudness: Bool
    let threshold: Double

    init(defaults: UserDefaults) {
        loudness = defaults.object(forKey: PreviewMeasurements.loudnessKey) as? Bool ?? true
        let saved = defaults.object(forKey: PreviewMeasurements.joinKey) as? Double ?? -24
        threshold = saved.isFinite ? min(0, max(-80, saved)) : -24
    }
}
