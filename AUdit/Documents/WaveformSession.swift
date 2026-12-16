import AppKit
import CryptoKit
import Foundation

/// Local editing state has a different lifetime from crash recovery. The file
/// on disk is always authoritative. A discarded edit must never replace it.
struct WaveformSession: Sendable {
    static let preference = "rememberWaveformSessions"
    static let folder = URL.applicationSupportDirectory.appending(path: "AUdit/Waveform Sessions", directoryHint: .isDirectory)

    struct State: Sendable {
        let name: String
        let date: Date?
        let audio: AudioClip
        let position: Int
        let selection: Range<Int>
    }

    let states: [State]
    let current: Int
    let viewport: Range<Int>
    let channels: IndexSet?
    let decisions: [StagedEdit]
    let selected: UUID?

    @MainActor init?(document: SoundDocument, editor: EditorSession) {
        let history = document.undoHistory
        history.prepareForPresentation()
        guard let cursor = history.currentID, cursor == history.savedID else { return nil }
        var versions: [State] = []
        var index: Int?
        for entry in history.entries {
            if entry.id == cursor {
                index = versions.count
                versions.append(State(name: entry.name, date: entry.date, audio: editor.clip,
                                      position: editor.audiblePosition, selection: editor.selection))
            } else if case .waveform(let audio, let frame, let selection) = entry.snapshot {
                versions.append(State(name: entry.name, date: entry.date, audio: audio, position: frame, selection: selection))
            } else {
                // An undo through a layered edit needs the project archive.
                versions.removeAll()
                index = nil
                break
            }
        }
        if index == nil {
            versions = [State(name: "Starting State", date: nil, audio: editor.clip,
                              position: editor.audiblePosition, selection: editor.selection)]
        }
        let review = AnalysisWindows.existingReview(document)
        states = versions
        current = index ?? 0
        viewport = editor.visibleRange
        channels = editor.navigation.channelScope
        decisions = review?.entries.filter { $0.track == nil } ?? []
        selected = review?.selectedID
    }

    @MainActor func install(in document: SoundDocument, editor: EditorSession) {
        let state = states[current]
        if let manager = document.undoManager, manager.groupingLevel == 0, !manager.canUndo, !manager.canRedo {
            // Recreate real AppKit groups so Command-Z, Redo and the history
            // browser use the same stack. Keep the document's saved revision.
            let grouped = manager.groupsByEvent
            manager.groupsByEvent = false
            defer { manager.groupsByEvent = grouped }
            for i in states.indices.dropFirst() {
                let previous = states[i - 1]
                let name = states[i].name
                manager.beginUndoGrouping()
                manager.registerUndo(withTarget: editor) { target in
                    target.change(to: previous.audio, playhead: previous.position, selected: previous.selection, name: name)
                }
                manager.setActionName(name)
                document.undoHistory.recordEdit(in: manager)
                manager.endUndoGrouping()
            }
            // Undo future groups from the last snapshot. The live editor
            // needs the correct 'after' state when registering each redo.
            for i in states.indices.reversed() where i > current {
                editor.loadSessionState(states[i])
                manager.undo()
            }
            document.undoHistory.restoreSessionEntries(states)
            document.updateChangeCount(.changeCleared)
        }
        editor.restoreRecoveryLocation(.init(position: state.position, selection: state.selection, channels: channels))
        editor.setVisibleRange(viewport)
        if !decisions.isEmpty {
            let review = AnalysisWindows.model(document).stagedEdits
            review.entries = decisions
            review.selectedID = selected ?? decisions.first?.id
        }
    }

