import Foundation

/// All channels share a time axis. Length-changing edits to a subset preserve every
/// unaffected channel at its original frame and pad the shorter set at the end.
enum ChannelEditing {
    static func replacing(in source: AudioClip, channels: [Int], range: Range<Int>, with audio: AudioClip) throws -> AudioClip {
        guard audio.sampleRate == source.sampleRate, audio.channelCount == channels.count,
              range.lowerBound >= 0, range.upperBound <= source.frameCount else { throw AudioEditError.incompatibleFormat }
        guard !channels.isEmpty, Set(channels).count == channels.count,
              channels.allSatisfy({ (0..<source.channelCount).contains($0) }) else { throw AudioEditError.invalidRange }
        if channels == Array(0..<source.channelCount) { return try source.replacing(range, with: audio) }
        // A length-preserving edit can replace just the selected channels within the existing
        // interval.
        if range.count == audio.frameCount {
            let changed = try source.sliced(range).replacingChannels(channels, with: audio)
            return try source.replacing(range, with: changed)
        }
        let start = range.lowerBound
        let tail = source.sliced(start..<source.frameCount)
        let targetTail = try tail.selectingChannels(channels)
        let edited = try targetTail.replacing(0..<range.count, with: audio)
        let count = max(tail.frameCount, edited.frameCount)
        let combined = try padded(tail, to: count).replacingChannels(channels, with: padded(edited, to: count))
        var result = try source.replacing(start..<source.frameCount, with: combined)
        result.cuePoints = source.cuePoints
        result.namedRanges = source.namedRanges
        return result
    }

    // Channel splices may change the edited channels' length. Extend shorter channels with silence
    // to keep a shared frame count.
    private static func padded(_ input: AudioClip, to count: Int) throws -> AudioClip {
        if count == input.frameCount { return input }
        let silence = try AudioClip.silence(frames: count - input.frameCount, sampleRate: input.sampleRate, channels: input.channelCount)
        return try input.replacing(input.frameCount..<input.frameCount, with: silence)
    }

    @concurrent static func selected(_ input: AudioClip, channels: [Int]) async throws -> AudioClip {
        try input.selectingChannels(channels)
    }

    @concurrent static func profile(_ profile: AudioClip?, channels: [Int], sourceCount: Int) async throws -> AudioClip? {
        guard let profile, profile.channelCount == sourceCount, channels.count < sourceCount else { return profile }
        return try profile.selectingChannels(channels)
    }

    @concurrent static func audition(_ result: AudioClip, channels: [Int], sourceCount: Int, alongside original: AudioClip? = nil) async throws -> AudioClip {
        guard channels.count < sourceCount else { return result }
        let bed: AudioClip
        // For a partial-channel audition, use the untouched channels from the original when
        // available. An isolated audition uses a silent bed.
        if let original {
            guard original.channelCount == sourceCount, original.sampleRate == result.sampleRate else { throw AudioEditError.incompatibleFormat }
            bed = try padded(original.sliced(0..<min(original.frameCount, result.frameCount)), to: result.frameCount)
        } else {
            bed = try AudioClip.silence(frames: result.frameCount, sampleRate: result.sampleRate, channels: sourceCount)
        }
        return try bed.replacingChannels(channels, with: result)
    }

    @concurrent static func crossfade(_ original: AudioClip, clipboard: AudioClip, seconds: Double, rate: Double,
                                      channels: [Int], sourceCount: Int, before: Bool, equalPower: Bool) async throws -> AudioClip {
        var incoming = clipboard
        if clipboard.channelCount == sourceCount && channels.count < sourceCount { incoming = try clipboard.selectingChannels(channels) }
        incoming = try incoming.converted(toSampleRate: rate, channels: original.channelCount)
        // The requested blend can be no longer than the shorter clip. Measure that bound after
        // converting the clipboard to the destination format.
        let maximum = min(original.frameCount, incoming.frameCount)
        let target = seconds * rate
        guard target.isFinite, target >= 0, target <= Double(maximum) + 1 else { throw AudioEditError.invalidRange }
        let frames = min(maximum, Int(target.rounded()))
        return try AudioEffects.crossfade(before ? incoming : original, with: before ? original : incoming, frames: frames, equalPower: equalPower)
    }

