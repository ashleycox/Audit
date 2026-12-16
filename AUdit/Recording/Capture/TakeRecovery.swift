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
    var health: TakeHealth?
    var use: TakeUse?
    // Retain the event list while a warning review is open even if local
    // history was disabled or its write failed.
    var recentEvents: [RecordingHistory.Entry]?
    var recentRate: Double?

    func isOpen(in files: [URL]) -> Bool {
        let root = id.resolvingSymlinksInPath().pathComponents
        return files.contains { $0.resolvingSymlinksInPath().pathComponents.starts(with: root) }
    }

    var account: String {
        let state = incomplete ? "Incomplete" : finished ? "Finished" : "Interrupted"
        let count = parts == 1 ? "1 part" : "\(parts) parts"
        let time = seconds.map { RecordingPathSummary.time($0) } ?? "unavailable"
        var lines = ["\(state) · Written \(time) · \(count) · \(Int64(bytes).formatted(.byteCount(style: .file)))"]
        if let health {
            var report = "Elapsed \(RecordingPathSummary.time(health.elapsed)) · Peak \(ChannelLevels.label(health.peak)) dBFS"
            report += health.overloads == 1 ? " · 1 overload warning" : " · \(health.overloads) overload warnings"
            lines.append(report)
            if let remaining = health.remainingBytes { lines.append(remaining.formatted(.byteCount(style: .file)) + " free at last check") }
            if let interruption = health.interruption { lines.append(interruption) }
        }
        if incomplete { lines.append("Only the continuous audio before the missing or unreadable part can be restored.") }
        else if !finished { lines.append("The original recording stays in Recorded Takes, even after archiving.") }
        return lines.joined(separator: "\n")
    }

    var audio: URL { id.appending(path: "Take.caf") }
}

