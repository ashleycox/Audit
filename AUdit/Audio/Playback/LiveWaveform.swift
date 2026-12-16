import Foundation
import Synchronization

/// Translate source positions through one splice in either direction. A point
/// inside removed audio lands on the join. A stretch keeps its relative time.
struct PlaybackEdit: Sendable {
    let before: Range<Int>
    let after: Range<Int>

    var inverse: Self { Self(before: after, after: before) }

    func map(_ frame: Int, limit: Int) -> Int {
        let result: Int
        if frame < before.lowerBound {
            result = frame + (after.lowerBound - before.lowerBound)
        } else if frame >= before.upperBound {
            result = frame + (after.upperBound - before.upperBound)
        } else if before.count == after.count {
            result = after.lowerBound + (frame - before.lowerBound)
        } else {
            let fraction = Double(frame - before.lowerBound) / Double(before.count)
            result = after.lowerBound + Int((fraction * Double(after.count)).rounded())
        }
        return min(limit, max(0, result))
    }
}

/// The producer snapshots one revision per block. Only the editor and the
/// off-device producer access this lock. Neither decoding nor scheduling takes
/// place while holding it. The player clock continues across revisions.
final class LiveWaveform: Sendable {
    struct Source: Sendable {
        let audio: AudioClip
        let anchor: Int
        let end: Int
        let channels: IndexSet?
    }

    struct Block: Sendable {
        let audio: AudioClip
        let range: Range<Int>
        let channels: IndexSet?
    }

    private let source: Mutex<Source?>
    init(_ initial: Source) { source = Mutex(initial) }

    /// Once the producer commits its last block a new queue is required.
    func replace(_ next: Source) -> Bool {
        source.withLock {
            guard let old = $0, old.audio.sampleRate == next.audio.sampleRate,
                  old.audio.channelCount == next.audio.channelCount,
                  next.end <= next.audio.frameCount else { return false }
            $0 = next
            return true
        }
    }

    func read(offset: Int, count: Int) -> Block? {
        source.withLock { current in
            guard let snapshot = current else { return nil }
            let start = snapshot.anchor + offset
            guard start >= 0, start < snapshot.end else { current = nil; return nil }
            let end = min(snapshot.end, start + count)
            if end == snapshot.end { current = nil }
            return Block(audio: snapshot.audio, range: start..<end, channels: snapshot.channels)
        }
    }
}
