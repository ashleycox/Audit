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

    /// Always open the reviewed files. Do not resolve names again at the
    /// point of import, even when another copy has appeared beside the XML.
    @concurrent func project(beside file: URL, using reviewed: MediaReview? = nil) async throws -> TimelineProject {
        let review: MediaReview
        if let reviewed { review = reviewed }
        else { review = try await MediaReview(self).checking(beside: file) }
        guard review.ready, review.rate == Double(rate) else {
            throw TimelineFailure.invalid("Resolve missing or conflicting media before opening the timeline.")
        }
        let decisions = Dictionary(uniqueKeysWithValues: review.sources.map { ($0.id, $0) })
        guard (1...768000).contains(rate), !lanes.isEmpty else { throw AudioEditError.invalidFormat }
        guard lanes.contains(where: { !$0.clips.isEmpty }) else { throw TimelineFailure.invalid("The timeline contains no audio clips.") }
        var result = TimelineProject(sampleRate: Double(rate))
        var ids = [URL: [([Int], UUID)]]()
        for lane in lanes {
            var track = TimelineTrack(name: lane.name, retainedEnd: lane.length)
            for item in lane.clips {
                try Task.checkCancellation()
                guard let decision = decisions[item.url.standardizedFileURL]?.selected else {
                    throw TimelineFailure.invalid("Locate the audio for “" + item.title + "”.")
                }
                let url = decision.url
                let id: UUID
                if let existing = ids[url]?.first(where: { $0.0 == item.channelMap }) {
                    id = existing.1
                } else {
                    try decision.check()
                    let audio = try AudioFiles.read(url)
                    try decision.check()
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
                                   handles: Int?, outputRate: Int = 0, includeMetadata: Bool = false) async throws -> URL {
        try project.validate()
        let clock = try Clock(source: project.sampleRate, requested: outputRate)
        let handles = render == .clips ? handles : nil
        guard project.duration > 0, (handles ?? 0) >= 0 else {
            throw AudioEditError.invalidParameter
        }
        let files = FileManager.default
        let staging = destination.deletingLastPathComponent().appending(path: ".AUdit-" + UUID().uuidString, directoryHint: .isDirectory)
        try files.createDirectory(at: staging.appending(path: "Media"), withIntermediateDirectories: true)
        defer { try? files.removeItem(at: staging) }
        var list = ExchangeTimeline(rate: clock.rate, markers: try project.projectCues.map { $0.moved(to: try clock.frame($0.frame)) })
        var media = [UUID: (url: URL, count: Int, timestamp: UInt64)]()
        func store(_ source: AudioClip, id: UUID, title: String, start: Int, range: Range<Int>, region: TimelineRegion?) throws -> ExchangeTimeline.Clip {
            let window = sourceRange(range, frames: source.frameCount, handles: handles)
            let initial = source.sliced(window)
            let offset = try clock.frame(range.lowerBound - window.lowerBound)
            let startFrame = try clock.frame(start)
            let duration = try clock.length(start..<(start + range.count))
            guard duration > 0 else { throw TimelineFailure.invalid("“" + title + "” is shorter than one frame at this rate.") }
            let expectedFrames = max(try clock.frame(window.count), offset + duration)
            let fadeIn = min(duration, try clock.frame(region?.fadeIn ?? 0))
            let fadeOut = min(duration - fadeIn, try clock.frame(region?.fadeOut ?? 0))
            let key = handles == nil ? id : UUID()
            if media[key] == nil {
                let path = "Media/Audio-\(media.count + 1).wav"
                let url = destination.appending(path: path)
                var clip = try initial.converted(toSampleRate: Double(clock.rate), channels: initial.channelCount)
                // The converter and a timeline endpoint can round in
                // opposite directions. Keep the exact intended file length.
                if clip.frameCount > expectedFrames { clip = clip.sliced(0..<expectedFrames) }
                if clip.frameCount < expectedFrames {
                    guard expectedFrames - clip.frameCount <= 2 else { throw AudioEditError.unreadableAudio }
                    let tail = try AudioClip.silence(frames: expectedFrames - clip.frameCount, sampleRate: clip.sampleRate, channels: clip.channelCount)
                    clip = try clip.replacing(clip.frameCount..<clip.frameCount, with: tail)
                }
                var options = EncoderSettings(encoding: .wave)
                options.sampleType = format == .aaf ? .int24 : .float32
                if !includeMetadata {
                    // Preserve the clock and speaker layout without copying
                    // free text, donor labels, comments or proprietary tags.
                    let reference = clip.sourceFormat?.broadcastReference ?? clip.sourceFormat?.xmlReference
                    clip.sourceFormat?.fileInformation = nil
                    clip.sourceFormat?.metadata = [:]
                    clip.sourceFormat?.containerTags = [:]
                    clip.cuePoints = []
                    clip.namedRanges = []
                    if let reference {
                        options.broadcastMode = .custom
                        options.broadcastStart = reference
                    }
                }
                try AudioFiles.write(clip, to: staging.appending(path: path), encoding: .wave, settings: options)
                media[key] = (url, clip.frameCount, clip.sourceFormat?.broadcastReference ?? options.broadcastStart ?? 0)
            }
            guard let stored = media[key], duration <= stored.count else { throw AudioEditError.invalidRange }
            return .init(title: title, url: stored.url, start: startFrame, source: min(offset, stored.count - duration),
                         duration: duration, available: stored.count, channels: initial.channelCount,
                         fadeIn: fadeIn, fadeOut: fadeOut, gain: region?.gainDB ?? 0, timestamp: stored.timestamp)
        }
        switch render {
        case .mix:
            let mix = try await TimelineMixer.render(project)
            let item = try store(mix, id: UUID(), title: "Mix", start: 0, range: 0..<mix.frameCount, region: nil)
            list.lanes = [.init(name: "Mix", clips: [item], length: item.duration)]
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
                list.lanes.append(.init(name: track.name, clips: [item], length: item.duration))
            }
        case .clips:
            for track in project.tracks {
                // Sequential interchange tracks cannot overlap. Put concurrent
                // regions in additional lanes instead of shifting their starts.
                var lanes = [ExchangeTimeline.Lane(name: track.name, length: try clock.frame(track.duration))]
                for region in track.regions.sorted(by: { $0.start < $1.start }) {
                    try Task.checkCancellation()
                    guard let audio = project.assets[region.asset] else { throw AudioEditError.unreadableAudio }
                    let item = try store(audio, id: region.asset, title: region.name, start: region.start, range: region.source, region: region)
                    let index = lanes.firstIndex { ($0.clips.last.map { $0.start + $0.duration } ?? 0) <= item.start } ?? lanes.count
                    if index == lanes.count { lanes.append(.init(name: track.name + " \(index + 1)", length: try clock.frame(track.duration))) }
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
