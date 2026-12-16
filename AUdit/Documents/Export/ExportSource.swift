import Foundation

enum ExportTimeRange: String, Codable, CaseIterable, Hashable, Sendable {
    case entire = "Whole duration"
    case brackets = "Between brackets"
    case cues = "Between markers"
    case namedRanges = "Named ranges"

    func title(for scope: ExportScope) -> String {
        switch self {
        case .entire: scope == .sound || scope == .marked ? "Entire sound" : "Entire project"
        case .brackets: "Selection"
        case .cues, .namedRanges: rawValue
        }
    }
}

struct ExportInterval: Hashable, Sendable {
    var time: ExportTimeRange = .entire
    var firstCue: Int?
    var lastCue: Int?
    var eachInterval = false
    var padStems = false
    var rangeIDs: Set<UUID>?
}

enum ExportSource: Sendable {
    case waveform(AudioClip, Range<Int>, [Int])
    case timeline(TimelineProject, Set<UUID>, selection: Range<Int> = 0..<0)

    var duration: Int {
        switch self {
        case .waveform(let clip, _, _): clip.frameCount
        case .timeline(let project, _, _): project.duration
        }
    }

    var rate: Double {
        switch self {
        case .waveform(let clip, _, _): clip.sampleRate
        case .timeline(let project, _, _): project.sampleRate
        }
    }

    var brackets: Range<Int> {
        switch self {
        case .waveform(_, let selection, _), .timeline(_, _, let selection): selection
        }
    }

    var namedRanges: [TimelineNamedRange] {
        let ranges: [TimelineNamedRange]
        switch self {
        case .waveform(let clip, _, _): ranges = clip.namedRanges
        case .timeline(let project, _, _): ranges = project.namedRanges
        }
        return ranges.sorted { $0.frames.lowerBound < $1.frames.lowerBound }
    }

    var scopes: [ExportScope] {
        switch self {
        case .waveform(let clip, let range, let channels):
            guard clip.frameCount > 0 else { return [] }
            guard !range.isEmpty, range.lowerBound >= 0, range.upperBound <= clip.frameCount,
                  !channels.isEmpty, Set(channels).count == channels.count,
                  channels.allSatisfy({ (0..<clip.channelCount).contains($0) }) else { return [.sound] }
            return [.sound, .marked]
        case .timeline(let project, let ids, _):
            guard project.duration > 0 else { return [] }
            var choices: [ExportScope] = [.project]
            if project.tracks.contains(where: { ids.contains($0.id) && $0.duration > 0 }) { choices.append(.stems) }
            if project.audibleTracks.contains(where: { ids.contains($0.id) && $0.duration > 0 }) { choices.append(.selectedMix) }
            return choices
        }
    }

    func canChooseRange(in scope: ExportScope) -> Bool {
        guard scopes.contains(scope) else { return false }
        guard case .timeline(let project, let ids, _) = self, !project.missingMedia.isEmpty else { return true }
        let tracks: [TimelineTrack]
        switch scope {
        case .stems: tracks = project.tracks.filter { ids.contains($0.id) && $0.duration > 0 }
        case .selectedMix: tracks = project.audibleTracks.filter { ids.contains($0.id) }
        default: tracks = project.audibleTracks
        }
        return tracks.isEmpty || tracks.contains { track in
            (track.regions.isEmpty && track.retainedEnd > 0) || track.regions.contains { project.assets[$0.asset] != nil }
        }
    }

    struct Boundary: Identifiable, Hashable, Sendable {
        let frame: Int
        let name: String
        var id: Int { frame }
    }

    var cueBoundaries: [Boundary] {
        let cues: [AudioClip.Cue]
        switch self {
        case .waveform(let clip, _, _): cues = clip.cuePoints
        case .timeline(let project, _, _):
            // Map cues to timeline frames, including cues on tracks currently muted or not soloed.
            var all = project
            for i in all.tracks.indices { all.tracks[i].solo = false; all.tracks[i].muted = false }
            cues = all.mixCues
        }
        var names: [Int: String] = [:]
        for cue in cues where (0...duration).contains(cue.frame) {
            if names[cue.frame]?.isEmpty != false { names[cue.frame] = cue.name }
        }
        guard !names.isEmpty else { return [] }
        if names[0]?.isEmpty != false { names[0] = "Beginning" }
        if names[duration]?.isEmpty != false { names[duration] = "End" }
        return names.keys.sorted().enumerated().map { index, frame in
            Boundary(frame: frame, name: names[frame].flatMap { $0.isEmpty ? nil : $0 } ?? "Marker \(index + 1)")
        }
    }

    struct Item: Equatable, Sendable {
        var name: String
        let number: Int
        var track: UUID?
        var range: Range<Int>?
        var cueName = ""
        var cueNumber = 1
        var selectedChannels = false
    }

    // Resolve the selected time mode into intervals before expanding tracks and formats. Each
    // resulting item carries the frame coordinates used during render.
    private func sections(_ choice: ExportInterval) throws -> [(Range<Int>?, String, Int)] {
        switch choice.time {
        case .entire: return [(nil, "", 1)]
        case .brackets:
            guard !brackets.isEmpty, brackets.lowerBound >= 0, brackets.upperBound <= duration else {
                throw ToolFailure.problem("Select some audio to export.")
            }
            return [(brackets, "", 1)]
        case .cues:
            let cues = cueBoundaries
            guard cues.count >= 2 else { throw ToolFailure.problem("Add a marker to define a marker interval.") }
            if choice.eachInterval {
                return zip(cues, cues.dropFirst()).enumerated().map { index, pair in
                    (pair.0.frame..<pair.1.frame, pair.0.name, index + 1)
                }
            }
            guard let first = cues.firstIndex(where: { $0.frame == (choice.firstCue ?? cues[0].frame) }),
                  let last = cues.firstIndex(where: { $0.frame == (choice.lastCue ?? cues[cues.count - 1].frame) }), first < last else {
                throw ToolFailure.problem("Choose an ending marker after the starting marker.")
            }
            return [(cues[first].frame..<cues[last].frame, cues[first].name, first + 1)]
        case .namedRanges:
            let selected = namedRanges.enumerated().compactMap { index, range -> (Range<Int>, String, Int)? in
                guard choice.rangeIDs?.contains(range.id) ?? true, range.frames.upperBound <= duration else { return nil }
                return (range.frames, range.name, index + 1)
            }
            guard !selected.isEmpty else { throw ToolFailure.problem("Check at least one named range to export.") }
            return selected
        }
    }

