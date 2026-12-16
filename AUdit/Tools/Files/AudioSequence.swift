import Foundation

/// A draft holds the original sources separately from their converted
/// views. Moving a different format into first place always converts
/// from the originals, including when the editor moves it back.
struct AudioSequence: Identifiable, Sendable {
    enum Use: Sendable { case merge, chapters, split }
    struct Part: Sendable {
        var raw: AudioClip
        var converted: AudioClip
        var url: URL?
    }

    let id = UUID()
    let use: Use
    let parts: [UUID: Part]
    var tracks: [AlbumSequence.Track]
    var title: String
    var addStarts: Bool
    var settings: EncoderSettings
    var rate: Double { tracks.first.flatMap { parts[$0.id]?.converted.sampleRate } ?? 48_000 }
    var review: SequenceReview {
        let destination: SequenceReview.Destination = use == .split
            ? .sections(base: title, encoding: settings.encoding)
            : .continuous(name: title, encoding: settings.encoding, markers: settings.includeCues && addStarts)
        return SequenceReview(tracks: tracks, rate: rate, destination: destination)
    }

    init(clip: AudioClip, cues: [Int], name: String, use: Use, settings: EncoderSettings) {
        let ranges = SoundFileTools.sections(frames: clip.frameCount, cues: cues)
        var names: [Int: String] = [:]
        for cue in clip.cuePoints where !cue.name.isEmpty { names[cue.frame] = cue.name }
        let entries = ranges.enumerated().map { index, range in
            AlbumSequence.Track(title: names[range.lowerBound] ?? "Section \(index + 1)", range: range)
        }
        tracks = entries
        let part = Part(raw: clip, converted: clip)
        parts = Dictionary(uniqueKeysWithValues: entries.map { ($0.id, part) })
        title = name
        self.settings = settings
        self.use = use
        addStarts = use == .chapters
    }

    private init(parts: [UUID: Part], tracks: [AlbumSequence.Track], settings: EncoderSettings,
                 addStarts: Bool, title: String) {
        use = .merge
        self.tracks = tracks
        self.parts = parts
        self.settings = settings
        self.addStarts = addStarts
        self.title = title
    }

    @concurrent static func reading(_ urls: [URL], settings: EncoderSettings, addStarts: Bool) async throws -> Self {
        guard urls.count >= 2 else { throw ToolFailure.problem("Choose at least two files to merge.") }
        var parts = [UUID: Part]()
        var tracks = [AlbumSequence.Track]()
        var reference: AudioClip?
        for url in urls {
            try Task.checkCancellation()
            let raw = try SoundFileTools.read(url)
            let first = reference ?? raw
            reference = first
            let converted = try raw.converted(toSampleRate: first.sampleRate, channels: first.channelCount)
            let title = raw.cuePoints.first { $0.frame == 0 && !$0.name.isEmpty }?.name
                ?? url.deletingPathExtension().lastPathComponent
            let track = AlbumSequence.Track(title: title, range: 0..<converted.frameCount)
            parts[track.id] = Part(raw: raw, converted: converted, url: url)
            tracks.append(track)
        }
        return Self(parts: parts, tracks: tracks, settings: settings, addStarts: addStarts, title: "Merged Audio")
    }

    @concurrent func moving(_ index: Int, by offset: Int) async throws -> Self {
        guard tracks.indices.contains(index), [-1, 1].contains(offset), tracks.indices.contains(index + offset) else {
            throw AudioEditError.invalidRange
        }
        var result = self
        result.tracks.swapAt(index, index + offset)
        guard use == .merge, let first = result.tracks.first, let format = parts[first.id]?.raw,
              let old = tracks.first, let previous = parts[old.id]?.raw,
              format.sampleRate != previous.sampleRate || format.channelCount != previous.channelCount else { return result }
        var revised = parts
        for i in result.tracks.indices {
            let track = result.tracks[i]
            guard let part = parts[track.id] else { throw AudioEditError.invalidRange }
            try Task.checkCancellation()
            let clip = try part.raw.converted(toSampleRate: format.sampleRate, channels: format.channelCount)
            revised[track.id]?.converted = clip
            result.tracks[i].range = 0..<clip.frameCount
            guard let gap = Int(exactly: (Double(track.gap) * format.sampleRate / previous.sampleRate).rounded()) else {
                throw AudioEditError.invalidRange
            }
            result.tracks[i].gap = gap
        }
        return Self(parts: revised, tracks: result.tracks, settings: settings, addStarts: addStarts, title: title)
    }

