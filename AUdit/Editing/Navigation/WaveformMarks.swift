import Foundation

/// The list is a snapshot at the pointer (or playhead). Moving one mark
/// must not remove it from the cycle or change which other marks it touches.
struct WaveformMark: Equatable {
    enum Target: Equatable {
        case playhead, start, finish, previewStart, previewFinish, cue(String), finding
    }
    let target: Target
    let original: Int
    var frame: Int

    var name: String {
        switch target {
        case .playhead: "Playhead"
        case .start: "Selection start"
        case .finish: "Selection finish"
        case .previewStart: "Preview start"
        case .previewFinish: "Preview finish"
        case .cue(let name): name.isEmpty ? "Marker" : "Marker \(name)"
        case .finding: "Finding highlight"
        }
    }

    var label: String { name + " · " + String(frame) }
}

struct WaveformMarkGroup {
    let revision: UInt64
    var marks: [WaveformMark]
    var index: Int
    var selected: WaveformMark { marks[index] }
}

extension EditorSession {
    /// A measurement describes the original samples. A movable highlight is a
    /// display offset for this finding only. Reports keep the measured range.
    var waveformHighlight: AnalysisHighlight? {
        guard defaults.object(forKey: "analysis.highlightFinding") as? Bool ?? true else { return nil }
        let model = AnalysisWindows.highlightModel(analysisDocument)
        guard let offset = navigation.findingOffset, offset.revision == waveformRevision,
              model?.selected?.range == offset.original else { return AnalysisHighlight(model: model) }
        return AnalysisHighlight(model: model, displayRange: offset.display)
    }

    func marks(near frame: Int) -> [WaveformMark] {
        let margin = Int(ceil(Double(visibleRange.count) * min(1, 6 / Double(max(1, navigation.waveformWidth)))))
        let lower = frame - min(frame, margin), upper = frame + min(clip.frameCount - frame, margin)
        var marks = [WaveformMark]()
        func include(_ target: WaveformMark.Target, _ position: Int) {
            if position >= lower && position <= upper {
                marks.append(.init(target: target, original: position, frame: position))
            }
        }
        include(.playhead, position)
        include(.start, selection.lowerBound)
        include(.finish, selection.upperBound)
        if let previewRange, defaults.object(forKey: "showPreviewRange") as? Bool ?? true {
            include(.previewStart, previewRange.lowerBound)
            include(.previewFinish, previewRange.upperBound)
        }
        for marker in markers(visibleIn: lower..<upper) { include(.cue(marker.name), marker.frame) }
        if let range = waveformHighlight?.range, range.lowerBound <= upper && range.upperBound >= lower {
            marks.append(.init(target: .finding, original: range.lowerBound, frame: range.lowerBound))
        }
        return marks
    }

    func chooseMark(near frame: Int, index: Int? = nil) {
        guard canPerform(.cycleWaveformMark) else { return }
        if index == nil, var group = navigation.markGroup, group.revision == waveformRevision {
            group.index = (group.index + 1) % group.marks.count
            navigation.markGroup = group
            speech.speak(group.selected.label)
        } else {
            let nearby = marks(near: min(clip.frameCount, max(0, frame)))
            let target = index ?? 0
            guard nearby.indices.contains(target) else { return }
            navigation.markGroup = .init(revision: waveformRevision, marks: nearby, index: target)
            speech.speak(nearby[target].label)
        }
    }

    /// Reject stale snapshots and crossed brackets. In particular, an
    /// occupied cue position cannot replace the other cue's name or disc index.
    func canMoveMark(_ mark: WaveformMark, to frame: Int) -> Bool {
        guard (0...clip.frameCount).contains(frame), canPerform(.cycleWaveformMark) else { return false }
        switch mark.target {
        case .playhead: return position == mark.frame
        case .start: return selection.lowerBound == mark.frame && frame <= selection.upperBound
        case .finish: return selection.upperBound == mark.frame && frame >= selection.lowerBound
        case .previewStart: return previewRange.map { $0.lowerBound == mark.frame && frame <= $0.upperBound } ?? false
        case .previewFinish: return previewRange.map { $0.upperBound == mark.frame && frame >= $0.lowerBound } ?? false
        case .cue(let name):
            guard markers(visibleIn: mark.frame..<mark.frame).first?.name == name else { return false }
            return frame == mark.frame || markers(visibleIn: frame..<frame).isEmpty
        case .finding:
            guard let range = waveformHighlight?.range else { return false }
            return range.lowerBound == mark.frame && frame <= clip.frameCount - range.count
        }
    }

    func moveSelectedMark(to frame: Int) {
        guard var group = navigation.markGroup, group.revision == waveformRevision else { return }
        let mark = group.selected
        guard canMoveMark(mark, to: frame) else { return }
        switch mark.target {
        case .playhead: seek(to: frame)
        case .start: select(frame..<selection.upperBound)
        case .finish: select(selection.lowerBound..<frame)
        case .previewStart: if let previewRange { setPreviewRange(frame..<previewRange.upperBound) }
        case .previewFinish: if let previewRange { setPreviewRange(previewRange.lowerBound..<frame) }
        case .cue(let name): editCue(at: mark.frame, to: frame, name: name)
        case .finding:
            guard let original = AnalysisWindows.highlightModel(analysisDocument)?.selected?.range else { return }
            navigation.findingOffset = (waveformRevision, original, frame..<(frame + original.count))
        }
        group.marks[group.index].frame = frame
        navigation.markGroup = group
        speech.speak(group.selected.label)
    }
}
