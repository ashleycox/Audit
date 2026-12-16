import Darwin
import Foundation

extension TimelineMixer {
    @discardableResult @concurrent static func exportTracks(
        _ ids: Set<UUID>, in project: TimelineProject, destination: URL, directory: Bool, codec: AudioEncoding,
        unavailable: Set<PluginDescriptor>, progress: (@MainActor @Sendable (String, Int, Int) -> Void)? = nil
    ) async throws -> [URL] {
        let tracks = project.tracks.filter { ids.contains($0.id) && $0.duration > 0 }
        guard !tracks.isEmpty, directory || tracks.count == 1 else { throw TimelineFailure.invalid("Select the tracks to export.") }
        let source = ExportSource.timeline(project, ids)
        let items = try source.items(scope: .stems, documentName: "")
        let mixes = try items.map { try source.scopedMix(project, ids: ids, scope: .stems, item: $0) }
        for mix in mixes { try mix.requireExportPlugins(unavailable) }
        guard directory else {
            await progress?("Rendering " + tracks[0].name, 0, 1)
            let audio = try await renderStem(mixes[0])
            try Task.checkCancellation()
            try await AudioExport.write(audio, url: destination, codec: codec)
            return [destination]
        }

        let manager = FileManager.default
        let stage = destination.appending(path: ".AUdit-" + UUID().uuidString, directoryHint: .isDirectory)
        try manager.createDirectory(at: stage, withIntermediateDirectories: false)
        defer { try? manager.removeItem(at: stage) }
        var exports = [(URL, String)]()
        for (track, mix) in zip(tracks, mixes) {
            try Task.checkCancellation()
            await progress?("Rendering " + track.name, exports.count, tracks.count)
            let audio = try await renderStem(mix)
            let file = stage.appending(path: track.id.uuidString).appendingPathExtension(codec.fileExtension)
            try await AudioExport.write(audio, url: file, codec: codec)
            let base = track.name.components(separatedBy: CharacterSet(charactersIn: "/:\\").union(.controlCharacters)).joined(separator: "-")
                .trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ".")))
            let shortened = String(base.unicodeScalars.prefix(48))
            exports.append((file, shortened.isEmpty ? "Track" : shortened))
        }
        try Task.checkCancellation()
        await progress?("Saving tracks", tracks.count, tracks.count)
        return try publishStems(exports, in: destination, extension: codec.fileExtension)
    }

    /// Publish beside the staging folder so each rename is atomic. Keep identity information
    /// until the entire batch succeeds in case a later file cannot be moved.
    @discardableResult static func publishStems(_ exports: [(URL, String)], in directory: URL, extension suffix: String) throws -> [URL] {
        var published: [(url: URL, device: dev_t, inode: ino_t)] = []
        do {
            for (file, base) in exports {
                try Task.checkCancellation()
                var info = stat()
                guard lstat(file.path, &info) == 0 else { throw POSIXError(.init(rawValue: errno) ?? .EIO) }
                var number = 1
                while true {
                    let name = number == 1 ? base : base + " " + String(number)
                    let target = directory.appending(path: name).appendingPathExtension(suffix)
                    do {
                        try FileManager.default.moveItem(at: file, to: target)
                        published.append((target, info.st_dev, info.st_ino))
                        break
                    } catch let error as CocoaError where error.code == .fileWriteFileExists {
                        number += 1
                    }
                }
            }
        } catch {
            for entry in published {
                var current = stat()
                // On failure, unlink only the file this export published. A concurrent replacement
                // at that path belongs to somebody else.
                if lstat(entry.url.path, &current) == 0, current.st_dev == entry.device, current.st_ino == entry.inode {
                    _ = unlink(entry.url.path)
                }
            }
            throw error
        }
        return published.map(\.url)
    }

    static func renderStem(_ mix: TimelineProject, within range: Range<Int>? = nil) async throws -> AudioClip {
        let stereo = try await render(mix, within: range)
        guard let track = mix.tracks.first, mix.format(of: track) == .mono else { return stereo }
        for start in stride(from: 0, to: stereo.frameCount, by: 8192) {
            try Task.checkCancellation()
            let range = start..<min(stereo.frameCount, start + 8192)
            let samples = stereo.interleaved(range)
            for index in stride(from: 0, to: samples.count, by: 2) where samples[index] != samples[index + 1] { return stereo }
        }
        return try stereo.selectingChannels([0])
    }
}
