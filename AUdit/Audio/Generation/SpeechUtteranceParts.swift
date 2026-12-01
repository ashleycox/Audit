import Foundation

/// Bound each native speech request and keep the entire input in order.
struct SpeechUtteranceParts: Sequence, IteratorProtocol {
    private var remaining: Substring
    private let maximumLength: Int

    init(_ text: String, maximumLength: Int = 4_096) {
        remaining = text[...]
        self.maximumLength = Swift.max(1, maximumLength)
    }

    mutating func next() -> Substring? {
        while !remaining.isEmpty && !Task.isCancelled {
            let prefix = remaining.prefix(maximumLength)
            var end = prefix.endIndex
            if end < remaining.endIndex {
                // Prefer a sentence boundary and then whitespace, within the latter half of a
                // bounded passage. This leaves fewer noticeable breaks without producing many short
                // requests.
                let tail = prefix.suffix(maximumLength / 2)
                if let boundary = tail.lastIndex(where: { ".!?。！？\n\r".contains($0) }) ?? tail.lastIndex(where: \.isWhitespace) {
                    end = remaining.index(after: boundary)
                }
            }
            let part = remaining[..<end]
            remaining = remaining[end...]
            if !part.allSatisfy(\.isWhitespace) { return part }
        }
        return nil
    }
}
