import Darwin
import Foundation

/// The source descriptor identifies the revision even after its pathname is replaced.
enum StagedFileCopy {
    static func clone(from source: Int32, to destination: URL) throws -> Bool {
        guard fclonefileat(source, AT_FDCWD, destination.path, UInt32(CLONE_NOOWNERCOPY)) == 0 else {
            if [EXDEV, ENOTSUP, EINVAL, EPERM, EACCES].contains(errno) { return false }
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        // The clone stays private and writable even when the source file is read-only.
        guard chmod(destination.path, S_IRUSR | S_IWUSR) == 0 else {
            let failure = POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            try? FileManager.default.removeItem(at: destination)
            throw failure
        }
        return true
    }

    static func stream(from source: Int32, byteCount: off_t, to destination: URL) throws {
        let fd = open(destination.path, O_CREAT | O_EXCL | O_WRONLY | O_CLOEXEC, S_IRUSR | S_IWUSR)
        guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        let output = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        var complete = false
        defer { if !complete { try? FileManager.default.removeItem(at: destination) } }
        var bytes = [UInt8](repeating: 0, count: 256 * 1024)
        var offset: off_t = 0
        while offset < byteCount {
            try Task.checkCancellation()
            // Read from explicit offsets to preserve the descriptor position used by other readers.
            let count = pread(source, &bytes, min(bytes.count, Int(byteCount - offset)), offset)
            if count < 0, errno == EINTR { continue }
            guard count > 0 else { throw AudioEditError.unreadableAudio }
            try output.write(contentsOf: bytes.prefix(count))
            offset += off_t(count)
        }
        try output.close()
        complete = true
    }
}