    static func mix(_ original: AudioClip, with addition: AudioClip) throws -> AudioClip {
        guard original.channelCount == addition.channelCount, original.sampleRate == addition.sampleRate else {
            throw AudioEditError.incompatibleFormat
        }
        var mixed = try addition.processing { values, start in
            let count = values.count / addition.channelCount
            let other = original.interleaved(start..<(start + count))
            for index in other.indices { values[index] += other[index] }
        }
        mixed.cuePoints = original.cuePoints + addition.cuePoints
        return mixed
    }

    struct Edit: Sendable {
        let output: AudioClip
        let selected: Range<Int>
        var copied: AudioClip?
    }

    @concurrent static func render(_ original: AudioClip, channels: [Int], range: Range<Int>,
                                   transform: @Sendable (AudioClip) async throws -> AudioClip) async throws -> Edit {
        let input = try original.sliced(range).selectingChannels(channels)
        let result = try await transform(input)
        guard result.sampleRate == original.sampleRate else { throw AudioEditError.incompatibleFormat }
        let output = try replacing(in: original, channels: channels, range: range, with: result)
        return Edit(output: output, selected: range.lowerBound..<(range.lowerBound + result.frameCount))
    }

    @concurrent static func edit(_ command: EditorCommand, document: AudioClip, channels: [Int], range: Range<Int>,
                                 clipboard: AudioClip?, ripple: Bool) async throws -> Edit {
        let start = range.lowerBound
        switch command {
        case .cut, .deleteSelection, .mute:
            // Length-preserving cuts replace the selected samples with silence. Ripple edits use an
            // empty replacement.
            let silence = try AudioClip.silence(frames: (command == .mute || !ripple) ? range.count : 0,
                                                sampleRate: document.sampleRate, channels: channels.count)
            let copied = command == .cut ? try document.sliced(range).selectingChannels(channels) : nil
            return try Edit(output: replacing(in: document, channels: channels, range: range, with: silence),
                            selected: command == .mute ? range : start..<start, copied: copied)
        case .trim:
            return try await trim(document, channels: channels, selection: range, beginning: true, end: true)
        case .paste, .pasteFileStart, .pasteFileEnd, .pasteFinish, .replaceClipboard, .overwriteClipboard, .mixClipboard:
            guard let clipboard else { throw AudioEditError.invalidRange }
            var input = clipboard
            if clipboard.channelCount == document.channelCount { input = try clipboard.selectingChannels(channels) }
            input = try input.converted(toSampleRate: document.sampleRate, channels: channels.count)
            let at: Int
            switch command {
            case .pasteFileStart: at = 0
            case .pasteFileEnd: at = document.frameCount
            case .pasteFinish: at = range.upperBound
            default: at = start
            }
            var affected = at..<at
            if command == .replaceClipboard { affected = range }
            if command == .mixClipboard || command == .overwriteClipboard {
                // Limit the overwritten interval to existing samples. If the incoming clip extends
                // past EOF, the remaining frames extend the result.
                affected = at..<(at + min(document.frameCount - at, input.frameCount))
                if command == .mixClipboard {
                    let existing = try document.sliced(affected).selectingChannels(channels)
                    input = try mix(existing, with: input)
                }
            }
            return try Edit(output: replacing(in: document, channels: channels, range: affected, with: input),
                            selected: at..<(at + input.frameCount))
        default:
            throw AudioEditError.invalidParameter
        }
    }
}

extension EditorSession {
    var selectedChannels: [Int] {
        guard let requested = navigation.channelScope else { return Array(0..<clip.channelCount) }
        let valid = requested.intersection(IndexSet(integersIn: 0..<clip.channelCount))
        return valid.isEmpty ? Array(0..<clip.channelCount) : Array(valid)
    }