    private func portion(_ track: AlbumSequence.Track) throws -> AudioClip {
        guard let part = parts[track.id], track.range.lowerBound >= 0, track.range.upperBound <= part.converted.frameCount,
              !track.range.isEmpty, track.gap >= 0, Double(track.gap) <= rate * 600 else { throw AudioEditError.invalidRange }
        var clip = part.converted.sliced(track.range)
        // Keep nested chapter marks and give the section start a single
        // name even if the original file already had a chapter there.
        if addStarts || use == .split && clip.cuePoints.first?.frame == 0 {
            clip.cuePoints = [.init(frame: 0, name: track.title)] + clip.cuePoints.filter { $0.frame > 0 }
        }
        if track.gap > 0 {
            let silence = try AudioClip.silence(frames: track.gap, sampleRate: rate, channels: clip.channelCount)
            let format = clip.sourceFormat
            clip = try AudioClip.joining([clip, silence], sampleRate: rate, channels: clip.channelCount)
            clip.sourceFormat = format
        }
        return clip
    }

    func assembled() throws -> AudioClip {
        guard let first = tracks.first, let reference = parts[first.id]?.converted else { throw AudioEditError.invalidRange }
        let portions = try tracks.map { try portion($0) }
        var audio = try AudioClip.joining(portions, sampleRate: rate, channels: reference.channelCount)
        audio.sourceFormat = reference.sourceFormat
        audio.sourceFormat?.invalidateProgrammeLevels()
        return audio
    }

    @concurrent func preview(after index: Int, seconds: Double) async throws -> AudioClip {
        let range = try review.transition(after: index, seconds: seconds)
        let left = try portion(tracks[index]), right = try portion(tracks[index + 1])
        let join = review.entries[index + 1].frames.lowerBound
        let excerpt = try AudioClip.joining([left.sliced((left.frameCount - (join - range.lowerBound))..<left.frameCount),
                                             right.sliced(0..<(range.upperBound - join))],
                                            sampleRate: rate, channels: left.channelCount)
        return try settings.prepare(excerpt)
    }

    @concurrent func save(_ url: URL) async throws {
        let check = review
        guard check.valid, use != .split else { throw ToolFailure.problem(check.errors.first ?? "Check the sequence.") }
        try SoundFileTools.checkMergeDestination(url, inputs: parts.values.compactMap(\.url))
        var audio = try assembled()
        if use == .chapters { audio.setSequenceTitle(title, number: nil) }
        try Task.checkCancellation()
        try await AudioExport.write(audio, url: url, codec: settings.encoding, settings: settings)
    }

    @concurrent func writeSection(_ index: Int, output: String, folder: URL) async throws -> URL {
        guard tracks.indices.contains(index), use == .split else { throw AudioEditError.invalidRange }
        var clip = try portion(tracks[index])
        clip.setSequenceTitle(tracks[index].title, number: index + 1)
        let base = String(output.dropLast(settings.encoding.fileExtension.count + 1))
        return try SoundFileTools.writeNew(clip, name: base, folder: folder, encoding: settings.encoding, settings: settings)
    }
}

private extension AudioClip {
    mutating func setSequenceTitle(_ title: String, number: Int?) {
        if sourceFormat == nil {
            sourceFormat = .init(fileExtension: "wav", formatID: 0, bits: 24, floatingPoint: false, metadata: [:])
        }
        var info = sourceFormat?.fileInformation ?? EmbeddedSoundInfo()
        var values = info.values
        values.text["TITLE"] = [title]
        if let number { values.text["TRACKNUMBER"] = [String(number)] }
        info.update(values)
        sourceFormat?.fileInformation = info
    }
}
