import Darwin
import Foundation

/// The descriptor is the lifetime of a work file. Remove its private
/// directory entry before writing so cancellation, a crash or a scratch
/// folder rename cannot leave abandoned audio or substitute a new file.
enum AudioScratchFile {
    static func create(in directory: URL) throws -> FileHandle {
        let url = directory.appending(path: UUID().uuidString)
        let fd = open(url.path, O_CREAT | O_EXCL | O_RDWR | O_CLOEXEC, S_IRUSR | S_IWUSR)
        guard fd >= 0 else { throw systemError() }
        return try detach(fd, at: url)
    }

    static func clone(_ source: OriginalAudioFile, in directory: URL) throws -> Data? {
        let url = directory.appending(path: UUID().uuidString)
        guard try source.clone(to: url) else { return nil }
        let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        guard fd >= 0 else {
            let error = systemError()
            _ = unlink(url.path)
            throw error
        }
        let handle = try detach(fd, at: url)
        return try mapAndClose(handle)
    }

    private static func detach(_ fd: Int32, at url: URL) throws -> FileHandle {
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        guard let opened = SaveDestination.Revision(descriptor: fd),
              opened == SaveDestination.Revision(at: url) else { throw AudioEditError.unreadableAudio }
        guard unlink(url.path) == 0 else {
            // A volume that cannot detach an open file may let us remove
            // the empty scratch file once its descriptor has closed.
            let error = systemError()
            try? handle.close()
            if SaveDestination.Revision(at: url) == opened { _ = unlink(url.path) }
            throw error
        }
        return handle
    }

    /// A decoder can only publish a complete frame buffer. Map the exact
    /// written descriptor, then close it while errors can still abort the
    /// edit. The mapping retains the anonymous file for as long as Undo
    /// or another clip references its immutable sample store.
    static func mapAndClose(_ file: FileHandle, expectedBytes: Int? = nil) throws -> Data {
        let fd = file.fileDescriptor
        guard let revision = SaveDestination.Revision(descriptor: fd),
              let count = Int(exactly: revision.bytes), count > 0,
              expectedBytes.map({ $0 == count }) ?? true else { throw AudioEditError.unreadableAudio }
        guard let address = mmap(nil, count, PROT_READ | PROT_WRITE, MAP_PRIVATE, fd, 0),
              address != MAP_FAILED else { throw systemError() }
        let data = Data(bytesNoCopy: address, count: count, deallocator: .unmap)
        try file.close()
        return data
    }

    private static func systemError() -> POSIXError { POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
}
