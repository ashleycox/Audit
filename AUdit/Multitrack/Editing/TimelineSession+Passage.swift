import AppKit

@MainActor
final class ProjectEffectTarget {
    weak var session: TimelineSession?
    let revision: UUID
    let passage: TimelinePassage
    let summary: String
    let channelCounts: Set<Int>

    init(session: TimelineSession) {
        self.session = session
        revision = session.revision
        passage = TimelinePassage(project: session.project, trackIDs: session.selectedTracks,
                                  range: session.selection, channel: session.passageChannel)
        summary = session.passageTargetSummary
        let target = passage
        channelCounts = Set(target.tracks.compactMap { try? target.channelIndices(on: $0).count })
    }

    func apply(name: String, transform: @escaping @Sendable (AudioClip) async throws -> AudioClip) {
        guard let session, session.editingAvailable, revision == session.revision else {
            session?.errorMessage = "The project changed. Reopen the effect for the current passage."
            return
        }
        let passage = self.passage, revision = self.revision
        session.busy = true
        session.operation = WorkingFolders.task(in: session.defaults) { [weak session] in
            defer { session?.busy = false }
            do {
                let result = try await passage.applying(name: name, transform: transform)
                try Task.checkCancellation()
                // The transform runs asynchronously. Recheck the originating revision before
                // replacing any regions with its output.
                guard let session, revision == session.revision else { return }
                let previous = session.selection, head = session.position
                if session.commit(result.project, action: name) {
                    session.finishEdit(.effect, previous: previous, head: head, result: result.selected, cursor: session.position)
                }
            } catch is CancellationError {} catch { session?.errorMessage = error.localizedDescription }
        }
    }
}

extension TimelineSession {
    var passageTargetSummary: String {
        let tracks = project.tracks.filter { selectedTracks.contains($0.id) }
        let names = tracks.count > 2 ? "\(tracks.count) tracks" : tracks.map(\.name).joined(separator: ", ")
        guard !names.isEmpty else { return "No tracks selected" }
        return names + " · " + (passageChannel == .both && tracks.contains { project.format(of: $0) == .mono } ? "All channels" : passageChannel.title)
    }

    func canProcessPassage(_ command: EditorCommand) -> Bool? {
        let effect = command.passageEffect
        let partialClipboard = passageChannel != .both && (command == .copy || command == .mute)
        guard partialClipboard || effect != nil || [.applySelectionPlugins, .copyNoiseProfile, .editEffectChain, .editLeftChannel, .editRightChannel, .allChannels].contains(command) else { return nil }
        let tracks = project.tracks.filter { selectedTracks.contains($0.id) }
        guard editingAvailable, !tracks.isEmpty else { return false }
        switch command {
        case .editLeftChannel, .editRightChannel: return tracks.allSatisfy { project.format(of: $0) == .stereo }
        case .allChannels: return true
        default: break
        }
        guard !selection.isEmpty else { return false }
        let affected = tracks.filter { track in track.regions.contains { selection.overlaps($0.start..<$0.end) } }
        guard !affected.isEmpty else { return false }
        if command == .copyNoiseProfile { return tracks.count == 1 }
        if command == .copy { return true }
        guard tracks.allSatisfy({ !$0.locked }) else { return false }
        guard let effect else { return true }
        return !effect.changesFormat && affected.allSatisfy {
            effect.supports(channels: passageChannel == .both && project.format(of: $0) == .stereo ? 2 : 1)
        }
    }

    @discardableResult
    func performPassageCommand(_ command: EditorCommand, in parent: NSWindow? = NSApp.mainWindow, defaults: UserDefaults? = nil) -> Bool {
        guard canProcessPassage(command) == true else { return false }
        switch command {
        case .editLeftChannel: passageChannel = .left
        case .editRightChannel: passageChannel = .right
        case .allChannels: passageChannel = .both
        case .mute:
            ProjectEffectTarget(session: self).apply(name: command.title) {
                try AudioClip.silence(frames: $0.frameCount, sampleRate: $0.sampleRate, channels: $0.channelCount)
            }
        case .copy: copyPassageChannels()
        default: openPassage(command, in: parent, defaults: defaults ?? self.defaults)
        }
        return true
    }

