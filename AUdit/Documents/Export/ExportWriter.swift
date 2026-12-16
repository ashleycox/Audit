import Darwin
import Foundation

enum ExportWriter {
    @discardableResult @concurrent static func writeSingle(_ plan: ExportPlan, to destination: URL) async throws -> Output {
        guard plan.files.count == 1, let file = plan.files.first else { throw ToolFailure.problem("Choose one source and one output format.") }
        let missing = try await unavailablePlugins(in: plan.source, scope: plan.scope)
        let item = plan.items[file.itemIndex]
        let clip = try await plan.source.render(item, scope: plan.scope, unavailable: missing)
        try Task.checkCancellation()
        let format = try await AudioExport.write(clip, url: destination, codec: file.settings.encoding, settings: file.settings)
        let source = DeliveryVerification.Source(plan: plan, item: item, renderedFrames: clip.frameCount)
        let expectation = DeliveryVerification.Expectation(format: format, encoding: file.settings.encoding,
                                                           source: source, includesMarkers: file.settings.includeCues)
        return Output(url: destination, skipped: false, verification: expectation)
    }

    static func unavailablePlugins(in source: ExportSource, scope: ExportScope) async throws -> Set<PluginDescriptor> {
        guard case .timeline(let project, let ids, _) = source else { return [] }
        let tracks: [TimelineTrack]
        switch scope {
        case .selectedMix: tracks = project.audibleTracks.filter { ids.contains($0.id) }
        case .stems: tracks = project.tracks.filter { ids.contains($0.id) }
        default: tracks = project.audibleTracks
        }
        let inserts = tracks.flatMap(\.inserts) + (scope == .stems ? [] : project.masterInserts)
        return try await PluginCatalog.unavailable(in: Set(inserts.filter { !$0.bypassed }.map(\.descriptor)))
    }

    @concurrent static func write(_ plan: ExportPlan, to folder: URL,
                                  progress: @MainActor @Sendable (Int, String) -> Void = { _, _ in }) async throws -> [URL] {
        try await writeReviewed(plan, to: folder, collision: .number, progress: progress).filter { !$0.skipped }.map(\.url)
    }

    struct Output: Sendable {
        let url: URL
        let skipped: Bool
        var verification: DeliveryVerification.Expectation? = nil
    }

