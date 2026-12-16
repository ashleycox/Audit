import AudioToolbox
import Darwin
import Foundation

enum BatchSplit {
    enum Criterion: Codable, Equatable, Sendable {
        case pieceCount(Int)
        case duration(seconds: Double)
        case cues
    }

    struct SilenceSnap: Codable, Equatable, Sendable {
        var searchSeconds: Double
        // Earlier presets have no detector metadata and retain the
        // original 50 ms, −40 dBFS rule on every channel.
        var detection: DetectionOptions?
    }

    struct Progress: Sendable {
        let file: URL
        let fileNumber: Int
        let fileCount: Int
        var piecesWritten = 0
        var pieceCount = 0
        var isMovingOriginals = false
    }

    struct Completed: Sendable {
        let file: URL
        let folder: URL
        let pieceCount: Int
        var originalTrashed = false
    }

    struct Failure: Sendable {
        let file: URL
        let message: String
    }

    struct Report: Sendable {
        var completed: [Completed] = []
        var failures: [Failure] = []
        var cancelled = false
    }

    @concurrent static func run(
        inputs: [URL], outputFolder: URL, criterion: Criterion, trashOriginals: Bool,
        sourceFolders: [URL] = [], silence: SilenceSnap? = nil, naming: Naming = .init(), preview: Preview? = nil,
        canTrash: @MainActor @Sendable (URL) -> Bool = { _ in true },
        trash: @Sendable (URL) throws -> Void = { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) },
        progress: @MainActor @Sendable (Progress) -> Void = { _ in }
    ) async -> Report {
        let files = uniqueInputs(inputs)
        guard !files.isEmpty else { return Report(cancelled: Task.isCancelled) }
        let naming = naming.normalized
        do {
            try naming.validate()
            // An existing preview carries approved names and positions. Refuse to run it if the
            // source list or split settings have changed.
            if let preview, !preview.matches(files: files, criterion: criterion, silence: silence, naming: naming) {
                throw ToolFailure.problem("The files or split settings changed. Preview the batch again.")
            }
        } catch {
            return Report(failures: files.map { Failure(file: $0, message: error.localizedDescription) })
        }
        let scopes = (sourceFolders + [outputFolder]).filter { $0.startAccessingSecurityScopedResource() }
        defer { for url in scopes { url.stopAccessingSecurityScopedResource() } }

        let destination = open(outputFolder.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard destination >= 0 else {
            let message = "The output folder is unavailable. " + systemError().localizedDescription
            return Report(failures: files.map { Failure(file: $0, message: message) })
        }
        defer { close(destination) }

        var report = Report()
        var trashChecks: [TrashCheck] = []
        for (index, file) in files.enumerated() {
            if Task.isCancelled { break }
            let status = Progress(file: file, fileNumber: index + 1, fileCount: files.count)
            await progress(status)
            let access = file.startAccessingSecurityScopedResource()
            defer { if access { file.stopAccessingSecurityScopedResource() } }
            do {
                let entry = preview?.entries[index]
                if let problem = entry?.problem { throw ToolFailure.problem(problem) }
                let prepareToTrash = trashOriginals && (entry?.trashEligible ?? true)
                let (completed, check) = try await split(file, to: outputFolder, destination: destination, criterion: criterion,
                                                        silence: silence, naming: naming, prepared: entry?.prepared,
                                                        prepareToTrash: prepareToTrash, status: status, progress: progress)
                if let check { trashChecks.append(.init(index: report.completed.count, files: check)) }
                report.completed.append(completed)
                if trashOriginals, let reason = entry?.trashIneligibility {
                    report.failures.append(.init(file: file, message: "The original stayed in place. " + reason))
                }
            } catch {
                if Task.isCancelled { break }
                report.failures.append(.init(file: file, message: error.localizedDescription))
            }
        }

        // Defer moving originals until encoding is done. Recheck the source and every output piece
        // because files can change while later inputs are processed.
        for (index, check) in trashChecks.enumerated() {
            if Task.isCancelled { break }
            let completed = report.completed[check.index]
            await progress(.init(file: completed.file, fileNumber: index + 1, fileCount: trashChecks.count,
                                 piecesWritten: completed.pieceCount, pieceCount: completed.pieceCount, isMovingOriginals: true))
            let access = completed.file.startAccessingSecurityScopedResource()
            defer { if access { completed.file.stopAccessingSecurityScopedResource() } }
            do {
                guard await canTrash(completed.file) else { throw ToolFailure.problem("The original is open in AUdit.") }
                try check.files.verifyParts(in: completed.folder)
                guard (try? FileRevision(completed.file)) == check.files.source else {
                    throw ToolFailure.problem("The original moved or changed after splitting.")
                }
                try Task.checkCancellation()
                try trash(completed.file)
                report.completed[check.index].originalTrashed = true
            } catch {
                if Task.isCancelled { break }
                report.failures.append(.init(file: completed.file,
                                             message: "The original stayed in place. " + error.localizedDescription))
            }
        }
        report.cancelled = Task.isCancelled
        return report
    }

    private static func split(
        _ file: URL, to outputFolder: URL, destination: Int32, criterion: Criterion, silence: SilenceSnap?,
        naming: Naming, prepared: PreparedSource?, prepareToTrash: Bool, status: Progress,
        progress: @MainActor @Sendable (Progress) -> Void
    ) async throws -> (Completed, FileChecks?) {
        try Task.checkCancellation()
        let source: FileRevision
        let clip: AudioClip
        let plan: BatchSplitPlan
        let settings: EncoderSettings
        // Reuse the approved cut positions and encoder settings for a previewed file. Reading the
        // prepared source also verifies that its revision is still current.
        if let prepared {
            clip = try prepared.read(file)
            source = prepared.revision
            plan = prepared.plan
            settings = prepared.settings
        } else {
            source = try FileRevision(file)
            clip = try AudioFiles.read(file)
            plan = try BatchSplitPlan.make(criterion, silence: silence, clip: clip)
            settings = outputSettings(for: file, clip: clip)
        }
        let manager = FileManager.default
        // Same-volume staging keeps all unfinished pieces out of the chosen folder.
        let stage = try manager.url(for: .itemReplacementDirectory, in: .userDomainMask,
                                    appropriateFor: outputFolder.resolvingSymlinksInPath(), create: true)
        defer { try? manager.removeItem(at: stage) }

        var status = status
        status.pieceCount = plan.count
        await progress(status)
        var revisions: [FileRevision] = []
        for (index, range) in plan.enumerated() {
            try Task.checkCancellation()
            let name = partName(index: index, count: plan.count, encoding: settings.encoding, prefix: naming.piecePrefix)
            let part = stage.appending(path: name)
            try AudioFiles.write(clip.sliced(range), to: part, settings: settings)
            if prepareToTrash { revisions.append(try FileRevision(part)) }
            status.piecesWritten += 1
            await progress(status)
        }
        try Task.checkCancellation()
        guard (try? FileRevision(file)) == source else {
            throw ToolFailure.problem("The original changed while splitting. Start again with the current file.")
        }
        let folder = try publish(stage, in: outputFolder, destination: destination, source: file, folderSuffix: naming.folderSuffix)
        let checks = prepareToTrash ?
            FileChecks(source: source, encoding: settings.encoding, partPrefix: naming.piecePrefix, parts: revisions) : nil
        return (Completed(file: file, folder: folder, pieceCount: plan.count), checks)
    }

    static func uniqueInputs(_ inputs: [URL]) -> [URL] {
        var seen = Set<String>()
        return inputs.filter { seen.insert($0.standardizedFileURL.path).inserted }
    }

    static func outputSettings(for file: URL, clip: AudioClip) -> EncoderSettings {
        let encoding = try? AudioFiles.inferredEncoding(file, clip: clip)
        let format = clip.sourceFormat?.formatID
        switch (encoding, format) {
        case (.wave?, kAudioFormatLinearPCM?), (.aiff?, kAudioFormatLinearPCM?),
             (.flac?, kAudioFormatFLAC?), (.alac?, kAudioFormatAppleLossless?):
            return EncoderSettings(encoding: encoding ?? .wave)
        default:
            var settings = EncoderSettings(encoding: .wave)
            if ![kAudioFormatLinearPCM, kAudioFormatFLAC, kAudioFormatAppleLossless].contains(format ?? 0) {
                settings.sampleType = .float32
            }
            return settings
        }
    }

    private static func partName(index: Int, count: Int, encoding: AudioEncoding, prefix: String) -> String {
        let digits = max(3, String(count).count)
        let number = (index + 1).formatted(.number.locale(Locale(identifier: "en_US_POSIX"))
            .grouping(.never).precision(.integerLength(digits...)))
        return prefix + " " + number + "." + encoding.fileExtension
    }

    private static func publish(_ stage: URL, in folder: URL, destination: Int32, source: URL, folderSuffix: String) throws -> URL {
        var opened = stat()
        guard fstat(destination, &opened) == 0 else { throw systemError() }
        let base = source.deletingPathExtension().lastPathComponent
        var number = 1
        while true {
            try Task.checkCancellation()
            var selected = stat()
            guard stat(folder.path, &selected) == 0, opened.st_dev == selected.st_dev, opened.st_ino == selected.st_ino else {
                throw ToolFailure.problem("The chosen output folder moved or was replaced. Choose its current location and try again.")
            }
            let suffix = number == 1 ? " " + folderSuffix : " " + folderSuffix + " (\(number))"
            var prefix = base[...]
            while prefix.utf8.count + suffix.utf8.count > 255 { prefix = prefix.dropLast() }
            let name = String(prefix) + suffix
            // Publish the completed set by renaming its staging directory. If the name has already
            // been taken, keep that result and try the next numbered name.
            if renameatx_np(AT_FDCWD, stage.path, destination, name, UInt32(RENAME_EXCL)) == 0 {
                return folder.appending(path: name, directoryHint: .isDirectory)
            }
            guard errno == EEXIST || errno == ENOTEMPTY else { throw systemError() }
            number += 1
        }
    }

    struct FileRevision: Equatable, Sendable {
        let device: dev_t
        let inode: ino_t
        let size: Int64
        let modifiedSeconds: Int
        let modifiedNanoseconds: Int
        let changedSeconds: Int
        let changedNanoseconds: Int

        init(_ file: URL) throws {
            var info = stat()
            guard lstat(file.path, &info) == 0 else { throw systemError() }
            guard info.st_mode & S_IFMT == S_IFREG else { throw ToolFailure.problem("Choose a regular audio file.") }
            device = info.st_dev
            inode = info.st_ino
            size = info.st_size
            modifiedSeconds = info.st_mtimespec.tv_sec
            modifiedNanoseconds = info.st_mtimespec.tv_nsec
            changedSeconds = info.st_ctimespec.tv_sec
            changedNanoseconds = info.st_ctimespec.tv_nsec
        }
    }

    private struct FileChecks {
        let source: FileRevision
        let encoding: AudioEncoding
        let partPrefix: String
        let parts: [FileRevision]

        func verifyParts(in folder: URL) throws {
            for (index, revision) in parts.enumerated() {
                try Task.checkCancellation()
                let name = partName(index: index, count: parts.count, encoding: encoding, prefix: partPrefix)
                guard (try? FileRevision(folder.appending(path: name))) == revision else {
                    throw ToolFailure.problem("A saved part moved or changed.")
                }
            }
        }
    }

    private struct TrashCheck {
        let index: Int
        let files: FileChecks
    }

    private static func systemError() -> POSIXError {
        POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
    }
}
