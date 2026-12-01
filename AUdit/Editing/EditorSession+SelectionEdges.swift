import Foundation

extension EditorSession {
    func nudgeSelection(_ command: EditorCommand, visibleFrames: Int) {
        guard canPerform(command), let distance = command.edgeDistance else { return }
        let rate = clip.sampleRate
        let step = distance.frames(visible: visibleFrames, rate: rate, defaults: defaults)
        guard let nudge = SelectionNudge(command: command, selection: selection, distance: step,
                                         duration: clip.frameCount, rate: rate) else { return }
        select(nudge.selection)
        speech.didMark(start: nudge.start, frame: nudge.boundary, rate: rate, state: speechState)
        if auditionsSelectionNudges {
            play(rate: 1, from: nudge.audition.lowerBound, until: nudge.audition.upperBound, motion: .selectionNudge)
        }
    }

    func snapSelection(toZeroCrossings command: EditorCommand) {
        guard EditorCommand.snapBrackets.contains(command), let channel = zeroCrossingChannel else { return }
        let source = clip, range = selection, revision = waveformRevision, milliseconds = zeroCrossingMilliseconds
        runSelectionJob { [weak self] in
            let result = await Self.findZeroCrossings(command, source: source, selection: range,
                                                      channel: channel, milliseconds: milliseconds)
            try Task.checkCancellation()
            // The search was calculated against a particular selection and clip. Do not snap a
            // bracket the user moved during that search.
            guard let self, self.waveformRevision == revision, self.selection == range else { return }
            select((result.start ?? range.lowerBound)..<(result.finish ?? range.upperBound))
            var announcement: [String] = []
            if command != .snapFinishToZeroCrossing {
                announcement.append(result.start.map { speech.positionText("Selection start", frame: $0, rate: source.sampleRate) }
                    ?? "No eligible zero crossing near selection start")
            }
            if command != .snapStartToZeroCrossing {
                announcement.append(result.finish.map { speech.positionText("Selection finish", frame: $0, rate: source.sampleRate) }
                    ?? "No eligible zero crossing near selection finish")
            }
            speech.speak(announcement.joined(separator: ". "))
        }
    }

    @concurrent private static func findZeroCrossings(_ command: EditorCommand, source: AudioClip, selection: Range<Int>,
                                                      channel: Int, milliseconds: Double) async -> (start: Int?, finish: Int?) {
        func nearest(_ boundary: Int, within bounds: ClosedRange<Int>) -> Int? {
            SoundSearch.nearestZeroCrossing(in: source, near: boundary, channel: channel, milliseconds: milliseconds, within: bounds)
        }
        if selection.isEmpty, command == .snapBothBracketsToZeroCrossings {
            let frame = nearest(selection.lowerBound, within: 0...source.frameCount)
            return (frame, frame)
        }
        if command == .snapBothBracketsToZeroCrossings,
           let start = nearest(selection.lowerBound, within: 0...source.frameCount),
           let finish = nearest(selection.upperBound, within: 0...source.frameCount) {
            if start < finish { return (start, finish) }
            // Both edges can favour the same crossing. Keep the closest distinct pair.
            let earlierStart = nearest(selection.lowerBound, within: 0...(finish - 1))
            let laterFinish = nearest(selection.upperBound, within: (start + 1)...source.frameCount)
            switch (earlierStart, laterFinish) {
            case let (.some(earlier), .some(later)):
                let earlierMove = abs(earlier - selection.lowerBound) + abs(finish - selection.upperBound)
                let laterMove = abs(start - selection.lowerBound) + abs(later - selection.upperBound)
                return earlierMove <= laterMove ? (earlier, finish) : (start, later)
            case let (.some(earlier), .none): return (earlier, finish)
            case let (.none, .some(later)): return (start, later)
            case (.none, .none): break
            }
        }
        let separation = selection.isEmpty ? 0 : 1
        let start = command == .snapFinishToZeroCrossing ? nil : nearest(selection.lowerBound, within: 0...(selection.upperBound - separation))
        let lower = (start ?? selection.lowerBound) + separation
        let finish = command == .snapStartToZeroCrossing ? nil : nearest(selection.upperBound, within: lower...source.frameCount)
        return (start, finish)
    }
}
