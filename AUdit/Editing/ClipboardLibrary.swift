import Foundation

/// One atomic package per slot, shared by all document windows. The index
/// is small enough to list slots without opening any of their audio files.
actor ClipboardLibrary {
    static let shared = ClipboardLibrary()
    static let slots = 1...9

    struct Item: Codable, Sendable, Identifiable {
        var id: Int
        var name: String
        let frames: Int
        let rate: Double
        let channels: Int
        let tracks: Int
        let cues: [AudioClip.Cue]
        let ranges: [TimelineNamedRange]
        let format: AudioClip.SourceFormat?
        var revision = UUID()
        var version = 1
    }

    struct Contents: Sendable {
        let audio: AudioClip
        let timeline: TimelineClipboard?
    }

    private let folder: URL
    init(folder: URL = URL.applicationSupportDirectory.appending(path: "AUdit/Clipboards", directoryHint: .isDirectory)) {
        self.folder = folder
    }

    private func package(_ id: Int) throws -> URL {
        guard Self.slots.contains(id) else { throw AudioEditError.invalidRange }
        return folder.appending(path: String(id), directoryHint: .isDirectory)
    }

    func item(_ id: Int) throws -> Item? {
        let package = try package(id)
        guard FileManager.default.fileExists(atPath: package.path) else { return nil }
        let value = try LocalAudioPackage.load(Item.self, in: package)
        try AudioClip.validate(frames: value.frames, rate: value.rate, channels: value.channels)
        guard value.version == 1, value.id == id, value.frames > 0, value.tracks >= 0,
              value.cues.allSatisfy({ (0...value.frames).contains($0.frame) }),
              value.ranges.allSatisfy({ $0.frames.upperBound <= value.frames }),
              Set(value.ranges.map(\.id)).count == value.ranges.count else { throw CocoaError(.fileReadCorruptFile) }
        return value
    }

    /// Never overwrite a slot updated by another window since it was listed.
    private func check(_ id: Int, revision: UUID?) throws {
        guard try item(id)?.revision == revision else {
            throw ToolFailure.problem("This clipboard changed in another window. Select it again before continuing.")
        }
    }

    func save(_ contents: Contents, id: Int, name: String, replacing revision: UUID?) throws -> Item {
        let audio = contents.audio
        guard audio.frameCount > 0 else { throw AudioEditError.invalidRange }
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let item = Item(id: id, name: title.isEmpty ? "Clipboard \(id)" : title,
                        frames: audio.frameCount, rate: audio.sampleRate, channels: audio.channelCount,
                        tracks: contents.timeline?.tracks.count ?? 0, cues: audio.cuePoints,
                        ranges: audio.namedRanges, format: audio.sourceFormat)
        try check(id, revision: revision)
        try LocalAudioPackage.publish(at: package(id)) { package in
            try LocalAudioPackage.write(audio, to: package.appending(path: "Audio.caf"))
            if let timeline = contents.timeline {
                try TimelineArchive.write(timeline.slotProject, to: package.appending(path: "Tracks.auditproject"))
            }
            try LocalAudioPackage.save(item, in: package)
        }
        return item
    }

    func rename(_ item: Item, to name: String) throws -> Item {
        try check(item.id, revision: item.revision)
        var changed = item
        changed.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !changed.name.isEmpty else { throw AudioEditError.invalidParameter }
        changed.revision = UUID()
        try LocalAudioPackage.save(changed, in: package(item.id))
        return changed
    }

    func remove(_ item: Item) throws {
        try check(item.id, revision: item.revision)
        try FileManager.default.removeItem(at: package(item.id))
    }

    /// Clear a damaged index only after explicit confirmation. A successful
    /// read means another window repaired or replaced the slot meanwhile.
    func removeUnreadable(_ id: Int) throws {
        let destination = try package(id)
        do {
            guard try item(id) != nil else { return }
        } catch {
            try FileManager.default.removeItem(at: destination)
            return
        }
        throw ToolFailure.problem("This clipboard has changed. Check its contents before clearing it.")
    }

    func read(_ item: Item) throws -> Contents {
        try check(item.id, revision: item.revision)
        let base = try package(item.id)
        var audio = try LinearPCM.read(base.appending(path: "Audio.caf"))
        guard audio.frameCount == item.frames, audio.channelCount == item.channels,
              audio.sampleRate == item.rate else { throw AudioEditError.unreadableAudio }
        audio.cuePoints = item.cues
        audio.namedRanges = item.ranges
        audio.sourceFormat = item.format
        guard item.tracks > 0 else { return Contents(audio: audio, timeline: nil) }
        let project = try TimelineArchive.read(from: base.appending(path: "Tracks.auditproject"))
        guard project.missingMedia.isEmpty, project.tracks.count == item.tracks,
              project.duration == item.frames, project.sampleRate == item.rate else { throw AudioEditError.unreadableAudio }
        let timeline = TimelineClipboard(tracks: project.tracks.map(\.regions), media: project.assets,
                                         frames: item.frames, rate: item.rate, formats: project.tracks.map(\.format),
                                         projectCues: project.projectCues)
        return Contents(audio: audio, timeline: timeline)
    }
}

extension TimelineClipboard {
    /// Keep each track's clips, channel format and trailing silence. A plain
    /// waveform can use the separately rendered dry mix at any sample rate.
    var slotProject: TimelineProject {
        let lanes = tracks.enumerated().map { number, clips in
            TimelineTrack(name: "Track \(number + 1)", regions: clips, retainedEnd: frames,
                          format: formats.flatMap { $0.indices.contains(number) ? $0[number] : nil })
        }
        return TimelineProject(sampleRate: rate, tracks: lanes, assets: media, projectCues: projectCues)
    }
}