    var playbackChannelScope: IndexSet? {
        guard navigation.channelScope != nil else { return nil }
        let channels = selectedChannels
        return channels.count == clip.channelCount ? nil : IndexSet(channels)
    }

    var channelSummary: String {
        let chosen = selectedChannels
        if chosen.count == clip.channelCount { return chosen.count == 1 ? "Mono channel" : "All \(chosen.count) channels" }
        if clip.channelCount == 2, let channel = chosen.first { return channel == 0 ? "Left channel" : "Right channel" }
        return "Channels " + chosen.map { String($0 + 1) }.joined(separator: ", ")
    }

    func toggleChannel(_ channel: Int) {
        guard (0..<clip.channelCount).contains(channel), !isBusy else { return }
        var chosen = IndexSet(selectedChannels)
        if chosen.contains(channel) {
            guard chosen.count > 1 else { return }
            chosen.remove(channel)
        } else { chosen.insert(channel) }
        setChannelScope(chosen.count == clip.channelCount ? nil : chosen)
    }

    func setChannelScope(_ scope: IndexSet?) {
        guard navigation.channelScope != scope else { return }
        navigation.channelScope = scope
        resetMeter()
        resumePlayback()
    }

    func performChannelCommand(_ command: EditorCommand) -> Bool {
        switch command {
        case .selectChannels: navigation.dialog = .channels; return true
        case .allChannels: setChannelScope(nil); return true
        case .editLeftChannel: setChannelScope(IndexSet(integer: 0)); return true
        case .editRightChannel: setChannelScope(IndexSet(integer: 1)); return true
        case .toggleLeft: toggleChannel(0); return true
        case .toggleRight: toggleChannel(1); return true
        default: break
        }
        guard playbackChannelScope != nil else { return false }
        let source = clip, range = selection, channels = selectedChannels, revision = waveformRevision
        let clipboard = Self.clipboard
        let ripple = defaults.object(forKey: "closeGapAfterDelete") as? Bool ?? true
        switch command {
        case .copy:
            guard !range.isEmpty else { return true }
            let write = AudioClipboard.shared.beginWrite()
            runSelectionJob { [weak self] in
                let target = try await ChannelEditing.selected(source.sliced(range), channels: channels)
                try Task.checkCancellation()
                guard self?.waveformRevision == revision else { return }
                AudioClipboard.shared.finish(target, for: write)
            }
        case .cut, .deleteSelection, .mute, .trim, .paste, .pasteFileStart, .pasteFileEnd, .pasteFinish, .replaceClipboard, .mixClipboard, .overwriteClipboard:
            if [.cut, .deleteSelection, .mute, .trim].contains(command) && range.isEmpty { return true }
            if [.paste, .pasteFileStart, .pasteFileEnd, .pasteFinish, .replaceClipboard, .mixClipboard, .overwriteClipboard].contains(command) && clipboard == nil { return true }
            let state = speechState
            let wasPlaying = ["Playing", "Rewinding", "Fast-forwarding"].contains(transportLabel)
            let oldPosition = position
            let write = command == .cut ? AudioClipboard.shared.beginWrite() : nil
            runSelectionJob { [weak self] in
                let result = try await ChannelEditing.edit(command, document: source, channels: channels, range: range,
                                                           clipboard: clipboard, ripple: ripple)
                try Task.checkCancellation()
                guard let self, waveformRevision == revision else { return }
                let deleting = command == .deleteSelection || command == .cut
                let cursor = deleting && !wasPlaying && !range.contains(oldPosition) ? oldPosition : result.selected.lowerBound
                change(to: result.output, playhead: cursor, selected: result.selected, name: command.title,
                       family: .clipboardCommand(command), changedRange: deleting && !ripple ? range : result.selected)
                if let write, let copy = result.copied { AudioClipboard.shared.finish(copy, for: write) }
                if deleting { speech.didDelete(state: state, frames: range.count, ripple: ripple) }
            }
        default: return false
        }
        return true
    }
}