    /// A path alone is insufficient. Replacement, truncation or an in-place
    /// external edit invalidates the saved frame coordinates.
    fileprivate struct Identity: Codable, Equatable, Sendable {
        let volume: Int32
        let inode: UInt64
        let size: Int64
        let seconds: Int
        let nanoseconds: Int

        init(_ url: URL) throws {
            var value = stat()
            guard stat(url.path, &value) == 0 else { throw CocoaError(.fileReadUnknown) }
            volume = value.st_dev
            inode = value.st_ino
            size = value.st_size
            seconds = value.st_mtimespec.tv_sec
            nanoseconds = value.st_mtimespec.tv_nsec
        }
    }

    private struct Manifest: Codable {
        var version = 1
        let file: Identity
        let states: [SavedState]
        let current: Int
        let viewport: Range<Int>
        let channels: IndexSet?
        let decisions: [ProjectEditReview.Decision]
        let selected: UUID?
        var filename: String?
        // Earlier manifests only saved decisions on the current audio.
        // Preserve stale rows too. A negative index means their source has
        // already left history and they must be checked again explicitly.
        var decisionStates: [UUID: Int]?
    }

    private struct SavedState: Codable {
        let name: String
        let date: Date?
        let position: Int
        let selection: Range<Int>
        let rate: Double
        let channels: Int
        let frames: Int
        let format: AudioClip.SourceFormat?
        let cues: [AudioClip.Cue]
        let ranges: [TimelineNamedRange]
        let spans: [Span]
        let rack: RackPlan?
        let original: UUID?
    }

    private struct Span: Codable {
        let media: UUID?
        let range: Range<Int>
    }

    private static func package(_ file: URL, in folder: URL) -> URL {
        let hash = SHA256.hash(data: Data(file.standardizedFileURL.path.utf8))
        return folder.appending(path: hash.map { String(format: "%02x", $0) }.joined(), directoryHint: .isDirectory)
    }

    /// Write each shared extent once. Silence is a frame count regardless of
    /// length. A session without undo steps needs no duplicate audio at all.
    @concurrent func write(for file: URL, source: OriginalAudioFile?, folder: URL = folder) async throws {
        let identity = try Identity(file)
        try source?.verifyCurrentFile(file)
        let destination = Self.package(file, in: folder)
        try LocalAudioPackage.publish(at: destination) { staging in
            var saved: [SavedState] = []
            var savedOriginals = Set<UUID>()
            var stored: [UUID: [(Range<Int>, UUID)]] = [:]
            for (index, state) in states.enumerated() {
                let audio = state.audio
                var spans: [Span] = []
                var cursor = 0
                if index != current {
                    try audio.forEachStoredSpan(in: 0..<audio.frameCount) { range, store, offset in
                        if range.lowerBound > cursor { spans.append(.init(media: nil, range: cursor..<range.lowerBound)) }
                        let end = offset + range.count
                        if let existing = stored[store]?.first(where: { $0.0.lowerBound <= offset && $0.0.upperBound >= end }) {
                            let start = offset - existing.0.lowerBound
                            spans.append(.init(media: existing.1, range: start..<(start + range.count)))
                        } else {
                            let media = UUID()
                            let part = audio.sliced(range)
                            try LocalAudioPackage.write(part, to: staging.appending(path: media.uuidString + ".caf"))
                            stored[store, default: []].append((offset..<end, media))
                            spans.append(.init(media: media, range: 0..<range.count))
                        }
                        cursor = range.upperBound
                    }
                    if cursor < audio.frameCount { spans.append(.init(media: nil, range: cursor..<audio.frameCount)) }
                }
                // History states may have different effects over the same
                // original recording. Archive that dry recording just once.
                let rack = index == current ? nil : audio.rack
                if let dry = rack?.dry, savedOriginals.insert(dry.sampleIdentity).inserted {
                    try LocalAudioPackage.write(dry, to: staging.appending(path: dry.sampleIdentity.uuidString + ".dry.caf"))
                }
                saved.append(.init(name: state.name, date: state.date, position: state.position, selection: state.selection,
                                   rate: audio.sampleRate, channels: audio.channelCount, frames: audio.frameCount,
                                   format: audio.sourceFormat, cues: audio.cuePoints, ranges: audio.namedRanges, spans: spans,
                                   rack: rack?.plan, original: rack?.dry.sampleIdentity))
            }
            let revisions = Dictionary(states.enumerated().map { ($0.element.audio.sampleIdentity, $0.offset) },
                                       uniquingKeysWith: { first, _ in first })
            var decisionStates: [UUID: Int] = [:]
            for edit in decisions where edit.revision != states[current].audio.sampleIdentity {
                decisionStates[edit.id] = revisions[edit.revision] ?? -1
            }
            let manifest = Manifest(file: identity, states: saved, current: current, viewport: viewport, channels: channels,
                                    decisions: try decisions.map { try .init($0, waveform: true) }, selected: selected,
                                    filename: file.lastPathComponent, decisionStates: decisionStates.isEmpty ? nil : decisionStates)
            try LocalAudioPackage.save(manifest, in: staging)
            guard try Identity(file) == identity else { throw CocoaError(.fileReadCorruptFile) }
        }
    }