enum TakeRecovery {
    static func list(in root: URL, keepingOpen: Bool = false) throws -> [RecoverableTake] {
        let fm = FileManager.default
        guard fm.fileExists(atPath: root.path) else { return [] }
        return try fm.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey], options: .skipsHiddenFiles).compactMap { folder in
            try Task.checkCancellation()
            guard let use = TakeUse.claim(folder) else { return nil }
            defer { withExtendedLifetime(use) {} }
            let dir = try folder.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey, .creationDateKey])
            guard dir.isDirectory == true, dir.isSymbolicLink != true, fm.fileExists(atPath: folder.appending(path: "Routes.json").path) else { return nil }
            let url = folder.appending(path: "Take.caf")
            guard let info = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]), info.isRegularFile == true, info.isSymbolicLink != true else { return nil }
            let segments = try? TakeSegments(url)
            try Task.checkCancellation()
            let health = TakeHealth.read(in: folder)
            let duration = segments.map { Double($0.frames) / $0.rate }
            return RecoverableTake(id: folder, date: dir.creationDate ?? .distantPast, seconds: duration,
                                   bytes: segments?.bytes ?? info.fileSize ?? 0,
                                   finished: segments?.incomplete == false && TakeHealth.completed(in: folder, health: health),
                                   hasHistory: fm.fileExists(atPath: RecordingHistory.location(in: folder).path),
                                   parts: segments?.parts.count ?? 0, incomplete: segments?.incomplete ?? true,
                                   health: health, use: keepingOpen ? use : nil)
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
        guard let use = TakeUse.claim(take.id) else {
            throw TimelineFailure.invalid("This take is still in use. Try again when recording has stopped.")
        }
        defer { withExtendedLifetime(use) {} }
        // A force quit in the middle of a long copy should not leave a
        // second, partial take in the editor's archive folder.
        try Task.checkCancellation()
        let temporary = try fm.url(for: .itemReplacementDirectory, in: .userDomainMask,
                                   appropriateFor: destination, create: true)
        defer { try? fm.removeItem(at: temporary) }
        let stage = temporary.appending(path: "Recording", directoryHint: .isDirectory)
        try fm.copyItem(at: take.id, to: stage)
        try verify(take.id, copy: stage, requireCompletion: false)
        try Task.checkCancellation()
        try publishNewAudioFile(stage, to: destination)
        // Interrupted recordings may be copied, but can never enter the
        // automatic removal queue.
        guard take.finished, !take.incomplete else { return }
        let data = try WorkingFolders.bookmark(for: destination)
        try data.write(to: take.id.appending(path: "Archive.bookmark"), options: .atomic)
    }

    static func verify(_ take: URL, copy: URL, requireCompletion: Bool = true) throws {
        try Task.checkCancellation()
        let fm = FileManager.default
        let a = take.standardizedFileURL.resolvingSymlinksInPath(), b = copy.standardizedFileURL.resolvingSymlinksInPath()
        guard a != b, !b.pathComponents.starts(with: a.pathComponents),
              let source = SaveDestination.Revision(at: a, directory: true),
              let archive = SaveDestination.Revision(at: b, directory: true),
              source.content != archive.content else { throw CocoaError(.fileReadCorruptFile) }
        let items = try fm.contentsOfDirectory(at: a, includingPropertiesForKeys: nil)
        // Require the raw audio, route manifest, and finish marker before verifying the archived
        // files byte for byte. The archive bookmark belongs to the local take.
        let names = Set(items.map(\.lastPathComponent))
        // The archive must restore the same continuous recording. An
        // extra part or contradictory completion marker can change the
        // result even if every file from the source still compares equal.
        let archived = try fm.contentsOfDirectory(atPath: b.path)
        let additional = Set(archived).subtracting(names)
        guard Set(["Routes.json", "Take.caf"]).isSubset(of: names),
              additional.isDisjoint(with: ["Finished", "Interrupted"]),
              !additional.contains(where: { $0.hasPrefix("Take-") && $0.hasSuffix(".caf") }) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        // Snapshot every pair before reading any of them. A take can
        // span hours. If a member is edited while we check another part,
        // the local take must not become eligible for automatic removal.
        var revisions: [URL: SaveDestination.Revision] = [:]
        for item in items where item.lastPathComponent != "Archive.bookmark" {
            try Task.checkCancellation()
            let other = b.appending(path: item.lastPathComponent)
            guard let original = SaveDestination.Revision(at: item),
                  let duplicate = SaveDestination.Revision(at: other),
                  original.content != duplicate.content, original.bytes == duplicate.bytes else {
                throw CocoaError(.fileReadCorruptFile)
            }
            revisions[item] = original
            revisions[other] = duplicate
        }
        if requireCompletion {
            let parts = try TakeSegments(a.appending(path: "Take.caf"))
            guard !names.contains("Interrupted"), TakeHealth.completed(in: a, health: TakeHealth.read(in: a)),
                  !parts.incomplete else { throw CocoaError(.fileReadCorruptFile) }
            _ = try RestorableTake.validatedManifest(in: a, for: parts)
        }
        for item in items where item.lastPathComponent != "Archive.bookmark" {
            try Task.checkCancellation()
            let other = b.appending(path: item.lastPathComponent)
            guard fm.contentsEqual(atPath: item.path, andPath: other.path) else { throw CocoaError(.fileReadCorruptFile) }
        }
        try Task.checkCancellation()
        guard source == SaveDestination.Revision(at: a, directory: true),
              archive == SaveDestination.Revision(at: b, directory: true),
              revisions.allSatisfy({ SaveDestination.Revision(at: $0.key) == $0.value }) else {
            throw CocoaError(.fileReadCorruptFile)
        }
    }

    static func retireArchived(in root: URL, days: Int, now: Date = Date(), open: [URL] = []) throws {
        guard days > 0 else { return }
        let cutoff = now.addingTimeInterval(-Double(days) * 86_400)
        for take in try list(in: root) where take.finished && take.date < cutoff {
            guard !take.isOpen(in: open), let use = TakeUse.claim(take.id, exclusive: true) else { continue }
            defer { withExtendedLifetime(use) {} }
            guard let data = try? Data(contentsOf: take.id.appending(path: "Archive.bookmark")) else { continue }
            guard let copy = try? WorkingFolders.resolve(data),
                  (try? verify(take.id, copy: copy)) != nil else { continue }
            try Task.checkCancellation()
            try FileManager.default.trashItem(at: take.id, resultingItemURL: nil)
        }
    }

    @concurrent static func review(bookmark: Data?, days: Int, policy: LocalRetention? = nil,
                                   open: [URL] = []) async throws -> [RecoverableTake] {
        let root = try WorkingFolders.takes(bookmark: bookmark, create: false)
        if let policy { try await policy.maintain(open: open, bookmark: bookmark, includeSessions: false) }
        else { try retireArchived(in: root, days: days, open: open) }
        return try list(in: root, keepingOpen: true)
    }

    @concurrent static func latestFinished(bookmark: Data?) async throws -> RecoverableTake? {
        let root = try WorkingFolders.takes(bookmark: bookmark, create: false)
        let takes = try list(in: root, keepingOpen: true)
        return takes.first { take in
            (take.finished || FileManager.default.fileExists(atPath: take.id.appending(path: "Interrupted").path))
                && (take.seconds ?? 0) > 0
        }
    }

    @concurrent static func audition(_ take: RecoverableTake) async throws -> AudioClip { try TakeSegments(take.audio).audio() }
}
