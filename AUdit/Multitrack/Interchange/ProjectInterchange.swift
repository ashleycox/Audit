import Foundation

/// Exchange documents use one integer sample clock. Convert to each file
/// format's time representation only at its boundary.
struct ExchangeTimeline: Sendable {
    struct Clip: Sendable {
        var title: String
        var url: URL
        var start: Int
        var source: Int
        var duration: Int
        var available: Int
        var channels: Int
        var fadeIn = 0
        var fadeOut = 0
        var gain = 0.0
        var timestamp: UInt64 = 0
        var channelMap: [Int] = []
    }
    struct Lane: Sendable {
        var name: String
        var clips: [Clip] = []
        var length = 0
    }
    var rate: Int
    var lanes: [Lane] = []
    var markers: [AudioClip.Cue] = []
    var warnings: [String] = []
    var duration: Int { lanes.map(\.length).max() ?? 0 }

    static func frames(_ value: Double) throws -> Int {
        guard value.isFinite, value >= 0, value <= 1e14 else { throw AudioEditError.invalidRange }
        return Int(value.rounded())
    }

    static func link(_ text: String, relativeTo file: URL) throws -> URL {
        guard !text.isEmpty else { throw TimelineFailure.invalid("A clip has no media location.") }
        if let url = URL(string: text), url.scheme != nil {
            guard url.isFileURL, url.host == nil || url.host == "" || url.host == "localhost" else {
                throw TimelineFailure.invalid("Use local media files for interchange.")
            }
            return url.standardizedFileURL
        }
        return URL(fileURLWithPath: text.removingPercentEncoding ?? text, relativeTo: file.deletingLastPathComponent()).standardizedFileURL
    }

    /// Resolve moved consolidated media beside the document before trying
    /// the original absolute URL. Never fetch network URLs on import.
    @concurrent func project(beside file: URL) async throws -> TimelineProject {
        guard (1...768000).contains(rate), !lanes.isEmpty else { throw AudioEditError.invalidFormat }
        guard lanes.contains(where: { !$0.clips.isEmpty }) else { throw TimelineFailure.invalid("The timeline contains no audio clips.") }
        var result = TimelineProject(sampleRate: Double(rate))
        var ids = [URL: [([Int], UUID)]]()
        for lane in lanes {
            var track = TimelineTrack(name: lane.name, retainedEnd: lane.length)
            for item in lane.clips {
                try Task.checkCancellation()
                let nearby = file.deletingLastPathComponent().appending(path: "Media").appending(path: item.url.lastPathComponent)
                let isPackaged = item.url.deletingLastPathComponent().lastPathComponent == "Media"
                let preferNearby = isPackaged && FileManager.default.fileExists(atPath: nearby.path)
                let url = preferNearby || !FileManager.default.fileExists(atPath: item.url.path) ? nearby : item.url
                let id: UUID
                if let existing = ids[url]?.first(where: { $0.0 == item.channelMap }) {
                    id = existing.1
                } else {
                    guard FileManager.default.fileExists(atPath: url.path) else {
                        throw TimelineFailure.invalid("Missing media “" + item.url.lastPathComponent + "”. Put it in the Media folder beside the interchange file and try again.")
                    }
                    let audio = try AudioFiles.read(url)
                    let selected = item.channelMap.isEmpty ? audio : try audio.selectingChannels(item.channelMap)
                    let media = try selected.converted(toSampleRate: Double(rate), channels: selected.channelCount)
                    id = UUID()
                    ids[url, default: []].append((item.channelMap, id))
                    result.assets[id] = media
                }
                guard let media = result.assets[id], item.source >= 0, item.duration > 0,
                      item.duration <= media.frameCount, item.source <= media.frameCount - item.duration,
                      item.start >= 0, item.start <= Int.max - item.duration else {
                    throw TimelineFailure.invalid("Check the source offsets and available media for “" + item.title + "”.")
                }
                var region = TimelineRegion(asset: id, name: item.title, start: item.start, source: item.source..<(item.source + item.duration),
                                            fadeIn: item.fadeIn, fadeOut: item.fadeOut)
                region.gainDB = item.gain
                track.regions.append(region)
            }
            result.tracks.append(track)
        }
        result.projectCues = markers.sorted { $0.frame < $1.frame }
        guard result.projectCues.allSatisfy({ (0...result.duration).contains($0.frame) }) else { throw AudioEditError.invalidRange }
        try result.validate()
        return result
    }
}

enum ProjectInterchange {
    enum Format: String, CaseIterable, Identifiable, Sendable {
        case finalCut = "fcpxml", aaf, otio
        var id: Self { self }
        var title: String {
            switch self {
            case .finalCut: "Final Cut Pro XML"
            case .aaf: "AAF"
            case .otio: "OpenTimelineIO"
            }
        }
    }

    static func report(_ project: TimelineProject) -> [String] {
        var items = [String]()
        if !project.masterInserts.isEmpty || project.masterGainDB != 0 { items.append("Master gain or plug-ins require a rendered mix.") }
        for track in project.tracks {
            if !track.inserts.isEmpty || track.automation != nil || track.pan != 0 || track.gainDB != 0 || track.muted || track.solo {
                items.append(track.name + " has mixer settings, automation or plug-ins.")
            }
            if track.takeLane != nil || track.combinedSources != nil { items.append(track.name + " contains takes or combined sources. Only the arrangement transfers.") }
        }
        if project.assets.values.contains(where: { $0.rack != nil }) { items.append("Rack settings stay in AUdit. The audio includes the rendered effects.") }
        if !project.folders.isEmpty { items.append("Track folders become separate tracks.") }
        if !project.namedRanges.isEmpty { items.append("Named ranges stay in the AUdit project.") }
        return items
    }

