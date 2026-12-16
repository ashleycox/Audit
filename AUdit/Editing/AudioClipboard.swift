import Foundation
import Observation

@MainActor @Observable
final class AudioClipboard {
    static let shared = AudioClipboard()

    /// A tool that captures the clipboard can keep this reference while its samples are prepared.
    @MainActor @Observable
    final class Reference {
        let timeline: TimelineClipboard?
        /// Metadata belongs to this copy operation. A later ordinary copy
        /// creates a new reference with no association to any saved slot.
        var activeSlot: ClipboardLibrary.Item?
        private(set) var audio: AudioClip?
        @ObservationIgnored private(set) var preparation: Task<Void, Never>?

        init(_ audio: AudioClip?, timeline: TimelineClipboard? = nil) {
            self.audio = audio
            self.timeline = timeline
        }

        init(timeline: TimelineClipboard, render: @escaping @Sendable () async throws -> AudioClip,
             onFailure: @escaping @MainActor (Error) -> Void) {
            self.timeline = timeline
            preparation = Task { [weak self] in
                defer { self?.preparation = nil }
                do {
                    let result = try await render()
                    try Task.checkCancellation()
                    self?.audio = result
                } catch is CancellationError {} catch {
                    if self != nil { onFailure(error) }
                }
            }
        }

        deinit { preparation?.cancel() }
    }

    private(set) var reference = Reference(nil)
    @ObservationIgnored private var nextWrite: UInt64 = 0
    @ObservationIgnored private var committedWrite: UInt64 = 0

    /// Reserve at the time of the command so a slow copy cannot replace a later one.
    func beginWrite() -> UInt64 {
        nextWrite += 1
        return nextWrite
    }

    @discardableResult func finish(_ audio: AudioClip?, timeline: TimelineClipboard? = nil, for write: UInt64) -> Bool {
        // A slow render may finish after another copy. Accept the result only if it is newer than
        // the write already on the clipboard.
        guard write > committedWrite else { return false }
        committedWrite = write
        reference = Reference(audio, timeline: timeline)
        return true
    }

    func replace(with audio: AudioClip?, timeline: TimelineClipboard? = nil) {
        replace(with: Reference(audio, timeline: timeline))
    }

    func replace(with reference: Reference) {
        committedWrite = beginWrite()
        self.reference = reference
    }

    /// A committed project copy owns its source independently of the document's lifetime.
    func prepare(_ timeline: TimelineClipboard, render: @escaping @Sendable () async throws -> AudioClip,
                 onFailure: @escaping @MainActor (Error) -> Void) {
        replace(with: Reference(timeline: timeline, render: render, onFailure: onFailure))
    }
}
