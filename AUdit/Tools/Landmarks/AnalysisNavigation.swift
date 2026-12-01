import Foundation

extension AnalysisRequest {
    var title: String {
        switch self {
        case .words(let text): "Find words “\(text)”"
        case .topic(let text): "Find topic “\(text)”"
        case .sound(let text): "Find sound “\(text)”"
        case .loudest(let channel): "Find loudest passage" + (channel.map { " on channel \($0 + 1)" } ?? "")
        case .downbeat: "Move to the next downbeat"
        case .vocal: "Move to the next vocal entry"
        case .bars(let count): "Select \(count) bars"
        case .loopPhrase: "Loop the musical phrase"
        case .chapters: "Suggest chapter markers"
        case .describe: "Describe the selection"
        case .compare: "Compare channels"
        }
    }
}

extension AnalysisWorkspace {
    func apply(_ proposal: AnalysisRequest) {
        synchronize()
        guard current, !busy else { return }
        switch proposal {
        case .words(let text):
            if results.captions.contains(where: { $0.kind == .transcript }) {
                kind = .word; query = text
            } else { method = .transcript; run(.transcript, find: text) }
        case .sound(let text):
            if results.rows.contains(where: { $0.kind == .sound }) { kind = .sound; query = text }
            else { method = .sounds; run(.sounds, find: text) }
        case .topic(let text): method = .topic; run(.topic, topic: text)
        case .chapters: method = .chapters; run(.chapters)
        case .downbeat: jump(to: .bar)
        case .vocal: jump(to: .instrument, matching: "vocal")
        case .bars(let count): selectBars(count)
        case .loopPhrase:
            guard let phrase = passage(.phrase, at: source.position) else { status = "Analyse music to find a phrase at the playhead."; return }
            audition(phrase, loop: true)
        case .describe, .compare:
            method = .quality; markedOnly = !source.selection.isEmpty
            if proposal == .compare { channel = nil; synchronize() }
            measurement = .recordingQuality; tab = .measurements; run(.quality)
        case .loudest(let requestedChannel):
            channel = requestedChannel; synchronize()
            method = .strongest
            run(.strongest)
        }
    }

    func jump(to kind: AnalysisKind, matching text: String? = nil) {
        guard current else { return }
        // Search the underlying analysis rows so a temporary filter in the browser cannot suppress a musical
        // navigation target.
        let candidates = results.rows.filter { row in row.kind == kind && (text.map { row.title.localizedStandardContains($0) } ?? true) }
        guard let row = candidates.filter({ $0.range.lowerBound > source.position }).min(by: { $0.range.lowerBound < $1.range.lowerBound }) else {
            status = "No later \(text ?? kind.label) finding."; return
        }
        query = ""; self.kind = kind; selectedID = row.id
        source.seek(row.range.lowerBound, track: row.trackID ?? track, channel: row.channel ?? channel)
        status = row.accessibleTitle(rate: source.rate)
    }

    func passage(_ kind: AnalysisKind, at position: Int) -> AnalysisFinding? {
        results.rows.filter { $0.kind == kind && $0.range.contains(position) }.min { $0.range.count < $1.range.count }
    }

    func bars(_ count: Int) -> Range<Int>? {
        let bars = results.rows.filter { $0.kind == .bar }.sorted { $0.range.lowerBound < $1.range.lowerBound }
        guard count > 0, let index = bars.firstIndex(where: { $0.range.contains(source.position) }),
              count <= bars.count - index else { return nil }
        let block = bars[index..<(index + count)]
        // A bar-count selection needs consecutive complete bars. Partial bars cannot stand in for a
        // full requested interval.
        guard block.allSatisfy({ $0.isCompleteBar != false }),
              zip(block, block.dropFirst()).allSatisfy({ $0.range.upperBound == $1.range.lowerBound }) else { return nil }
        // Older saved analyses only have a measured closing boundary when a following downbeat is present.
        let last = index + count - 1
        if bars[last].isCompleteBar == nil,
           !(last + 1 < bars.count && bars[last + 1].range.lowerBound == bars[last].range.upperBound) { return nil }
        return bars[index].range.lowerBound..<bars[index + count - 1].range.upperBound
    }

    func selectBars(_ count: Int) {
        guard let range = bars(count) else { status = "This passage has fewer than \(count) consecutive analysed bars."; return }
        source.setSelection(range, track: track, channel: channel)
        status = "\(count) bars selected"
    }

