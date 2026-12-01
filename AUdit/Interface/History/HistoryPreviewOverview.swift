import Foundation

enum HistoryPreviewOverview: Sendable {
    case waveform([[WaveformPeaks.Bin]])
    case timeline([[LaneSpan]])

    struct LaneSpan: Sendable {
        enum Kind: Int, CaseIterable, Sendable { case inactive, audible, missing }
        let kind: Kind
        let columns: Range<Int>
    }

    static let columns = 384
    static let maximumLanes = 8

    @concurrent static func build(_ snapshot: DocumentUndoHistory.AudioSnapshot) async throws -> Self {
        switch snapshot {
        case let .waveform(clip, _, _):
            let channels = try await WaveformPeaks.build(clip: clip, range: 0..<clip.frameCount, width: columns).channels
            guard channels.count > 2 else { return .waveform(channels) }
            var envelope = channels[0]
            for channel in channels.dropFirst() {
                try Task.checkCancellation()
                for index in envelope.indices {
                    envelope[index].low = min(envelope[index].low, channel[index].low)
                    envelope[index].high = max(envelope[index].high, channel[index].high)
                }
            }
            return .waveform([envelope])
        case let .timeline(project, _, _):
            return .timeline(try timelineLanes(project))
        }
    }

    // Lane summaries carry clip spans and peaks. This preserves the arrangement shown for an
    // old timeline version without rendering its mix.
    private static func timelineLanes(_ project: TimelineProject) throws -> [[LaneSpan]] {
        let tracks = project.tracks
        let duration = project.duration
        guard duration > 0, !tracks.isEmpty else { return [] }
        let laneCount = min(maximumLanes, tracks.count)
        var lanes = Array(repeating: [LaneSpan.Kind?](repeating: nil, count: columns), count: laneCount)
        var joins = Array(repeating: [Bool](repeating: false, count: columns), count: laneCount)
        let audible = Set(project.audibleTracks.map(\.id))
        let scale = Double(columns) / Double(duration)
        for (index, track) in tracks.enumerated() {
            try Task.checkCancellation()
            let lane = index * laneCount / tracks.count
            let trackKind: LaneSpan.Kind = audible.contains(track.id) ? .audible : .inactive
            for region in track.regions {
                try Task.checkCancellation()
                let kind: LaneSpan.Kind = project.assets[region.asset] == nil ? .missing : trackKind
                let start = min(columns - 1, max(0, Int((Double(region.start) * scale).rounded(.down))))
                let end = min(columns, max(start + 1, Int((Double(region.end) * scale).rounded(.up))))
                joins[lane][start] = true
                for column in start..<end where (lanes[lane][column]?.rawValue ?? -1) < kind.rawValue {
                    lanes[lane][column] = kind
                }
            }
        }
        return zip(lanes, joins).map { lane, boundary in
            var spans = [LaneSpan]()
            var start = 0
            for column in 1...columns where column == columns || boundary[column] || lane[column] != lane[start] {
                if let kind = lane[start] { spans.append(LaneSpan(kind: kind, columns: start..<column)) }
                start = column
            }
            return spans
        }
    }
}
