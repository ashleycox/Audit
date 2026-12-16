import Foundation

extension EditorSession {
    func addMarker(at frame: Int) {
        // A marker may sit at the boundary after the final sample. Use a closed range here even
        // though audio slices use half-open ranges.
        guard !isBusy, clip.frameCount > 0, (0...clip.frameCount).contains(frame), !cues.contains(frame) else { return }
        let markers = clip.cuePoints + [.init(frame: frame, name: "")]
        setCuePoints(markers.sorted { $0.frame < $1.frame }, lastMarker: frame)
        speech.report(.markerAdded, state: speechState, text: speech.markerAddedText(frame: frame, rate: clip.sampleRate))
    }

    var suggestedMarkerSelection: Range<Int>? {
        guard let first = cues.first, let last = cues.last, first < last else { return nil }
        let start = cues.last { $0 <= selection.lowerBound && $0 < last } ?? first
        let finish = cues.first { $0 > start && $0 >= selection.upperBound } ?? last
        return start..<finish
    }

    func canSelectBetweenMarkers(start: Int, finish: Int) -> Bool {
        !isBusy && start < finish && cues.contains(start) && cues.contains(finish)
    }

    @discardableResult func selectBetweenMarkers(start: Int, finish: Int) -> Bool {
        guard canSelectBetweenMarkers(start: start, finish: finish) else { return false }
        select(start..<finish)
        return true
    }

    func canUseMarker(at frame: Int) -> Bool { !isBusy && clip.frameCount > 0 && cues.contains(frame) }

    func goToMarker(at frame: Int) {
        guard canUseMarker(at: frame) else { return }
        seek(to: frame)
        if frame < visibleRange.lowerBound || frame > visibleRange.upperBound {
            let span = visibleRange.count
            let start = min(clip.frameCount - span, max(0, frame - span / 2))
            setVisibleRange(start..<(start + span))
        }
    }

    func adjacentMarker(to frame: Int, forward: Bool) -> Int? {
        let atOrAfter = markerIndex(atOrAfter: frame)
        let index = forward ? atOrAfter + (cues.indices.contains(atOrAfter) && cues[atOrAfter] == frame ? 1 : 0) : atOrAfter - 1
        return cues.indices.contains(index) ? cues[index] : nil
    }

    func auditionAroundMarker(at frame: Int) {
        guard canUseMarker(at: frame) else { return }
        let context = AuditionContext(.marker, defaults)
        let span = context.span(around: frame..<frame, in: 0..<clip.frameCount, rate: clip.sampleRate)
        guard !span.range.isEmpty else { return }
        play(rate: navigation.normalRate, from: span.range.lowerBound, until: span.range.upperBound,
             sequence: try? context.sequence(for: span.range, rate: clip.sampleRate))
        if let message = span.message { speech.speak(message) }
    }

    func editMarker(at frame: Int) {
        guard canUseMarker(at: frame) else { return }
        navigation.dialog = .cue(frame)
    }

    func deleteMarker(at frame: Int) {
        guard canUseMarker(at: frame) else { return }
        setCuePoints(clip.cuePoints.filter { $0.frame != frame }, action: "Delete Marker")
    }

    func setSelectionBoundary(atMarker frame: Int, start: Bool) {
        guard canUseMarker(at: frame) else { return }
        if start {
            select(frame..<(frame > selection.upperBound ? clip.frameCount : selection.upperBound))
        } else {
            select((frame < selection.lowerBound ? 0 : selection.lowerBound)..<frame)
        }
        speech.didMark(start: start, frame: frame, rate: clip.sampleRate, state: speechState)
    }

    func markerName(at frame: Int) -> String? {
        let index = markerIndex(atOrAfter: frame)
        guard cues.indices.contains(index), cues[index] == frame else { return nil }
        return clip.cuePoints[index].displayName
    }

    func markers(visibleIn range: Range<Int>) -> ArraySlice<AudioClip.Cue> {
        let start = markerIndex(atOrAfter: range.lowerBound)
        let end = markerIndex(atOrAfter: range.upperBound)
        let upper = cues.indices.contains(end) && cues[end] == range.upperBound ? end + 1 : end
        return clip.cuePoints[start..<upper]
    }

    func nearestMarker(to frame: Int, within radius: Int, visibleIn range: Range<Int>? = nil) -> Int? {
        let lower = range?.lowerBound ?? 0
        let upper = range?.upperBound ?? clip.frameCount
        guard (0...clip.frameCount).contains(frame) else { return nil }
        let index = markerIndex(atOrAfter: min(upper, max(lower, frame)))
        var nearest: Int?
        for candidateIndex in [index - 1, index] where cues.indices.contains(candidateIndex) {
            let candidate = cues[candidateIndex]
            guard (lower...upper).contains(candidate), abs(candidate - frame) <= radius else { continue }
            if let nearest, abs(nearest - frame) <= abs(candidate - frame) { continue }
            nearest = candidate
        }
        return nearest
    }

    // Find the insertion point in sorted marker frames so visible and nearby queries can avoid
    // scanning the entire list.
    private func markerIndex(atOrAfter frame: Int) -> Int {
        var low = 0
        var high = cues.count
        while low < high {
            let mid = low + (high - low) / 2
            if cues[mid] < frame { low = mid + 1 }
            else { high = mid }
        }
        return low
    }
}

extension AudioClip.Cue {
    var displayName: String? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