    private func copyPassageChannels() {
        let target = ProjectEffectTarget(session: self)
        let passage = target.passage
        let write = AudioClipboard.shared.beginWrite()
        busy = true
        operation = WorkingFolders.task(in: defaults) { [weak self] in
            defer { self?.busy = false }
            do {
                var media = [UUID: AudioClip]()
                var tracks = [[TimelineRegion]]()
                for track in passage.project.tracks where passage.trackIDs.contains(track.id) {
                    let audio = try await passage.dry(track, within: passage.range)
                    let copy = try await ChannelEditing.selected(audio, channels: passage.channelIndices(on: track))
                    let id = UUID()
                    media[id] = copy
                    tracks.append([TimelineRegion(asset: id, name: track.name, start: 0, source: 0..<copy.frameCount)])
                }
                try Task.checkCancellation()
                guard self?.revision == target.revision else { return }
                let contents = TimelineClipboard(tracks: tracks, media: media, frames: passage.range.count, rate: passage.project.sampleRate)
                AudioClipboard.shared.finish(media.count == 1 ? media.values.first : nil, timeline: contents, for: write)
            } catch is CancellationError {} catch { self?.errorMessage = error.localizedDescription }
        }
    }

    private func openPassage(_ command: EditorCommand, in parent: NSWindow?, defaults: UserDefaults) {
        let target = ProjectEffectTarget(session: self), passage = target.passage
        guard let first = passage.tracks.first else { return }
        let audioWrite = command == .copyNoiseProfile ? AudioClipboard.shared.beginWrite() : nil
        if command == .applySelectionPlugins || command == .editEffectChain { halt() }
        busy = true
        operation = WorkingFolders.task(in: defaults) { [weak self, weak parent] in
            defer { self?.busy = false }
            do {
                let source = try await passage.dry(first, within: passage.range)
                let channels = try passage.channelIndices(on: first)
                try Task.checkCancellation()
                guard let self, revision == target.revision else { return }
                if let audioWrite {
                    let profile = try await ChannelEditing.selected(source, channels: channels)
                    try Task.checkCancellation()
                    guard revision == target.revision else { return }
                    if AudioClipboard.shared.finish(profile, for: audioWrite) { speech.speak("Noise profile copied") }
                    return
                }
                guard let parent else { return }
                let prefix = try AudioClip.silence(frames: passage.range.lowerBound, sampleRate: source.sampleRate, channels: source.channelCount)
                let input = try prefix.replacing(prefix.frameCount..<prefix.frameCount, with: source)
                let editor = EditorSession(clip: input, displayName: first.name, speech: speech.forAnotherEditor(), defaults: defaults)
                editor.projectTarget = target
                editor.select(passage.range)
                editor.navigation.channelScope = channels.count == source.channelCount ? nil : IndexSet(channels)
                if let effect = command.passageEffect {
                    EffectWindows.show(effect, editor: editor, in: parent)
                } else if command == .editEffectChain {
                    EffectChainWindow.show(editor, in: parent)
                } else {
                    let preview = PluginAudition(audio: source, channels: channels, target: target.summary, passage: passage,
                                                 playhead: position - passage.range.lowerBound, options: EffectPreviewOptions(defaults: defaults))
                    PluginWindows.shared.edit([], title: "Selection Plug-in Chain", owner: analysisDocument, preview: preview, defaults: defaults) { chain in
                        guard !chain.isEmpty else { return }
                        target.apply(name: "Selection Plug-in Chain") { try await PluginRenderer.render($0, inserts: chain) }
                    }
                }
            } catch is CancellationError {} catch { self?.errorMessage = error.localizedDescription }
        }
    }
}

private extension EditorCommand {
    var passageEffect: EffectDefinition? {
        switch self {
        case .changeVolume: .basic(.gain)
        case .normalize: .basic(.normalize)
        case .noiseReduction: .basic(.noise)
        case .trimSilence: .catalog(.trimSilence)
        default: effectDefinition
        }
    }
}
