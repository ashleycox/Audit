import Foundation

enum BlendMarker: String, CaseIterable, Identifiable, Sendable {
    case start = "Start", finish = "Finish", both = "Both"
    var id: Self { self }

    func positions(in selection: Range<Int>) -> [Int] {
        switch self {
        case .start: [selection.lowerBound]
        case .finish: [selection.upperBound]
        case .both: selection.isEmpty ? [selection.lowerBound] : [selection.lowerBound, selection.upperBound]
        }
    }

    func limit(in selection: Range<Int>, length: Int) -> Int {
        let positions = positions(in: selection)
        var available = positions.reduce(length) { min($0, $1, length - $1) }
        // When blending both ends, reserve at most half the selection for either blend so the two
        // regions cannot overlap.
        if positions.count == 2 { available = min(available, selection.count / 2) }
        return max(0, available)
    }
}

extension ChannelEditing {
    @concurrent static func trim(_ document: AudioClip, channels: [Int], selection: Range<Int>,
                                 beginning: Bool, end: Bool) async throws -> Edit {
        guard beginning || end, selection.lowerBound >= 0, selection.upperBound <= document.frameCount else {
            throw AudioEditError.invalidRange
        }
        let first = beginning ? selection.lowerBound : 0, last = end ? selection.upperBound : document.frameCount
        // Trim the clip and translate the selection only for a whole-sound edit. Individual
        // channels must keep the timeline shared with untouched channels.
        if channels == Array(0..<document.channelCount) {
            return Edit(output: document.sliced(first..<last), selected: (selection.lowerBound - first)..<(selection.upperBound - first))
        }
        var result = document
        for range in [0..<first, last..<document.frameCount] where !range.isEmpty {
            try Task.checkCancellation()
            let silence = try AudioClip.silence(frames: range.count, sampleRate: document.sampleRate, channels: channels.count)
            result = try replacing(in: result, channels: channels, range: range, with: silence)
        }
        result.cuePoints = document.cuePoints
        return Edit(output: result, selected: selection)
    }

    @concurrent static func blend(_ document: AudioClip, channels: [Int], selection: Range<Int>, marker: BlendMarker,
                                  frames: Int, equalPower: Bool) async throws -> Edit {
        guard !channels.isEmpty, selection.lowerBound >= 0, selection.upperBound <= document.frameCount, frames > 0,
              frames <= marker.limit(in: selection, length: document.frameCount) else { throw AudioEditError.invalidRange }
        var result = document, start = selection.lowerBound, finish = selection.upperBound
        // Work from the right so earlier joins retain their original frame coordinates.
        for at in marker.positions(in: selection).reversed() {
            try Task.checkCancellation()
            let range = (at - frames)..<(at + frames)
            let left = try result.sliced(range.lowerBound..<at).selectingChannels(channels)
            let right = try result.sliced(at..<range.upperBound).selectingChannels(channels)
            let replacement = try AudioEffects.crossfade(left, with: right, frames: frames, equalPower: equalPower)
            let oldCues = result.cuePoints
            result = try replacing(in: result, channels: channels, range: range, with: replacement)
            if channels.count == document.channelCount {
                result.cuePoints = oldCues.map { $0.moved(to: $0.frame >= at ? $0.frame - frames : $0.frame) }
            } else { result.cuePoints = oldCues }
            if start >= at { start -= frames }
            if finish >= at { finish -= frames }
        }
        return Edit(output: result, selected: start..<finish)
    }
}

extension EditorSession {
    func trimMarkers(beginning: Bool, end: Bool, name: String) {
        performMarkerEdit(name: name) { source, channels, range in
            try await ChannelEditing.trim(source, channels: channels, selection: range, beginning: beginning, end: end)
        }
    }

    func blendMarkers(_ marker: BlendMarker, frames: Int, equalPower: Bool) {
        performMarkerEdit(name: "Blend at Bracket") { source, channels, range in
            try await ChannelEditing.blend(source, channels: channels, selection: range, marker: marker, frames: frames, equalPower: equalPower)
        }
    }

    private func performMarkerEdit(name: String, transform: @escaping @Sendable (AudioClip, [Int], Range<Int>) async throws -> ChannelEditing.Edit) {
        let source = clip, channels = selectedChannels, range = selection, revision = waveformRevision
        runSelectionJob { [weak self] in
            let result = try await transform(source, channels, range)
            try Task.checkCancellation()
            guard let self, waveformRevision == revision else { return }
            change(to: result.output, playhead: result.selected.lowerBound, selected: result.selected, name: name)
        }
    }
}
