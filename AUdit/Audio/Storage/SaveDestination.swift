import Darwin
import Foundation
import Synchronization

/// Snapshot the entry being replaced *before* rendering. FileManager can
/// replace a whole directory with a regular file (and vice versa), so an
/// existence check just before publication cannot establish consent.
struct SaveDestination: Sendable {
    // Two writers in this process can both pass the final stat check
    // before either makes its replacement. Reserve just that revision,
    // never the volume or the duration of the encode. No I/O runs under
    // the lock. New paths are claimed by the exclusive rename below.
    private static let publishing = Mutex<Set<Revision.Content>>([])
    let url: URL
    private let manifest: String?
    private let item: Revision.Content?
    private let index: Revision?

    init(_ url: URL, packageManifest: String? = nil) throws {
        self.url = url
        manifest = packageManifest
        let revision = try Revision.existing(at: url, directory: packageManifest != nil)
        item = revision?.content
        if let packageManifest, revision != nil {
            // Only replace another package of this type. A folder can
            // have a document extension without belonging to AUdit.
            guard let member = try Revision.existing(at: url.appending(path: packageManifest), directory: false) else {
                throw ToolFailure.problem("Choose a new name. “\(url.lastPathComponent)” is already a folder.")
            }
            index = member
        } else {
            index = nil
        }
    }

    var replacesExisting: Bool { item != nil }

    private var conflict: ToolFailure {
        .problem("“\(url.lastPathComponent)” changed while saving. Check the file or choose a new name.")
    }

    /// An explicit Save As may wait for confirmation or a mix render.
    /// AppKit subsequently supplies a separate staging URL, so checking
    /// only that temporary path would miss changes to the chosen file.
    func requireUnchanged() throws {
        let current = try SaveDestination(url, packageManifest: manifest)
        guard current.item == item, current.index == index else { throw conflict }
    }

    /// Use a system-managed replacement directory on the selected volume.
    /// A terminated writer cannot run its defer blocks. Staging here keeps
    /// an unfinished encode out of the user's folder in that case too.
    func audioStage(for encoding: AudioEncoding) throws -> URL {
        let directory = try FileManager.default.url(for: .itemReplacementDirectory, in: .userDomainMask,
                                                    appropriateFor: url, create: true)
        return directory.appending(path: "Audio." + encoding.fileExtension)
    }

    func publish(_ stage: URL) throws {
        try Task.checkCancellation()
        guard let item else {
            // An exclusive rename also protects a name claimed after the
            // initial check, including a dangling symbolic link.
            try publishNewAudioFile(stage, to: url)
            return
        }
        guard Self.publishing.withLock({ $0.insert(item).inserted }) else { throw conflict }
        defer { Self.publishing.withLock { _ = $0.remove(item) } }
        // A save in another window can change just the manifest, even
        // when the package directory itself has not been replaced.
        try requireUnchanged()
        try Task.checkCancellation()
        _ = try FileManager.default.replaceItemAt(url, withItemAt: stage,
                                                 options: manifest == nil ? [] : .usingNewMetadataOnly)
    }

    /// Metadata hooks may add marker chunks or extended attributes. They
    /// must leave the checked audio in place, even on a short disk write.
    static func finishAudio(_ stage: URL, preparing: ((URL) throws -> Void)?) throws -> AudioFiles.WrittenFileIdentity {
        try Task.checkCancellation()
        let before = try AudioFiles.WrittenFileIdentity(at: stage)
        guard let preparing else { return before }
        try preparing(stage)
        try Task.checkCancellation()
        let after = try AudioFiles.WrittenFileIdentity(at: stage)
        guard before.device == after.device, before.inode == after.inode, after.size >= before.size else {
            throw AudioEditError.unreadableAudio
        }
        return after
    }

    struct Revision: Equatable, Sendable {
        // AppKit can update the file's extended attributes just after
        // completing Save As. That changes ctime alone and must not make
        // an immediate second Save fail. For a user-selected name, check
        // identity, data and permissions. Keep the stricter ctime check
        // for embedded media, take parts and package manifests.
        struct Content: Hashable, Sendable {
            let device: dev_t
            let inode: ino_t
            let bytes: off_t
            let modifiedSeconds: Int
            let modifiedNanoseconds: Int
            let mode: mode_t
        }

        let content: Content
        var bytes: off_t { content.bytes }
        private let changedSeconds: Int
        private let changedNanoseconds: Int

        private init?(_ info: stat, directory: Bool = false) {
            guard info.st_mode & S_IFMT == (directory ? S_IFDIR : S_IFREG) else { return nil }
            content = Content(device: info.st_dev, inode: info.st_ino, bytes: info.st_size,
                              modifiedSeconds: info.st_mtimespec.tv_sec, modifiedNanoseconds: info.st_mtimespec.tv_nsec,
                              mode: info.st_mode)
            changedSeconds = info.st_ctimespec.tv_sec
            changedNanoseconds = info.st_ctimespec.tv_nsec
        }

        /// Only ENOENT means we may claim the name. Preserve errors
        /// such as denied access or a disconnected volume.
        fileprivate static func existing(at url: URL, directory: Bool) throws -> Self? {
            var info = stat()
            guard lstat(url.path, &info) == 0 else {
                if errno == ENOENT { return nil }
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
            guard let revision = Self(info, directory: directory) else {
                throw ToolFailure.problem("Choose a different name. AUdit cannot replace “\(url.lastPathComponent)”.")
            }
            return revision
        }

        init?(at url: URL, directory: Bool = false) {
            var info = stat()
            guard lstat(url.path, &info) == 0 else { return nil }
            self.init(info, directory: directory)
        }

        init?(descriptor: Int32) {
            var info = stat()
            guard fstat(descriptor, &info) == 0 else { return nil }
            self.init(info)
        }
    }
}
