import Foundation

/// Only AUdit's own local copies fall under these rules. User-selected
/// analysis files, project attachments and crash recovery are never scanned.
struct LocalRetention: Sendable {
    let sessions: Int
    let history: Int
    let analysis: Int
    let takes: Int

    init(_ defaults: UserDefaults) {
        func days(_ key: String) -> Int {
            let value = defaults.integer(forKey: key)
            return [7, 30, 90, 365].contains(value) ? value : 0
        }
        sessions = days("sessionRetention")
        history = days("eventRetention")
        analysis = days("analysisRetention")
        takes = days("archivedTakeRetention")
    }

    var active: Bool { sessions > 0 || history > 0 || analysis > 0 || takes > 0 }

    private func expired(_ date: Date, days: Int, now: Date) -> Bool {
        days > 0 && date != .distantPast && date < now.addingTimeInterval(-Double(days) * 86_400)
    }

    /// Markers can be the only record of a user's intentional edits. Leave
    /// them intact regardless of the age of the telemetry or transcript.
    private func keep(_ event: RecordingHistory.Entry, date: Date, now: Date) -> Bool {
        switch event.kind {
        case .cue: true
        case .caption, .sound: !expired(date, days: analysis, now: now)
        case .level, .warning: !expired(date, days: history, now: now)
        }
    }

    @concurrent func maintain(open: [URL], bookmark: Data?, now: Date = .now, includeSessions: Bool = true,
                              sessions folder: URL = WaveformSession.folder, racks: URL = WaveformSession.rackFolder,
                              trash: @Sendable (URL) throws -> Void = { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) }) async throws {
        if includeSessions, sessions > 0 {
            let items = try await WaveformSession.inventory(open: open, sessions: folder, racks: racks)
            let eligible = items.filter { $0.allowsAutomaticRetirement && expired($0.modified, days: sessions, now: now) }
            try await WaveformSession.discard(eligible, open: open, sessions: folder, moveToTrash: trash)
        }
        guard takes > 0 || history > 0 || analysis > 0 else { return }
        let root = try WorkingFolders.takes(bookmark: bookmark, create: false)
        // Check the complete archive against the local files before any
        // optional sidecar edits. An interrupted take is never eligible.
        try TakeRecovery.retireArchived(in: root, days: takes, now: now, open: open)
        guard history > 0 || analysis > 0 else { return }
        for take in try TakeRecovery.list(in: root) where take.finished && take.hasHistory {
            try Task.checkCancellation()
            guard !take.isOpen(in: open), let lease = TakeUse.claim(take.id, exclusive: true) else { continue }
            defer { withExtendedLifetime(lease) {} }
            let url = RecordingHistory.location(in: take.id)
            // Do not change a take with a verified external archive here.
            // A byte comparison must still be possible on its scheduled day.
            guard !FileManager.default.fileExists(atPath: take.id.appending(path: "Archive.bookmark").path),
                  let info = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .contentModificationDateKey]),
                  info.isRegularFile == true, info.isSymbolicLink != true, let modified = info.contentModificationDate,
                  expired(modified, days: history, now: now) || expired(modified, days: analysis, now: now),
                  var events = try? await RecordingHistory.read(take) else { continue }
            let reduced = events.entries.filter { keep($0, date: modified, now: now) }
            guard reduced.count < events.entries.count else { continue }
            events.entries = reduced
            guard try url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate == modified else { continue }
            let data = try JSONEncoder().encode(events)
            try Task.checkCancellation()
            try data.write(to: url, options: .atomic)
            // Removing one expired category must not extend the other.
            try FileManager.default.setAttributes([.modificationDate: modified], ofItemAtPath: url.path)
        }
    }
}

struct LocalStorageReport: Sendable {
    struct Group: Identifiable, Sendable {
        let id: String
        let location: String
        let retention: String
        var bytes: Int64 = 0
        var oldest: Date?

        mutating func add(bytes size: Int64, date: Date) {
            bytes += max(0, size)
            if date != .distantPast { oldest = min(oldest ?? date, date) }
        }
    }

    var groups: [Group]
    var issue: String?

    @concurrent static func inspect(_ policy: LocalRetention, bookmark: Data?, open: [URL],
                                    sessions: URL = WaveformSession.folder, racks: URL = WaveformSession.rackFolder,
                                    cache: WaveformPeakCache = .shared) async throws -> LocalStorageReport {
        func rule(_ days: Int) -> String { days == 0 ? "Indefinitely" : "\(days) days" }
        let usage = await cache.usage
        let peaks = Group(id: "Waveform cache", location: "Memory", retention: "\(usage.limit / 1_048_576) MiB limit",
                          bytes: Int64(usage.bytes), oldest: usage.bytes > 0 ? usage.since : nil)
        var sessionsGroup = Group(id: "Waveform sessions", location: sessions.path, retention: rule(policy.sessions))
        var originals = Group(id: "Protected sessions and rack originals", location: "\(racks.path)\n\(sessions.path)",
                              retention: "Protected")
        for item in try await WaveformSession.inventory(open: open, sessions: sessions, racks: racks) {
            if item.allowsAutomaticRetirement { sessionsGroup.add(bytes: item.bytes, date: item.modified) }
            else { originals.add(bytes: item.bytes, date: item.modified) }
        }
        var report = LocalStorageReport(groups: [peaks, sessionsGroup, originals])
        do {
            let root = try WorkingFolders.takes(bookmark: bookmark, create: false)
            var audio = Group(id: "Recorded audio", location: root.path, retention: "Verified backups · " + rule(policy.takes))
            var recovery = Group(id: "Interrupted takes", location: root.path, retention: "Protected")
            var history = Group(id: "Recording history", location: root.path, retention: "Events · " + rule(policy.history))
            var speech = Group(id: "Captions and sound analysis in history", location: root.path,
                               retention: rule(policy.analysis))
            for take in try TakeRecovery.list(in: root, keepingOpen: true) {
                try Task.checkCancellation()
                if take.finished { audio.add(bytes: Int64(take.bytes), date: take.date) }
                else { recovery.add(bytes: Int64(take.bytes), date: take.date) }
                guard take.hasHistory else { continue }
                let url = RecordingHistory.location(in: take.id)
                guard let info = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey, .contentModificationDateKey]),
                      info.isRegularFile == true, info.isSymbolicLink != true else { continue }
                let date = info.contentModificationDate ?? take.date
                history.add(bytes: Int64(info.fileSize ?? 0), date: date)
                // This is the JSON payload inside the preceding category,
                // never a second copy of the transcript.
                if let events = try? await RecordingHistory.read(take) {
                    let rows = events.entries.filter { $0.kind == .caption || $0.kind == .sound }
                    if !rows.isEmpty { speech.add(bytes: Int64(try JSONEncoder().encode(rows).count), date: date) }
                }
            }
            report.groups += [audio, recovery, history, speech]
        } catch is CancellationError { throw CancellationError() }
        catch { report.issue = error.localizedDescription }
        return report
    }
}
