import Foundation

struct TimelineNamedRange: Codable, Equatable, Identifiable, Sendable {
    let id: UUID
    let name: String
    private let start: Int
    private let finish: Int
    var frames: Range<Int> { start..<finish }

    init?(id: UUID = UUID(), name: String, frames: Range<Int>) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, frames.lowerBound >= 0, !frames.isEmpty else { return nil }
        self.id = id
        self.name = name
        start = frames.lowerBound
        finish = frames.upperBound
    }

    private enum CodingKeys: String, CodingKey { case id, name, start, finish }

    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        let id = try fields.decode(UUID.self, forKey: .id)
        let name = try fields.decode(String.self, forKey: .name)
        let start = try fields.decode(Int.self, forKey: .start)
        let finish = try fields.decode(Int.self, forKey: .finish)
        guard start >= 0, start < finish, let range = Self(id: id, name: name, frames: start..<finish) else {
            throw DecodingError.dataCorruptedError(forKey: .start, in: fields, debugDescription: "A named range has an invalid name or frame bounds.")
        }
        self = range
    }

    func limited(to bounds: Range<Int>) -> Self? {
        withFrames(frames.clamped(to: bounds))
    }

    func withFrames(_ frames: Range<Int>) -> Self? {
        Self(id: id, name: name, frames: frames)
    }

    func sliced(to bounds: Range<Int>) -> Self? {
        let shared = frames.clamped(to: bounds)
        // Express the intersection relative to the exported or copied slice, so frame zero is the
        // slice start.
        return withFrames((shared.lowerBound - bounds.lowerBound)..<(shared.upperBound - bounds.lowerBound))
    }

    func replacing(_ edit: Range<Int>, withFrameCount count: Int) -> Self? {
        // Replacing audio without changing its length keeps named brackets at the same timeline
        // frames.
        if count == edit.count { return self }
        if edit.isEmpty { return try? inserting(count, at: edit.lowerBound) }
        if count == 0 { return removing(edit) }
        func changed(_ frame: Int) -> Int {
            if frame <= edit.lowerBound { return frame }
            if frame >= edit.upperBound { return frame - edit.count + count }
            let fraction = Double(frame - edit.lowerBound) / Double(edit.count)
            return edit.lowerBound + min(count, Int((fraction * Double(count)).rounded()))
        }
        return withFrames(changed(start)..<changed(finish))
    }

    func removing(_ deleted: Range<Int>) -> Self? {
        func remaining(_ frame: Int) -> Int {
            frame - min(deleted.count, max(0, frame - deleted.lowerBound))
        }
        return Self(id: id, name: name, frames: remaining(start)..<remaining(finish))
    }

    func inserting(_ count: Int, at frame: Int) throws -> Self {
        guard count >= 0 else { throw TimelineFailure.invalid("The inserted audio has an invalid length.") }
        guard frame < finish else { return self }
        guard finish <= Int.max - count,
              let range = Self(id: id, name: name, frames: (frame <= start ? start + count : start)..<(finish + count)) else {
            throw TimelineFailure.invalid("The inserted audio would move a named range past the timeline limit.")
        }
        return range
    }
}
