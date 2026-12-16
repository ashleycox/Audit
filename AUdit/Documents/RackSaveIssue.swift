import Foundation

/// AppKit committed the audio before the local, editable rack failed to
/// save. Preserve that distinction even when the underlying failure is a
/// cancellation. The user still needs to know about the audio on disk.
struct RackSaveIssue: LocalizedError {
    let audio: URL
    let underlying: Error

    var errorDescription: String? {
        "AUdit saved “\(audio.lastPathComponent)” but couldn’t save its editable effects rack. " + underlying.localizedDescription
    }

    var recoverySuggestion: String? {
        let advice = OperationIssue(underlying).recovery
        return [advice, "Keep this window open and save again to keep the rack."]
            .filter { !$0.isEmpty }.joined(separator: " ")
    }
}
