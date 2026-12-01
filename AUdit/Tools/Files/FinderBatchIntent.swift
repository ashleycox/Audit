import AppIntents
import Darwin
import Foundation
import UniformTypeIdentifiers

struct ProcessAudioFilesIntent: AppIntent {
    static var title: LocalizedStringResource { "Process Audio Files in AUdit" }
    static var description: IntentDescription {
        "Open the supplied audio files for review in AUdit’s Batch Processing window."
    }
    static var supportedModes: IntentModes { .foreground }

    @Parameter(title: "Audio Files") var files: [IntentFile]

    @MainActor func perform() async throws -> some IntentResult {
        let batch = try await FinderBatchInputs.stage(files)
        guard SoundTools.openFinderBatch(batch) else {
            await batch.remove()
            throw ToolFailure.problem("AUdit could not open the Batch Processing window.")
        }
        return .result()
    }
}

/// Shortcuts may remove its input representation as soon as the intent returns.
/// The review window owns a private copy while the user sets up and runs the job.
struct FinderBatchInputs: Sendable {
    let folder: URL
    let files: [URL]

    @concurrent static func stage(_ selection: [IntentFile]) async throws -> Self {
        guard !selection.isEmpty else { throw ToolFailure.problem("Choose at least one audio file in Finder.") }
        let manager = FileManager.default
        let folder = manager.temporaryDirectory.appending(path: "AUdit-Batch-" + UUID().uuidString, directoryHint: .isDirectory)
        try manager.createDirectory(at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        do {
            var files: [URL] = []
            for (index, input) in selection.enumerated() {
                try Task.checkCancellation()
                let component = (input.filename as NSString).lastPathComponent
                let pathExtension = (component as NSString).pathExtension
                let type = input.type ?? UTType(filenameExtension: pathExtension)
                guard !component.isEmpty, type?.conforms(to: .audio) == true || BatchInputs.audioExtensions.contains(pathExtension.lowercased()) else {
                    throw ToolFailure.problem("Choose an audio file. AUdit cannot process ‘" + component + "’.")
                }
                let item = folder.appending(path: String(index), directoryHint: .isDirectory)
                try manager.createDirectory(at: item, withIntermediateDirectories: false)
                // Keep the filename and extension, which the codec dispatch uses.
                let destination = item.appending(path: component)
                // Stage a private copy of Finder input while security-scoped access is available.
                // The review window may outlive the intent invocation.
                if let url = input.fileURL {
                    let scoped = url.startAccessingSecurityScopedResource()
                    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                    let source = open(url.path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)
                    guard source >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
                    defer { close(source) }
                    var info = stat()
                    guard fstat(source, &info) == 0, info.st_mode & S_IFMT == S_IFREG else {
                        throw ToolFailure.problem("Choose a regular audio file for ‘" + component + "’.")
                    }
                    if try !StagedFileCopy.clone(from: source, to: destination) {
                        try StagedFileCopy.stream(from: source, byteCount: info.st_size, to: destination)
                    }
                } else {
                    try input.data.write(to: destination, options: .atomic)
                }
                files.append(destination)
            }
            try Task.checkCancellation()
            return Self(folder: folder, files: files)
        } catch {
            try? manager.removeItem(at: folder)
            throw error
        }
    }

    @concurrent func remove() async {
        try? FileManager.default.removeItem(at: folder)
    }
}