    static func read(for file: URL, audio: AudioClip, folder: URL = folder) throws -> Self? {
        let package = package(file, in: folder)
        guard FileManager.default.fileExists(atPath: package.path) else { return nil }
        let manifest = try LocalAudioPackage.load(Manifest.self, in: package)
        guard manifest.version == 1, try manifest.file == Identity(file) else { return nil }
        return try Self(manifest, audio: audio, package: package)
    }

    private init(_ manifest: Manifest, audio: AudioClip, package: URL) throws {
        let invalid = CocoaError(.fileReadCorruptFile)
        guard manifest.states.indices.contains(manifest.current),
              manifest.viewport.lowerBound >= 0, manifest.viewport.upperBound <= audio.frameCount,
              manifest.channels.map({ !$0.isEmpty && ($0.last ?? -1) < audio.channelCount }) ?? true else { throw invalid }
        var media: [UUID: AudioClip] = [:]
        var versions: [State] = []
        for (index, state) in manifest.states.enumerated() {
            try AudioClip.validate(frames: state.frames, rate: state.rate, channels: state.channels)
            guard (0...state.frames).contains(state.position), state.selection.lowerBound >= 0,
                  state.selection.upperBound <= state.frames else { throw invalid }
            let clip: AudioClip
            if index == manifest.current {
                clip = audio
            } else {
                let parts = try state.spans.map { span -> AudioClip in
                    guard span.range.lowerBound >= 0, !span.range.isEmpty else { throw invalid }
                    guard let id = span.media else {
                        return try .silence(frames: span.range.count, sampleRate: state.rate, channels: state.channels)
                    }
                    if media[id] == nil { media[id] = try LinearPCM.read(package.appending(path: id.uuidString + ".caf")) }
                    guard let source = media[id], span.range.upperBound <= source.frameCount,
                          source.channelCount == state.channels else { throw invalid }
                    return try source.sliced(span.range).reinterpretingSampleRate(state.rate)
                }
                var joined = try AudioClip.joining(parts, sampleRate: state.rate, channels: state.channels)
                joined.sourceFormat = state.format
                joined.cuePoints = state.cues
                joined.namedRanges = state.ranges
                guard joined.cuePoints == state.cues, state.ranges.allSatisfy({ $0.frames.upperBound <= state.frames }),
                      Set(state.ranges.map(\.id)).count == state.ranges.count else { throw invalid }
                if let rack = state.rack, let original = state.original {
                    let url = package.appending(path: original.uuidString + ".dry.caf")
                    joined.rack = try RackSnapshot.read(rack, from: url, for: joined)
                }
                clip = joined
            }
            guard clip.sampleRate == state.rate, clip.frameCount == state.frames, clip.channelCount == state.channels else { throw invalid }
            versions.append(.init(name: state.name, date: state.date, audio: clip, position: state.position, selection: state.selection))
        }
        states = versions
        current = manifest.current
        viewport = manifest.viewport
        channels = manifest.channels
        decisions = try manifest.decisions.map { decision in
            guard let index = manifest.decisionStates?[decision.id] else { return try decision.resolve(in: audio) }
            if index == -1 { return try decision.unavailable() }
            guard versions.indices.contains(index), index != manifest.current else { throw invalid }
            return try decision.resolve(in: versions[index].audio)
        }
        guard Set(decisions.map(\.id)).count == decisions.count else { throw invalid }
        selected = decisions.contains { $0.id == manifest.selected } ? manifest.selected : nil
    }