    func canEditAudio(_ command: EditorCommand) -> Bool {
        guard current, !busy, let selected, !selected.range.isEmpty else { return false }
        let channel = selected.channel ?? channel
        if let waveform = source.waveform, let channel, !(0..<waveform.clip.channelCount).contains(channel) { return false }
        if let timeline = source.timeline {
            guard let id = selected.trackID ?? track, let target = timeline.project.tracks.first(where: { $0.id == id }),
                  !target.locked, target.regions.contains(where: { ($0.start..<$0.end).overlaps(selected.range) }) else { return false }
            if channel != nil && command == .cut { return false }
            if let channel, !(0..<(timeline.project.format(of: target) == .mono ? 1 : 2)).contains(channel) { return false }
        }
        return true
    }

    func editAudio(_ command: EditorCommand) {
        guard canEditAudio(command), let selected else { return }
        let channel = selected.channel ?? channel
        stopPreview()
        source.stop()
        // Apply the finding's scope before checking and dispatching the normal editor command. The command
        // then uses the same range, channel, and track rules as other editing entry points.
        source.setSelection(selected.range, track: selected.trackID ?? track)
        if let editor = source.waveform {
            editor.setChannelScope(channel.map { IndexSet(integer: $0) })
            guard editor.canPerform(command) else { return }
            if let effect = command.effectDefinition { EffectWindows.show(effect, editor: editor) }
            else { editor.perform(command) }
        } else if let timeline = source.timeline {
            timeline.passageChannel = channel == nil || timeline.selectedTrack.map { timeline.project.format(of: $0) == .mono } == true ? .both : (channel == 0 ? .left : .right)
            guard timeline.canPerform(command) else { return }
            _ = timeline.perform(command)
        }
        synchronize()
    }

    func place(_ edge: AnalysisEdge) {
        guard current, !busy, let row = selected else { return }
        let range = row.range, previous = source.selection
        let sourceTrack = row.trackID ?? track
        let sourceChannel = row.channel ?? channel
        // Setting only one bracket preserves the opposite one unless they would cross. Use the corresponding
        // file boundary in that case so the result remains a valid selection.
        switch edge {
        case .start:
            let finish = range.lowerBound > previous.upperBound ? source.duration : previous.upperBound
            source.setSelection(range.lowerBound..<finish, track: sourceTrack, channel: sourceChannel)
        case .finish:
            let start = range.upperBound < previous.lowerBound ? 0 : previous.lowerBound
            source.setSelection(start..<range.upperBound, track: sourceTrack, channel: sourceChannel)
        case .both: source.setSelection(range, track: sourceTrack, channel: sourceChannel)
        case .playhead: source.seek(range.lowerBound, track: sourceTrack, channel: sourceChannel)
        }
        status = edge.rawValue + " · " + row.accessibleTitle(rate: source.rate)
    }
}

enum AnalysisEdge: String { case start = "Set Start", finish = "Set Finish", both = "Select Range", playhead = "Move Playhead" }

enum PassageLoudness {
    /// Compare mean-square level in overlapping windows, including the final window.
    @concurrent static func strongest(_ clip: AudioClip, range: Range<Int>, seconds: Double = 0.4) async throws -> AnalysisFinding {
        guard (0.05...10).contains(seconds), !range.isEmpty, range.lowerBound >= 0, range.upperBound <= clip.frameCount else { throw AudioEditError.invalidRange }
        let width = min(range.count, max(1, Int((seconds * clip.sampleRate).rounded())))
        let hop = max(1, width / 4)
        var ring = [Double](repeating: 0, count: width), total = 0.0, best = -1.0, start = range.lowerBound
        for base in stride(from: range.lowerBound, to: range.upperBound, by: 4096) {
            try Task.checkCancellation()
            let count = min(4096, range.upperBound - base)
            let input = clip.interleaved(base..<(base + count))
            for i in 0..<count {
                let offset = base - range.lowerBound + i, slot = offset % width
                var power = 0.0
                for c in 0..<clip.channelCount {
                    let value = input[i * clip.channelCount + c]
                    if value.isFinite { power += value * value }
                }
                // Subtract the outgoing frame as the new one enters the ring. This updates the overlapping window in
                // constant time per sample frame and carries its state over read-block boundaries.
                total += power - ring[slot]; ring[slot] = power
                let end = offset + 1
                // | end == range.count, total > best {|Evaluate complete windows at quarter-width steps and always
                // include the final complete window, even when the selected range ends between steps.
                if end >= width, (end - width).isMultiple(of: hop) || end == range.count, total > best {
                    best = total; start = range.lowerBound + end - width
                }
            }
        }
        guard best > 0 else { throw ToolFailure.problem("The chosen passage contains no measurable signal.") }
        let db = 10 * log10(best / Double(width) / Double(clip.channelCount))
        return .init(kind: .measurement, range: start..<(start + width), title: "Loudest passage", detail: db.formatted(.number.precision(.fractionLength(2))) + " dBFS RMS")
    }
}
