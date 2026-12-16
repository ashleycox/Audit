import AVFAudio
import Foundation

struct RecoverableTake: Identifiable, Sendable {
    let id: URL
    let date: Date
    let seconds: Double?
    let bytes: Int
    let finished: Bool
    var hasHistory = false
    var parts = 1
    var incomplete = false
    var audio: URL { id.appending(path: "Take.caf") }
}

enum TakeRecovery {
    static func list(in root: URL) throws -> [RecoverableTake] {
        let fm = FileManager.default
        guard fm.fileExists(atPath: root.path) else { return [] }
        return try fm.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey], options: .skipsHiddenFiles).compactMap { folder in
            let dir = try folder.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey, .creationDateKey])
            guard dir.isDirectory == true, dir.isSymbolicLink != true, fm.fileExists(atPath: folder.appending(path: "Routes.json").path) else { return nil }
            let url = folder.appending(path: "Take.caf")
            guard let info = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]), info.isRegularFile == true, info.isSymbolicLink != true else { return nil }
            let segments = try? TakeSegments(url)
            let duration = segments.map { Double($0.frames) / $0.rate }
            return RecoverableTake(id: folder, date: dir.creationDate ?? .distantPast, seconds: duration,
                                   bytes: segments?.bytes ?? info.fileSize ?? 0,
                                   finished: segments?.incomplete == false && fm.fileExists(atPath: folder.appending(path: "Finished").path),
                                   hasHistory: fm.fileExists(atPath: RecordingHistory.location(in: folder).path),
                                   parts: segments?.parts.count ?? 0, incomplete: segments?.incomplete ?? true)
        }.sorted { $0.date > $1.date }
    }

    // Archive all raw channels and the routing manifest. Retention can only trash a take
    // after the external archive is checked again, including any additional files.
    @concurrent static func archive(_ take: RecoverableTake, under parent: URL) async throws {
        let fm = FileManager.default
        let destination = parent.appending(path: take.id.lastPathComponent)
        guard !destination.resolvingSymlinksInPath().pathComponents.starts(with: take.id.resolvingSymlinksInPath().pathComponents) else {
            throw TimelineFailure.invalid("Choose an archive location outside the take.")
        }
        guard fm.fileExists(atPath: take.id.appending(path: "Finished").path) else {
            throw TimelineFailure.invalid("This take has no completion record. Keep its recovery copy.")
        }
        let stage = parent.appending(path: ".AUdit-archive-" + UUID().uuidString)
        defer { try? fm.removeItem(at: stage) }
        try fm.copyItem(at: take.id, to: stage)
        try verify(take.id, copy: stage)
        try Task.checkCancellation()
        try fm.moveItem(at: stage, to: destination)
        let data = try WorkingFolders.bookmark(for: destination)
        try data.write(to: take.id.appending(path: "Archive.bookmark"), options: .atomic)
    }

    static func verify(_ take: URL, copy: URL) throws {
        let fm = FileManager.default
        let a = take.standardizedFileURL.resolvingSymlinksInPath(), b = copy.standardizedFileURL.resolvingSymlinksInPath()
        guard a != b, !b.pathComponents.starts(with: a.pathComponents),
              try b.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true else { throw CocoaError(.fileReadCorruptFile) }
        let items = try fm.contentsOfDirectory(at: a, includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        // Require the raw audio, route manifest, and finish marker before verifying the archived
        // files byte for byte. The archive bookmark belongs to the local take.
        let names = Set(items.map(\.lastPathComponent))
        guard Set(["Routes.json", "Take.caf", "Finished"]).isSubset(of: names) else { throw CocoaError(.fileReadCorruptFile) }
        for item in items where item.lastPathComponent != "Archive.bookmark" {
            let other = b.appending(path: item.lastPathComponent)
            let info = try other.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
            guard info.isRegularFile == true, info.isSymbolicLink != true,
                  try item.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink != true,
                  fm.contentsEqual(atPath: item.path, andPath: other.path) else { throw CocoaError(.fileReadCorruptFile) }
        }
    }

    static func retireArchived(in root: URL, days: Int, now: Date = Date()) throws {
        guard days > 0 else { return }
        let cutoff = now.addingTimeInterval(-Double(days) * 86_400)
        for take in try list(in: root) where take.date < cutoff {
            guard let data = try? Data(contentsOf: take.id.appending(path: "Archive.bookmark")) else { continue }
            guard let copy = try? WorkingFolders.resolve(data),
                  (try? verify(take.id, copy: copy)) != nil else { continue }
            try FileManager.default.trashItem(at: take.id, resultingItemURL: nil)
        }
    }

    @concurrent static func maintain(days: Int) async throws {
        try retireArchived(in: WorkingFolders.takes(create: false), days: days)
    }

    @concurrent static func review(bookmark: Data?, days: Int) async throws -> [RecoverableTake] {
        let root = try WorkingFolders.takes(bookmark: bookmark, create: false)
        try retireArchived(in: root, days: days)
        return try list(in: root)
    }

    @concurrent static func latestFinished(bookmark: Data?) async throws -> RecoverableTake? {
        let root = try WorkingFolders.takes(bookmark: bookmark, create: false)
        let takes = try list(in: root)
        return takes.first { take in
            (take.finished || FileManager.default.fileExists(atPath: take.id.appending(path: "Interrupted").path))
                && (take.seconds ?? 0) > 0
        }
    }

    @concurrent static func audition(_ take: RecoverableTake) async throws -> AudioClip { try TakeSegments(take.audio).audio() }
}