    @concurrent static func clear(in folder: URL = folder) async throws {
        if FileManager.default.fileExists(atPath: folder.path) { try FileManager.default.removeItem(at: folder) }
    }
}

extension WaveformSession {
    /// Racks are explicitly opted into, independent of remembering the
    /// entire undo history. Store only their dry media and editable recipe.
    private struct SavedRack: Codable {
        let identity: Identity
        let plan: RackPlan
        var filename: String?
    }

    static let rackFolder = URL.applicationSupportDirectory.appending(path: "AUdit/Waveform Racks", directoryHint: .isDirectory)

    @concurrent static func saveRack(_ rack: RackSnapshot, for file: URL, folder: URL = rackFolder) async throws {
        let identity = try Identity(file)
        try LocalAudioPackage.publish(at: package(file, in: folder)) { staging in
            try LocalAudioPackage.write(rack.dry, to: staging.appending(path: "Original.caf"))
            try LocalAudioPackage.save(SavedRack(identity: identity, plan: rack.plan, filename: file.lastPathComponent), in: staging)
            guard try Identity(file) == identity else { throw CocoaError(.fileWriteUnknown) }
        }
    }

    struct MissingRack: Sendable {
        let name: String
        let plan: RackPlan?
        let frames: Int
        let rate: Double
        let channels: Int

        /// Rebuild in a separate document. Even a shape-compatible file
        /// could be the wrong take. Never overwrite the saved rendition.
        @concurrent func recovering(from url: URL) async throws -> AudioClip {
            guard let plan else { throw ToolFailure.problem("Restore the rack recipe from a backup first.") }
            let dry = try AudioFiles.read(url)
            guard dry.frameCount == frames, dry.sampleRate == rate, dry.channelCount == channels else {
                throw ToolFailure.problem("Choose an original with \(frames.formatted()) frames, \(channels) channels and a sample rate of \(rate.formatted()) Hz.")
            }
            return try await plan.render(dry)
        }
    }

    /// A replaced audio file has a new identity. Ignore an unrelated
    /// recipe even if the path and frame count happen to match.
    static func openRack(for file: URL, audio: AudioClip, folder: URL = rackFolder) -> (snapshot: RackSnapshot?, missing: MissingRack?) {
        let path = package(file, in: folder)
        guard FileManager.default.fileExists(atPath: path.path) else { return (nil, nil) }
        func missing(_ plan: RackPlan?) -> MissingRack {
            MissingRack(name: file.lastPathComponent, plan: plan, frames: audio.frameCount,
                        rate: audio.sampleRate, channels: audio.channelCount)
        }
        guard let record = try? LocalAudioPackage.load(SavedRack.self, in: path) else { return (nil, missing(nil)) }
        guard (try? Identity(file)) == record.identity else { return (nil, nil) }
        guard (try? record.plan.validate(for: audio)) != nil else { return (nil, missing(nil)) }
        do { return (try RackSnapshot.read(record.plan, from: path.appending(path: "Original.caf"), for: audio), nil) }
        catch { return (nil, missing(record.plan)) }
    }

    static func readRack(for file: URL, audio: AudioClip, folder: URL = rackFolder) throws -> RackSnapshot? {
        let path = package(file, in: folder)
        guard FileManager.default.fileExists(atPath: path.path) else { return nil }
        let record = try LocalAudioPackage.load(SavedRack.self, in: path)
        guard try Identity(file) == record.identity else { return nil }
        return try RackSnapshot.read(record.plan, from: path.appending(path: "Original.caf"), for: audio)
    }
}

