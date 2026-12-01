import Darwin
import Foundation
import Synchronization

/// A directory descriptor follows the package through NSDocument's safe-save renames.
/// A small set of package descriptors serves all of their recordings.
final class ArchivedTimelineMedia: Sendable {
    struct Revision: Equatable, Sendable {
        private let device: dev_t
        private let inode: ino_t
        let bytes: off_t
        private let modifiedSeconds: Int
        private let modifiedNanoseconds: Int
        private let changedSeconds: Int
        private let changedNanoseconds: Int

        init?(_ info: stat) {
            guard info.st_mode & S_IFMT == S_IFREG else { return nil }
            device = info.st_dev
            inode = info.st_ino
            bytes = info.st_size
            modifiedSeconds = info.st_mtimespec.tv_sec
            modifiedNanoseconds = info.st_mtimespec.tv_nsec
            changedSeconds = info.st_ctimespec.tv_sec
            changedNanoseconds = info.st_ctimespec.tv_nsec
        }

        init?(at url: URL) {
            var info = stat()
            guard lstat(url.path, &info) == 0 else { return nil }
            self.init(info)
        }

        init?(descriptor: Int32) {
            var info = stat()
            guard fstat(descriptor, &info) == 0 else { return nil }
            self.init(info)
        }
    }

    struct Entry: Sendable {
        let samples: UUID
        let revision: Revision
        let payloadBytes: Int64
    }

    private struct Package: Sendable {
        let media: FileHandle
        let entries: [UUID: Entry]
    }

    private let packages = Mutex<[Package]>([])

    func remember(_ entries: [UUID: Entry], mediaDirectory: URL) {
        guard !entries.isEmpty else { return }
        let descriptor = open(mediaDirectory.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW)
        guard descriptor >= 0 else { return }
        let package = Package(media: FileHandle(fileDescriptor: descriptor, closeOnDealloc: true), entries: entries)
        packages.withLock { saved in
            // An autosaved copy may be removed before the next ordinary save.
            saved = [package] + saved.prefix(1)
        }
    }

    enum CopyMethod { case cloned, copied }

    func stage(_ asset: UUID, clip: AudioClip, at url: URL, allowClone: Bool) throws -> (method: CopyMethod, payloadBytes: Int64)? {
        // Retain a short copy of the directory handles while doing file I/O. A concurrent save can
        // update the remembered packages without waiting for this clone or copy.
        let snapshots = packages.withLock { $0 }
        for package in snapshots {
            // An archived payload can be reused only when the saved asset still represents the same
            // sample storage.
            guard let entry = package.entries[asset], entry.samples == clip.sampleIdentity else { continue }
            // Resolve the asset relative to the retained Media directory. This works across an
            // AppKit rename and rejects a substituted symlink.
            let inputFD = openat(package.media.fileDescriptor, url.lastPathComponent, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
            guard inputFD >= 0 else { continue }
            let input = FileHandle(fileDescriptor: inputFD, closeOnDealloc: true)
            defer { try? input.close() }
            guard Revision(descriptor: inputFD) == entry.revision else { continue }
            let method: CopyMethod
            if try allowClone && StagedFileCopy.clone(from: inputFD, to: url) {
                method = .cloned
            } else {
                do {
                    try StagedFileCopy.stream(from: inputFD, byteCount: entry.revision.bytes, to: url)
                } catch {
                    try Task.checkCancellation()
                    if Revision(descriptor: inputFD) != entry.revision { continue }
                    throw error
                }
                method = .copied
            }
            if Revision(descriptor: inputFD) == entry.revision,
               // Verify that the staged size matches the saved revision. Discard this copy if the
               // source changed during the operation.
               Revision(at: url)?.bytes == entry.revision.bytes { return (method, entry.payloadBytes) }
            try FileManager.default.removeItem(at: url)
        }
        return nil
    }
}