    enum Render: String, CaseIterable, Identifiable, Sendable {
        case clips = "Editable clips", tracks = "Rendered tracks", mix = "Rendered mix"
        var id: Self { self }
    }

    @concurrent static func read(_ file: URL, rate: Int) async throws -> ExchangeTimeline {
        let data = try Data(contentsOf: file, options: .mappedIfSafe)
        switch Format(rawValue: file.pathExtension.lowercased()) {
        case .otio: return try OTIOExchange.read(data, file: file, rate: rate)
        case .finalCut: return try FinalCutExchange.read(data, file: file, rate: rate)
        case .aaf: return try AAFExchange.read(data, file: file, rate: rate)
        case nil: throw TimelineFailure.invalid("Choose an FCPXML, AAF or OTIO file.")
        }
    }

    /// Stage the document and all its media in a sibling directory. Publish
    /// by moving the complete directory, never replacing an existing export.
    @concurrent static func export(_ project: TimelineProject, to destination: URL, format: Format, render: Render,
                                   handles: Int?) async throws -> URL {
        try project.validate()
        guard let rate = Int(exactly: project.sampleRate), project.duration > 0, (handles ?? 0) >= 0 else {
            throw AudioEditError.invalidParameter
        }
        let files = FileManager.default
        let staging = destination.deletingLastPathComponent().appending(path: ".AUdit-" + UUID().uuidString, directoryHint: .isDirectory)
        try files.createDirectory(at: staging.appending(path: "Media"), withIntermediateDirectories: true)
        defer { try? files.removeItem(at: staging) }
        var list = ExchangeTimeline(rate: rate, markers: project.projectCues)
        var media = [UUID: URL]()
        func store(_ source: AudioClip, id: UUID, title: String, start: Int, range: Range<Int>, region: TimelineRegion?) throws -> ExchangeTimeline.Clip {
            let padding = min(handles ?? source.frameCount, source.frameCount)
            let lower = max(0, range.lowerBound - padding)
            let upper = min(source.frameCount, range.upperBound + padding)
            let clip = source.sliced(lower..<upper)
            let key = handles == nil ? id : UUID()
            let url: URL
            if let existing = media[key] { url = existing }
            else {
                let path = "Media/Audio-\(media.count + 1).wav"
                url = destination.appending(path: path)
                var options = EncoderSettings(encoding: .wave)
                options.sampleType = format == .aaf ? .int24 : .float32
                try AudioFiles.write(clip, to: staging.appending(path: path), encoding: .wave, settings: options)
                media[key] = url
            }
            return .init(title: title, url: url, start: start, source: range.lowerBound - lower, duration: range.count,
                         available: clip.frameCount, channels: clip.channelCount, fadeIn: region?.fadeIn ?? 0,
                         fadeOut: region?.fadeOut ?? 0, gain: region?.gainDB ?? 0, timestamp: clip.sourceFormat?.broadcastReference ?? 0)
        }
        switch render {
        case .mix:
            let mix = try await TimelineMixer.render(project)
            let item = try store(mix, id: UUID(), title: "Mix", start: 0, range: 0..<mix.frameCount, region: nil)
            list.lanes = [.init(name: "Mix", clips: [item], length: mix.frameCount)]
        case .tracks:
            for track in project.tracks where track.duration > 0 {
                try Task.checkCancellation()
                var stem = project
                stem.tracks = project.routedTracks([track.id], honourAudibility: false)
                guard !stem.tracks.isEmpty else { throw AudioEditError.invalidRange }
                stem.tracks[0].muted = false
                stem.tracks[0].solo = false
                stem.masterGainDB = 0
                stem.masterInserts = []
                let audio = try await TimelineMixer.renderStem(stem)
                let item = try store(audio, id: UUID(), title: track.name, start: 0, range: 0..<audio.frameCount, region: nil)
                list.lanes.append(.init(name: track.name, clips: [item], length: audio.frameCount))
            }
        case .clips:
            for track in project.tracks {
                // Sequential interchange tracks cannot overlap. Put concurrent
                // regions in additional lanes instead of shifting their starts.
                var lanes = [ExchangeTimeline.Lane(name: track.name, length: track.duration)]
                for region in track.regions.sorted(by: { $0.start < $1.start }) {
                    try Task.checkCancellation()
                    guard let audio = project.assets[region.asset] else { throw AudioEditError.unreadableAudio }
                    let item = try store(audio, id: region.asset, title: region.name, start: region.start, range: region.source, region: region)
                    let index = lanes.firstIndex { ($0.clips.last.map { $0.start + $0.duration } ?? 0) <= item.start } ?? lanes.count
                    if index == lanes.count { lanes.append(.init(name: track.name + " \(index + 1)", length: track.duration)) }
                    lanes[index].clips.append(item)
                }
                list.lanes += lanes
            }
        }
        let bytes: Data
        switch format {
        case .otio: bytes = try OTIOExchange.write(list)
        case .finalCut: bytes = try FinalCutExchange.write(list)
        case .aaf: bytes = try AAFExchange.write(list)
        }
        let filename = "Timeline." + format.rawValue
        try bytes.write(to: staging.appending(path: filename), options: .atomic)
        try Task.checkCancellation()
        try files.moveItem(at: staging, to: destination)
        return destination.appending(path: filename)
    }
}