extension WaveformSession {
    /// Display only the filename, keeping the location of the recording out
    /// of a session. Older packages have a hash but no display name.
    struct StoredItem: Identifiable, Sendable {
        let id: URL
        let name: String
        let modified: Date
        let bytes: Int64
        let steps: Int
        let protection: String?
        let allowsAutomaticRetirement: Bool
        fileprivate let stamp: Identity
    }

    /// List only published packages. Ignore staging directories and symbolic
    /// links and never follow a file reference supplied by a manifest.
    @concurrent static func inventory(open: [URL], sessions: URL = folder, racks: URL = rackFolder) async throws -> [StoredItem] {
        var items: [StoredItem] = []
        let manager = FileManager.default
        for root in [sessions, racks] where manager.fileExists(atPath: root.path) {
            let protected = Set(open.map { package($0, in: root).standardizedFileURL })
            let directories = try manager.contentsOfDirectory(at: root, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])
            for directory in directories {
                try Task.checkCancellation()
                let key = directory.lastPathComponent
                guard key.count == 64, key.allSatisfy(\.isHexDigit),
                      let info = try? directory.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey, .contentModificationDateKey]),
                      info.isDirectory == true, info.isSymbolicLink != true else { continue }
                let isRack = root == racks
                let summary: (String?, Int)
                var safeToExpire = false
                if isRack, let rack = try? LocalAudioPackage.load(SavedRack.self, in: directory) {
                    summary = (rack.filename, rack.plan.steps.count)
                } else if !isRack, let session = try? LocalAudioPackage.load(Manifest.self, in: directory) {
                    summary = (session.filename, max(0, session.states.count - 1))
                    // A user can review old undo groups in the browser.
                    // Automatic maintenance additionally protects pending
                    // edits and dry media anywhere in the history.
                    safeToExpire = session.decisions.isEmpty && session.states.allSatisfy { $0.original == nil && $0.rack == nil }
                } else { continue }
                let files = try manager.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.fileSizeKey])
                let bytes = try files.reduce(Int64.zero) { total, file in
                    total + Int64(try file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0)
                }
                let protection: String? = isRack ? "Protected rack original" :
                    protected.contains(directory.standardizedFileURL) ? "Open in AUdit" : nil
                items.append(.init(id: directory, name: summary.0 ?? "Earlier session " + key.prefix(8),
                                   modified: info.contentModificationDate ?? .distantPast, bytes: bytes, steps: summary.1,
                                   protection: protection, allowsAutomaticRetirement: protection == nil && safeToExpire
                                       && files.allSatisfy { !$0.lastPathComponent.hasSuffix(".dry.caf") },
                                   stamp: try Identity(directory)))
            }
        }
        return items.sorted { $0.modified > $1.modified }
    }

    /// Recheck the user's selection against the current package and open
    /// documents. A replacement session under the same path is a different
    /// item. Trash gives the user a recovery path for a mistaken selection.
    @concurrent static func discard(
        _ items: [StoredItem], open: [URL], sessions: URL = folder,
        moveToTrash: @Sendable (URL) throws -> Void = { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) }
    ) async throws {
        let protected = Set(open.map { package($0, in: sessions).standardizedFileURL })
        for item in items {
            try Task.checkCancellation()
            let path = item.id.standardizedFileURL
            guard item.protection == nil, !protected.contains(path),
                  path.deletingLastPathComponent().standardizedFileURL == sessions.standardizedFileURL,
                  try path.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink != true,
                  try item.stamp == Identity(path) else {
                throw ToolFailure.problem("The session for \(item.name) is in use or has changed. Review the list again.")
            }
            try moveToTrash(path)
        }
    }
}
