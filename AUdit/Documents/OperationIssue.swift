import Foundation

/// Use one description in the originating editor, Activity and native
/// errors. Only the caller knows which outputs have actually been published.
/// In particular, a failed verification does not imply a failed write.
struct OperationIssue {
    enum Context { case general, save, export, relink, recording, playback, importing }
    let cancelled: Bool
    let message: String
    let recovery: String
    var explanation: String { [message, recovery].filter { !$0.isEmpty }.joined(separator: " ") }

    init(_ error: Error, context: Context = .general, published: Int = 0, suggestion: String = "") {
        let failure = error as NSError
        cancelled = error is CancellationError || (error as? CocoaError)?.code == .userCancelled
            || (error as? URLError)?.code == .cancelled
        message = cancelled ? "Stopped." : failure.localizedDescription

        // Check nested Cocoa/POSIX errors before generic tool guidance.
        // A temporary render can fill a different volume from its output.
        var advice = cancelled ? "" : Self.advice(for: failure, context: context)
        if advice.isEmpty, !cancelled { advice = failure.localizedRecoverySuggestion ?? "" }
        if advice.isEmpty { advice = suggestion }
        var details = [String]()
        if published > 0 && !(error is RackSaveIssue) {
            details.append(published == 1 ? "One file was saved." : "\(published) files were saved.")
        }
        switch context {
        case .save where !cancelled && published == 0:
            details.append("Keep the document open until you’ve saved your changes.")
        case .export where !cancelled:
            details.append("The audio in the editor is unchanged.")
        case .playback where !cancelled && advice.isEmpty:
            if failure.domain == NSOSStatusErrorDomain {
                advice = "Check the device in Playback Output and try again."
            }
        case .relink where !cancelled:
            details.append("No media was replaced.")
            if advice.isEmpty { advice = "Choose the original recording or another folder and check the matches again." }
        default: break
        }
        if !advice.isEmpty { details.append(advice) }
        let description = message
        recovery = details.filter { !description.contains($0) }.joined(separator: " ")
    }

    private static func advice(for error: NSError, context: Context) -> String {
        var source: NSError? = error
        var seen = Set<ObjectIdentifier>()
        while let current = source, seen.insert(ObjectIdentifier(current)).inserted {
            let cocoa = current.domain == NSCocoaErrorDomain ? CocoaError.Code(rawValue: current.code) : nil
            let posix = current.domain == NSPOSIXErrorDomain ? Int32(exactly: current.code).flatMap(POSIXErrorCode.init(rawValue:)) : nil
            if cocoa == .fileWriteOutOfSpace || posix == .ENOSPC || posix == .EDQUOT {
                if context == .recording {
                    return "Free space on the recording disk or choose a different recording folder before starting another take."
                }
                return "Free space on the working disk and the destination, or choose another disk and try again."
            }
            if cocoa == .fileWriteNoPermission || cocoa == .fileWriteVolumeReadOnly || posix == .EROFS {
                return "Choose a folder you can write to, or check its permissions in Finder."
            }
            if cocoa == .fileReadNoPermission || posix == .EACCES || posix == .EPERM {
                return context == .save || context == .export
                    ? "Check access to the source and choose a writable destination."
                    : "Check the file’s permissions in Finder, then choose it again."
            }
            if cocoa == .fileReadNoSuchFile || cocoa == .fileNoSuchFile || posix == .ENOENT {
                return context == .relink || context == .importing
                    ? "Reconnect the drive or locate the original recording and try again."
                    : "Check that the file and its folder are still available, then try again."
            }
            source = current.userInfo[NSUnderlyingErrorKey] as? NSError
        }
        return ""
    }

    /// Add guidance only to the error AppKit presents. Keep the original
    /// error and type intact for completion handlers, including cancellation,
    /// file coordination and any recovery buttons supplied by the system.
    static func forPresentation(_ error: Error) -> Error {
        let original = error as NSError
        guard original.localizedRecoverySuggestion == nil, original.localizedRecoveryOptions == nil else { return error }
        let issue = OperationIssue(error)
        guard !issue.cancelled, !issue.recovery.isEmpty else { return error }
        var info = original.userInfo
        info[NSLocalizedDescriptionKey] = original.localizedDescription
        info[NSLocalizedRecoverySuggestionErrorKey] = issue.recovery
        return NSError(domain: original.domain, code: original.code, userInfo: info)
    }
}
