import Foundation

/// Claim the name in one filesystem operation. An existence check followed
/// by a replacement could overwrite a file created during encoding.
func publishNewAudioFile(_ stage: URL, to destination: URL) throws {
    let status = stage.withUnsafeFileSystemRepresentation { source in
        destination.withUnsafeFileSystemRepresentation { target in
            renameatx_np(AT_FDCWD, source!, AT_FDCWD, target!, UInt32(RENAME_EXCL))
        }
    }
    guard status == 0 else {
        if errno == EEXIST { throw ToolFailure.problem("Choose a new filename. This destination already exists.") }
        throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
    }
}