    func items(scope: ExportScope, documentName: String, interval: ExportInterval = .init()) throws -> [Item] {
        guard scopes.contains(scope) else { throw ToolFailure.problem("The chosen export source has no available audio.") }
        var choice = interval
        if scope == .marked { choice.time = .brackets }
        if case .waveform = self, choice.time == .brackets, !scopes.contains(.marked) {
            throw ToolFailure.problem("Select some waveform frames and at least one valid channel.")
        }
        let intervals = try sections(choice)
        let tracks: [Item]
        if case .timeline(let project, let ids, _) = self, scope == .stems {
            tracks = project.tracks.enumerated().compactMap { index, track in
                ids.contains(track.id) && track.duration > 0 ? Item(name: track.name, number: index + 1, track: track.id) : nil
            }
        } else {
            let suffix = scope == .selectedMix ? " Selected Mix" : choice.time == .brackets ? " Selection" : ""
            tracks = [Item(name: documentName + suffix, number: 1)]
        }
        return tracks.flatMap { track in
            intervals.map { range, name, number in
                var item = track
                item.range = range ?? (scope == .stems && choice.padStems ? 0..<duration : nil)
                item.cueName = name
                item.cueNumber = number
                item.selectedChannels = choice.time == .brackets
                return item
            }
        }
    }

    // Scope the contributing tracks before rendering so unrelated tracks do not affect a selected
    // mix or a stem.
    func scopedMix(_ project: TimelineProject, ids: Set<UUID>, scope: ExportScope, item: Item) throws -> TimelineProject {
        var mix = project
        if let track = item.track {
            mix.tracks = project.routedTracks([track], honourAudibility: false)
            guard !mix.tracks.isEmpty else { throw AudioEditError.invalidRange }
            mix.tracks[0].muted = false
            mix.tracks[0].solo = false
            mix.masterGainDB = 0
            mix.masterInserts = []
        } else {
            let selected = scope == .selectedMix ? ids : Set(project.audibleTracks.map(\.id))
            mix.tracks = project.routedTracks(selected, honourAudibility: true)
        }

        // Combined tracks carry dormant originals used by Restore, never by the renderer.
        for i in mix.tracks.indices {
            mix.tracks[i].combinedSources = nil
            guard let range = item.range, !project.missingMedia.isEmpty else { continue }
            let track = mix.tracks[i]
            // Third-party inserts can both retain tails and use latency-compensated look-ahead.
            // Treat their source history and future input as dependencies until the media is relinked.
            guard mix.masterInserts.allSatisfy(\.bypassed), track.inserts.allSatisfy(\.bypassed) else { continue }
            let depth = track.depth
            mix.tracks[i].format = mix.format(of: track)
            mix.tracks[i].regions.removeAll { region in
                guard project.missingMedia[region.asset] != nil else { return false }
                return region.start >= range.upperBound || (depth == 0 && region.end <= range.lowerBound)
            }
        }
        let needed = Set(mix.tracks.flatMap { $0.regions.map(\.asset) })
        mix.missingMedia = project.missingMedia.filter { needed.contains($0.key) }
        if !mix.missingMedia.isEmpty {
            let names = mix.tracks.filter { track in track.regions.contains { mix.missingMedia[$0.asset] != nil } }.map(\.name)
            let effectDependency = item.range != nil && (mix.masterInserts.contains { !$0.bypassed } ||
                mix.tracks.contains { track in names.contains(track.name) && (track.depth > 0 || track.inserts.contains { !$0.bypassed }) })
            let hint = effectDependency ? " Effect tails or look-ahead can use audio outside the selected frames." : ""
            throw ToolFailure.problem("Relink the missing audio on \(names.joined(separator: ", ")) before exporting this source." + hint)
        }
        // Project mixes keep the timeline duration even when its last track is muted.
        let requiredEnd = item.range?.upperBound ?? (scope == .project ? project.duration : 0)
        if mix.duration < requiredEnd {
            if mix.tracks.isEmpty { mix.tracks = [.init(name: "Silence", retainedEnd: requiredEnd)] }
            else { mix.tracks[0].retainedEnd = requiredEnd }
        }
        return mix
    }

    @concurrent func render(_ item: Item, scope: ExportScope, unavailable: Set<PluginDescriptor>) async throws -> AudioClip {
        switch self {
        case .waveform(let clip, let brackets, let channels):
            let range = item.range ?? (scope == .marked ? brackets : 0..<clip.frameCount)
            let audio = range == 0..<clip.frameCount ? clip : clip.sliced(range)
            return item.selectedChannels || scope == .marked ? try audio.selectingChannels(channels) : audio
        case .timeline(let project, let ids, _):
            let mix = try scopedMix(project, ids: ids, scope: scope, item: item)
            try mix.requireExportPlugins(unavailable)
            if item.track != nil { return try await TimelineMixer.renderStem(mix, within: item.range) }
            return try await TimelineMixer.render(mix, within: item.range)
        }
    }
}