    @concurrent static func writeReviewed(_ plan: ExportPlan, to folder: URL, collision: ExportCollision,
                                          expected: ExportReview.DirectoryID? = nil,
                                          approved: [ExportReview.Replacement] = [],
                                          progress: @MainActor @Sendable (Int, String) -> Void = { _, _ in }) async throws -> [Output] {
        let access = folder.startAccessingSecurityScopedResource()
        defer { if access { folder.stopAccessingSecurityScopedResource() } }
        let destination = folder.resolvingSymlinksInPath()
        let root = open(folder.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard root >= 0 else { throw systemError() }
        defer { close(root) }
        let review = try ExportReview.inspect(plan, folder: folder, root: root, collision: collision)
        // The review may have been shown earlier. Verify that the directory still identifies the
        // same object before using its decisions.
        if let expected, review.directoryID != expected {
            throw ToolFailure.problem("The output directory changed. Choose the directory again.")
        }
        guard approved == review.replacements, approved.isEmpty || expected != nil else {
            throw ToolFailure.problem("The files to replace changed. Review the outputs and confirm again.")
        }
        if let conflict = review.rows.first(where: { $0.status == .blocked }) {
            throw ToolFailure.problem("An output already exists or has a duplicate name: " + conflict.relativePath)
        }
        if let issue = review.rows.compactMap(\.issue).first { throw ToolFailure.problem(issue) }
        let pending = review.rows.filter(\.status.writes)
        guard !pending.isEmpty else { return review.rows.map { Output(url: $0.url, skipped: true) } }
        // Keep in-progress encodes in a private, same-volume replacement directory. Renaming
        // the chosen output folder does not redirect path-based codec writes to its replacement.
        let stage = try FileManager.default.url(for: .itemReplacementDirectory, in: .userDomainMask,
                                                appropriateFor: destination, create: true)
        let stageFD = open(stage.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard stageFD >= 0 else { throw systemError() }
        defer { close(stageFD) }
        let stageID = try identity(of: stageFD)
        var completed: [(name: String, id: Identity)] = []
        defer {
            for file in completed where matches(file.id, in: stageFD, name: file.name) {
                _ = unlinkat(stageFD, file.name, 0)
            }
            if matches(stageID, in: AT_FDCWD, name: stage.path) { _ = rmdir(stage.path) }
        }
        let rootID = try identity(of: root)
        let missing = try await unavailablePlugins(in: plan.source, scope: plan.scope)

        // The render is shared by every selected encoder for this source. Release it before starting the next stem.
        var rendered: AudioClip?
        var lastItem: Int?
        var expectations: [Int: DeliveryVerification.Expectation] = [:]
        for row in pending {
            let index = row.id, file = row.file
            try Task.checkCancellation()
            await progress(index, file.relativePath)
            try Task.checkCancellation()
            try requireSelectedDirectory(rootID, at: folder)
            if lastItem != file.itemIndex {
                rendered = nil
                rendered = try await plan.source.render(plan.items[file.itemIndex], scope: plan.scope, unavailable: missing)
                lastItem = file.itemIndex
            }
            guard let rendered else { throw AudioEditError.unreadableAudio }
            let name = String(index) + "." + file.settings.encoding.fileExtension
            try requireCurrent(stageID, at: stage)
            let format = try AudioFiles.write(rendered, to: stage.appending(path: name), encoding: file.settings.encoding, settings: file.settings)
            let source = DeliveryVerification.Source(plan: plan, item: plan.items[file.itemIndex], renderedFrames: rendered.frameCount)
            expectations[index] = .init(format: format, encoding: file.settings.encoding, source: source, includesMarkers: file.settings.includeCues)
            completed.append((name, try identity(in: stageFD, name: name)))
        }
        try Task.checkCancellation()
        let published = try publish(pending, staged: completed, stageFD: stageFD, stage: stage, root: root,
                                    rootID: rootID, folder: folder, collision: collision)
        // Publication returns only attempted rows. Walk the full review again to preserve row order
        // and include entries skipped during review.
        var iterator = published.makeIterator()
        return review.rows.map { row in
            if row.status.writes, var output = iterator.next() {
                if !output.skipped { output.verification = expectations[row.id] }
                return output
            }
            return Output(url: row.url, skipped: true)
        }
    }

    private struct Identity: Equatable {
        let device: dev_t
        let inode: ino_t
        init(_ info: stat) { device = info.st_dev; inode = info.st_ino }
    }

    private static func identity(of fd: Int32) throws -> Identity {
        var info = stat()
        guard fstat(fd, &info) == 0 else { throw systemError() }
        return Identity(info)
    }

    private static func identity(in parent: Int32, name: String) throws -> Identity {
        var info = stat()
        guard fstatat(parent, name, &info, AT_SYMLINK_NOFOLLOW) == 0 else { throw systemError() }
        return Identity(info)
    }

    private static func matches(_ id: Identity, in parent: Int32, name: String) -> Bool {
        (try? identity(in: parent, name: name)) == id
    }

    private static func requireCurrent(_ id: Identity, at url: URL) throws {
        guard matches(id, in: AT_FDCWD, name: url.path) else {
            throw ToolFailure.problem("The export directory moved or was replaced. Choose its current location and try again.")
        }
    }

    /// The chosen path may itself be a symbolic link. Check its current destination before publishing.
    private static func requireSelectedDirectory(_ id: Identity, at url: URL) throws {
        var info = stat()
        guard stat(url.path, &info) == 0, Identity(info) == id else {
            throw ToolFailure.problem("The export directory moved or was replaced. Choose its current location and try again.")
        }
    }

    private struct Entry {
        let parent: Int32
        let name: String
        let identity: Identity
        let directory: Bool
        var backup: (name: String, original: ExportReview.Replacement)?
    }

    /// Keep one descriptor per folder until publication completes. If a folder is moved partway
    /// through publication we can still roll back our own files without touching its replacement.
    private struct Parent {
        let fd: Int32
        let identity: Identity
    }

    private static func publish(_ rows: [ExportReview.Row], staged: [(name: String, id: Identity)], stageFD: Int32, stage: URL,
                                root: Int32, rootID: Identity, folder: URL, collision: ExportCollision) throws -> [Output] {
        var created: [Entry] = []
        var parents: [[String]: Parent] = [:]
        defer { for parent in parents.values { close(parent.fd) } }
        var outputs: [Output] = []
        do {
            publication: for (row, stagedFile) in zip(rows, staged) {
                let file = row.file
                try Task.checkCancellation()
                try requireSelectedDirectory(rootID, at: folder)
                let parts = Array(file.components.dropLast())
                let fd = try openParents(parts, root: root, parents: &parents, created: &created)
                let original = file.components[file.components.count - 1]
                if let replacement = row.replacement {
                    // Swap atomically to retain the previous file for a
                    // later rollback. Recheck both sides of the swap to
                    // catch a change between inspection and publication.
                    guard replacement.matches(parent: fd, name: original) else { throw changed(replacement) }
                    guard renameatx_np(stageFD, stagedFile.name, fd, original, UInt32(RENAME_SWAP)) == 0 else {
                        throw systemError()
                    }
                    created.append(Entry(parent: fd, name: original, identity: stagedFile.id, directory: false,
                                         backup: (stagedFile.name, replacement)))
                    guard replacement.matches(parent: stageFD, name: stagedFile.name) else { throw changed(replacement) }
                    outputs.append(Output(url: row.url, skipped: false))
                    continue
                }
                var name = original
                var number = file.number
                // Publish exclusively so the selected collision policy also covers a destination
                // created since review.
                while renameatx_np(stageFD, stagedFile.name, fd, name, UInt32(RENAME_EXCL)) != 0 {
                    guard errno == EEXIST || errno == ENOTEMPTY else { throw systemError() }
                    try Task.checkCancellation()
                    let path = (parts + [name]).reduce(folder) { $0.appending(path: $1) }
                    if collision == .stop || collision == .replace { throw ToolFailure.problem("An output appeared during export: " + path.path(percentEncoded: false)) }
                    if collision == .skip {
                        outputs.append(Output(url: path, skipped: true))
                        continue publication
                    }
                    number += 1
                    name = ExportPlan.File.name(base: file.baseName, number: number, encoding: file.settings.encoding)
                }
                created.append(Entry(parent: fd, name: name, identity: stagedFile.id, directory: false))
                outputs.append(Output(url: (parts + [name]).reduce(folder) { $0.appending(path: $1) }, skipped: false))
            }
            try Task.checkCancellation()
            try requireSelectedDirectory(rootID, at: folder)
            for (parts, child) in parents {
                let parent = parents[Array(parts.dropLast())]?.fd ?? root
                guard let last = parts.last, matches(child.identity, in: parent, name: last) else {
                    throw ToolFailure.problem("An output folder moved or was replaced during export.")
                }
            }
            for entry in created {
                if let backup = entry.backup, backup.original.matches(parent: stageFD, name: backup.name) {
                    _ = unlinkat(stageFD, backup.name, 0)
                }
            }
            return outputs
        } catch {
            // Roll back from files toward parent folders. Check identity at each path so cleanup
            // cannot remove an entry installed by another process.
            var needsRecovery = false
            for entry in created.reversed() {
                let unchanged = matches(entry.identity, in: entry.parent, name: entry.name)
                if let backup = entry.backup {
                    if !unchanged || renameatx_np(stageFD, backup.name, entry.parent, entry.name, UInt32(RENAME_SWAP)) != 0 {
                        needsRecovery = true
                    }
                } else if unchanged {
                    _ = unlinkat(entry.parent, entry.name, entry.directory ? AT_REMOVEDIR : 0)
                }
            }
            if needsRecovery {
                throw ToolFailure.problem("An output changed during rollback. Recover the original files from " + stage.path(percentEncoded: false))
            }
            throw error
        }
    }

    private static func openParents(_ components: [String], root: Int32, parents: inout [[String]: Parent],
                                    created: inout [Entry]) throws -> Int32 {
        var fd = root
        var parts: [String] = []
        for component in components {
            parts.append(component)
            if let known = parents[parts] {
                guard matches(known.identity, in: fd, name: component) else {
                    throw ToolFailure.problem("An output folder moved or was replaced during export.")
                }
                fd = known.fd
                continue
            }
            let made = mkdirat(fd, component, 0o755) == 0
            guard made || errno == EEXIST else { throw systemError() }
            let child = openat(fd, component, O_DIRECTORY | O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
            guard child >= 0 else { throw ToolFailure.problem("The output folder ‘" + component + "’ is unavailable or is a symbolic link.") }
            let id: Identity
            do { id = try identity(of: child) } catch { close(child); throw error }
            parents[parts] = Parent(fd: child, identity: id)
            if made { created.append(Entry(parent: fd, name: component, identity: id, directory: true)) }
            fd = child
        }
        return fd
    }

    private static func changed(_ file: ExportReview.Replacement) -> ToolFailure {
        .problem("The output changed during export. Review ‘" + file.path + "’ again.")
    }

    private static func systemError() -> POSIXError {
        POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
    }
}
